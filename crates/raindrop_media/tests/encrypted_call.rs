//! What the call engine is built on, against a real LiveKit server: media encrypted under a key in any slot,
//! a key change in a running call, a stranger who hears nothing, and calling again after hanging up.

mod support;

use std::{borrow::Cow, time::Duration};

use futures_util::StreamExt;
use livekit::{
    e2ee::{
        E2eeOptions, EncryptionType,
        key_provider::{KeyProvider, KeyProviderOptions},
    },
    options::{TrackPublishOptions, VideoCodec, video},
    prelude::*,
    rtc_engine::lk_runtime::LkRuntime,
    webrtc::{
        audio_frame::AudioFrame,
        audio_source::native::NativeAudioSource,
        audio_stream::native::NativeAudioStream,
        peer_connection_factory::RtcConfiguration,
        prelude::{
            AudioSourceOptions, I420Buffer, RtcAudioSource, RtcVideoSource, VideoFrame, VideoResolution, VideoRotation,
        },
        video_source::native::NativeVideoSource,
        video_stream::native::NativeVideoStream,
    },
};
use raindrop_testing::MediaServer;
use support::PlainSockets;
use tokio::{sync::mpsc::UnboundedReceiver, time::timeout};

const PATIENCE: Duration = Duration::from_secs(15);
const RATE: u32 = 48_000;

/// The settings every Raindrop client uses: sixteen slots, and never deriving a key from an old one. LiveKit always
/// fills slot 0 and sends new tracks with it, so that slot gets a key nobody knows: a track left on it is heard by
/// nobody.
fn keys(owner: &str, key: &[u8], slot: i32) -> KeyProvider {
    let options = KeyProviderOptions {
        ratchet_window_size: 0,
        failure_tolerance: -1,
        key_ring_size: 16,
        ..Default::default()
    };
    let provider = KeyProvider::with_shared_key(options, format!("known to {owner} alone").into_bytes());
    assert!(provider.set_shared_key(key.to_vec(), slot));
    provider
}

struct Caller {
    room: Room,
    events: UnboundedReceiver<RoomEvent>,
    keys: KeyProvider,
}

impl Caller {
    async fn join(server: &MediaServer, name: &str, key: &[u8], slot: i32) -> Self {
        let keys = keys(name, key, slot);
        let mut options = RoomOptions::default();
        options.dynacast = true;
        options.flex_fec = false;
        options.encryption = Some(E2eeOptions {
            encryption_type: EncryptionType::Gcm,
            key_provider: keys.clone(),
        });
        let (room, events) = Room::connect(&server.url(), &server.token("call", name), options)
            .await
            .expect("joins");
        Self { room, events, keys }
    }

    /// Every frame cryptor, those made since the last key change included, sends with `slot`.
    fn use_slot(&self, slot: i32) {
        for cryptor in self.room.e2ee_manager().frame_cryptors().values() {
            cryptor.set_key_index(slot);
        }
    }

    async fn track(&mut self, kind: TrackKind) -> RemoteTrack {
        self.publication(kind).await.0
    }

    async fn publication(&mut self, kind: TrackKind) -> (RemoteTrack, RemoteTrackPublication) {
        timeout(PATIENCE, async {
            loop {
                if let RoomEvent::TrackSubscribed { track, publication, .. } =
                    self.events.recv().await.expect("the call goes on")
                    && track.kind() == kind
                {
                    return (track, publication);
                }
            }
        })
        .await
        .expect("a track arrives")
    }
}

/// Publishes a steady tone and a moving picture until dropped.
async fn publish(caller: &Caller, slot: i32) -> [tokio::task::JoinHandle<()>; 2] {
    let audio = NativeAudioSource::new(AudioSourceOptions::default(), RATE, 1, 100);
    let microphone = LocalAudioTrack::create_audio_track("mic", RtcAudioSource::Native(audio.clone()));
    let options = TrackPublishOptions {
        source: TrackSource::Microphone,
        ..Default::default()
    };
    caller
        .room
        .local_participant()
        .publish_track(LocalTrack::Audio(microphone), options)
        .await
        .expect("publishes sound");

    let frames = NativeVideoSource::new(
        VideoResolution {
            width: 640,
            height: 360,
        },
        false,
    );
    let camera = LocalVideoTrack::create_video_track("camera", RtcVideoSource::Native(frames.clone()));
    let options = TrackPublishOptions {
        source: TrackSource::Camera,
        video_codec: VideoCodec::VP8,
        // Said, not left to LiveKit: for a picture this size its smaller version would be as large as the whole.
        simulcast_layers: Some(vec![video::H180]),
        ..Default::default()
    };
    caller
        .room
        .local_participant()
        .publish_track(LocalTrack::Video(camera), options)
        .await
        .expect("publishes video");
    caller.use_slot(slot);

    let tone = tokio::spawn(async move {
        let mut at = 0u32;
        loop {
            let samples: Vec<i16> = (0..RATE / 100)
                .map(|i| ((((at + i) as f32) * 440.0 * std::f32::consts::TAU / RATE as f32).sin() * 12_000.0) as i16)
                .collect();
            at = at.wrapping_add(RATE / 100);
            let frame = AudioFrame {
                data: Cow::Owned(samples),
                sample_rate: RATE,
                num_channels: 1,
                samples_per_channel: RATE / 100,
            };
            if audio.capture_frame(&frame).await.is_err() {
                return;
            }
        }
    });
    let picture = tokio::spawn(async move {
        let mut tick = tokio::time::interval(Duration::from_millis(33));
        for n in 0..u32::MAX {
            tick.tick().await;
            let mut buffer = I420Buffer::new(640, 360);
            let (y, u, v) = buffer.data_mut();
            y.fill(200u8.wrapping_sub((n % 32) as u8));
            u.fill(90);
            v.fill(160);
            frames.capture_frame(&VideoFrame::new(VideoRotation::VideoRotation0, buffer));
        }
    });
    [tone, picture]
}

