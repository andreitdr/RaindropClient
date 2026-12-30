//! Sending a member away, from their card or from what they were reported for.

use std::{sync::Arc, time::Duration};

use raindrop_core::members::Removal;

use super::pick;
use crate::{app::App, page::Button};

const HOUR: Duration = Duration::from_secs(60 * 60);

/// The server refuses more than its owner allows.
const LENGTHS: [(&str, Duration); 3] = [
    ("1 hour", HOUR),
    ("1 day", HOUR.saturating_mul(24)),
    ("7 days", HOUR.saturating_mul(7 * 24)),
];

/// Asks for how long.
pub async fn ask_kick(app: &Arc<App>, name: &str) -> Option<Removal> {
    let lengths = LENGTHS
        .iter()
        .map(|(label, _)| ((*label).to_owned(), (*label).to_owned()));
    let chosen = pick(app, &format!("Remove {name} for how long?"), None, lengths).await?;
    let (_, length) = LENGTHS.iter().find(|(label, _)| *label == chosen)?;
    Some(Removal::Kick(*length))
}

/// Asks whether it is meant.
pub async fn ask_ban(app: &Arc<App>, name: &str) -> Option<Removal> {
    let text = "They are signed out at once, leave every channel, and cannot come back until a moderator lifts the ban. \
                Their account and messages stay.";
    let yes = Button::danger("ban", "Ban");
    let is_meant = app.confirm(&format!("Ban {name}?"), text, yes).await;
    is_meant.then_some(Removal::Ban)
}
