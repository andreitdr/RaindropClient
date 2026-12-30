//! The messages of one channel that are here, in order.

use std::{collections::HashMap, sync::Arc};

use super::message::{Message, Pending};

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Timeline {
    /// Oldest first.
    pub messages: Vec<Arc<Message>>,
    /// Those the person has sent that the server has not taken yet. They are shown last.
    pub pending: Vec<Arc<Pending>>,
    /// Where to go on reading back. `None` at the beginning of the channel.
    pub(super) older: Option<String>,
    /// Where to go on towards the present. `None` when the newest message is here, as it is but for a jump far back.
    pub(super) newer: Option<String>,
    pub is_loading_older: bool,
    pub is_loading_newer: bool,
}

impl Timeline {
    pub fn has_older(&self) -> bool {
        self.older.is_some()
    }

    /// Whether what is newest here is not the newest there is. New messages are then not shown.
    pub fn is_detached(&self) -> bool {
        self.newer.is_some()
    }

    pub fn get(&self, id: &str) -> Option<&Arc<Message>> {
        self.messages.iter().find(|message| message.id == id)
    }

    /// Puts `incoming` in their places. A copy that was read before a deletion does not undo it, and one that does not
    /// say what was done to the message leaves that as it is.
    pub(super) fn merge(&mut self, incoming: impl IntoIterator<Item = Message>) {
        let places = self.messages.iter().enumerate();
        let mut places: HashMap<_, _> = places.map(|(at, message)| (message.id.clone(), at)).collect();
        for mut message in incoming {
            let Some(&at) = places.get(&message.id) else {
                places.insert(message.id.clone(), self.messages.len());
                self.messages.push(Arc::new(message));
                continue;
            };
            let held = &self.messages[at];
            if held.is_deleted() && !message.is_deleted() {
                continue;
            }
            if message.updates.is_none() {
                message.updates.clone_from(&held.updates);
            }
            if **held != message {
                self.messages[at] = Arc::new(message);
            }
        }
        self.messages
            .sort_by(|a, b| (a.sent_at_ms, &a.id).cmp(&(b.sent_at_ms, &b.id)));
    }

    pub(super) fn change_message(&mut self, id: &str, change: impl FnOnce(&mut Message)) {
        if let Some(message) = self.messages.iter_mut().find(|message| message.id == id) {
            change(Arc::make_mut(message));
        }
    }

    pub(super) fn change_pending(&mut self, id: &str, change: impl FnOnce(&mut Pending)) {
        if let Some(pending) = self.pending.iter_mut().find(|pending| pending.id == id) {
            change(Arc::make_mut(pending));
        }
    }

    pub(super) fn forget_expired(&mut self, now: i64) {
        self.messages.retain(|message| !message.has_expired(now));
    }

    /// When the next message disappears.
    pub(super) fn next_expiry(&self) -> Option<i64> {
        self.messages.iter().filter_map(|message| message.expires_at_ms).min()
    }
}

#[cfg(test)]
mod tests {
    use super::{
        super::{
            message::{
                Body,
                tests::{message, text, update},
            },
            updates::UpdateKind,
        },
        *,
    };

    fn at(id: &str, sent_at_ms: i64) -> Message {
        Message {
            sent_at_ms,
            ..message(id, text("hello"))
        }
    }

    #[test]
    fn a_message_is_here_once_and_in_its_place() {
        let mut timeline = Timeline::default();
        timeline.merge([at("b", 2), at("c", 2), at("a", 1)]);
        timeline.merge([Message {
            body: text("edited"),
            ..at("b", 2)
        }]);
        let ids: Vec<_> = timeline.messages.iter().map(|message| message.id.as_str()).collect();
        assert_eq!(ids, ["a", "b", "c"]);
        assert_eq!(timeline.get("b").unwrap().text(), Some("edited"));

        timeline.merge([message("b", Body::Deleted)]);
        timeline.merge([at("b", 2)]);
        assert!(timeline.get("b").unwrap().is_deleted(), "a deletion is for good");
        timeline.merge([Message {
            body: Body::Held,
            ..at("a", 1)
        }]);
        assert_eq!(timeline.get("a").unwrap().text(), None);
    }

    #[test]
    fn a_copy_that_does_not_know_leaves_the_reactions() {
        let mut timeline = Timeline::default();
        let reaction = update("u", "bob", UpdateKind::Reaction, "👍", 1);
        timeline.merge([Message {
            updates: Some(vec![reaction]),
            ..at("a", 1)
        }]);
        timeline.merge([Message {
            updates: None,
            ..at("a", 1)
        }]);
        assert_eq!(timeline.messages[0].reactions().len(), 1);
        timeline.merge([at("a", 1)]);
        assert_eq!(timeline.messages[0].reactions().len(), 0);
    }

    #[test]
    fn messages_go_by_their_own_clock() {
        let mut timeline = Timeline::default();
        let until = |id: &str, expires_at_ms| Message {
            expires_at_ms,
            ..at(id, 1)
        };
        timeline.merge([until("a", Some(100)), until("b", Some(50)), until("c", None)]);
        assert_eq!(timeline.next_expiry(), Some(50));
        timeline.forget_expired(50);
        assert_eq!((timeline.messages.len(), timeline.next_expiry()), (2, Some(100)));
    }
}
