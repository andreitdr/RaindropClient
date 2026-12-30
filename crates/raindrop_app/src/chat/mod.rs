//! A channel's conversation, as it is drawn: a head, the rows, and the place to write.

mod composer;
mod pins;
mod rows;
mod search;

pub(crate) use composer::WatchedDraft;
pub use composer::{Composer, ComposerAbout, ComposerKey, DraftFile, MentionOffer};
pub use rows::{Aim, BodyNote, ChatRow, ChatRows, Failure, MessageRow, ReactionChip, ReplyLine, RowMark};

use std::{sync::Arc, time::Duration};

use raindrop_core::{
    channels::{Channel, ChannelKind},
    chat::{Chat, Message, Timeline, typing_text},
    layout,
    messages::groups::channel_of,
    servers::{OpenServer, capabilities, device::DeviceState, followed::Reading, permissions},
};
use tokio::{sync::watch, time::sleep};

use self::rows::{Around, Drawn};
use crate::{
    app::{App, next_id},
    observe::{Changes, Listener, Subscription},
    page::{Button, Field, FieldKind, Icon, Notice, Page},
    platform::System,
    screens::{channels::set_disappearing, identity_change},
    server::{channel_icon, channel_label, channel_title},
    shelf::{FileShelf, Find, Shown},
    wording::{disappearing_label, short_day_and_time},
};

/// How long a message that was jumped to stands out.
const HIGHLIGHTED: Duration = Duration::from_secs(2);

/// How long the person looks at a message before it counts as read.
const SEEN: Duration = Duration::from_millis(700);

/// Reactions offered without opening the rest.
const QUICK: [&str; 6] = ["👍", "❤️", "😂", "🎉", "😮", "😢"];
const EMOJI: &str = "😀 😃 😄 😁 😆 😅 🤣 😂 🙂 🙃 😉 😊 😇 🥰 😍 🤩 😘 😋 😛 😜 🤪 🤗 🤭 🤫 🤔 🤨 😐 😑 😶 😏 😒 🙄 😬 😌 \
    😔 😴 🤒 🤢 🥵 🥶 😵 🤯 🤠 🥳 😎 🤓 🧐 😕 😟 🙁 😮 😲 😳 🥺 😨 😰 😢 😭 😱 😖 😩 😤 😡 🤬 😈 💀 💩 🤡 👻 👽 🤖 🙈 \
    👍 👎 👌 ✌️ 🤞 🤘 👈 👉 👆 👇 ☝️ ✋ 👋 🤙 💪 🙏 👏 🙌 🤝 ✍️ 👀 🧠 🤷 🤦 ❤️ 🧡 💛 💚 💙 💜 🖤 💔 💯 🔥 ✨ ⭐ 💥 🎉 🎊 ✅ \
    ❌ ❓ ❗ ⚠️ ➕ 💤 ♻️ 🚫 ☕ 🍺 🍕 🎂 🍿 🏆 🎁 🎮 🎵 📌 📎 💡 🔒 🔑 🐛 🔧 💻 📱 📷 🚀 🚗 🏠 ⏰ 💰 🐶 🐱 🦊 🐻 🐼 🐸 \
    🐧 🦄 🐢 🐙 🌈 ☀️ 🌧️ ❄️ 🌊 🌱 🌸 🍀 🌍 🌙 ⚡ 🍎 🍌 🥑";

/// The reactions offered at once.
#[uniffi::export]
pub fn quick_reactions() -> Vec<String> {
    QUICK.map(str::to_owned).to_vec()
}

/// Every reaction there is to choose from.
#[uniffi::export]
pub fn all_reactions() -> Vec<String> {
    EMOJI.split_whitespace().map(str::to_owned).collect()
}

/// Everything around the rows and the place to write.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct ChatState {
    pub icon: Icon,
    pub title: String,
    /// Beside the title, and pressed to read all of it.
    pub topic: Option<String>,
    /// How long messages last here.
    pub timer: Option<HeadTimer>,
    /// At the end of the head.
    pub buttons: Vec<Button>,
    /// Members whose changed key waits for the person.
    pub notices: Vec<Notice>,
    pub body: ChatBody,
    /// What is newest here is not the newest there is, and this leads there.
    pub to_present: Option<Button>,
    /// Who is writing.
    pub typing: Option<String>,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct HeadTimer {
    pub label: String,
    pub hint: String,
    pub can_change: bool,
}

