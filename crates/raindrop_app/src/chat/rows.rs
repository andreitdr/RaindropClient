//! The conversation row by row: messages with their day, who wrote them, and what can be done to each.

use std::{
    collections::{HashMap, HashSet},
    sync::Arc,
};

use chrono::{DateTime, Datelike, Local};
use raindrop_core::{
    chat::{Body, Message, Pending, Timeline},
    files::Policy,
    members::Names,
    messages::mentions::Mention,
};

use super::files::{FileNow, FileRow, message_file, pending_file};
use crate::{
    app::next_id,
    page::{Button, Icon, MenuItem, Span, SpanLook},
    paint::Avatar,
    wording::{local, short_day_and_time},
};

/// How long after a message another by the same member goes on from it.
const TOGETHER_MS: i64 = 5 * 60 * 1000;
/// How many of those who chose a reaction are named.
const NAMED: usize = 10;

/// The rows there are, oldest first, for a list that asks for each as it is drawn.
#[derive(Clone, Debug, Default, PartialEq, uniffi::Record)]
pub struct ChatRows {
    pub rows: Vec<RowMark>,
    pub aim: Aim,
}

/// A row is drawn again when its version is another than before.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct RowMark {
    pub id: String,
    pub version: u64,
}

/// Where the list is to scroll, once for each `turn`. Otherwise it stays where it is: at the newest message, if that
/// was in view.
#[derive(Clone, Debug, Default, PartialEq, Eq, uniffi::Record)]
pub struct Aim {
    pub turn: u64,
    /// `None` for the newest end.
    pub row: Option<String>,
}

#[derive(Clone, Debug, PartialEq, uniffi::Enum)]
pub enum ChatRow {
    /// The first message under it is from another day than the one above.
    Day {
        text: String,
    },
    /// Reads more, before or after what is here. Its row's id is the button's.
    More {
        label: String,
        busy: bool,
    },
    Message {
        message: Box<MessageRow>,
    },
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct MessageRow {
    pub author: String,
    /// `None` when the message goes on from the one above.
    pub avatar: Option<Avatar>,
    /// The hour, beside the name. In a message that goes on it is shown while the pointer is over it.
    pub time: String,
    /// The day too.
    pub when: String,
    /// It is on its way.
    pub is_sending: bool,
    pub failure: Option<Failure>,
    pub mentions_you: bool,
    /// It was just jumped to.
    pub is_highlighted: bool,
    pub reply: Option<ReplyLine>,
    pub text: Vec<Span>,
    /// In place of the text, when there is none to show.
    pub note: Option<BodyNote>,
    /// Said of the open lock beside a message from before encryption.
    pub not_encrypted: Option<String>,
    pub is_pinned: bool,
    /// Leads to what it said before.
    pub is_edited: bool,
    pub files: Vec<FileRow>,
    pub reactions: Vec<ReactionChip>,
    pub can_react: bool,
    /// What else can be done to it: a bar over the message on a desktop, and a sheet on a phone.
    pub actions: Vec<MenuItem>,
}

/// The message that one answers. Pressing it goes there.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct ReplyLine {
    pub id: String,
    pub author: Option<String>,
    pub text: String,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct BodyNote {
    pub icon: Option<Icon>,
    pub text: String,
    /// Something is wrong with the message.
    pub is_wrong: bool,
    pub button: Option<Button>,
}

/// It did not get there.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct Failure {
    pub text: String,
    pub buttons: Vec<Button>,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct ReactionChip {
    pub emoji: String,
    pub count: u32,
    /// Those who chose it.
    pub names: String,
    pub is_mine: bool,
}

/// A row and the version it has.
pub struct Drawn {
    pub mark: RowMark,
    pub row: ChatRow,
}

/// Everything beside the messages that a row depends on.
pub struct Around<'a> {
    pub me: &'a str,
    pub my_name: String,
    pub names: &'a Names,
    pub can_reply: bool,
    pub can_update: bool,
    pub can_manage: bool,
    /// The pinned messages. `None` on a server without pins.
    pub pinned: Option<HashSet<String>>,
    pub highlighted: Option<String>,
    /// Those whose changed key waits for the person.
    pub changed: Vec<String>,
    pub policy: Option<Policy>,
    pub files: HashMap<String, FileNow>,
    pub is_phone: bool,
}

/// What decides whether a message is drawn as going on from the one before.
struct Place<'a> {
    author: &'a str,
    at: DateTime<Local>,
    is_reply: bool,
    is_doubtful: bool,
}

