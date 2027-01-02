//! The engine as the app uses it, through its own interface, in a call with somebody who uses LiveKit directly. No
//! sound device is opened: a tone takes the microphone's place.

mod support;

use std::{
    collections::{BTreeMap, BTreeSet},
    ffi::c_void,
    sync::{
        Arc,
        atomic::{AtomicUsize, Ordering::Relaxed},
    },
    time::Duration,
};

use futures_util::StreamExt;
use livekit::{
    e2ee::{
        E2eeOptions, EncryptionType,
        key_provider::{KeyProvider, KeyProviderOptions},
    },
    options::TrackPublishOptions,
    prelude::*,
    webrtc::{
        audio_source::AudioSourceOptions,
        audio_source::native::NativeAudioSource,
        audio_stream::native::NativeAudioStream,
        prelude::{I420Buffer, RtcAudioSource, RtcVideoSource, VideoFrame, VideoResolution, VideoRotation},
        video_source::native::NativeVideoSource,
        video_stream::native::NativeVideoStream,
    },
};
use parking_lot::Mutex;
use raindrop_media::{
    library::raindrop_media,
    network::{Headers, Network, NetworkHost},
};
use raindrop_media_api::*;
use raindrop_testing::{MediaServer, SOON};
use support::PlainSockets;
use tokio::{
    sync::mpsc::{UnboundedReceiver, UnboundedSender, unbounded_channel},
    time::timeout,
};

const KEY: &[u8] = b"the key that both of them have!!";

/// Told what the engine says. It opens the engine's sockets too, which need no TLS here.
struct Listener {
    events: UnboundedSender<(Event, Vec<u8>)>,
    sockets: Arc<PlainSockets>,
    open: Mutex<Vec<u64>>,
    /// How many more sockets are not opened.
    refused: AtomicUsize,
}

impl Listener {
    fn opens(&self, id: u64, url: String, headers: Headers) {
        let one_less = |left: usize| left.checked_sub(1);
        if self.refused.try_update(Relaxed, Relaxed, one_less).is_ok() {
            return Network::shared().socket_closed(id, "refused in a test".into());
        }
        self.open.lock().push(id);
        self.sockets.open_socket(id, url, headers);
    }
}

/// The engine, and what it says.
struct Device {
    library: &'static Library,
    engine: *mut c_void,
    events: UnboundedReceiver<(Event, Vec<u8>)>,
    host: *mut Listener,
}

unsafe extern "C" fn receive(
    context: *const c_void,
    text: *const u8,
    length: usize,
    data: *const u8,
    data_length: usize,
) {
    // SAFETY: `Device::start` passes a listener as the context, and the bytes are valid during this call.
    let (listener, text, data) = unsafe {
        (
            &*context.cast::<Listener>(),
            bytes(text, length),
            bytes(data, data_length),
        )
    };
    match serde_json::from_slice(text).expect("an event") {
        Event::OpenSocket { id, url, headers } => listener.opens(id, url, headers),
        Event::SendFrame { id } => listener.sockets.send(id, data.to_vec()),
        Event::CloseSocket { id } => listener.sockets.close_socket(id),
        Event::Request { id, post, url, headers } => listener.sockets.request(id, post, url, headers, None),
        event => drop(listener.events.send((event, data.to_vec()))),
    }
}

impl Device {
    fn start() -> Self {
        // SAFETY: it returns a static.
        let library = unsafe { &*raindrop_media() };
        assert_eq!(library.version, VERSION);
        let (tell, events) = unbounded_channel();
        let host = Box::into_raw(Box::new(Listener {
            events: tell,
            sockets: PlainSockets::install(),
            open: Mutex::default(),
            refused: AtomicUsize::default(),
        }));
        // SAFETY: the context is freed only once the engine has stopped.
        let engine = unsafe {
            (library.start)(Host {
                context: host.cast_const().cast(),
                on_event: receive,
            })
        };
        Self {
            library,
            engine,
            events,
            host,
        }
    }

