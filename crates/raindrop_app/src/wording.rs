//! Wording that more than one screen uses.

use std::time::SystemTime;

use chrono::{DateTime, Local};

/// "January 5, 2027 3:04 PM", where the person is.
pub fn day_and_time(time: SystemTime) -> String {
    DateTime::<Local>::from(time).format("%B %-d, %Y %-I:%M %p").to_string()
}
