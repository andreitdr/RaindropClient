//! The call engine and the encrypted store at work in one process. They bring different cryptography libraries on
//! Windows, Linux and Android, which corrupt each other's memory in one binary (livekit/rust-sdks#1187).

use std::{
    sync::Arc,
    time::{Duration, Instant},
};

use raindrop_core::{
    net::Pinner,
    voice::{MediaEngine, engine::Engine},
};
use raindrop_crypto::{Session, root::RootSecret};
use raindrop_media_api::{Command, Event, Hearing, Join, Left, MediaKey, Seeing, Sound};
use raindrop_testing::{MediaServer, TlsServer};
use tokio::{sync::mpsc, time::timeout};

/// Encrypts and stores for `length`, and returns how many messages that were.
fn keep_busy(path: &std::path::Path, length: Duration) -> u32 {
    let mut session = Session::open(path, &[7; 32]).unwrap();
    let server = b"the identity key of a server, long enough";
    let device = "6f1c2a34-0b5d-4e6f-8a9b-0c1d2e3f4a5b";
    session
        .create_identity_from_root(&RootSecret::generate(), server, device)
        .unwrap();
    session.create_group(b"channel").unwrap();
    let (start, mut messages) = (Instant::now(), 0);
    while start.elapsed() < length {
        session.encrypt(b"channel", b"hello").unwrap();
        session.generate_key_packages(2, false).unwrap();
        messages += 1;
    }
    messages
}

#[tokio::test(flavor = "multi_thread")]
async fn two_calls_while_messages_are_stored() {
    let Some(media) = MediaServer::start() else {
        eprintln!("skipped: livekit-server is not installed");
        return;
    };
    let address = TlsServer::bind(&["http/1.1"]).await.forward_to(media.address());
    let folder = tempfile::tempdir().unwrap();

    for call in 0..2 {
        let (events, mut received) = mpsc::unbounded_channel();
        let says = move |event, _: &[u8]| {
            if matches!(event, Event::Joined | Event::Left { .. }) {
                let _ = events.send(event);
            }
        };
        let engine = MediaEngine::start(Arc::new(says)).unwrap();
        engine.reach(Some(Pinner::new(None)));
        let path = folder.path().join(format!("{call}.db"));
        let store = tokio::task::spawn_blocking(move || keep_busy(&path, Duration::from_secs(4)));
        let join = Command::Join(Join {
            id: 1,
            url: format!("wss://{address}"),
            token: media.token("call", "alice"),
            key: Some(MediaKey {
                key: vec![9; 32],
                slot: 3,
            }),
            microphone: true,
            sound: Sound {
                is_tone: true,
                ..Default::default()
            },
            hearing: Hearing::default(),
            seeing: Seeing::default(),
        });
        engine.say(&join, &[]);
        let first = timeout(Duration::from_secs(10), received.recv())
            .await
            .expect("an answer");
        assert_eq!(first, Some(Event::Joined));
        assert!(store.await.expect("the store did not crash") > 0);
        engine.say(&Command::Leave, &[]);
        let left = timeout(Duration::from_secs(5), received.recv())
            .await
            .expect("an answer");
        assert!(matches!(left, Some(Event::Left { why: Left::HungUp, .. })), "{left:?}");
    }
}
