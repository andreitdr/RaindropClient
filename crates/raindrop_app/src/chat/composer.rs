//! Writing a message: its words, whom it mentions, its files, and what it answers or changes.

use std::{path::PathBuf, sync::Arc};

use raindrop_core::{
    channels::ChannelKind,
    chat::{Draft as Outgoing, Message},
    files::{OutgoingFile, PreviewKind, extension, show_size},
    messages::mentions::{self, Candidate, Mention},
    servers::permissions,
};

use tokio::sync::watch;

use super::{ChatView, rows::summary};
use crate::{app::next_id, page::Icon, platform::PickedFile, server::channel_label, shelf::icon};

/// The place where a message is written.
#[derive(Clone, Debug, Default, PartialEq, uniffi::Record)]
pub struct Composer {
    /// What is written, before and after the cursor. The UI keeps it, and starts over with this when `version` is
    /// another than before.
    pub before: String,
    pub after: String,
    pub version: u64,
    /// Shown while nothing is written.
    pub example: String,
    pub can_write: bool,
    /// Whether what is written could be sent now, if there is anything.
    pub can_send: bool,
    /// What it answers or changes, above it.
    pub about: Option<ComposerAbout>,
    /// It changes a message, so that its button saves.
    pub is_editing: bool,
    pub files: Vec<DraftFile>,
    /// Whether files can be added.
    pub can_attach: bool,
    /// Members whose name goes on from what is written. The keys choose among them.
    pub offers: Vec<MentionOffer>,
    pub chosen_offer: u32,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct ComposerAbout {
    pub icon: Icon,
    pub text: String,
}

/// A file that goes with the message.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct DraftFile {
    pub id: u64,
    pub icon: Icon,
    /// Its name and size.
    pub label: String,
    /// Where to read it, if it is a picture.
    pub picture: Option<String>,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct MentionOffer {
    pub id: String,
    pub name: String,
    pub is_online: bool,
}

/// A key that may mean something else than to write while a message is written.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum ComposerKey {
    Up,
    Down,
    Enter,
    Tab,
    Escape,
}

pub type WatchedDraft = Arc<watch::Sender<Draft>>;

/// What is being written in one channel. It outlives the conversation on the screen.
#[derive(Clone, Default, PartialEq)]
pub struct Draft {
    before: String,
    after: String,
    version: u64,
    replaced: Option<Replaced>,
    files: Vec<(u64, OutgoingFile)>,
    about: Option<About>,
    /// What was being written when an edit began.
    set_aside: String,
    is_sending: bool,
    /// Where the "@" is whose offers were put away.
    dismissed: Option<usize>,
    chosen: usize,
}

/// What the field held before the core put something else in, such as nothing once a message is sent. A UI hears of that
/// a moment later, and what is typed until then still belongs to the old text.
#[derive(Clone, PartialEq)]
struct Replaced {
    version: u64,
    before: String,
    after: String,
    /// What was put in its place, before the cursor.
    by: String,
}

#[derive(Clone, PartialEq)]
enum About {
    Reply(Arc<Message>),
    Edit(Arc<Message>),
}

impl Draft {
    fn text(&self) -> String {
        format!("{}{}", self.before, self.after)
    }

    fn write(&mut self, text: String) {
        self.replace(text, String::new());
    }

    /// Puts something else into the field than what the person has typed.
    fn replace(&mut self, before: String, after: String) {
        self.replaced = Some(Replaced {
            version: self.version,
            by: before.clone(),
            before: std::mem::replace(&mut self.before, before),
            after: std::mem::replace(&mut self.after, after),
        });
        self.version = next_id();
        self.dismissed = None;
    }

    /// What was typed into a field that still shows what was replaced goes on with what took its place.
    fn write_late(&mut self, version: u64, before: &str, after: &str) -> bool {
        let Some(replaced) = &self.replaced else {
            return false;
        };
        let typed = before.strip_prefix(&*replaced.before);
        let Some(typed) = typed.filter(|_| version == replaced.version && after == replaced.after) else {
            return false;
        };
        let now = format!("{}{typed}", replaced.by);
        if typed.is_empty() || now == self.before {
            return false;
        }
        self.before = now;
        self.version = next_id();
        true
    }

    /// Once `sent` is on its way. What was typed after it meanwhile is the next message.
    fn empty(&mut self, sent: &str) {
        let now = self.text();
        self.write(now.strip_prefix(sent).unwrap_or_default().to_owned());
    }