#[derive(Clone, Debug, PartialEq, uniffi::Enum)]
pub enum ChatBody {
    Waiting,
    Failed {
        text: String,
        button: Button,
    },
    /// Nobody has said anything yet.
    Empty {
        title: String,
        text: String,
    },
    Rows,
}

/// What the rows are drawn from, and where the list is to be.
#[derive(Default)]
struct Rows {
    drawn: Vec<Arc<Drawn>>,
    aim: Aim,
}

/// One conversation on the screen. What is written in it is kept when it goes.
#[derive(uniffi::Object)]
pub struct ChatView {
    id: u64,
    app: Arc<App>,
    open: Arc<OpenServer>,
    channel: String,
    chat: Chat,
    state: watch::Sender<ChatState>,
    rows: watch::Sender<Rows>,
    composer: watch::Sender<Composer>,
    /// Counts how often the place to write is to be ready for the keyboard.
    focus: watch::Sender<u64>,
    draft: WatchedDraft,
    files: Arc<FileShelf>,
    highlighted: watch::Sender<Option<String>>,
    aim: watch::Sender<Aim>,
    /// Whether the newest row is in view, or nearly so.
    is_at_end: watch::Sender<bool>,
}

#[uniffi::export]
impl ChatView {
    /// Another for each time a conversation is opened.
    pub fn id(&self) -> u64 {
        self.id
    }

    pub fn state(&self) -> ChatState {
        self.state.borrow().clone()
    }

    pub fn subscribe_state(&self, listener: Arc<dyn Listener>) -> Arc<Subscription> {
        Subscription::start(self.app.runtime(), self.state.subscribe(), listener)
    }

    pub fn rows(&self) -> ChatRows {
        let rows = self.rows.borrow();
        ChatRows {
            rows: rows.drawn.iter().map(|drawn| drawn.mark.clone()).collect(),
            aim: rows.aim.clone(),
        }
    }

    pub fn subscribe_rows(&self, listener: Arc<dyn Listener>) -> Arc<Subscription> {
        Subscription::start(self.app.runtime(), self.rows.subscribe(), listener)
    }

    /// What to draw for a row. To be asked for only when it comes into view, as that is when its pictures are fetched.
    pub fn row(self: Arc<Self>, id: &str) -> Option<ChatRow> {
        let row = {
            let rows = self.rows.borrow();
            rows.drawn.iter().find(|drawn| drawn.mark.id == id)?.row.clone()
        };
        if matches!(&row, ChatRow::Message { message } if !message.files.is_empty()) {
            self.bring_files(id);
        }
        Some(row)
    }

    /// The files of the messages.
    pub fn files(&self) -> Arc<FileShelf> {
        self.files.clone()
    }

    pub fn composer(&self) -> Composer {
        self.composer.borrow().clone()
    }

    pub fn subscribe_composer(&self, listener: Arc<dyn Listener>) -> Arc<Subscription> {
        Subscription::start(self.app.runtime(), self.composer.subscribe(), listener)
    }

    /// Whenever this is another number than before, the place to write takes the keyboard.
    pub fn focus(&self) -> u64 {
        *self.focus.borrow()
    }

    pub fn subscribe_focus(&self, listener: Arc<dyn Listener>) -> Arc<Subscription> {
        Subscription::start(self.app.runtime(), self.focus.subscribe(), listener)
    }

    /// A button of the head, of a notice, or in place of the rows.
    pub fn press(self: Arc<Self>, button: String) {
        let view = self.clone();
        self.app.runtime().spawn(async move {
            match button.as_str() {
                "search" => search::open(&view).await,
                "pins" => pins::open(&view).await,
                "topic" => view.show_topic().await,
                "members" => view.app.turn_members(),
                "timer" => {
                    if let Some(channel) = view.channel() {
                        set_disappearing(&view.app, &view.open, &channel).await;
                    }
                }
                "again" => view.chat.start_over(),
                "present" => {
                    view.chat.start_over();
                    view.aim_at(None);
                }
                member => identity_change::review(&view.app, &view.open, member).await,
            }
        });
    }

