//! A message as it is shown: what it says, whether that can be trusted, and what was done to it since.

use raindrop_proto::v1::{self, MessageAttachment};

use super::updates::{Update, UpdateKind};
use crate::{
    files::{OutgoingFile, Received, extension},
    messages::{
        groups::Opened,
        mentions::Mention,
        payload::{FileDescriptor, Payload, PayloadKind},
    },
    time::stamp_ms,
};

/// What there is of a message.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Body {
    /// It was encrypted, and this is what its author wrote.
    Read {
        payload: Box<Payload>,
        /// The sending device's, when it is known.
        certificate: Option<Vec<u8>>,
    },
    /// Of a kind that only a newer version of the app knows.
    Unsupported,
    /// From before messages were encrypted: the server's owner can read it.
    Plain(String),
    Deleted,
    /// Its sender's identity key changed: it is read once the person accepts the new one.
    Held,
    /// The server names another author than the encryption proves.
    WrongAuthor,
    /// It is not signed as a message has to be, so nobody could report it.
    Unproven,
    /// Sent before this device joined.
    Unreadable,
}

/// A file in a message.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Attachment {
    pub file: FileDescriptor,
    /// What the server has of it. `None` when it has nothing, whatever the message says.
    pub stored: Option<StoredFile>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StoredFile {
    pub ciphertext_size: u64,
    /// What the sender told the server about it.
    extension: String,
}

impl Attachment {
    pub fn extension(&self) -> String {
        extension(&self.file.name)
    }

    /// Whether its sender told the server one thing and the reader another.
    pub fn is_misnamed(&self) -> bool {
        self.stored
            .as_ref()
            .is_some_and(|stored| stored.extension != self.extension())
    }

