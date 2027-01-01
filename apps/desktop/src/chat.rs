//! The conversation that is open, kept in models that ask the core for a row only when it comes into view.

use std::{cell::RefCell, rc::Rc, sync::Arc};

use raindrop_app::{
    BodyNote, ChatBody, ChatRow, ChatState, ChatView, Composer, ComposerKey, FileLook as CoreLook, FileRow, FileShelf,
    FileState as CoreFileState, Listener, MessageRow, PickedFile, RowMark, SpanLook, Subscription,
};
use slint::{Color, ComponentHandle, Model, ModelNotify, ModelRc, ModelTracker, SharedString, StyledText, Weak};

use crate::{
    BodyKind, ButtonData, Chat, ChatData, ChatRowData, ChatRowKind, Colors, ComposerData, DraftData, FileData,
    FileLook, FileState, MainWindow, MenuData, NoticeData, OfferData, ReactionData, WriteKey,
    convert::{list, symbol, text},
    playback,
};

pub struct OpenChat {
    ui: Weak<MainWindow>,
    pub view: Arc<ChatView>,
    state: Option<ChatState>,
    composer: Option<Composer>,
    rows: Rc<Rows>,
    turn: u64,
    focus: u64,
    /// Counts what the place to write has taken over.
    versions: i32,
    _subscriptions: [Arc<Subscription>; 4],
}

impl OpenChat {
    pub fn new(ui: &MainWindow, view: Arc<ChatView>, listener: Arc<dyn Listener>) -> Self {
        let rows = Rc::new(Rows {
            view: view.clone(),
            marks: RefCell::default(),
            notify: ModelNotify::default(),
            mentions: RefCell::new(mention_colors(ui)),
        });
        ui.set_rows(ModelRc::from(rows.clone()));
        ui.set_aim(-1);
        Self {
            _subscriptions: [
                view.subscribe_state(listener.clone()),
                view.subscribe_rows(listener.clone()),
                view.subscribe_composer(listener.clone()),
                view.subscribe_focus(listener),
            ],
            ui: ui.as_weak(),
            turn: 0,
            focus: view.focus(),
            view,
            state: None,
            composer: None,
            rows,
            versions: ui.get_version(),
        }
    }

    /// Takes over what changed.
    pub fn refresh(&mut self, ui: &MainWindow) {
        let state = self.view.state();
        if self.state.as_ref() != Some(&state) {
            ui.set_chat(around(&state));
            self.state = Some(state);
        }
        let rows = self.view.rows();
        let kept = first_kept(&self.rows.marks.borrow(), &rows.rows);
        self.rows.take_over(rows.rows, mention_colors(ui));
        if let Some(kept) = kept.and_then(|kept| kept.try_into().ok()) {
            let chat = ui.global::<Chat<'_>>();
            chat.set_kept(kept);
            chat.set_kept_turn(chat.get_kept_turn().wrapping_add(1));
        }
        ui.set_is_behind(self.rows.marks.borrow().last().is_some_and(|mark| mark.id == "newer"));
        if rows.aim.turn != self.turn {
            self.turn = rows.aim.turn;
            let marks = self.rows.marks.borrow();
            let place = rows
                .aim
                .row
                .and_then(|row| marks.iter().position(|mark| mark.id == row));
            ui.set_aim(place.and_then(|place| place.try_into().ok()).unwrap_or(-1));
            ui.set_turn(ui.get_turn().wrapping_add(1));
        }
        let composer = self.view.composer();
        if self.composer.as_ref() != Some(&composer) {
            let is_new = self
                .composer
                .as_ref()
                .is_none_or(|before| before.version != composer.version);
            ui.set_composer(place_to_write(&composer));
            if is_new {
                ui.set_written(format!("{}{}", composer.before, composer.after).into());
                ui.set_cursor(composer.before.len().try_into().unwrap_or_default());
                self.versions = self.versions.wrapping_add(1);
                ui.set_version(self.versions);
            }
            self.composer = Some(composer);
        }
        let focus = self.view.focus();
        if focus != self.focus {
            self.focus = focus;
            ui.set_focus_turn(ui.get_focus_turn().wrapping_add(1));
        }
    }
}

impl Drop for OpenChat {
    fn drop(&mut self) {
        // Its sounds and videos go with it.
        if let Some(ui) = self.ui.upgrade() {
            playback::end(&ui);
        }
    }
}

fn mention_colors(ui: &MainWindow) -> (Color, Color) {
    let colors = ui.global::<Colors<'_>>();
    (colors.get_accent(), colors.get_attention())
}