impl Place<'_> {
    fn starts_a_day(&self, before: Option<&Self>) -> bool {
        before.is_none_or(|before| before.at.date_naive() != self.at.date_naive())
    }

    fn goes_on_from(&self, before: Option<&Self>) -> bool {
        before.is_some_and(|before| {
            let gap = (self.at - before.at).num_milliseconds();
            !self.starts_a_day(Some(before))
                && before.author == self.author
                && !self.is_reply
                && !before.is_doubtful
                && !self.is_doubtful
                && (0..=TOGETHER_MS).contains(&gap)
        })
    }
}

/// Draws `timeline`, keeping the versions of the rows in `before` that did not change.
pub fn draw(timeline: &Timeline, around: &Around<'_>, before: &[Arc<Drawn>]) -> Vec<Arc<Drawn>> {
    let known: HashMap<_, _> = before.iter().map(|drawn| (drawn.mark.id.as_str(), drawn)).collect();
    let mut rows = Vec::with_capacity(timeline.messages.len() + timeline.pending.len() + 4);
    let mut add = |id: String, row: ChatRow| {
        let same = known.get(id.as_str()).filter(|drawn| drawn.row == row);
        rows.push(same.map_or_else(
            || {
                let mark = RowMark { id, version: next_id() };
                Arc::new(Drawn { mark, row })
            },
            |drawn| Arc::clone(drawn),
        ));
    };
    if timeline.has_older() {
        let label = "Load earlier messages".into();
        let busy = timeline.is_loading_older;
        add("older".into(), ChatRow::More { label, busy });
    }
    let year = Local::now().year();
    let mut last: Option<Place<'_>> = None;
    for message in &timeline.messages {
        let place = Place {
            author: &message.author,
            at: local(message.sent_at_ms),
            is_reply: message.reply_to().is_some(),
            is_doubtful: message.is_doubtful(),
        };
        if place.starts_a_day(last.as_ref()) {
            let text = day_heading(place.at, year);
            add(format!("day {}", message.id), ChatRow::Day { text });
        }
        let goes_on = place.goes_on_from(last.as_ref());
        let message_row = around.message(message, timeline, place.at, goes_on);
        let message_row = Box::new(message_row);
        add(message.id.clone(), ChatRow::Message { message: message_row });
        last = Some(place);
    }
    for pending in &timeline.pending {
        let place = Place {
            author: around.me,
            at: local(pending.written_at_ms),
            is_reply: pending.reply_to.is_some(),
            is_doubtful: false,
        };
        if place.starts_a_day(last.as_ref()) {
            let text = day_heading(place.at, year);
            add(format!("day {}", pending.id), ChatRow::Day { text });
        }
        let goes_on = place.goes_on_from(last.as_ref());
        let message = Box::new(around.pending(pending, timeline, place.at, goes_on));
        add(pending.id.clone(), ChatRow::Message { message });
        last = Some(place);
    }
    if timeline.is_detached() {
        let label = "Load newer messages".into();
        let busy = timeline.is_loading_newer;
        add("newer".into(), ChatRow::More { label, busy });
    }
    rows
}

/// "Wednesday, December 30", with the year when it is not this one.
fn day_heading(day: DateTime<Local>, this_year: i32) -> String {
    let format = if day.year() == this_year {
        "%A, %B %-d"
    } else {
        "%A, %B %-d, %Y"
    };
    day.format(format).to_string()
}

fn hour(at: DateTime<Local>) -> String {
    at.format("%H:%M").to_string()
}

/// A message in one line, where another refers to it.
pub fn summary(message: &Message) -> String {
    if message.is_deleted() {
        return "Message deleted".into();
    }
    let text = message.text().unwrap_or_default();
    let text = text.split_whitespace().collect::<Vec<_>>().join(" ");
    if !text.is_empty() {
        return text;
    }
    if message.attachments.is_empty() {
        return "Message that cannot be read here".into();
    }
    let names: Vec<_> = message.attachments.iter().map(|file| file.file.name.as_str()).collect();
    names.join(", ")
}