    /// What is written of a name, and where its "@" is.
    fn mention(&self) -> Option<(usize, &str)> {
        let written = mentions::unfinished(&self.before)?;
        Some((self.before.len() - written.len() - 1, written))
    }

    /// Goes back from an answer or an edit to what was written before.
    fn stop_about(&mut self) {
        if let Some(About::Edit(_)) = self.about.take() {
            let before = std::mem::take(&mut self.set_aside);
            self.write(before);
        }
    }

    fn edited(&self) -> Option<&Arc<Message>> {
        match &self.about {
            Some(About::Edit(message)) => Some(message),
            _ => None,
        }
    }
}

#[uniffi::export]
impl ChatView {
    /// What is written now, before and after the cursor. `version` is that of the [`Composer`] whose text the field took
    /// over last.
    pub fn write(&self, version: u64, before: String, after: String) {
        // The UI's own thread is not one that work is started from.
        let _on_it = self.app.runtime().enter();
        let mut is_new = false;
        self.draft.send_if_modified(|draft| {
            if draft.version != version {
                is_new = draft.write_late(version, &before, &after);
                return is_new;
            }
            if draft.before == before && draft.after == after {
                return false;
            }
            is_new = draft.before.len() + draft.after.len() != before.len() + after.len()
                || draft.text() != format!("{before}{after}");
            let mention = draft.mention().map(|(at, written)| (at, written.to_owned()));
            draft.before = before;
            draft.after = after;
            let now = draft.mention().map(|(at, written)| (at, written.to_owned()));
            if now.as_ref().map(|now| now.0) != draft.dismissed {
                draft.dismissed = None;
            }
            if now != mention {
                draft.chosen = 0;
            }
            true
        });
        let draft = self.draft.borrow();
        if is_new && draft.edited().is_none() && !draft.text().trim().is_empty() {
            self.chat.typed();
        }
    }

    /// Whether the key was for more than writing. If not, the field does with it what it always does.
    pub fn key(self: Arc<Self>, key: ComposerKey) -> bool {
        let _on_it = self.app.runtime().enter();
        let offers = self.offers();
        let draft = self.draft.borrow().clone();
        if !offers.is_empty() {
            let count = offers.len();
            match key {
                ComposerKey::Down => self.choose_offer((draft.chosen + 1) % count),
                ComposerKey::Up => self.choose_offer((draft.chosen + count - 1) % count),
                ComposerKey::Enter | ComposerKey::Tab => {
                    self.pick_offer(offers[draft.chosen.min(count - 1)].user_id.clone());
                }
                ComposerKey::Escape => self.draft.send_modify(|draft| {
                    draft.dismissed = draft.mention().map(|(at, _)| at);
                }),
            }
            return true;
        }
        match key {
            ComposerKey::Escape if draft.about.is_some() => self.cancel_about(),
            ComposerKey::Up if draft.about.is_none() && draft.text().is_empty() => return self.edit_last(),
            _ => return false,
        }
        true
    }

    /// Completes the name that is being written.
    pub fn pick_offer(&self, id: String) {
        let _on_it = self.app.runtime().enter();
        let offer = self.offers().into_iter().find(|offer| offer.user_id == id);
        if let Some(offer) = offer {
            self.draft.send_modify(|draft| {
                let (before, after) = mentions::complete(&draft.before, &draft.after, &offer.username);
                draft.replace(before, after);
            });
        }
    }

    pub fn cancel_about(&self) {
        self.draft.send_modify(Draft::stop_about);
    }

    /// Has the person choose files to send along.
    pub fn attach(self: Arc<Self>) {
        let view = self.clone();
        self.app.runtime().spawn(async move {
            let folder = view.app.core().shared.files.new_opened("file");
            let folder = folder
                .ok()
                .and_then(|file| Some(file.parent()?.to_string_lossy().into_owned()));
            let Some(folder) = folder else {
                return view.app.say("There is no room on this device for the files.");
            };
            let picked = view.app.platform().pick_files(folder).await;
            view.take_files(picked).await;
        });
    }

    /// Files that were dropped here.
    pub fn add_files(self: Arc<Self>, files: Vec<PickedFile>) {
        let view = self.clone();
        self.app.runtime().spawn(async move { view.take_files(files).await });
    }

    pub fn remove_file(&self, id: u64) {
        self.draft
            .send_modify(|draft| draft.files.retain(|(file, _)| *file != id));
    }