/// The rows there are, each asked for as it is drawn.
struct Rows {
    view: Arc<ChatView>,
    marks: RefCell<Vec<RowMark>>,
    notify: ModelNotify,
    /// What mentions are drawn in: others', and the person's own.
    mentions: RefCell<(Color, Color)>,
}

impl Model for Rows {
    type Data = ChatRowData;

    fn row_count(&self) -> usize {
        self.marks.borrow().len()
    }

    fn row_data(&self, row: usize) -> Option<ChatRowData> {
        let id = self.marks.borrow().get(row)?.id.clone();
        let drawn = self.view.clone().row(&id)?;
        Some(row_of(id, drawn, *self.mentions.borrow()))
    }

    fn model_tracker(&self) -> &dyn ModelTracker {
        &self.notify
    }
}

impl Rows {
    /// Tells of nothing but what is another, so that the list stays where it is.
    fn take_over(&self, marks: Vec<RowMark>, mentions: (Color, Color)) {
        if self.mentions.replace(mentions) != mentions {
            self.marks.replace(marks);
            self.notify.reset();
            return;
        }
        let steps = steps(&self.marks.borrow(), &marks);
        for step in steps {
            match step {
                Step::Remove(at) => {
                    self.marks.borrow_mut().remove(at);
                    self.notify.row_removed(at, 1);
                }
                Step::Insert(at, new) => {
                    let count = new.len();
                    self.marks.borrow_mut().splice(at..at, new);
                    self.notify.row_added(at, count);
                }
                Step::Change(at, new) => {
                    self.marks.borrow_mut()[at] = new;
                    self.notify.row_changed(at);
                }
            }
        }
    }
}

#[derive(Debug, PartialEq)]
enum Step {
    Remove(usize),
    Insert(usize, Vec<RowMark>),
    Change(usize, RowMark),
}

/// Where to go on from once an older page has come in: the row above the message that was the first one, in the place of the
/// button and the day that were there. Not more of them, as they may be tall.
fn first_kept(before: &[RowMark], after: &[RowMark]) -> Option<usize> {
    let is_message = |mark: &&RowMark| mark.id != "older" && !mark.id.starts_with("day ");
    let first = before.iter().find(is_message)?;
    let place = after.iter().position(|mark| mark.id == first.id)?;
    let was_first = after.iter().find(is_message).is_some_and(|mark| mark.id == first.id);
    (!was_first).then(|| place.saturating_sub(1))
}

/// What makes `before` into `after`, each step from where the one before it left off. A row that went elsewhere is
/// taken out and put in again.
fn steps(before: &[RowMark], after: &[RowMark]) -> Vec<Step> {
    use std::collections::HashMap;
    let places: HashMap<_, _> = after.iter().enumerate().map(|(at, mark)| (&*mark.id, at)).collect();
    let mut steps = Vec::new();
    // Those that stay, in the order they are in now.
    let (mut kept, mut last) = (Vec::with_capacity(before.len()), None);
    for (at, mark) in before.iter().enumerate() {
        let place = places.get(&*mark.id).copied();
        if place.is_some() && place > last {
            last = place;
            kept.push((place, mark));
        } else {
            steps.push(Step::Remove(at - (at - kept.len())));
        }
    }
    let mut kept = kept.into_iter().peekable();
    let mut new = Vec::new();
    for (at, mark) in after.iter().enumerate() {
        let Some((_, stayed)) = kept.next_if(|(place, _)| *place == Some(at)) else {
            new.push(mark.clone());
            continue;
        };
        if !new.is_empty() {
            steps.push(Step::Insert(at - new.len(), std::mem::take(&mut new)));
        }
        if stayed.version != mark.version {
            steps.push(Step::Change(at, mark.clone()));
        }
    }
    if !new.is_empty() {
        steps.push(Step::Insert(after.len() - new.len(), new));
    }
    steps
}

fn around(state: &ChatState) -> ChatData {
    let mut data = ChatData {
        symbol: state.icon.into(),
        title: (&*state.title).into(),
        topic: text(state.topic.clone()),
        notices: list(state.notices.iter().map(|notice| NoticeData {
            symbol: notice.icon.into(),
            text: (&*notice.text).into(),
            button: notice.button.clone().into(),
        })),
        to_present: state.to_present.clone().map(ButtonData::from).unwrap_or_default(),
        typing: text(state.typing.clone()),
        ..ChatData::default()
    };
    if let Some(timer) = &state.timer {
        data.timer = (&*timer.label).into();
        data.timer_hint = (&*timer.hint).into();
        data.timer_changes = timer.can_change;
    }
    match &state.body {
        ChatBody::Waiting => data.body = BodyKind::Waiting,
        ChatBody::Failed { text, button } => {
            data.body = BodyKind::Failed;
            data.body_text = text.into();
            data.body_button = button.clone().into();
        }
        ChatBody::Empty { title, text } => {
            data.body = BodyKind::Empty;
            data.body_title = title.into();
            data.body_text = text.into();
        }
        ChatBody::Rows => data.body = BodyKind::Rows,
    }
    data
}