    fn say(&self, command: &Command) {
        self.give(command, &[]);
    }

    /// For so long that LiveKit has to begin anew: it goes on with the old connection first.
    fn is_cut_off(&self) {
        // SAFETY: it is there until this is dropped.
        let host = unsafe { &*self.host };
        host.refused.store(2, Relaxed);
        for id in host.open.lock().drain(..) {
            host.sockets.close_socket(id);
        }
    }

    fn give(&self, command: &Command, data: &[u8]) {
        let text = serde_json::to_vec(command).unwrap();
        // SAFETY: the engine runs until this is dropped.
        unsafe { (self.library.command)(self.engine, text.as_ptr(), text.len(), data.as_ptr(), data.len()) }
    }

    /// The first thing it says from now on that is wanted.
    async fn hears<T>(&mut self, what: &str, wanted: impl Fn(&Event, &[u8]) -> Option<T>) -> T {
        let mut others = Vec::new();
        let search = async {
            loop {
                let (event, data) = self.events.recv().await.expect("the engine runs");
                if let Some(found) = wanted(&event, &data) {
                    return found;
                }
                if !matches!(event, Event::Picture { .. }) {
                    others.push(event);
                }
            }
        };
        match timeout(SOON, search).await {
            Ok(found) => found,
            Err(_) => panic!("waited for {what}, and heard {others:#?}"),
        }
    }

    async fn feeds(&mut self, what: &str, are_so: impl Fn(&Feeds) -> bool) -> Feeds {
        let wanted = |event: &Event, _: &[u8]| match event {
            Event::Feeds(feeds) if are_so(feeds) => Some(feeds.clone()),
            _ => None,
        };
        self.hears(what, wanted).await
    }

    /// The size and the first pixel of a picture of this feed that is as large as wanted.
    async fn sees(&mut self, feed: FeedId, is_so: impl Fn(Size) -> bool) -> (Size, [u8; 4]) {
        let wanted = |event: &Event, data: &[u8]| match event {
            Event::Picture { feed: of, size, .. } if *of == feed && is_so(*size) => {
                assert_eq!(data.len(), Pixels::Rgba.length(*size));
                let middle = data.len() / 2 + size.width as usize * 2;
                Some((*size, data[middle / 4 * 4..][..4].try_into().unwrap()))
            }
            _ => None,
        };
        self.hears("a picture", wanted).await
    }

    fn draws(&self, feed: FeedId, size: Option<(u32, u32)>) {
        let size = size.map(|(width, height)| Size { width, height });
        self.say(&Command::Draw {
            feed,
            size,
            pixels: Pixels::Rgba,
        });
    }

    /// A tone on the left and nothing on the right, as the app would give the sound of a share, until the test is over.
    fn plays(&self) -> tokio::task::JoinHandle<()> {
        let (library, engine) = (self.library, self.engine as usize);
        tokio::spawn(async move {
            let text = serde_json::to_vec(&Command::Heard).unwrap();
            let mut ticks = tokio::time::interval(Duration::from_millis(10));
            for start in (0u32..).step_by(480) {
                ticks.tick().await;
                let piece: Vec<u8> = (start..start + 480)
                    .map(|at| ((at as f32 * 440. * std::f32::consts::TAU / SOUND_RATE as f32).sin() * 12_000.) as i16)
                    .flat_map(|sample| [sample, 0])
                    .flat_map(i16::to_ne_bytes)
                    .collect();
                let engine = engine as *mut c_void;
                // SAFETY: the test aborts this before the engine stops.
                unsafe { (library.command)(engine, text.as_ptr(), text.len(), piece.as_ptr(), piece.len()) }
            }
        })
    }