    /// `None` when the server does not have it.
    pub fn received(&self) -> Option<Received> {
        Some(Received {
            file: self.file.clone(),
            ciphertext_size: self.stored.as_ref()?.ciphertext_size,
            report: None,
        })
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Message {
    pub id: String,
    pub author: String,
    pub sent_at_ms: i64,
    /// The device that sent it, as the server says.
    pub device: Option<String>,
    pub body: Body,
    pub attachments: Vec<Attachment>,
    /// What was done to it, oldest first. `None` when this copy of the message does not say.
    pub updates: Option<Vec<Update>>,
    /// When it disappears.
    pub expires_at_ms: Option<i64>,
}

impl Message {
    /// `opened` is what came of reading it, if there was anything to read.
    pub(super) fn new(message: &v1::ChannelMessage, opened: Option<Opened>) -> Self {
        let mut attachments = Vec::new();
        let body = match opened {
            _ if message.deleted => Body::Deleted,
            None if message.epoch.is_none() => Body::Plain(message.content.clone().unwrap_or_default()),
            None => Body::Unreadable,
            Some(Opened::Read { payload, certificate }) => match payload.kind {
                PayloadKind::Text | PayloadKind::Files => {
                    attachments = payload
                        .files
                        .iter()
                        .map(|file| Attachment {
                            file: file.clone(),
                            stored: stored(&message.attachments, &file.id),
                        })
                        .collect();
                    Body::Read { payload, certificate }
                }
                _ => Body::Unsupported,
            },
            Some(Opened::Held) => Body::Held,
            Some(Opened::WrongAuthor) => Body::WrongAuthor,
            Some(Opened::Unproven) => Body::Unproven,
            Some(Opened::Unreadable) => Body::Unreadable,
        };
        Self {
            id: message.message_id.clone(),
            author: message.author_id.clone(),
            sent_at_ms: stamp_ms(message.sent_at.as_ref()),
            device: message.sender_device_id.clone(),
            body,
            attachments,
            updates: None,
            expires_at_ms: message.expires_at.as_ref().map(|at| stamp_ms(Some(at))),
        }
    }

    pub fn is_deleted(&self) -> bool {
        self.body == Body::Deleted
    }

    pub fn has_expired(&self, now: i64) -> bool {
        self.expires_at_ms.is_some_and(|at| at <= now)
    }

    fn payload(&self) -> Option<&Payload> {
        match &self.body {
            Body::Read { payload, .. } => Some(payload),
            _ => None,
        }
    }

    fn of_kind(&self, kind: UpdateKind) -> impl Iterator<Item = &Update> {
        self.updates.iter().flatten().filter(move |update| update.kind == kind)
    }

    /// The author's edits that count, oldest first: nobody else changes what somebody said, and an edit does not empty a
    /// message, except of the words beside its files. One that this device could not read shows through its edits.
    pub fn edits(&self) -> impl DoubleEndedIterator<Item = &Update> {
        let is_open = matches!(self.body, Body::Read { .. } | Body::Unsupported | Body::Unreadable);
        let edits = self.updates.iter().flatten();
        edits.filter(move |update| {
            is_open
                && update.kind == UpdateKind::Edit
                && update.author == self.author
                && !(update.body().is_empty() && self.attachments.is_empty())
        })
    }

    pub fn is_edited(&self) -> bool {
        self.edits().next().is_some()
    }

    /// What it says now.
    pub fn text(&self) -> Option<&str> {
        if let Some(edit) = self.edits().next_back() {
            return Some(edit.body());
        }
        self.first_text()
    }

    /// What it said before any edit.
    pub fn first_text(&self) -> Option<&str> {
        match &self.body {
            Body::Read { payload, .. } => Some(&payload.body),
            Body::Plain(text) => Some(text),
            _ => None,
        }
    }

    /// Whether it carries the signature that a report needs, whatever its edits do.
    pub fn is_signed(&self) -> bool {
        self.payload().is_some_and(|payload| payload.attestation.is_some())
    }

    /// Who is mentioned in what it says now.
    pub fn mentions(&self) -> &[Mention] {
        match self.edits().next_back() {
            Some(edit) => &edit.payload.mentions,
            None => self.payload().map_or(&[], |payload| &payload.mentions),
        }
    }

    pub fn mentions_member(&self, id: &str) -> bool {
        self.mentions().iter().any(|mention| mention.user_id == id)
    }

    /// The id of the message that this one answers.
    pub fn reply_to(&self) -> Option<&str> {
        self.payload()?.target.as_deref()
    }

    /// Each with who chose it, in the order they were first chosen.
    pub fn reactions(&self) -> Vec<Reaction<'_>> {
        let mut reactions: Vec<Reaction<'_>> = Vec::new();
        for update in self.of_kind(UpdateKind::Reaction).filter(|_| !self.is_deleted()) {
            let at = reactions.iter().position(|reaction| reaction.emoji == update.body());
            let at = at.unwrap_or_else(|| {
                let members = Vec::new();
                let emoji = update.body();
                reactions.push(Reaction { emoji, members });
                reactions.len() - 1
            });
            let members = &mut reactions[at].members;
            if !members.contains(&update.author.as_str()) {
                members.push(&update.author);
            }
        }
        reactions
    }

    /// Somebody's own messages always, whatever they may do in the channel.
    pub fn can_be_deleted(&self, me: &str, can_manage: bool) -> bool {
        !self.is_deleted() && (self.author == me || can_manage)
    }

    /// Whether anything can be done to it: a reaction, a reply, a pin.
    pub fn can_be_answered(&self) -> bool {
        !matches!(self.body, Body::Deleted | Body::Unproven)
    }

    pub fn can_be_edited(&self, me: &str) -> bool {
        self.author == me && matches!(self.body, Body::Read { .. })
    }

    /// Whether the server can check a report of what it says now.
    pub fn can_be_reported(&self) -> bool {
        let signature = match self.edits().next_back() {
            Some(edit) => &edit.payload.attestation,
            None => match self.payload() {
                Some(payload) => &payload.attestation,
                None => return false,
            },
        };
        self.device.is_some() && signature.is_some()
    }

    /// Something is wrong with how the server presents it.
    pub fn is_doubtful(&self) -> bool {
        matches!(self.body, Body::WrongAuthor | Body::Unproven)
    }
}

fn stored(stored: &[MessageAttachment], id: &str) -> Option<StoredFile> {
    let file = stored.iter().find(|file| file.attachment_id.eq_ignore_ascii_case(id))?;
    Some(StoredFile {
        ciphertext_size: file.ciphertext_size.try_into().ok()?,
        extension: file.extension.clone(),
    })
}

/// One emoji on a message, with the ids of those who chose it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Reaction<'a> {
    pub emoji: &'a str,
    pub members: Vec<&'a str>,
}

/// A message on its way to the server.
#[derive(Clone, Debug, PartialEq)]
pub struct Pending {
    /// This device's own, until the server gives it one.
    pub id: String,
    pub written_at_ms: i64,
    pub text: String,
    pub mentions: Vec<Mention>,
    pub reply_to: Option<String>,
    pub files: Vec<PendingFile>,
    /// It did not get there, and waits for the person to try again or let it go.
    pub has_failed: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub struct PendingFile {
    pub file: OutgoingFile,
    /// From 0 to 1. `None` until its sending has begun.
    pub progress: Option<f32>,
    /// Set once the server has it. It is not sent twice.
    pub sent: Option<FileDescriptor>,
}

/// What somebody has written and wants to send.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Draft {
    pub text: String,
    /// In `text`.
    pub mentions: Vec<Mention>,
    pub reply_to: Option<String>,
    pub files: Vec<OutgoingFile>,
}

#[cfg(test)]
pub(super) mod tests {
    use super::*;

