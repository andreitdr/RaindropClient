//! What was done to messages after they were sent: edits and reactions.

use std::collections::{HashSet, VecDeque};

use raindrop_proto::v1::MessageUpdate;
use unicode_segmentation::UnicodeSegmentation;

use crate::{
    messages::payload::{Payload, PayloadKind},
    time::stamp_ms,
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum UpdateKind {
    Edit,
    Reaction,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Update {
    pub id: String,
    /// The message it was done to.
    pub message: String,
    pub author: String,
    pub sent_at_ms: i64,
    pub kind: UpdateKind,
    pub payload: Box<Payload>,
    pub certificate: Option<Vec<u8>>,
}

impl Update {
    /// `None` for what its sender did not mean as a change to this message, whatever the server says.
    pub(super) fn open(update: &MessageUpdate, payload: Box<Payload>, certificate: Option<Vec<u8>>) -> Option<Self> {
        let target = payload.target.as_deref()?;
        if !target.eq_ignore_ascii_case(&update.message_id) {
            return None;
        }
        let kind = match payload.kind {
            PayloadKind::Edit => UpdateKind::Edit,
            PayloadKind::Reaction if is_reaction(&payload.body) => UpdateKind::Reaction,
            _ => return None,
        };
        Some(Self {
            id: update.update_id.clone(),
            message: update.message_id.clone(),
            author: update.author_id.clone(),
            sent_at_ms: stamp_ms(update.sent_at.as_ref()),
            kind,
            payload,
            certificate,
        })
    }

    /// The new text, or the emoji.
    pub fn body(&self) -> &str {
        &self.payload.body
    }
}

/// One character, however many it is made of, so that nobody writes under somebody else's message.
fn is_reaction(body: &str) -> bool {
    !body.trim().is_empty() && body.encode_utf16().count() <= 32 && body.graphemes(true).count() == 1
}

const KEPT: usize = 1000;

/// What arrived and was taken back since a page of messages was asked for, which it cannot say.
#[derive(Debug, Default)]
pub(super) struct UpdateLog {
    arrived: VecDeque<(u64, Update)>,
    removed: HashSet<String>,
    now: u64,
}

impl UpdateLog {
    /// Now, for [`onto`](Self::onto).
    pub fn mark(&self) -> u64 {
        self.now
    }

    pub fn add(&mut self, update: Update) {
        self.now += 1;
        self.arrived.push_back((self.now, update));
        if self.arrived.len() > KEPT {
            self.arrived.pop_front();
        }
    }

    pub fn remove(&mut self, id: &str) {
        self.removed.insert(id.to_owned());
    }

    /// The updates to `message` that a page has, which was asked for at `since`, with those that arrived after.
    pub fn onto(&self, message: &str, updates: Vec<Update>, since: u64) -> Vec<Update> {
        let later = self
            .arrived
            .iter()
            .filter(|(at, update)| *at > since && update.message == message);
        self.merge(updates, later.map(|(_, update)| update.clone()))
    }

    /// Each once, the later copy of it, in the order the server took them, without those that were taken back.
    pub fn merge(&self, held: Vec<Update>, more: impl IntoIterator<Item = Update>) -> Vec<Update> {
        let mut merged = held;
        for update in more {
            match merged.iter_mut().find(|known| known.id == update.id) {
                Some(known) => *known = update,
                None => merged.push(update),
            }
        }
        merged.retain(|update| !self.removed.contains(&update.id));
        merged.sort_by(|a, b| (a.sent_at_ms, &a.id).cmp(&(b.sent_at_ms, &b.id)));
        merged
    }
}

#[cfg(test)]
mod tests {
    use super::{super::message::tests::update, *};

    fn opened(kind: PayloadKind, body: &str, target: Option<&str>) -> Option<Update> {
        let wire = MessageUpdate {
            update_id: "u1".into(),
            message_id: "M1".into(),
            ..Default::default()
        };
        let mut payload = Payload::new(kind, body, "client", 0);
        payload.target = target.map(str::to_owned);
        Update::open(&wire, Box::new(payload), None)
    }

    #[test]
    fn an_update_counts_only_as_its_sender_meant_it() {
        assert_eq!(
            opened(PayloadKind::Edit, "new", Some("m1")).unwrap().kind,
            UpdateKind::Edit
        );
        assert_eq!(opened(PayloadKind::Edit, "new", Some("m2")), None);
        assert_eq!(opened(PayloadKind::Edit, "new", None), None);
        assert_eq!(
            opened(PayloadKind::Text, "hi", Some("m1")),
            None,
            "a reply is no update"
        );
        for emoji in ["👍", "👍🏽", "👩‍👩‍👧‍👦", "🇷🇴"] {
            assert!(opened(PayloadKind::Reaction, emoji, Some("m1")).is_some(), "{emoji}");
        }
        let tall = format!("a{}", "\u{301}".repeat(100));
        for body in ["", " ", "rude words", "👍👍", &tall] {
            assert_eq!(opened(PayloadKind::Reaction, body, Some("m1")), None, "{body}");
        }
    }

    #[test]
    fn what_arrives_while_a_page_is_on_its_way_is_kept() {
        let react = |id: &str, at| update(id, "bob", UpdateKind::Reaction, "👍", at);
        let ids = |updates: Vec<Update>| -> Vec<String> { updates.into_iter().map(|update| update.id).collect() };
        let mut log = UpdateLog::default();
        log.add(react("old", 1));
        let since = log.mark();
        log.add(react("new", 3));
        assert_eq!(ids(log.onto("m1", vec![react("read", 2)], since)), ["read", "new"]);
        assert!(log.onto("m2", Vec::new(), since).is_empty());
        assert!(
            log.onto("m1", Vec::new(), log.mark()).is_empty(),
            "a page may drop what was taken back unheard"
        );
        log.remove("new");
        assert!(log.onto("m1", vec![react("new", 3)], since).is_empty());
        assert_eq!(
            ids(log.merge(vec![react("c", 2), react("b", 2)], [react("a", 1), react("b", 2)])),
            ["a", "b", "c"]
        );
    }
}