    /// One colour, as the app's camera or screen would give it, until the test is over.
    fn films(&self, from: Lens, size: Size, colour: [u8; 4]) -> tokio::task::JoinHandle<()> {
        let (library, engine) = (self.library, self.engine as usize);
        let pixels = colour.repeat((size.width * size.height) as usize);
        tokio::spawn(async move {
            let command = Command::Frame {
                from,
                size,
                pixels: Pixels::Rgba,
            };
            let text = serde_json::to_vec(&command).unwrap();
            let mut ticks = tokio::time::interval(Duration::from_millis(33));
            loop {
                ticks.tick().await;
                let engine = engine as *mut c_void;
                // SAFETY: the test aborts this before the engine stops.
                unsafe { (library.command)(engine, text.as_ptr(), text.len(), pixels.as_ptr(), pixels.len()) }
            }
        })
    }
}

impl Drop for Device {
    fn drop(&mut self) {
        // SAFETY: made by `start`, and used by nobody else any more.
        unsafe {
            (self.library.stop)(self.engine);
            drop(Box::from_raw(self.host));
        }
    }
}

fn join(server: &MediaServer, name: &str) -> Join {
    Join {
        id: 1,
        url: server.url(),
        token: server.token("call", name),
        key: Some(MediaKey {
            key: KEY.to_vec(),
            slot: 5,
        }),
        microphone: true,
        sound: Sound {
            is_tone: true,
            ..Default::default()
        },
        hearing: Hearing {
            usual: 1.,
            ..Default::default()
        },
        seeing: Seeing::default(),
    }
}

/// Somebody who is in the call with LiveKit alone.
struct Other {
    room: Room,
    events: UnboundedReceiver<RoomEvent>,
    /// Of the key it sends with. Without one it sends in the clear.
    slot: Option<i32>,
}

impl Other {
    async fn join(server: &MediaServer, name: &str, slot: Option<i32>) -> Self {
        let mut options = RoomOptions::default();
        options.dynacast = true;
        options.flex_fec = false;
        options.encryption = slot.map(|slot| {
            let ring = KeyProviderOptions {
                ratchet_window_size: 0,
                failure_tolerance: -1,
                key_ring_size: 16,
                ..Default::default()
            };
            let keys = KeyProvider::with_shared_key(ring, b"nobody's".to_vec());
            keys.set_shared_key(KEY.to_vec(), slot);
            E2eeOptions {
                encryption_type: EncryptionType::Gcm,
                key_provider: keys,
            }
        });
        let joined = Room::connect(&server.url(), &server.token("call", name), options).await;
        let (room, events) = joined.expect("joins");
        Self { room, events, slot }
    }

    /// Sends one colour, and a tone if it is asked to.
    async fn sends(&self, source: TrackSource, luma: u8) -> tokio::task::JoinHandle<()> {
        let resolution = VideoResolution {
            width: 1280,
            height: 720,
        };
        let frames = NativeVideoSource::new(resolution, source == TrackSource::Screenshare);
        let track = LocalVideoTrack::create_video_track("video", RtcVideoSource::Native(frames.clone()));
        let options = TrackPublishOptions {
            source,
            ..Default::default()
        };
        self.publishes(LocalTrack::Video(track), options).await;
        tokio::spawn(async move {
            let mut ticks = tokio::time::interval(Duration::from_millis(33));
            loop {
                ticks.tick().await;
                let mut buffer = I420Buffer::new(1280, 720);
                let (y, u, v) = buffer.data_mut();
                y.fill(luma);
                u.fill(128);
                v.fill(128);
                frames.capture_frame(&VideoFrame::new(VideoRotation::VideoRotation0, buffer));
            }
        })
    }

    async fn publishes(&self, track: LocalTrack, options: TrackPublishOptions) {
        let me = self.room.local_participant();
        me.publish_track(track, options).await.expect("publishes");
        for cryptor in self.room.e2ee_manager().frame_cryptors().values() {
            cryptor.set_key_index(self.slot.unwrap_or_default());
        }
    }

    async fn track(&mut self, source: TrackSource) -> (RemoteTrack, RemoteTrackPublication) {
        let search = async {
            loop {
                if let RoomEvent::TrackSubscribed { track, publication, .. } = self.events.recv().await.expect("a call")
                    && track.source() == source
                {
                    return (track, publication);
                }
            }
        };
        timeout(SOON, search).await.expect("the track arrives")
    }
}