async fn hears_the_tone(track: &RemoteTrack) -> bool {
    let RemoteTrack::Audio(track) = track else {
        panic!("not sound")
    };
    let mut stream = NativeAudioStream::new(track.rtc_track(), RATE as i32, 1);
    timeout(Duration::from_secs(6), async {
        let mut loud = 0;
        while let Some(frame) = stream.next().await {
            loud = if frame.data.iter().any(|s| s.unsigned_abs() > 4_000) {
                loud + 1
            } else {
                0
            };
            if loud == 20 {
                return true;
            }
        }
        false
    })
    .await
    .unwrap_or(false)
}

/// Whether a frame as wide as `wanted` says comes within a few seconds.
async fn arrives(track: &RemoteTrack, wanted: impl Fn(u32) -> bool) -> bool {
    let RemoteTrack::Video(track) = track else {
        panic!("not video")
    };
    let mut stream = NativeVideoStream::new(track.rtc_track());
    timeout(Duration::from_secs(4), async {
        while let Some(frame) = stream.next().await {
            if wanted(frame.buffer.width()) {
                return true;
            }
        }
        false
    })
    .await
    .unwrap_or(false)
}

async fn sees_the_picture(track: &RemoteTrack) -> bool {
    let RemoteTrack::Video(track) = track else {
        panic!("not video")
    };
    let mut stream = NativeVideoStream::new(track.rtc_track());
    timeout(Duration::from_secs(8), async {
        while let Some(frame) = stream.next().await {
            let buffer = frame.buffer.to_i420();
            let (y, u, v) = buffer.data();
            let near = |plane: &[u8], low: u8, high: u8| (low..=high).contains(&plane[plane.len() / 2]);
            if near(y, 160, 210) && near(u, 80, 100) && near(v, 150, 170) {
                return true;
            }
        }
        false
    })
    .await
    .unwrap_or(false)
}

#[tokio::test(flavor = "multi_thread")]
async fn encrypted_calls() {
    raindrop_testing::print_log();
    let Some(server) = MediaServer::start() else {
        eprintln!("skipped: livekit-server is not installed");
        return;
    };
    let _sockets = PlainSockets::install();
    // Closing a connection must not end all sound (livekit/rust-sdks#1468).
    let runtime = LkRuntime::instance();
    let closed = runtime.pc_factory().create_peer_connection(RtcConfiguration::default());
    drop(closed.expect("a connection"));
    let (first, second) = (
        b"the group's key in one epoch 32b!",
        b"the group's key in the next 32b!!",
    );

    let alice = Caller::join(&server, "alice", first, 5).await;
    let mut bob = Caller::join(&server, "bob", first, 5).await;
    let mut stranger = Caller::join(&server, "stranger", b"not the key of this call at all!!", 5).await;
    let media = publish(&alice, 5).await;

    let sound = bob.track(TrackKind::Audio).await;
    let (picture, sent) = bob.publication(TrackKind::Video).await;
    assert!(
        hears_the_tone(&sound).await,
        "a member hears it, with the key in a slot other than 0"
    );
    assert!(sees_the_picture(&picture).await, "a member sees it");
    // Nobody picks the size of a video for us in the Rust SDK: what is asked for is what has to arrive.
    sent.update_video_dimensions(TrackDimension(160, 90));
    assert!(
        arrives(&picture, |width| width < 640).await,
        "a small tile gets a small picture"
    );
    sent.update_video_dimensions(TrackDimension(640, 360));
    assert!(
        arrives(&picture, |width| width == 640).await,
        "and a large one the whole"
    );
    sent.set_enabled(false);
    tokio::time::sleep(Duration::from_secs(1)).await;
    assert!(
        !arrives(&picture, |_| true).await,
        "and nothing is sent for one nobody looks at"
    );
    sent.set_enabled(true);
    let overheard = stranger.track(TrackKind::Audio).await;
    assert!(
        !hears_the_tone(&overheard).await,
        "somebody without the key hears nothing"
    );

    for caller in [&bob, &alice] {
        assert!(caller.keys.set_shared_key(second.to_vec(), 6));
        caller.use_slot(6);
    }
    tokio::time::sleep(Duration::from_millis(500)).await;
    assert!(hears_the_tone(&sound).await, "the call goes on after a key change");
    assert!(sees_the_picture(&picture).await, "and so does the picture");

    for task in media {
        task.abort();
    }
    for caller in [alice, bob, stranger] {
        caller.room.close().await.expect("hangs up");
    }
    // Everything of the first call is let go of, as it is once its screen has closed.
    drop((sound, picture, overheard));
    tokio::time::sleep(Duration::from_secs(1)).await;

    // The second call in one process.
    let alice = Caller::join(&server, "alice", second, 7).await;
    let mut bob = Caller::join(&server, "bob", second, 7).await;
    let media = publish(&alice, 7).await;
    let sound = bob.track(TrackKind::Audio).await;
    assert!(hears_the_tone(&sound).await, "calling again after hanging up works");
    for task in media {
        task.abort();
    }
}
