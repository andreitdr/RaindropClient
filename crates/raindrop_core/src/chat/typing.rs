//! Who is writing, and telling others that the person is.

use std::time::Duration;

use parking_lot::Mutex;
use tokio::time::Instant;

/// How long somebody is shown as writing after they were last heard to.
const SHOWN: Duration = Duration::from_secs(6);
/// How often others are told at most.
const EVERY: Duration = Duration::from_secs(4);

/// Those who are writing in one channel, by id, the first to start first.
#[derive(Debug, Default)]
pub(super) struct Writers(Vec<(String, Instant)>);

impl Writers {
    pub fn heard(&mut self, id: &str) {
        let until = Instant::now() + SHOWN;
        match self.0.iter_mut().find(|(known, _)| known == id) {
            Some((_, shown_until)) => *shown_until = until,
            None => self.0.push((id.to_owned(), until)),
        }
    }

    pub fn stopped(&mut self, id: &str) {
        self.0.retain(|(known, _)| known != id);
    }

    pub fn ids(&mut self) -> Vec<String> {
        let now = Instant::now();
        self.0.retain(|(_, until)| *until > now);
        self.0.iter().map(|(id, _)| id.clone()).collect()
    }

    /// When the next of them stops being shown.
    pub fn next_change(&self) -> Option<Instant> {
        self.0.iter().map(|(_, until)| *until).min()
    }
}

/// When others were last told that the person is writing in a channel.
#[derive(Debug, Default)]
pub(super) struct Telling(Mutex<Option<Instant>>);

impl Telling {
    /// Whether it is time to say so again.
    pub fn is_due(&self) -> bool {
        let mut last = self.0.lock();
        let is_due = last.is_none_or(|last| last.elapsed() >= EVERY);
        if is_due {
            *last = Some(Instant::now());
        }
        is_due
    }

    /// The message was sent, so the next one is told of at once.
    pub fn start_over(&self) {
        *self.0.lock() = None;
    }
}

/// Who is writing, in words, from their names.
pub fn typing_text(names: &[String]) -> Option<String> {
    Some(match names {
        [] => return None,
        [one] => format!("{one} is typing…"),
        [one, two] => format!("{one} and {two} are typing…"),
        [one, two, three] => format!("{one}, {two} and {three} are typing…"),
        _ => "Several people are typing…".into(),
    })
}

#[cfg(test)]
mod tests {
    use tokio::time::advance;

    use super::*;

    #[tokio::test(start_paused = true)]
    async fn somebody_is_shown_writing_until_they_stop_or_send() {
        let mut writers = Writers::default();
        writers.heard("bob");
        advance(Duration::from_secs(4)).await;
        writers.heard("carol");
        writers.heard("bob");
        advance(Duration::from_secs(5)).await;
        assert_eq!(writers.ids(), ["bob", "carol"]);
        writers.stopped("bob");
        assert_eq!(writers.ids(), ["carol"]);
        assert!(writers.next_change().is_some());
        advance(Duration::from_secs(1)).await;
        assert!(writers.ids().is_empty() && writers.next_change().is_none());
    }

    #[tokio::test(start_paused = true)]
    async fn others_are_told_every_few_seconds() {
        let telling = Telling::default();
        assert!(telling.is_due() && !telling.is_due());
        advance(Duration::from_secs(4)).await;
        assert!(telling.is_due());
        telling.start_over();
        assert!(telling.is_due());
    }

    #[test]
    fn writers_are_named_up_to_three() {
        let names: Vec<_> = ["Ana", "Bob", "Carol", "Dan"].map(str::to_owned).into();
        assert_eq!(typing_text(&[]), None);
        assert_eq!(typing_text(&names[..1]).unwrap(), "Ana is typing…");
        assert_eq!(typing_text(&names[..2]).unwrap(), "Ana and Bob are typing…");
        assert_eq!(typing_text(&names[..3]).unwrap(), "Ana, Bob and Carol are typing…");
        assert_eq!(typing_text(&names).unwrap(), "Several people are typing…");
    }
}