/// The loudest sample within a third of a second, once it has settled.
async fn loudness(track: &RemoteTrack) -> u16 {
    let RemoteTrack::Audio(track) = track else {
        panic!("not sound");
    };
    let mut sound = NativeAudioStream::new(track.rtc_track(), 48_000, 1);
    let mut loudest = 0;
    let _ = timeout(Duration::from_millis(330), async {
        while let Some(frame) = sound.next().await {
            loudest = frame
                .data
                .iter()
                .map(|sample| sample.unsigned_abs())
                .fold(loudest, u16::max);
        }
    })
    .await;
    loudest
}

/// The same of each side.
async fn sides(track: &RemoteTrack) -> [u16; 2] {
    let RemoteTrack::Audio(track) = track else {
        panic!("not sound");
    };
    let mut sound = NativeAudioStream::new(track.rtc_track(), 48_000, 2);
    let mut loudest = [0; 2];
    let _ = timeout(Duration::from_millis(330), async {
        while let Some(frame) = sound.next().await {
            for both in frame.data.as_chunks::<2>().0 {
                for side in 0..2 {
                    loudest[side] = loudest[side].max(both[side].unsigned_abs());
                }
            }
        }
    })
    .await;
    loudest
}

#[tokio::test(flavor = "multi_thread")]
async fn a_call_from_one_end_to_the_other() {
    let Some(server) = MediaServer::start() else {
        eprintln!("skipped: livekit-server is not installed");
        return;
    };
    let mut device = Device::start();
    let mut bob = Other::join(&server, "bob", Some(5)).await;
    let camera = bob.sends(TrackSource::Camera, 200).await;

    device.say(&Command::Join(join(&server, "alice")));
    device
        .hears("the encryption", |event, _| {
            matches!(event, Event::Encryption(Encryption::Active)).then_some(())
        })
        .await;
    // The camera that was on before is there, and nothing is sent for it until somebody looks.
    let feeds = device.feeds("bob's camera", |feeds| !feeds.feeds.is_empty()).await;
    assert_eq!(feeds.feeds[0].member.as_deref(), Some("bob"));
    let theirs = feeds.feeds[0].id;
    device.draws(theirs, Some((160, 90)));
    let (small, pixel) = device.sees(theirs, |_| true).await;
    assert!(
        small.width < 640 && pixel[0] > 190 && pixel[0] == pixel[1] && pixel[3] == 255,
        "{small:?} {pixel:?}"
    );
    device.draws(theirs, Some((1280, 720)));
    device.sees(theirs, |size| size.width == 1280).await;

    // Bob hears the tone, until the microphone is muted.
    let (voice, _) = bob.track(TrackSource::Microphone).await;
    while loudness(&voice).await < 6_000 {}
    device.say(&Command::SetMicrophone { on: false });
    while loudness(&voice).await > 100 {}
    device.say(&Command::SetMicrophone { on: true });
    while loudness(&voice).await < 6_000 {}

    // A camera of this device's own, which the person sees too.
    let filming = device.films(
        Lens::Camera,
        Size {
            width: 960,
            height: 540,
        },
        [255, 0, 0, 255],
    );
    device.draws(1, Some((96, 54)));
    device.say(&Command::StartCamera(Camera {
        height: 540,
        effect: Effect::None,
    }));
    device
        .hears("the camera", |event, _| {
            matches!(event, Event::Camera { is_on: true, why: None }).then_some(())
        })
        .await;
    let (own, pixel) = device.sees(1, |_| true).await;
    assert_eq!(own, Size { width: 96, height: 54 });
    assert!(pixel[0] > 230 && pixel[1] < 30, "{pixel:?}");
    let (picture, publication) = bob.track(TrackSource::Camera).await;
    assert!(publication.simulcasted());
    let RemoteTrack::Video(picture) = picture else {
        panic!("not a picture");
    };
    let mut pictures = NativeVideoStream::new(picture.rtc_track());
    let red = async {
        while let Some(frame) = pictures.next().await {
            let buffer = frame.buffer.to_i420();
            if buffer.data().2.iter().all(|v| *v > 200) {
                return;
            }
        }
    };
    timeout(SOON, red).await.expect("bob sees it, and can read it");
    device.say(&Command::StopCamera);
    device
        .feeds("no camera of its own", |feeds| {
            feeds.feeds.iter().all(|feed| feed.member.is_some())
        })
        .await;
    filming.abort();

    // A hidden camera is not received at all. It comes back when it is shown again.
    let hidden = Seeing {
        hidden_cameras: BTreeSet::from(["bob".into()]),
        ..Default::default()
    };
    device.say(&Command::See(hidden));
    device.feeds("no camera", |feeds| feeds.feeds.is_empty()).await;
    device.say(&Command::See(Seeing::default()));
    let feeds = device.feeds("the camera again", |feeds| !feeds.feeds.is_empty()).await;
    device.draws(feeds.feeds[0].id, Some((160, 90)));
    device.sees(feeds.feeds[0].id, |_| true).await;

    // With the next key both hear each other as before, once both have it.
    let next = b"the key of the next epoch, 32 b!";
    device.say(&Command::SetKey(MediaKey {
        key: next.to_vec(),
        slot: 6,
    }));
    let keys = bob.room.e2ee_manager().key_provider().unwrap();
    keys.set_shared_key(next.to_vec(), 6);
    for cryptor in bob.room.e2ee_manager().frame_cryptors().values() {
        cryptor.set_key_index(6);
    }
    device.sees(feeds.feeds[0].id, |_| true).await;
    while loudness(&voice).await < 6_000 {}

    camera.abort();
    let started = std::time::Instant::now();
    device.say(&Command::Leave);
    device
        .hears("the end", |event, _| {
            matches!(event, Event::Left { why: Left::HungUp, .. }).then_some(())
        })
        .await;
    assert!(
        started.elapsed() < Duration::from_secs(1),
        "nobody waits for the media server"
    );
    let gone = async { while !matches!(bob.events.recv().await, Some(RoomEvent::ParticipantDisconnected(_))) {} };
    timeout(SOON, gone).await.expect("bob sees that they left");
}