    pub(in crate::chat) fn message(id: &str, body: Body) -> Message {
        Message {
            id: id.into(),
            author: "alice".into(),
            sent_at_ms: 0,
            device: Some("phone".into()),
            body,
            attachments: Vec::new(),
            updates: Some(Vec::new()),
            expires_at_ms: None,
        }
    }

    pub(in crate::chat) fn text(text: &str) -> Body {
        Body::Read {
            payload: Box::new(Payload::new(PayloadKind::Text, text, "client", 0)),
            certificate: None,
        }
    }

    pub(in crate::chat) fn update(id: &str, author: &str, kind: UpdateKind, body: &str, at: i64) -> Update {
        Update {
            id: id.into(),
            message: "m1".into(),
            author: author.into(),
            sent_at_ms: at,
            kind,
            payload: Box::new(Payload::new(PayloadKind::Text, body, "client", 0)),
            certificate: None,
        }
    }

    fn edit(id: &str, author: &str, body: &str) -> Update {
        update(id, author, UpdateKind::Edit, body, 1)
    }

    fn with(body: Body, updates: Vec<Update>) -> Message {
        Message {
            updates: Some(updates),
            ..message("m1", body)
        }
    }

    #[test]
    fn the_last_edit_by_the_author_is_what_a_message_says() {
        let edited = with(
            text("hello"),
            vec![
                edit("1", "alice", "one"),
                edit("2", "alice", "two"),
                edit("3", "mallory", "three"),
            ],
        );
        assert_eq!((edited.text(), edited.is_edited()), (Some("two"), true));
        let untouched = with(text("hello"), vec![edit("1", "mallory", "no"), edit("2", "alice", "")]);
        assert_eq!((untouched.text(), untouched.is_edited()), (Some("hello"), false));

        let mut captioned = with(text("a caption"), vec![edit("1", "alice", "")]);
        captioned.attachments = vec![Attachment {
            file: FileDescriptor {
                id: "f".into(),
                key: [0; 32],
                name: "a.png".into(),
                mime_type: "image/png".into(),
                size: 1,
                sha256: [0; 32],
                thumbnail: None,
                width: None,
                height: None,
                duration_ms: None,
            },
            stored: None,
        }];
        assert_eq!(captioned.text(), Some(""));

        let late = with(Body::Unreadable, vec![edit("1", "alice", "now you see me")]);
        assert_eq!(late.text(), Some("now you see me"));
        assert!(!late.can_be_reported());
        let mut signed = late.clone();
        signed.updates.as_mut().unwrap()[0].payload.attestation = Some(vec![1; 64]);
        assert!(signed.can_be_reported());

        for body in [Body::Deleted, Body::WrongAuthor, Body::Unproven, Body::Held] {
            let hidden = with(body, vec![edit("1", "alice", "peek")]);
            assert_eq!(hidden.text(), None);
            assert!(!hidden.can_be_reported());
        }
        assert_eq!(
            with(Body::Plain("old".into()), vec![edit("1", "alice", "no")]).text(),
            Some("old")
        );
    }

    #[test]
    fn a_reaction_counts_each_member_once() {
        let react = |id: &str, author: &str, emoji: &str| update(id, author, UpdateKind::Reaction, emoji, 1);
        let updates = vec![
            react("1", "bob", "👍"),
            react("2", "carol", "🎉"),
            react("3", "carol", "👍"),
            react("4", "bob", "👍"),
        ];
        let message = with(text("hello"), updates.clone());
        let reactions = message.reactions();
        assert_eq!(reactions.len(), 2);
        assert_eq!(
            (reactions[0].emoji, &reactions[0].members),
            ("👍", &vec!["bob", "carol"])
        );
        assert_eq!((message.text(), message.is_edited()), (Some("hello"), false));
        assert_eq!(with(Body::Deleted, updates).reactions(), []);
    }

    #[test]
    fn what_can_be_done_to_a_message_depends_on_whose_it_is_and_what_it_is() {
        let hello = message("m1", text("hello"));
        assert!(hello.can_be_deleted("alice", false) && hello.can_be_deleted("bob", true));
        assert!(!hello.can_be_deleted("bob", false));
        assert!(hello.can_be_edited("alice") && !hello.can_be_edited("bob"));
        let deleted = message("m1", Body::Deleted);
        assert!(!deleted.can_be_deleted("alice", true) && !deleted.can_be_answered());
        for body in [
            Body::Plain("x".into()),
            Body::Unsupported,
            Body::Unreadable,
            Body::Deleted,
        ] {
            assert!(!message("m1", body).can_be_edited("alice"));
        }
        let unproven = message("m1", Body::Unproven);
        assert!(!unproven.can_be_answered() && unproven.can_be_deleted("bob", true));
    }
}