    /// Sends what is written, or changes the message that is being edited.
    pub fn send(self: Arc<Self>) {
        let view = self.clone();
        self.app.runtime().spawn(async move {
            let edited = view.draft.borrow().edited().cloned();
            match edited {
                Some(message) => view.save_edit(message).await,
                None => view.send_new().await,
            }
        });
    }
}

impl ChatView {
    pub(super) fn draw_composer(&self) {
        let draft = self.draft.borrow().clone();
        let Some(channel) = self.channel() else {
            return;
        };
        let can_write = channel.kind == ChannelKind::Text && channel.can(permissions::SEND_MESSAGES);
        let label = channel_label(&self.open, &channel);
        let offers = self.offers();
        let composer = Composer {
            before: draft.before,
            after: draft.after,
            version: draft.version,
            example: if can_write {
                format!("Message {label}")
            } else {
                format!("You can't post in {label}")
            },
            can_write,
            can_send: can_write && !draft.is_sending,
            is_editing: matches!(draft.about, Some(About::Edit(_))),
            about: draft.about.map(|about| match about {
                About::Edit(_) => ComposerAbout {
                    icon: Icon::Edit,
                    text: "Editing your message".into(),
                },
                About::Reply(message) => ComposerAbout {
                    icon: Icon::Reply,
                    text: format!(
                        "Replying to {}: {}",
                        self.open.names().show(&message.author),
                        summary(&message)
                    ),
                },
            }),
            files: draft.files.iter().map(|(id, file)| draft_file(*id, file)).collect(),
            can_attach: self.can_attach(),
            chosen_offer: draft.chosen.min(offers.len().saturating_sub(1)) as u32,
            offers: offers
                .into_iter()
                .map(|offer| MentionOffer {
                    id: offer.user_id,
                    name: offer.username,
                    is_online: offer.is_online,
                })
                .collect(),
        };
        self.composer.send_if_modified(|shown| {
            let changed = *shown != composer;
            *shown = composer;
            changed
        });
    }

    fn candidates(&self) -> Vec<Candidate> {
        let roster = self.open.roster().get().unwrap_or_default();
        let candidate = |member: raindrop_core::members::Member| Candidate {
            user_id: member.id,
            username: member.username,
            is_online: member.is_online,
        };
        roster.into_iter().map(candidate).collect()
    }

    fn offers(&self) -> Vec<Candidate> {
        let draft = self.draft.borrow().clone();
        match draft.mention() {
            Some((at, written)) if self.can_reply() && draft.dismissed != Some(at) => {
                mentions::suggest(written, self.candidates(), self.me())
            }
            _ => Vec::new(),
        }
    }

    fn choose_offer(&self, at: usize) {
        self.draft.send_modify(|draft| draft.chosen = at);
    }

    fn mentions(&self, text: &str) -> Vec<Mention> {
        let members = self.candidates();
        mentions::find(text, |name| {
            let member = members
                .iter()
                .find(|member| member.username.to_ascii_lowercase() == name);
            member.map(|member| member.user_id.clone())
        })
    }

    pub(super) fn start_reply(&self, message: Arc<Message>) {
        self.draft.send_modify(|draft| {
            draft.stop_about();
            draft.about = Some(About::Reply(message));
        });
        self.focus_composer();
    }

    pub(super) fn start_edit(&self, message: Arc<Message>) {
        self.draft.send_modify(|draft| {
            draft.stop_about();
            draft.set_aside = draft.text();
            draft.write(message.text().unwrap_or_default().to_owned());
            draft.about = Some(About::Edit(message));
        });
        self.focus_composer();
    }

    fn edit_last(&self) -> bool {
        let last = self.timeline().filter(|_| self.can_update()).and_then(|timeline| {
            let mut messages = timeline.messages.iter().rev();
            messages.find(|message| message.can_be_edited(self.me())).cloned()
        });
        let Some(last) = last else {
            return false;
        };
        self.start_edit(last);
        true
    }

    async fn save_edit(&self, message: Arc<Message>) {
        let text = self.draft.borrow().text().trim().to_owned();
        if text.is_empty() && message.attachments.is_empty() {
            return self.app.say("A message cannot be empty. Delete it instead.");
        }
        self.cancel_about();
        let mentions = self.mentions(&text);
        if let Err(error) = self.chat.edit(&message, &text, mentions).await {
            self.app.say(error.to_string());
            // Back to where it was, unless they have gone on to something else.
            let draft = self.draft.borrow().clone();
            if draft.about.is_none() && draft.text().is_empty() {
                self.start_edit(message);
                self.draft.send_modify(|draft| draft.write(text));
            }
        }
    }