/// Bob's connection holds, so nothing of his is new. LiveKit names what he sends before the new connection is there to ask
/// for it on.
#[tokio::test(flavor = "multi_thread")]
async fn whoever_comes_back_sees_those_who_stayed() {
    let Some(server) = MediaServer::start() else {
        eprintln!("skipped: livekit-server is not installed");
        return;
    };
    let mut device = Device::start();
    let bob = Other::join(&server, "bob", Some(5)).await;
    let camera = bob.sends(TrackSource::Camera, 200).await;
    device.say(&Command::Join(join(&server, "alice")));
    let feeds = device.feeds("bob's camera", |feeds| !feeds.feeds.is_empty()).await;
    device.draws(feeds.feeds[0].id, Some((160, 90)));
    device.sees(feeds.feeds[0].id, |_| true).await;

    device.is_cut_off();
    device
        .hears("that it is gone", |event, _| {
            matches!(event, Event::Connection { is_up: false }).then_some(())
        })
        .await;
    let feeds = device
        .feeds("bob's camera again", |feeds| !feeds.feeds.is_empty())
        .await;
    device.draws(feeds.feeds[0].id, Some((160, 90)));
    device.sees(feeds.feeds[0].id, |_| true).await;
    camera.abort();
}

#[tokio::test(flavor = "multi_thread")]
async fn shares_are_offered_and_only_sent_when_watched() {
    let Some(server) = MediaServer::start() else {
        return;
    };
    let mut device = Device::start();
    let mut bob = Other::join(&server, "bob", Some(5)).await;
    device.say(&Command::Join(join(&server, "alice")));
    device
        .hears("the call", |event, _| matches!(event, Event::Joined).then_some(()))
        .await;

    let showing = bob.sends(TrackSource::Screenshare, 60).await;
    let feeds = device.feeds("bob's share", |feeds| !feeds.shares.is_empty()).await;
    assert!(feeds.feeds.is_empty() && feeds.shares.contains("bob"));
    let watching = |version| {
        Command::See(Seeing {
            watched_shares: BTreeMap::from([("bob".into(), version)]),
            ..Default::default()
        })
    };
    device.say(&watching(Version::Automatic));
    let feed = device
        .feeds("what is watched", |feeds| !feeds.feeds.is_empty())
        .await
        .feeds[0]
        .clone();
    assert_eq!(feed.of, Lens::Screen);
    device.draws(feed.id, Some((1280, 720)));
    device.sees(feed.id, |size| size.width == 1280).await;
    // Somebody who pays for what they receive takes less, however large it is drawn.
    device.say(&watching(Version::Low));
    device.sees(feed.id, |size| size.width < 1280).await;
    device.say(&Command::See(Seeing::default()));
    let feeds = device.feeds("nothing watched", |feeds| feeds.feeds.is_empty()).await;
    assert!(feeds.shares.contains("bob"), "it can be watched again");
    showing.abort();

    // A screen larger than the most there may be, on which nothing changes after the first picture.
    let quality = ShareQuality {
        height: 720,
        frame_rate: 15,
        is_document: true,
    };
    device.say(&Command::StartShare { quality });
    device
        .hears("the share", |event, _| {
            matches!(event, Event::Share { is_on: true, .. }).then_some(())
        })
        .await;
    let screen = Size {
        width: 2560,
        height: 1440,
    };
    let command = Command::Frame {
        from: Lens::Screen,
        size: screen,
        pixels: Pixels::Bgra,
    };
    device.give(&command, &[255, 0, 0, 255].repeat(2560 * 1440));
    let (_, publication) = bob.track(TrackSource::Screenshare).await;
    let track = publication.track().unwrap();
    let RemoteTrack::Video(track) = track else {
        panic!("not a picture");
    };
    let mut pictures = NativeVideoStream::new(track.rtc_track());
    let mut largest = 0;
    let whole = async {
        while let Some(frame) = pictures.next().await {
            largest = largest.max(frame.buffer.width());
            if largest == 1280 {
                return;
            }
        }
    };
    let arrived = timeout(SOON, whole).await;
    assert!(arrived.is_ok() && largest == 1280, "{largest}");
    let sending = device.hears("what goes out", |event, _| match event {
        Event::Sending(sending) if sending.size.is_some() => Some(*sending),
        _ => None,
    });
    let sending = sending.await;
    assert!(sending.bits_per_second < 3_000_000, "{sending:?}");
    // A screen stands still most of the time, and goes out all the same.
    for _ in 0..4 {
        let next = device.hears("what goes out", |event, _| match event {
            Event::Sending(sending) => Some(*sending),
            _ => None,
        });
        let next = next.await;
        assert!(next.size.is_some() && next.frame_rate > 0, "{next:?}");
    }

    // With its sound, which is not cut like speech, and has two sides.
    device.say(&Command::SetShareSound { on: true });
    let playing = device.plays();
    let (sound, _) = bob.track(TrackSource::ScreenshareAudio).await;
    let heard = async { while sides(&sound).await[0] < 10_000 {} };
    timeout(SOON, heard).await.expect("bob hears it");
    let [left, right] = sides(&sound).await;
    assert!(
        left > 10_000 && right < left / 10,
        "the tone is on the left alone: {left} {right}"
    );

    // Everybody picks a version, so there is a small one too. The whole one goes on as it was.
    device.say(&Command::SplitShareSound(true));
    let (small, publication) = bob.track(TrackSource::ScreenshareAudio).await;
    let heard = async { while loudness(&small).await < 5_000 {} };
    timeout(SOON, heard).await.expect("bob hears the small one");
    let [left, right] = sides(&small).await;
    assert!(left.abs_diff(right) < 500, "it has one channel: {left} {right}");
    let [left, right] = sides(&sound).await;
    assert!(left > 10_000 && right < left / 10, "{left} {right}");

    // Somebody came who would hear both.
    device.say(&Command::SplitShareSound(false));
    let gone = async {
        loop {
            if let Some(RoomEvent::TrackUnpublished { publication: gone, .. }) = bob.events.recv().await {
                return gone.sid();
            }
        }
    };
    let gone = timeout(SOON, gone).await.expect("the small one ends");
    assert_eq!(gone, publication.sid());
    assert!(sides(&sound).await[0] > 10_000, "the whole one does not");
    playing.abort();

    device.say(&Command::StopShare);
    let mut gone = BTreeSet::new();
    let ending = async {
        while gone.len() < 2 {
            if let Some(RoomEvent::TrackUnpublished { publication, .. }) = bob.events.recv().await {
                gone.insert(format!("{:?}", publication.source()));
            }
        }
    };
    timeout(SOON, ending).await.expect("bob sees that both ended");
}