fn place_to_write(composer: &Composer) -> ComposerData {
    let about = composer.about.as_ref();
    ComposerData {
        version: format!("{}", composer.version).into(),
        example: (&*composer.example).into(),
        can_write: composer.can_write,
        can_send: composer.can_send,
        about: about.map(|about| (&*about.text).into()).unwrap_or_default(),
        about_symbol: symbol(about.map(|about| about.icon)),
        editing: composer.is_editing,
        files: list(composer.files.iter().map(|file| DraftData {
            id: file.id.try_into().unwrap_or_default(),
            symbol: file.icon.into(),
            label: (&*file.label).into(),
            picture: text(file.picture.clone()),
        })),
        can_attach: composer.can_attach,
        offers: list(composer.offers.iter().map(|offer| OfferData {
            id: (&*offer.id).into(),
            name: (&*offer.name).into(),
            online: offer.is_online,
        })),
        chosen: composer.chosen_offer.cast_signed(),
    }
}

fn row_of(id: String, row: ChatRow, mentions: (Color, Color)) -> ChatRowData {
    let plain = |kind, text: String| ChatRowData {
        kind,
        id: (&*id).into(),
        text: text.into(),
        ..ChatRowData::default()
    };
    match row {
        ChatRow::Day { text } => plain(ChatRowKind::Day, text),
        ChatRow::More { label, busy } => ChatRowData {
            busy,
            ..plain(ChatRowKind::More, label)
        },
        ChatRow::Message { message } => message_of(&id, *message, mentions),
    }
}

fn message_of(id: &str, message: MessageRow, mentions: (Color, Color)) -> ChatRowData {
    let words: String = message.text.iter().map(|span| span.text.as_str()).collect();
    let (failure, failure_buttons) = message
        .failure
        .map(|failure| (failure.text, failure.buttons))
        .unwrap_or_default();
    let (reply, reply_author, reply_text) = message
        .reply
        .map(|reply| (reply.id, reply.author, reply.text))
        .unwrap_or_default();
    let BodyNote {
        icon,
        text: note,
        is_wrong,
        button,
    } = message.note.unwrap_or(BodyNote {
        icon: None,
        text: String::new(),
        is_wrong: false,
        button: None,
    });
    ChatRowData {
        kind: ChatRowKind::Message,
        id: id.into(),
        goes_on: message.avatar.is_none(),
        author: message.author.into(),
        avatar: message.avatar.map(Into::into).unwrap_or_default(),
        time: message.time.into(),
        sending: message.is_sending,
        failure: failure.into(),
        failure_buttons: list(failure_buttons.into_iter().map(ButtonData::from)),
        mentions_you: message.mentions_you,
        highlighted: message.is_highlighted,
        reply: reply.into(),
        reply_author: text(reply_author),
        reply_text: reply_text.into(),
        said: styled(&message.text, mentions),
        words: words.into(),
        note: note.into(),
        note_symbol: symbol(icon),
        note_wrong: is_wrong,
        note_button: button.map(ButtonData::from).unwrap_or_default(),
        not_encrypted: text(message.not_encrypted),
        pinned: message.is_pinned,
        edited: message.is_edited,
        files: list(message.files.into_iter().map(file)),
        reactions: list(message.reactions.into_iter().map(|chip| ReactionData {
            emoji: chip.emoji.into(),
            count: chip.count.cast_signed(),
            names: chip.names.into(),
            mine: chip.is_mine,
        })),
        can_react: message.can_react,
        actions: list(message.actions.into_iter().map(MenuData::from)),
        ..ChatRowData::default()
    }
}