    /// One of a row's actions, or another button in it: "older", "newer", "retry", "discard", "review", or "edits" for
    /// what it said before.
    pub fn act(self: Arc<Self>, row: String, action: String) {
        let view = self.clone();
        self.app
            .runtime()
            .spawn(async move { view.act_on(&row, &action).await });
    }

    /// Adds the person's reaction, or takes it back.
    pub fn react(self: Arc<Self>, message: String, emoji: String) {
        let view = self.clone();
        self.app.runtime().spawn(async move {
            if let Some(message) = view.message(&message) {
                view.app.report(view.chat.toggle_reaction(&message, &emoji).await);
            }
        });
    }

    /// Goes to a message of this channel.
    pub fn go_to(self: Arc<Self>, message: String) {
        let view = self.clone();
        self.app.runtime().spawn(async move { view.jump(&message).await });
    }

    /// Whether the newest row is in view, or nearly so.
    pub fn scrolled(self: Arc<Self>, is_at_end: bool) {
        self.is_at_end
            .send_if_modified(|before| std::mem::replace(before, is_at_end) != is_at_end);
        let is_behind = self
            .timeline()
            .is_some_and(|timeline| timeline.is_detached() && !timeline.is_loading_newer);
        if is_at_end && is_behind && self.highlighted.borrow().is_none() {
            let view = self.clone();
            self.app
                .runtime()
                .spawn(async move { view.app.report(view.chat.load_newer().await) });
        }
    }
}

impl ChatView {
    /// Must be called within the runtime.
    pub(crate) fn new(app: Arc<App>, open: Arc<OpenServer>, channel: &str) -> Arc<Self> {
        let chat = open.chat(channel);
        let draft = app.draft(&open.session.server.id, channel);
        let files = FileShelf::new(app.clone(), open.clone(), find_files(chat.timeline()));
        let view = Self {
            id: next_id(),
            state: watch::Sender::new(ChatState {
                icon: Icon::Channel,
                title: String::new(),
                topic: None,
                timer: None,
                buttons: Vec::new(),
                notices: Vec::new(),
                body: ChatBody::Waiting,
                to_present: None,
                typing: None,
            }),
            app,
            open,
            channel: channel.to_owned(),
            chat,
            rows: watch::Sender::default(),
            composer: watch::Sender::default(),
            focus: watch::Sender::default(),
            draft,
            files,
            highlighted: watch::Sender::default(),
            aim: watch::Sender::default(),
            is_at_end: watch::Sender::new(true),
        };
        view.draw_state();
        view.draw_composer();
        Arc::new(view)
    }

    /// Goes on for as long as it is on the screen.
    pub(crate) async fn run(&self) {
        tokio::join!(
            self.files.read_policy(),
            self.keep_read(),
            self.keep_state(),
            self.keep_rows(),
            self.keep_composer(),
            self.follow_jumps(),
        );
    }

    /// Has what the person sees counted as read, once they have looked at it for a moment.
    async fn keep_read(&self) {
        let server = &self.open.session.server.id;
        loop {
            let mut changes = Changes::new()
                .and(self.app.front())
                .and(self.app.watch_window())
                .and(self.is_at_end.subscribe())
                .and(self.highlighted.subscribe())
                .and(self.chat.timeline());
            if let Some(notifications) = self.open.notifications() {
                changes = changes.and(notifications.state());
            }
            let timeline = self.timeline().filter(|timeline| !timeline.is_detached());
            let is_seen = *self.is_at_end.borrow() && self.highlighted.borrow().is_none() && self.app.is_looked_at();
            let Some(timeline) = timeline.filter(|_| is_seen) else {
                changes.any().await;
                continue;
            };
            // For as long as this is held, nothing is told of what arrives here.
            let _reading = self.app.read(server, &self.channel);
            let seen = async {
                sleep(SEEN).await;
                if let Some(newest) = timeline.messages.last() {
                    let (open, channel, newest) = (self.open.clone(), self.channel.clone(), newest.id.clone());
                    // Apart from this, as what it changes at once ends the wait here before the server has heard of it.
                    self.app.runtime().spawn(async move {
                        if let Some(notifications) = open.notifications() {
                            notifications.mark_read(&channel, &newest).await;
                        }
                    });
                }
                std::future::pending().await
            };
            tokio::select! {
                () = changes.any() => {}
                () = seen => {}
            }
        }
    }