#[tokio::test(flavor = "multi_thread")]
async fn what_is_not_encrypted_is_neither_heard_nor_seen() {
    let Some(server) = MediaServer::start() else {
        return;
    };
    let mut device = Device::start();
    device.say(&Command::Join(join(&server, "alice")));
    device
        .hears("the call", |event, _| matches!(event, Event::Joined).then_some(()))
        .await;

    // Encrypted with the key of an epoch that this device has not heard of yet.
    let late = Other::join(&server, "late", Some(6)).await;
    let filming = late.sends(TrackSource::Camera, 90).await;
    device
        .feeds("a camera", |feeds| {
            feeds.feeds.iter().any(|feed| feed.member.as_deref() == Some("late"))
        })
        .await;
    let feed = 100;
    device.draws(feed, Some((640, 360)));
    let feeds = device
        .feeds("one that cannot be read", |feeds| {
            feeds.untrusted_cameras.contains("late")
        })
        .await;
    assert!(feeds.feeds.is_empty());
    filming.abort();
    late.room.close().await.unwrap();
    device
        .hears("everybody encrypted again", |event, _| {
            matches!(event, Event::Encryption(Encryption::Active)).then_some(())
        })
        .await;

    // Somebody whom the group's key is unknown to altogether.
    let eve = Other::join(&server, "eve", None).await;
    let sound = NativeAudioSource::new(AudioSourceOptions::default(), 48_000, 1, 100);
    let voice = LocalAudioTrack::create_audio_track("voice", RtcAudioSource::Native(sound));
    let options = TrackPublishOptions {
        source: TrackSource::Microphone,
        ..Default::default()
    };
    eve.publishes(LocalTrack::Audio(voice), options).await;
    let filming = eve.sends(TrackSource::Camera, 90).await;
    device
        .hears("the warning", |event, _| {
            matches!(event, Event::Encryption(Encryption::Degraded)).then_some(())
        })
        .await;
    let feeds = device
        .feeds("eve's camera", |feeds| feeds.untrusted_cameras.contains("eve"))
        .await;
    assert!(feeds.feeds.is_empty(), "it is never offered to be drawn");
    filming.abort();
}

