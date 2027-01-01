//! When this device changes its keys in a channel. A device that is only ever read from would otherwise encrypt under
//! the same ones for good, and whoever got hold of them once could go on reading.

use serde::{Deserialize, Serialize};

const DAY: i64 = 24 * 60 * 60 * 1000;
/// Every so often, or after so many messages, but never twice within a day.
const EVERY: i64 = 7 * DAY;
const EVERY_MESSAGES: u32 = 500;
const AT_MOST_EVERY: i64 = DAY;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Rotation {
    pub at_ms: i64,
    /// The messages sent since.
    pub sent: u32,
}

impl Rotation {
    pub fn new(at_ms: i64) -> Self {
        Self { at_ms, sent: 0 }
    }

    /// Counts a message sent `now`. Returns whether it is time for new keys.
    pub fn count(before: Option<Self>, now: i64) -> (Self, bool) {
        // The clock was set back, or this is the first message.
        let Some(before) = before.filter(|before| before.at_ms <= now) else {
            return (Self { at_ms: now, sent: 1 }, false);
        };
        let sent = before.sent.saturating_add(1);
        let since = now - before.at_ms;
        let is_due = since >= AT_MOST_EVERY && (since >= EVERY || sent >= EVERY_MESSAGES);
        (Self { sent, ..before }, is_due)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keys_change_after_a_week_or_many_messages_but_not_twice_a_day() {
        let started = Rotation { at_ms: DAY, sent: 1 };
        assert_eq!(Rotation::count(None, DAY), (started, false));
        let count = |sent, now| Rotation::count(Some(Rotation { at_ms: DAY, sent }), now).1;
        assert!(!count(3, DAY + EVERY - 1));
        assert!(count(3, DAY + EVERY));
        assert!(!count(EVERY_MESSAGES * 9, DAY + AT_MOST_EVERY - 1));
        assert!(!count(EVERY_MESSAGES - 2, DAY * 2));
        assert!(count(EVERY_MESSAGES - 1, DAY * 2));
        assert_eq!(
            Rotation::count(Some(Rotation { at_ms: DAY, sent: 900 }), DAY - 1),
            (
                Rotation {
                    at_ms: DAY - 1,
                    sent: 1
                },
                false
            ),
            "a clock that went back starts over"
        );
    }
}