    fn changes(&self) -> Changes {
        Changes::new()
            .and(self.open.channels().list().watch())
            .and(self.open.names().watch())
            .and_identities(&self.open)
    }

    async fn keep_state(&self) {
        loop {
            let changes = self
                .changes()
                .and(self.chat.timeline())
                .and(self.chat.writers())
                .and(self.open.device())
                .and(self.app.arrangement());
            self.draw_state();
            changes.any().await;
        }
    }

    async fn keep_rows(&self) {
        loop {
            let mut changes = self
                .changes()
                .and(self.chat.timeline())
                .and(self.open.username())
                .and(self.files.policy())
                .and(self.files.watch())
                .and(self.highlighted.subscribe())
                .and(self.aim.subscribe());
            if let Some(pins) = self.chat.pins() {
                changes = changes.and(pins.list().watch());
            }
            if let Some(profiles) = self.open.profiles() {
                changes = changes.and(profiles.watch());
            }
            self.draw_rows();
            changes.any().await;
        }
    }

    async fn keep_composer(&self) {
        loop {
            let changes = self
                .changes()
                .and(self.open.roster().watch())
                .and(self.files.policy())
                .and(self.draft.subscribe());
            self.draw_composer();
            changes.any().await;
        }
    }

    /// Goes to the message that a search, a pin or a notification led to.
    async fn follow_jumps(&self) {
        let mut jumps = self.app.jumps();
        loop {
            jumps.borrow_and_update();
            if let Some(message) = self.app.take_jump(&self.open.session.server.id, &self.channel) {
                self.jump(&message).await;
            }
            if jumps.changed().await.is_err() {
                return;
            }
        }
    }

    fn me(&self) -> &str {
        &self.open.session.user.user_id
    }

    fn channel(&self) -> Option<Channel> {
        self.open.channels().list().get()?.get(&self.channel).cloned()
    }

    fn timeline(&self) -> Option<Arc<Timeline>> {
        self.chat.timeline().borrow().ready().cloned()
    }

    fn message(&self, id: &str) -> Option<Arc<Message>> {
        self.timeline()?.get(id).cloned()
    }

    fn can_send(&self) -> bool {
        self.channel()
            .is_some_and(|channel| channel.kind == ChannelKind::Text && channel.can(permissions::SEND_MESSAGES))
    }

    fn can_reply(&self) -> bool {
        self.can_send() && self.chat.takes_replies()
    }

    fn can_update(&self) -> bool {
        self.can_send() && self.chat.takes_updates()
    }

    fn is_set_up(&self) -> bool {
        matches!(&*self.open.device().borrow(), Some(DeviceState::Ready(_)))
    }