/// A line that carries little, and loses some of that, for what goes to the media server or comes from it.
struct ShortLine;

impl ShortLine {
    fn on(port: u16, side: &str) -> Self {
        let line = Self;
        line.tc(&[
            "qdisc", "add", "dev", "lo", "root", "handle", "1:", "prio", "bands", "4",
        ]);
        let about = "rate 300kbit delay 50ms 25ms loss 5% limit 60";
        line.tc(
            &["qdisc", "add", "dev", "lo", "parent", "1:4", "handle", "40:", "netem"]
                .map(Into::into)
                .into_iter()
                .chain(about.split(' '))
                .collect::<Vec<_>>(),
        );
        let port = port.to_string();
        line.tc(&[
            "filter", "add", "dev", "lo", "parent", "1:", "protocol", "ip", "u32", "match", "ip", "protocol", "17",
            "0xff", "match", "ip", side, &port, "0xffff", "flowid", "1:4",
        ]);
        line
    }

    fn tc(&self, arguments: &[&str]) {
        let done = std::process::Command::new("sudo").arg("tc").args(arguments).status();
        assert!(done.expect("tc runs").success(), "{arguments:?}");
    }
}

impl Drop for ShortLine {
    fn drop(&mut self) {
        let _ = std::process::Command::new("sudo")
            .args(["tc", "qdisc", "del", "dev", "lo", "root"])
            .status();
    }
}