pub fn file(file: FileRow) -> FileData {
    let (look, width, height) = match file.look {
        CoreLook::Card => (FileLook::Card, 0., 0.),
        CoreLook::Sending => (FileLook::Sending, 0., 0.),
        CoreLook::Image { width, height } => (FileLook::Image, width, height),
        CoreLook::Video { width, height } => (FileLook::Video, width, height),
        CoreLook::Sound => (FileLook::Sound, 0., 0.),
    };
    let mut data = FileData {
        id: file.id.into(),
        symbol: file.icon.into(),
        name: file.name.into(),
        look,
        width,
        height,
        detail: file.detail.into(),
        warning: text(file.warning),
        thumbnail: text(file.thumbnail),
        seconds: file.duration_ms.unwrap_or_default() as f32 / 1000.,
        can_save: file.can_save,
        progress: -1.,
        ..FileData::default()
    };
    match file.state {
        CoreFileState::Waiting => data.state = FileState::Waiting,
        CoreFileState::Loading { progress } => {
            data.state = FileState::Loading;
            data.progress = progress.unwrap_or(-1.);
        }
        CoreFileState::Ready { path } => {
            data.state = FileState::Ready;
            data.path = path.into();
        }
        CoreFileState::Failed { text } => {
            data.state = FileState::Failed;
            data.problem = text.into();
        }
    }
    data
}

/// Words that are not all drawn in one way. They go through Slint's Markdown, so nothing in them may be taken for that.
pub fn styled(spans: &[raindrop_app::Span], (mention, own): (Color, Color)) -> StyledText {
    let marked: String = spans
        .iter()
        .map(|span| {
            let words = literally(&span.text);
            let colored = |color: Color| {
                let (red, green, blue) = (color.red(), color.green(), color.blue());
                format!("<font color=\"#{red:02x}{green:02x}{blue:02x}\">**{words}**</font>")
            };
            match span.look {
                SpanLook::Plain => words.clone(),
                SpanLook::Bold => format!("**{words}**"),
                SpanLook::Mention => colored(mention),
                SpanLook::MentionOfYou => colored(own),
            }
        })
        .collect();
    StyledText::from_markdown(&marked).unwrap_or_else(|_| {
        let words: String = spans.iter().map(|span| span.text.as_str()).collect();
        StyledText::from_plain_text(&words)
    })
}

/// `text` as Markdown that says exactly that.
fn literally(text: &str) -> String {
    const HARD_SPACE: char = '\u{a0}';
    let mut marked = String::with_capacity(text.len() * 2);
    for (number, line) in text.split('\n').enumerate() {
        if number > 0 {
            marked.push('\n');
        }
        let words = line.trim_start_matches([' ', '\t', '\r']);
        // Markdown leaves out spaces that begin a line, and ends a paragraph at an empty one.
        if words.trim().is_empty() && (number > 0 || text.contains('\n')) {
            marked.push(HARD_SPACE);
            continue;
        }
        for space in line[..line.len() - words.len()].chars() {
            marked.extend(std::iter::repeat_n(HARD_SPACE, if space == '\t' { 4 } else { 1 }));
        }
        for character in words.chars() {
            if character.is_ascii_punctuation() {
                marked.push('\\');
            }
            marked.push(character);
        }
    }
    marked
}

/// Hands what the person does in the conversation to the core. `chat` finds the one that is open, and `shelves` every
/// place where files are shown.
pub fn listen(
    ui: &MainWindow,
    chat: impl Fn() -> Option<Arc<ChatView>> + Clone + 'static,
    shelves: impl Fn() -> Vec<Arc<FileShelf>> + Clone + 'static,
) {
    let global = ui.global::<Chat<'_>>();
    global.set_emoji(list(raindrop_app::all_reactions().into_iter().map(SharedString::from)));
    macro_rules! hand_over {
        ($($on:ident($open:ident $(, $what:ident)*) => $call:expr;)+) => {$({
            let find = chat.clone();
            global.$on(move |$($what),*| {
                if let Some($open) = find() {
                    $call;
                }
            });
        })+};
    }
    hand_over! {
        on_press(chat, button) => chat.press(button.into());
        on_act(chat, row, action) => chat.act(row.into(), action.into());
        on_react(chat, row, emoji) => chat.react(row.into(), emoji.into());
        on_go_to(chat, message) => chat.go_to(message.into());
        on_scrolled(chat, is_at_end) => chat.scrolled(is_at_end);
        on_pick_offer(chat, id) => chat.pick_offer(id.into());
        on_cancel_about(chat) => chat.cancel_about();
        on_attach(chat) => chat.attach();
        on_remove_file(chat, id) => chat.remove_file(id.try_into().unwrap_or_default());
        on_send(chat) => chat.send();
        on_write(chat, version, text, cursor) => {
            let version = version.parse().unwrap_or_default();
            let at = usize::try_from(cursor).unwrap_or_default();
            let at = if text.is_char_boundary(at) { at } else { text.len() };
            chat.write(version, text[..at].into(), text[at..].into());
        };
        on_drop(chat, data) => {
            let files = data.file_paths().into_iter().flatten();
            let file = |path: std::path::PathBuf| {
                Some(PickedFile {
                    name: path.file_name()?.to_string_lossy().into_owned(),
                    path: path.to_str()?.to_owned(),
                })
            };
            chat.add_files(files.filter_map(|path| file(path.into())).collect());
        };
    }
    // Whichever of them has the file. The others do nothing.
    let of = shelves.clone();
    global.on_load(move |id| of().into_iter().for_each(|shelf| shelf.load(&id)));
    let of = shelves.clone();
    global.on_show(move |id| of().into_iter().for_each(|shelf| shelf.show(&id)));
    global.on_save(move |id| shelves().into_iter().for_each(|shelf| shelf.save(&id)));
    global.on_has_files(|data| data.has_file_paths());
    global.on_key(move |key| {
        let key = match key {
            WriteKey::Up => ComposerKey::Up,
            WriteKey::Down => ComposerKey::Down,
            WriteKey::Enter => ComposerKey::Enter,
            WriteKey::Tab => ComposerKey::Tab,
            WriteKey::Escape => ComposerKey::Escape,
        };
        chat().is_some_and(|chat| chat.key(key))
    });
}