    fn draw_state(&self) {
        let Some(channel) = self.channel() else {
            return;
        };
        let title = channel_title(&self.open, &channel);
        let label = channel_label(&self.open, &channel);
        let is_set_up = self.is_set_up();
        let has_pins = is_set_up && self.chat.pins().is_some() && !channel.is_direct();
        let button = |id: &str| match id {
            layout::buttons::SEARCH => is_set_up.then(|| Button::quiet("search", "Search messages").icon(Icon::Search)),
            layout::buttons::PINS => has_pins.then(|| Button::quiet("pins", "Pinned messages").icon(Icon::Pin)),
            layout::buttons::MEMBERS => self.app.members_button(),
            // For a call, or found elsewhere.
            _ => None,
        };
        let buttons = self.app.top_bar().iter().filter_map(|id| button(id)).collect();
        let (body, is_detached) = match &*self.chat.timeline().borrow() {
            Reading::Loading => (ChatBody::Waiting, false),
            Reading::Failed(error) => {
                let text = error.to_string();
                let button = Button::outlined("again", "Retry");
                (ChatBody::Failed { text, button }, false)
            }
            Reading::Ready(timeline) => {
                let is_empty = timeline.messages.is_empty() && timeline.pending.is_empty() && !timeline.has_older();
                let body = if is_empty {
                    empty(&label, channel.is_direct())
                } else {
                    ChatBody::Rows
                };
                (body, timeline.is_detached())
            }
        };
        let writers = self.chat.writers();
        let writers: Vec<_> = writers.borrow().iter().map(|id| self.open.names().show(id)).collect();
        let present = || Button::outlined("present", "Jump to present").icon(Icon::Newest);
        let state = ChatState {
            icon: channel_icon(&channel),
            title,
            timer: channel.disappear_after.map(|after| {
                let label = disappearing_label(after);
                HeadTimer {
                    hint: format!("Messages here disappear after {label}"),
                    label,
                    can_change: channel.can_set_disappearing()
                        && self.open.session.offers(capabilities::DISAPPEARING_MESSAGES),
                }
            }),
            topic: channel.topic,
            buttons,
            notices: self.identity_notices(),
            body,
            to_present: is_detached.then(present),
            typing: typing_text(&writers),
        };
        self.state.send_if_modified(|shown| {
            let changed = *shown != state;
            *shown = state;
            changed
        });
    }

    fn identity_notices(&self) -> Vec<Notice> {
        let Some(groups) = self.open.groups().borrow().clone() else {
            return Vec::new();
        };
        let changes = groups.identity_changes();
        let changes = changes.borrow();
        let is_here = |groups: &[Vec<u8>]| {
            groups
                .iter()
                .any(|group| channel_of(group).as_deref() == Some(&self.channel))
        };
        let notice = |change: &raindrop_crypto::store::PendingIdentityChange| {
            let effect = match (is_here(&change.held_group_ids), is_here(&change.left_group_ids)) {
                (false, false) => return None,
                (true, true) => "Their messages are hidden and this device is out of the channel's encryption",
                (false, true) => "This device is out of the channel's encryption",
                (true, false) => "Their messages are hidden",
            };
            let name = self.open.names().show(&change.user_id);
            Some(Notice {
                icon: Icon::Warning,
                text: format!("{name}'s security key changed. {effect} until you confirm the new key."),
                button: Button::quiet(&change.user_id, "Review"),
            })
        };
        changes.iter().filter_map(notice).collect()
    }

    fn draw_rows(&self) {
        let timeline = self.timeline().unwrap_or_default();
        let channel = self.channel();
        let changed = self.open.groups().borrow().as_ref().map(|groups| {
            let changes = groups.identity_changes();
            let changes = changes.borrow();
            changes.iter().map(|change| change.user_id.clone()).collect()
        });
        let pinned = self.chat.pins().map(|pins| {
            let pins = pins.list().get().unwrap_or_default();
            pins.into_iter().map(|pin| pin.message.message_id).collect()
        });
        let around = Around {
            me: self.me(),
            my_name: self.open.username().borrow().clone(),
            names: self.open.names(),
            can_reply: self.can_reply(),
            can_update: self.can_update(),
            can_manage: channel.is_some_and(|channel| channel.can(permissions::MANAGE_MESSAGES)),
            pinned,
            highlighted: self.highlighted.borrow().clone(),
            changed: changed.unwrap_or_default(),
            files: &self.files,
            avatar: &|member, name| self.app.avatar(&self.open, member, name),
            is_phone: matches!(self.app.host().system, System::Android | System::Ios),
        };
        let aim = self.aim.borrow().clone();
        let before = self.rows.borrow().drawn.clone();
        let drawn = rows::draw(&timeline, &around, &before);
        self.rows.send_if_modified(|rows| {
            let is_same = rows.aim == aim
                && rows.drawn.len() == drawn.len()
                && rows
                    .drawn
                    .iter()
                    .zip(&drawn)
                    .all(|(before, now)| Arc::ptr_eq(before, now));
            *rows = Rows { drawn, aim };
            !is_same
        });
    }

