//! Whether the person still has their recovery words: typing some back, and being asked again now and then.

use std::{
    collections::BTreeSet,
    io,
    time::{Duration, SystemTime},
};

use crate::{
    random,
    storage::{Key, Preferences},
    time::{from_ms, now_ms},
};

/// When this device last saw the person confirm new words, and when they last showed that they have them.
const WORDS_SET: Key<i64> = Key::new("identity.words_set_at");
const WORDS_CHECKED: Key<i64> = Key::new("identity.words_checked_at");

const DAY: Duration = Duration::from_secs(24 * 60 * 60);
/// The first reminder comes soon enough that a lost note is noticed while a device still works.
const FIRST_REMINDER: Duration = DAY.saturating_mul(30);
const LATER_REMINDER: Duration = DAY.saturating_mul(182);
/// How many words are typed back.
const CONFIRMED: usize = 3;

/// Which words to ask for, counted from 0 and in order. Different every time, so remembering the last answer does not
/// pass.
pub fn positions_to_confirm(words: usize) -> Vec<usize> {
    let mut picked = BTreeSet::new();
    while picked.len() < CONFIRMED.min(words) {
        picked.insert(random::below(u32::try_from(words).unwrap_or(u32::MAX)) as usize);
    }
    picked.into_iter().collect()
}

/// One word as typed, forgiving case, space around it and numbering such as `7.` or `7)`.
pub fn normalize_word(typed: &str) -> String {
    let typed = typed.trim().to_lowercase();
    let word = typed.trim_start_matches(|letter: char| letter.is_ascii_digit());
    if word.len() < typed.len()
        && let Some(word) = word.trim_start().strip_prefix(['.', ')'])
    {
        return word.trim_start().to_owned();
    }
    typed
}

/// All the words as typed or pasted, with one space between them.
pub fn normalize_words(typed: &str) -> String {
    let words = typed.split_whitespace().map(normalize_word);
    words.filter(|word| !word.is_empty()).collect::<Vec<_>>().join(" ")
}

/// New words were shown, and the person typed some of them back.
pub fn record_set(preferences: &Preferences) -> io::Result<()> {
    let now = now_ms();
    preferences.set(&WORDS_SET, &now)?;
    preferences.set(&WORDS_CHECKED, &now)
}

/// The person typed all their words, and they were the current ones.
pub fn record_checked(preferences: &Preferences) -> io::Result<()> {
    preferences.set(&WORDS_CHECKED, &now_ms())
}

/// Whether it is time to ask the person to check their words.
pub fn is_due_here(preferences: &Preferences) -> bool {
    let time = |key| preferences.get(key).map(from_ms);
    is_due(SystemTime::now(), time(&WORDS_SET), time(&WORDS_CHECKED))
}

/// Whether to ask the person to check their words. `set_at` is when the current ones were confirmed on this device,
/// `checked_at` when the person last showed they have them; making them counts. Never checked here means now.
pub fn is_due(now: SystemTime, set_at: Option<SystemTime>, checked_at: Option<SystemTime>) -> bool {
    let Some(checked_at) = checked_at else {
        return true;
    };
    let only_made = set_at.is_some_and(|set_at| checked_at <= set_at);
    let wait = if only_made { FIRST_REMINDER } else { LATER_REMINDER };
    now >= checked_at + wait
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn three_words_are_asked_for_in_order() {
        for _ in 0..50 {
            let picked = positions_to_confirm(24);
            assert_eq!(picked.len(), 3);
            assert!(picked.is_sorted_by(|a, b| a < b) && picked[2] < 24, "{picked:?}");
        }
        assert_eq!(positions_to_confirm(2), [0, 1]);
    }

    #[test]
    fn typing_is_forgiven_case_space_and_numbers() {
        for (typed, word) in [
            ("  Abandon ", "abandon"),
            ("7. zoo", "zoo"),
            ("12)ability", "ability"),
            ("7", "7"),
        ] {
            assert_eq!(normalize_word(typed), word);
        }
        assert_eq!(
            normalize_words("1. Abandon  2. ability\n3. able"),
            "abandon ability able"
        );
    }

    #[test]
    fn a_check_is_due_after_a_month_and_then_every_half_year() {
        let made = SystemTime::UNIX_EPOCH + DAY * 20_000;
        assert!(is_due(made, None, None));
        assert!(!is_due(made + DAY * 29, Some(made), Some(made)));
        assert!(is_due(made + FIRST_REMINDER, Some(made), Some(made)));
        let checked = made + DAY * 40;
        assert!(!is_due(checked + DAY * 100, Some(made), Some(checked)));
        assert!(is_due(checked + LATER_REMINDER, Some(made), Some(checked)));
    }
}
