//! Wording that more than one screen uses.

use std::time::SystemTime;

use chrono::{DateTime, Local};
use raindrop_core::settings::KeepDays;

/// "January 5, 2027 3:04 PM", where the person is.
pub fn day_and_time(time: SystemTime) -> String {
    DateTime::<Local>::from(time).format("%B %-d, %Y %-I:%M %p").to_string()
}

/// The same, of a time in milliseconds since 1970, as short as it is beside a message.
pub fn short_day_and_time(at_ms: i64) -> String {
    local(at_ms).format("%b %-d, %Y %H:%M").to_string()
}

/// "Jan 5, 2027 3:04 PM", in lists that are read later.
pub fn moment(at_ms: i64) -> String {
    local(at_ms).format("%b %-d, %Y %-I:%M %p").to_string()
}

/// When something ends that is under way: the hour, with the day when that is another.
pub fn until(at_ms: i64) -> String {
    let at = local(at_ms);
    let is_today = at.date_naive() == Local::now().date_naive();
    at.format(if is_today { "%H:%M" } else { "%b %-d %H:%M" }).to_string()
}

pub fn day(at_ms: i64) -> String {
    local(at_ms).format("%B %-d, %Y").to_string()
}

/// "Jan 5, 2027".
pub fn short_day(at_ms: i64) -> String {
    local(at_ms).format("%b %-d, %Y").to_string()
}

pub fn now_ms() -> i64 {
    Local::now().timestamp_millis()
}

/// "12,345".
pub fn thousands(count: usize) -> String {
    let digits = count.to_string();
    let mut text = String::new();
    for (place, digit) in digits.chars().enumerate() {
        if place > 0 && (digits.len() - place).is_multiple_of(3) {
            text.push(',');
        }
        text.push(digit);
    }
    text
}

pub fn local(at_ms: i64) -> DateTime<Local> {
    DateTime::from_timestamp_millis(at_ms)
        .unwrap_or_default()
        .with_timezone(&Local)
}

/// "1 message", "2 messages".
pub fn counted(count: usize, what: &str) -> String {
    match count {
        1 => format!("1 {what}"),
        _ => format!("{count} {what}s"),
    }
}

/// How long messages last, from seconds.
pub fn disappearing_label(after: u32) -> String {
    let (hours, days) = (after as usize / 3600, after as usize / (24 * 3600));
    match days {
        0 => counted(hours, "hour"),
        days if days % 7 == 0 => counted(days / 7, "week"),
        days => counted(days, "day"),
    }
}

/// Short enough to be read out: the first sixteen bytes of an identity key.
pub fn fingerprint(key: &[u8]) -> String {
    let groups = key.chunks(2).take(8);
    let groups = groups.map(|pair| pair.iter().map(|byte| format!("{byte:02X}")).collect::<String>());
    groups.collect::<Vec<_>>().join(" ")
}

pub fn keep_label(days: KeepDays) -> String {
    match days.get() {
        365 => "1 year".into(),
        days => format!("{days} days"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn large_counts_are_in_groups_of_three() {
        for (count, said) in [(0, "0"), (999, "999"), (1000, "1,000"), (1_234_567, "1,234,567")] {
            assert_eq!(thousands(count), said);
        }
    }
}