    /// What a message brings along by itself once it is drawn.
    fn bring_files(&self, message: &str) {
        if let Some(message) = self.message(message) {
            let files = message.attachments.iter();
            let files: Vec<_> = files
                .filter_map(|file| Some((file.received()?, file.is_misnamed())))
                .collect();
            self.files.bring(files);
        }
    }

    fn aim_at(&self, row: Option<String>) {
        // The list says when that is not so after all.
        let is_newest = |row: &String| {
            let timeline = self.timeline();
            timeline.is_some_and(|timeline| timeline.messages.last().is_some_and(|last| last.id == *row))
        };
        self.is_at_end.send_replace(row.as_ref().is_none_or(is_newest));
        self.aim.send_modify(|aim| {
            aim.turn += 1;
            aim.row = row;
        });
    }

    fn focus_composer(&self) {
        self.focus.send_modify(|focus| *focus += 1);
    }

    async fn jump(&self, message: &str) {
        if self.chat.settled().await.is_err() || !self.chat.find(message).await {
            return self.aim_at(None);
        }
        self.highlighted.send_replace(Some(message.to_owned()));
        self.aim_at(Some(message.to_owned()));
        sleep(HIGHLIGHTED).await;
        self.highlighted.send_if_modified(|highlighted| {
            let is_this = highlighted.as_deref() == Some(message);
            if is_this {
                *highlighted = None;
            }
            is_this
        });
    }

    async fn show_topic(&self) {
        let Some((name, topic)) = self.channel().and_then(|channel| Some((channel.name, channel.topic?))) else {
            return;
        };
        let page = Page::question(format!("#{name}"))
            .text(topic)
            .action(Button::quiet("close", "Close"));
        self.app.dialog(|mut ui| async move { ui.ask(page).await }).await;
    }

    async fn act_on(&self, row: &str, action: &str) {
        let message = match action {
            "older" | "newer" => {
                let is_older = action == "older";
                let read = if is_older {
                    self.chat.load_older().await
                } else {
                    self.chat.load_newer().await
                };
                self.app.report(read);
                return;
            }
            // It says itself that it did not get there.
            "retry" => return drop(self.chat.retry(row).await),
            "discard" => return self.chat.discard(row),
            _ => self.message(row),
        };
        let Some(message) = message else {
            return;
        };
        match action {
            "reply" => self.start_reply(message),
            "edit" => self.start_edit(message),
            "copy" => self.app.platform().copy(message.text().unwrap_or_default().to_owned()),
            "pin" | "unpin" => {
                if let Some(pins) = self.chat.pins() {
                    let id = &message.id;
                    let done = if action == "pin" {
                        pins.pin(id).await
                    } else {
                        pins.unpin(id).await
                    };
                    self.app.report(done);
                }
            }
            "report" => {
                let last = message.edits().next_back().map(|edit| edit.id.clone());
                self.report(&message, last).await;
            }
            "delete" => self.delete(&message).await,
            "review" => identity_change::review(&self.app, &self.open, &message.author).await,
            "edits" => self.show_edits(&message).await,
            _ => {}
        }
    }

    async fn delete(&self, message: &Message) {
        let text = match message.body {
            raindrop_core::chat::Body::Plain(_) => {
                "This deletes the message for everyone. The server owner keeps a copy, because it was sent before \
                 end-to-end encryption."
            }
            _ => {
                "This deletes the message for everyone. It was end-to-end encrypted, so nobody keeps a copy on the \
                 server, unless somebody reported it to the administrators."
            }
        };
        let yes = Button::danger("delete", "Delete");
        if self.app.confirm("Delete message?", text, yes).await {
            self.app.report(self.chat.delete(&message.id).await);
        }
    }