impl Around<'_> {
    /// `text` with the names that the mentioned go by now.
    fn spans(&self, text: &str, mentions: &[Mention]) -> Vec<Span> {
        let mut spans = Vec::new();
        let mut at = 0;
        let plain = |from: usize, to: usize, spans: &mut Vec<Span>| {
            if let Some(text) = text.get(from..to).filter(|text| !text.is_empty()) {
                spans.push(Span::new(text, SpanLook::Plain));
            }
        };
        for mention in mentions {
            plain(at, mention.range.start, &mut spans);
            let look = if mention.user_id == self.me {
                SpanLook::MentionOfYou
            } else {
                SpanLook::Mention
            };
            spans.push(Span::new(format!("@{}", self.names.show(&mention.user_id)), look));
            at = mention.range.end;
        }
        plain(at, text.len(), &mut spans);
        spans
    }

    fn reply_line(&self, id: Option<&str>, timeline: &Timeline) -> Option<ReplyLine> {
        let id = id?;
        let message = timeline.get(id);
        Some(ReplyLine {
            id: id.to_owned(),
            author: message.map(|message| self.names.show(&message.author)),
            text: message.map_or_else(|| "Show the message this replies to".into(), |message| summary(message)),
        })
    }

    fn message(&self, message: &Message, timeline: &Timeline, at: DateTime<Local>, goes_on: bool) -> MessageRow {
        let author = self.names.show(&message.author);
        let is_deleted = message.is_deleted();
        let note = self.note(message, &author);
        let text = match message.text().filter(|_| note.is_none()) {
            Some(text) => self.spans(text, message.mentions()),
            None => Vec::new(),
        };
        let files = message.attachments.iter().filter(|_| !is_deleted);
        let is_pinned = self.pinned.as_ref().is_some_and(|pinned| pinned.contains(&message.id));
        MessageRow {
            avatar: (!goes_on).then(|| Avatar::of(&message.author, &author)),
            author,
            time: hour(at),
            when: short_day_and_time(message.sent_at_ms),
            is_sending: false,
            failure: None,
            mentions_you: message.mentions_member(self.me),
            is_highlighted: self.highlighted.as_deref() == Some(&message.id),
            reply: self.reply_line(message.reply_to().filter(|_| !is_deleted), timeline),
            text,
            note,
            not_encrypted: matches!(message.body, Body::Plain(_))
                .then(|| "Sent before end-to-end encryption. The server owner can read it.".into()),
            is_pinned: is_pinned && !is_deleted,
            is_edited: message.is_edited(),
            files: files
                .map(|file| message_file(file, self.policy.as_ref(), self.files.get(&file.file.id)))
                .collect(),
            reactions: self.reactions(message),
            can_react: self.can_update && message.can_be_answered(),
            actions: self.actions(message, is_pinned),
        }
    }

    fn pending(&self, pending: &Pending, timeline: &Timeline, at: DateTime<Local>, goes_on: bool) -> MessageRow {
        let failure = || Failure {
            text: "Not sent".into(),
            buttons: vec![Button::quiet("retry", "Retry"), Button::quiet("discard", "Discard")],
        };
        MessageRow {
            avatar: (!goes_on).then(|| Avatar::of(self.me, &self.my_name)),
            author: self.my_name.clone(),
            time: hour(at),
            when: short_day_and_time(pending.written_at_ms),
            is_sending: !pending.has_failed,
            failure: pending.has_failed.then(failure),
            mentions_you: false,
            is_highlighted: false,
            reply: self.reply_line(pending.reply_to.as_deref(), timeline),
            text: self.spans(&pending.text, &pending.mentions),
            note: None,
            not_encrypted: None,
            is_pinned: false,
            is_edited: false,
            files: (pending.files.iter().enumerate())
                .map(|(at, file)| pending_file(format!("{} {at}", pending.id), file))
                .collect(),
            reactions: Vec::new(),
            can_react: false,
            actions: Vec::new(),
        }
    }

    /// Why a message says nothing here.
    fn note(&self, message: &Message, author: &str) -> Option<BodyNote> {
        let note = |icon: Option<Icon>, text: &str, is_wrong: bool| BodyNote {
            icon,
            text: text.into(),
            is_wrong,
            button: None,
        };
        let note = match &message.body {
            Body::Deleted => note(None, "Message deleted", false),
            Body::Held => {
                let can_review = self.changed.contains(&message.author);
                BodyNote {
                    button: can_review.then(|| Button::quiet("review", "Review")),
                    ..note(
                        Some(Icon::Lock),
                        &format!("Waiting for you to confirm {author}'s new key"),
                        false,
                    )
                }
            }
            Body::WrongAuthor => note(
                Some(Icon::Warning),
                "Hidden: the server gave the wrong author for this message",
                true,
            ),
            Body::Unproven => note(
                Some(Icon::Warning),
                "Hidden: this message is not properly signed, so it could not be reported",
                true,
            ),
            _ if message.text().is_some() => return None,
            Body::Unsupported => note(None, "This message needs a newer version of Raindrop.", false),
            Body::Unreadable | Body::Read { .. } | Body::Plain(_) => note(
                Some(Icon::Lock),
                "Encrypted before this device joined — it cannot be read here",
                false,
            ),
        };
        Some(note)
    }

    fn reactions(&self, message: &Message) -> Vec<ReactionChip> {
        let chip = |reaction: raindrop_core::chat::Reaction<'_>| {
            let members = &reaction.members;
            let mut names: Vec<_> = members.iter().take(NAMED).map(|id| self.names.show(id)).collect();
            if members.len() > NAMED {
                names.push(format!("{} more", members.len() - NAMED));
            }
            ReactionChip {
                emoji: reaction.emoji.to_owned(),
                count: members.len().try_into().unwrap_or(u32::MAX),
                names: names.join(", "),
                is_mine: members.contains(&self.me),
            }
        };
        message.reactions().into_iter().map(chip).collect()
    }

    fn actions(&self, message: &Message, is_pinned: bool) -> Vec<MenuItem> {
        let mut actions = Vec::new();
        let mut add = |when: bool, id: &str, icon: Icon, label: &str| {
            if when {
                actions.push(MenuItem::new(id, icon, label));
            }
        };
        let is_open = message.can_be_answered();
        add(self.can_reply && is_open, "reply", Icon::Reply, "Reply");
        add(
            self.can_update && message.can_be_edited(self.me),
            "edit",
            Icon::Edit,
            "Edit message",
        );
        // Elsewhere the words themselves can be selected.
        add(
            self.is_phone && message.text().is_some(),
            "copy",
            Icon::Copy,
            "Copy text",
        );
        let can_pin = self.can_manage && self.pinned.is_some() && !message.is_deleted();
        add(can_pin && !is_pinned, "pin", Icon::Pin, "Pin message");
        add(can_pin && is_pinned, "unpin", Icon::Pinned, "Unpin message");
        let can_report = message.can_be_reported() && message.author != self.me;
        add(can_report, "report", Icon::Flag, "Report message");
        if message.can_be_deleted(self.me, self.can_manage) {
            actions.push(MenuItem::new("delete", Icon::Delete, "Delete message").danger());
        }
        actions
    }
}

