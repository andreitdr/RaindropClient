//! What step 1 of the rewrite tries out. Gone with the first real screen.

use std::{
    path::Path,
    sync::Arc,
    time::{Duration, Instant},
};

use raindrop_core::{net::Pinner, voice::MediaEngine};
use raindrop_crypto::{Session, root::RootSecret};
use raindrop_media_api::{Command, Event, Join, MediaKey};
use tokio::sync::mpsc;

#[derive(Clone, uniffi::Record)]
pub struct TrialMessage {
    pub id: u32,
    pub author: String,
    pub text: String,
    /// The first of several by one author, which gets the name above it.
    pub starts_group: bool,
}

/// `count` messages before the one with id `before`, oldest first. There are ten thousand.
#[uniffi::export]
pub fn trial_page(before: u32, count: u32) -> Vec<TrialMessage> {
    const WORDS: [&str; 8] = ["rain", "on the", "window", "again", "tonight", "and", "nobody", "minds"];
    (before.saturating_sub(count)..before)
        .map(|id| TrialMessage {
            id,
            author: ["Ana", "Bogdan", "Călin"][(id as usize / 4) % 3].into(),
            text: {
                let words = (id * 7919 % 97) as usize / (1 + (id % 3) as usize) + 1;
                let text: Vec<_> = (0..words).map(|word| WORDS[(id as usize + word * 3) % 8]).collect();
                format!("{id}: {}", text.join(" "))
            },
            starts_group: id.is_multiple_of(4),
        })
        .collect()
}

#[derive(uniffi::Record)]
pub struct TrialCall {
    pub url: String,
    pub token: String,
    pub key: Vec<u8>,
    pub slot: u8,
    pub seconds: u32,
    pub folder: String,
}

/// A call, while the encrypted store and the groups are kept busy in the same process: the two bring different
/// cryptography libraries. Returns what happened.
#[uniffi::export(async_runtime = "tokio")]
pub async fn trial_call(call: TrialCall) -> Vec<String> {
    #[cfg(target_os = "android")]
    android_logger::init_once(android_logger::Config::default().with_max_level(log::LevelFilter::Info));
    let mut said = Vec::new();
    let (events, mut received) = mpsc::unbounded_channel();
    let engine = match MediaEngine::start(Pinner::new(None), move |event| {
        let _ = events.send(event);
    }) {
        Ok(engine) => engine,
        Err(error) => return vec![format!("no engine: {error}")],
    };
    engine.send(&Command::Join(Join {
        url: call.url,
        token: call.token,
        key: Some(MediaKey {
            key: call.key,
            slot: call.slot,
        }),
        microphone: true,
    }));
    let started = Instant::now();
    let length = Duration::from_secs(call.seconds.into());
    let folder = call.folder.clone();
    let store = tokio::task::spawn_blocking(move || busy(Path::new(&folder), started, length));
    let stop = tokio::time::sleep(length);
    tokio::pin!(stop);
    loop {
        tokio::select! {
            () = &mut stop => break,
            Some(event) = received.recv() => {
                log::info!("TRIAL {event:?}");
                let left = matches!(event, Event::Left { .. });
                said.push(format!("{:.1} s: {event:?}", started.elapsed().as_secs_f32()));
                if left {
                    break;
                }
            }
        }
    }
    drop(engine);
    said.push(match store.await {
        Ok(Ok(messages)) => format!("{messages} messages encrypted and stored meanwhile"),
        Ok(Err(error)) => format!("the store failed: {error}"),
        Err(error) => format!("the store crashed: {error}"),
    });
    log::info!("TRIAL {said:?}");
    said
}

fn busy(folder: &Path, started: Instant, length: Duration) -> raindrop_crypto::Result<u32> {
    let path = folder.join(format!("trial-{}.db", std::process::id()));
    let root = RootSecret::generate();
    let mut session = Session::open(&path, &[7; 32])?;
    let server = b"the identity key of a server, long enough";
    session.create_identity_from_root(&root, server, "6f1c2a34-0b5d-4e6f-8a9b-0c1d2e3f4a5b")?;
    session.create_group(b"channel")?;
    let mut messages = 0;
    while started.elapsed() < length {
        session.encrypt(b"channel", b"hello")?;
        session.generate_key_packages(2, false)?;
        messages += 1;
    }
    drop(session);
    Session::open(&path, &[7; 32])?;
    let _ = std::fs::remove_file(path);
    Ok(messages)
}

/// Whether a wrong key is noticed, which only the encrypted build of the store does.
#[uniffi::export]
pub fn trial_store_is_encrypted(folder: String) -> bool {
    let path = Path::new(&folder).join("trial-key.db");
    let _ = std::fs::remove_file(&path);
    let made = Session::open(&path, &[1; 32]).is_ok();
    let refused = Session::open(&path, &[2; 32]).is_err();
    let _ = std::fs::remove_file(&path);
    made && refused
}

/// Keeps `Arc` in scope of the exported names the way real objects will.
#[derive(uniffi::Object)]
pub struct TrialTimeline;

#[uniffi::export]
impl TrialTimeline {
    #[uniffi::constructor]
    pub fn new() -> Arc<Self> {
        Arc::new(Self)
    }

    pub fn before(&self, id: u32) -> Vec<TrialMessage> {
        trial_page(id, 50)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_store_can_be_kept_busy() {
        let folder = std::env::temp_dir();
        let messages = busy(&folder, Instant::now(), Duration::from_millis(300)).unwrap();
        assert!(messages > 0);
        assert!(trial_store_is_encrypted(folder.to_string_lossy().into_owned()));
    }
}