    /// Reports what a message says, or what it said after `edit`, one of its edits.
    async fn report(&self, message: &Message, edit: Option<String>) {
        let with_files = !message.attachments.is_empty() && self.chat.can_reveal_files();
        let text = if with_files {
            "This message is end-to-end encrypted, so the server cannot read it. Reporting it shows its text and \
             files to this server's administrators, with proof that its author sent it. The files are kept for them \
             even if the message is deleted, until a week after the report is closed."
        } else {
            "This message is end-to-end encrypted, so the server cannot read it. Reporting it shows its text to this \
             server's administrators, with proof that its author sent it."
        };
        let asked = self.app.dialog(|mut ui| async move {
            loop {
                let page = Page::dialog("Report message?")
                    .text(text)
                    .field(Field::new("reason", "Reason (optional)", FieldKind::Plain))
                    .action(Button::main("report", "Report"))
                    .action(Button::cancel());
                if ui.ask(page).await != "report" {
                    return None;
                }
                let reason = ui.typed("reason");
                if reason.encode_utf16().count() <= 500 {
                    return Some(reason);
                }
                ui.complain("reason", "At most 500 characters.");
            }
        });
        let Some(reason) = asked.await.flatten() else {
            return;
        };
        let edit = edit.and_then(|id| message.edits().find(|edit| edit.id == id));
        let reason = Some(reason).filter(|reason| !reason.is_empty());
        let reported = self.chat.report(message, edit, reason, with_files).await;
        if self.app.report(reported).is_some() {
            self.app.say("Reported to the administrators.");
        }
    }

    /// Every version of a message, each of which can be reported.
    async fn show_edits(&self, message: &Message) {
        let is_theirs = message.author != self.me();
        let version = |id: &str, at: i64, text: Option<&str>, is_signed: bool| crate::page::Row::Found {
            found: crate::page::Found {
                id: String::new(),
                author: String::new(),
                place: short_day_and_time(at),
                text: vec![crate::page::Span::new(
                    text.unwrap_or("Cannot be read on this device"),
                    crate::page::SpanLook::Plain,
                )],
                button: (is_theirs && is_signed)
                    .then(|| Button::quiet(&format!("report {id}"), "Report this version").icon(Icon::Flag)),
            },
        };
        let first = message.first_text();
        let page = Page::panel("Edit history").row(version("", message.sent_at_ms, first, message.is_signed()));
        let page = message.edits().fold(page, |page, edit| {
            let is_signed = edit.payload.attestation.is_some();
            page.row(version(&edit.id, edit.sent_at_ms, Some(edit.body()), is_signed))
        });
        let page = page.action(Button::quiet("close", "Close"));
        let pressed = self.app.dialog(|mut ui| async move { ui.ask(page).await }).await;
        if let Some(edit) = pressed.as_deref().and_then(|pressed| pressed.strip_prefix("report ")) {
            let edit = (!edit.is_empty()).then(|| edit.to_owned());
            self.report(message, edit).await;
        }
    }
}

/// The files of the messages in `timeline`, by their ids: that of a file on its way is its message's, and its place.
fn find_files(timeline: watch::Receiver<Reading<Arc<Timeline>>>) -> Find {
    Box::new(move |id| {
        let timeline = timeline.borrow().ready()?.clone();
        let mut files = timeline.messages.iter().flat_map(|message| &message.attachments);
        if let Some(file) = files.find(|file| file.file.id == id) {
            return file.received().map(|file| Shown::Received(file.into()));
        }
        let (message, at) = id.rsplit_once(' ')?;
        let pending = timeline.pending.iter().find(|pending| pending.id == message)?;
        Some(Shown::Sending(
            pending.files.get(at.parse::<usize>().ok()?)?.file.clone(),
        ))
    })
}

fn empty(label: &str, is_direct: bool) -> ChatBody {
    let (title, text) = if is_direct {
        (
            label.to_owned(),
            "Only the two of you can read what is said here: not the server, and not its owner.",
        )
    } else {
        (
            format!("Welcome to {label}"),
            "This is the beginning of the channel. Say something.",
        )
    };
    ChatBody::Empty {
        title,
        text: text.into(),
    }
}
