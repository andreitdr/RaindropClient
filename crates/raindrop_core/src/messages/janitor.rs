//! Erasing messages whose time has come: those that disappear, and those older than the person keeps any.

use std::time::Duration;

use raindrop_crypto::CryptoError;
use tokio::{sync::watch, time::timeout};

use crate::{settings::Settings, storage::CryptoStore, time::now_ms};

const EVERY: Duration = Duration::from_secs(60);
const DAY: i64 = 24 * 60 * 60 * 1000;

/// Looks at once, every minute, and as soon as the person keeps them for less. `changed` tells of a change to any
/// setting. A screen that shows a message takes it away by its own clock.
pub(crate) async fn forget_on_time(store: CryptoStore, settings: Settings, mut changed: watch::Receiver<()>) {
    loop {
        let (now, days) = (now_ms(), settings.keep_days());
        let forgotten = store.run(move |store| {
            let expired = store.store().forget_expired(now)?;
            let old = match days {
                Some(days) => store.store().forget_sent_before(now - days.get() * DAY)?,
                None => 0,
            };
            Ok::<_, CryptoError>(expired + old)
        });
        match forgotten.await {
            Ok(0) => {}
            Ok(count) => log::info!("messages: {count} were due to go"),
            Err(error) => log::warn!("messages: could not erase those that are due: {error}"),
        }
        let shorter = async {
            while changed.changed().await.is_ok() {
                if settings.keep_days() != days {
                    return;
                }
            }
            std::future::pending().await
        };
        let _ = timeout(EVERY, shorter).await;
    }
}