/// How much of a share's sound was made up in each second, going by what the engine writes to the log, and what it did
/// about it.
async fn watched_for(viewer: &mut Device, seconds: u64) -> (Vec<f64>, Vec<String>) {
    let (mut made_up, mut done) = (Vec::new(), Vec::new());
    let _ = timeout(Duration::from_secs(seconds), async {
        while let Some((event, _)) = viewer.events.recv().await {
            let Event::Log { line, .. } = event else {
                continue;
            };
            if let Some(rest) = line.strip_prefix("of a share's sound ") {
                made_up.push(rest.split('%').next().unwrap().parse().unwrap());
            } else if line.contains("the sound of a share is taken") {
                done.push(line);
            }
        }
    })
    .await;
    (made_up, done)
}

/// Only where `RAINDROP_SHORT_LINE` is set, as it changes the network of the whole computer.
#[tokio::test(flavor = "multi_thread")]
async fn a_shares_sound_goes_on_when_a_connection_is_short() {
    if std::env::var_os("RAINDROP_SHORT_LINE").is_none() {
        eprintln!("skipped: the network is not to be changed");
        return;
    }
    let server = MediaServer::start().expect("livekit-server");
    let mut sharer = Device::start();
    sharer.say(&Command::Join(join(&server, "alice")));
    sharer
        .hears("the call", |event, _| matches!(event, Event::Joined).then_some(()))
        .await;
    let size = Size {
        width: 1280,
        height: 720,
    };
    let filming = sharer.films(Lens::Screen, size, [30, 60, 90, 255]);
    let playing = sharer.plays();
    sharer.say(&Command::StartShare {
        quality: ShareQuality {
            height: 720,
            frame_rate: 30,
            is_document: false,
        },
    });
    sharer.say(&Command::SetShareSound { on: true });
    sharer.say(&Command::SplitShareSound(true));

    let mut viewer = Device::start();
    let mut watching = join(&server, "bob");
    watching.seeing.watched_shares = BTreeMap::from([("alice".into(), Version::Automatic)]);
    viewer.say(&Command::Join(watching));
    let feeds = viewer.feeds("the share", |feeds| !feeds.feeds.is_empty()).await;
    viewer.draws(feeds.feeds[0].id, Some((1280, 720)));

    let mean = |made_up: &[f64]| made_up.iter().sum::<f64>() / made_up.len().max(1) as f64;
    let (made_up, done) = watched_for(&mut viewer, 8).await;
    println!("on a good line: {made_up:?} {done:?}");
    assert!(made_up.len() > 3 && mean(&made_up) < 1. && done.is_empty());

    for side in ["sport", "dport"] {
        let line = ShortLine::on(server.media_port(), side);
        let (made_up, done) = watched_for(&mut viewer, 15).await;
        println!("{side} gets short: {made_up:?} {done:?}");
        let (made_up, done) = watched_for(&mut viewer, 15).await;
        println!("{side} is short: {made_up:?} {done:?}");
        assert!(made_up.len() > 8, "the sound goes on");
        assert!(mean(&made_up) < 1., "it has adapted: {}", mean(&made_up));
        drop(line);
        let (made_up, done) = watched_for(&mut viewer, 45).await;
        println!("{side} is good again: {made_up:?} {done:?}");
        assert!(mean(&made_up[made_up.len() - 10..]) < 1.);
    }
    filming.abort();
    playing.abort();
}