#[cfg(test)]
mod tests {
    use chrono::TimeZone;

    use super::*;

    fn at(hour: u32, minute: u32) -> DateTime<Local> {
        Local.with_ymd_and_hms(2026, 12, 30, hour, minute, 0).unwrap()
    }

    fn place(author: &str, at: DateTime<Local>) -> Place<'_> {
        Place {
            author,
            at,
            is_reply: false,
            is_doubtful: false,
        }
    }

    #[test]
    fn a_message_goes_on_from_the_same_author_a_moment_ago() {
        let first = place("ana", at(12, 0));
        assert!(!first.goes_on_from(None) && first.starts_a_day(None));
        assert!(place("ana", at(12, 5)).goes_on_from(Some(&first)));
        assert!(!place("ana", at(12, 6)).goes_on_from(Some(&first)));
        assert!(!place("ana", at(11, 59)).goes_on_from(Some(&first)));
        assert!(!place("bob", at(12, 1)).goes_on_from(Some(&first)));
        let reply = Place {
            is_reply: true,
            ..place("ana", at(12, 1))
        };
        assert!(!reply.goes_on_from(Some(&first)));
        assert!(place("ana", at(12, 2)).goes_on_from(Some(&reply)));
        let doubtful = Place {
            is_doubtful: true,
            ..place("ana", at(12, 1))
        };
        assert!(!doubtful.goes_on_from(Some(&first)));
        assert!(!place("ana", at(12, 2)).goes_on_from(Some(&doubtful)));
    }

    #[test]
    fn a_day_starts_at_midnight_where_the_person_is() {
        let last = place("ana", at(23, 59));
        let next = place("ana", at(23, 59) + chrono::Duration::minutes(1));
        assert!(next.starts_a_day(Some(&last)) && !next.goes_on_from(Some(&last)));
        assert_eq!(day_heading(at(1, 0), 2026), "Wednesday, December 30");
        assert_eq!(day_heading(at(1, 0), 2027), "Wednesday, December 30, 2026");
    }
}