    async fn send_new(&self) {
        let draft = self.draft.borrow().clone();
        let written = draft.text();
        let text = written.trim().to_owned();
        if (text.is_empty() && draft.files.is_empty()) || draft.is_sending || !self.composer.borrow().can_send {
            return;
        }
        let is_detached = self.timeline().is_some_and(|timeline| timeline.is_detached());
        if is_detached {
            // The message is shown where it goes: at the newest end.
            self.chat.start_over();
        }
        // What is written stays where it is until then.
        if self.app.report(self.chat.settled().await).is_none() {
            return;
        }
        let outgoing = Outgoing {
            mentions: self.mentions(&text),
            text,
            reply_to: match &draft.about {
                Some(About::Reply(message)) => Some(message.id.clone()),
                _ => None,
            },
            files: draft.files.iter().map(|(_, file)| file.clone()).collect(),
        };
        // Files take their time, and the next message does not wait for them.
        let waits = outgoing.files.is_empty();
        self.draft.send_modify(|draft| {
            draft.empty(&written);
            draft.about = None;
            draft.files.clear();
            draft.is_sending = waits;
        });
        self.aim_at(None);
        let sent = self.chat.send(outgoing).await;
        if waits {
            self.draft.send_modify(|draft| draft.is_sending = false);
        }
        self.app.report(sent);
    }

    pub(super) fn can_attach(&self) -> bool {
        self.channel().is_some_and(|channel| {
            channel.kind == ChannelKind::Text
                && channel.can(permissions::SEND_MESSAGES)
                && channel.can(permissions::ATTACH_FILES)
        }) && self.files.policy().borrow().is_some()
            && self.open.groups().borrow().is_some()
    }

    async fn take_files(&self, picked: Vec<PickedFile>) {
        let policy = self.files.policy().borrow().clone();
        let Some(policy) = policy.filter(|_| self.can_attach()) else {
            return;
        };
        for file in picked {
            if self.draft.borrow().files.len() >= policy.most_files() {
                let most = policy.most_files();
                return self.app.say(format!("A message can carry at most {most} files."));
            }
            match self.open.files().check(&file.name, &PathBuf::from(&file.path)).await {
                Some(Ok(file)) => self.draft.send_modify(|draft| draft.files.push((next_id(), file))),
                Some(Err(error)) => self.app.say(error.explain()),
                // A folder, or gone already.
                None => {}
            }
        }
    }
}

fn draft_file(id: u64, file: &OutgoingFile) -> DraftFile {
    let is_picture = PreviewKind::of(&extension(&file.name)) == Some(PreviewKind::Image);
    DraftFile {
        id,
        icon: icon(&file.name),
        label: format!("{} · {}", file.name, show_size(file.size)),
        picture: is_picture.then(|| file.path.to_string_lossy().into_owned()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn what_is_typed_while_a_message_leaves_is_the_next_one() {
        let mut draft = Draft {
            before: "Soon.".into(),
            ..Default::default()
        };
        let old = draft.version;
        // Before the core has taken the message.
        draft.before.push_str(" On");
        draft.empty("Soon.");
        assert_eq!(draft.text(), " On");

        // After that, and before the field shows it.
        assert!(draft.write_late(old, "Soon. On s", ""));
        assert_eq!(draft.text(), " On s");
        let version = draft.version;
        assert!(draft.write_late(old, "Soon. On se", ""));
        assert_eq!(draft.text(), " On se");
        assert_ne!(draft.version, version, "the field has to take it over");
        // Only the cursor, or a field that is older still.
        assert!(!draft.write_late(old, "Soon. On se", ""));
        assert!(!draft.write_late(old, "Soon.", ""));
        assert!(!draft.write_late(old + 1, "Soon. On sec", ""));
        assert_eq!(draft.text(), " On se");
    }

    #[test]
    fn a_name_is_completed_while_somebody_types_on() {
        let mut draft = Draft {
            before: "Is @b".into(),
            after: " there?".into(),
            ..Default::default()
        };
        let old = draft.version;
        draft.replace("Is @bob ".into(), " there?".into());
        assert!(draft.write_late(old, "Is @b still", " there?"));
        assert_eq!(draft.text(), "Is @bob  still there?");
    }
}
