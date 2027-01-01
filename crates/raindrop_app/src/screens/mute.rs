//! Muting a channel or a server, reading all of it at once, and hearing of it again.

use std::{sync::Arc, time::Duration};

use raindrop_core::servers::OpenServer;

use super::pick;
use crate::app::App;

const MINUTE: Duration = Duration::from_secs(60);

/// How long a mute can last. The last one until it is turned off.
const LENGTHS: [(&str, Option<Duration>); 5] = [
    ("For 15 minutes", Some(MINUTE.saturating_mul(15))),
    ("For 1 hour", Some(MINUTE.saturating_mul(60))),
    ("For 8 hours", Some(MINUTE.saturating_mul(8 * 60))),
    ("For 24 hours", Some(MINUTE.saturating_mul(24 * 60))),
    ("Until I turn it back on", None),
];

/// Does what an entry of [`menu`](crate::notifications::menu) says, about a channel or the whole server. False for any
/// other entry.
pub async fn act(app: &Arc<App>, open: &OpenServer, channel: Option<&str>, name: &str, item: &str) -> bool {
    let Some(kept) = open.notifications() else {
        return false;
    };
    match (item, channel) {
        ("read", Some(channel)) => kept.mark_channel_read(channel).await,
        ("read", None) => kept.mark_all_read().await,
        ("mute", _) => {
            let lengths = LENGTHS
                .iter()
                .map(|(label, _)| ((*label).to_owned(), (*label).to_owned()));
            let chosen = pick(app, &format!("Mute {name}"), None, lengths).await;
            let length = LENGTHS.iter().find(|(label, _)| Some(*label) == chosen.as_deref());
            if let Some((_, length)) = length {
                app.report(kept.mute(channel, *length).await);
            }
        }
        ("unmute", _) => drop(app.report(kept.unmute(channel).await)),
        _ => return false,
    }
    true
}