#[cfg(test)]
mod tests {
    use raindrop_app::Span;

    use super::*;

    fn marks(marks: &[(&str, u64)]) -> Vec<RowMark> {
        let mark = |(id, version): &(&str, u64)| RowMark {
            id: (*id).into(),
            version: *version,
        };
        marks.iter().map(mark).collect()
    }

    #[test]
    fn rows_change_in_steps_that_lead_from_one_list_to_the_next() {
        let lists = [
            marks(&[]),
            marks(&[("a", 1), ("b", 1), ("c", 1)]),
            marks(&[("x", 1), ("y", 1), ("a", 1), ("b", 2), ("c", 1), ("d", 1)]),
            marks(&[("y", 1), ("c", 1), ("a", 1), ("e", 1)]),
            marks(&[("e", 2)]),
        ];
        for before in &lists {
            for after in &lists {
                let mut now = before.clone();
                for step in steps(before, after) {
                    match step {
                        Step::Remove(at) => drop(now.remove(at)),
                        Step::Insert(at, new) => drop(now.splice(at..at, new)),
                        Step::Change(at, new) => {
                            assert_eq!(now[at].id, new.id);
                            now[at] = new;
                        }
                    }
                }
                assert_eq!(&now, after);
            }
        }
        let more = steps(&lists[1], &lists[2]);
        assert_eq!(more.len(), 3, "those that stay are left alone: {more:?}");
    }

    #[test]
    fn the_first_message_is_kept_when_older_ones_come() {
        let before = marks(&[("older", 1), ("day c", 1), ("c", 1), ("d", 1)]);
        let older = marks(&[("older", 1), ("day a", 1), ("a", 1), ("b", 1), ("c", 1), ("d", 1)]);
        assert_eq!(first_kept(&before, &older), Some(3));
        let busy = marks(&[("older", 2), ("day c", 1), ("c", 1), ("d", 1), ("e", 1)]);
        assert_eq!(first_kept(&before, &busy), None);
        assert_eq!(first_kept(&[], &before), None);
        assert_eq!(first_kept(&before, &marks(&[("x", 1)])), None, "another conversation");
    }

    #[test]
    fn nothing_that_is_written_is_taken_for_markdown() {
        let colors = (Color::from_rgb_u8(1, 2, 3), Color::from_rgb_u8(4, 5, 6));
        let says = |text: &str| {
            styled(
                &[Span {
                    text: text.into(),
                    look: SpanLook::Plain,
                }],
                colors,
            )
        };
        for text in [
            "# no heading",
            "*a* **b** _c_ `d` ~~e~~",
            "1. one",
            "- two",
            "<b>&amp;</b>",
            "a\nb",
            "[a](b)",
            "> c",
        ] {
            let exactly = format!("{:?}", says(text));
            let lines: Vec<_> = text.split('\n').map(StyledText::from_plain_text).collect();
            for line in &lines {
                let line = format!("{line:?}");
                let words = &line[line.find("text: ").unwrap()..line.find(", formatting").unwrap()];
                assert!(exactly.contains(words), "{exactly} does not say {words}");
            }
            assert!(
                !exactly.contains("Strong") && !exactly.contains("Emphasis"),
                "{exactly}"
            );
        }
    }
}
