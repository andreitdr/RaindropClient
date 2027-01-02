//! Calls between two people, each with an app of their own, over a real server and a real media server. No sound device
//! is opened: both send a tone.

use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};

use raindrop_core::{
    channels::ChannelKind,
    error::ApiError,
    voice::{
        Call, Canvas, Ended, JoinError, ShareWanted, Status, Warning,
        capture::{
            CameraDevice, CameraWanted, Capture, Film, ScreenSource, ScreenStarted, ScreenWanted, ScreensError,
            ShareSound,
        },
        members::MemberMedia,
        roster::Participant,
    },
};
use raindrop_media_api::{Encryption, Lens, Pixels, Size};
use raindrop_testing::MediaServer;
use tokio::task::JoinHandle;

use super::*;

/// A server with calls, and what carries them.
fn servers(settings: &[(&str, &str)]) -> Option<(RaindropServer, MediaServer)> {
    let Some(media) = MediaServer::start() else {
        eprintln!("skipped: livekit-server is not installed");
        return None;
    };
    let voice = media.settings();
    let all: Vec<_> = voice
        .iter()
        .map(|(name, value)| (*name, value.as_str()))
        .chain(settings.iter().copied())
        .collect();
    Some((RaindropServer::start(&all)?, media))
}

/// The one window whose sound can be had.
const WITH_SOUND: &str = "8";

/// The one window that is closed soon after it is shared.
const CLOSES_SOON: &str = "9";

/// Cameras and screens that are blue all over.
#[derive(Default)]
pub struct Painted {
    camera: Mutex<Option<JoinHandle<()>>>,
    screen: Mutex<Option<JoinHandle<()>>>,
    /// Whether what is shared now has a sound.
    can_be_heard: AtomicBool,
}

fn paint(size: Size, frame_rate: u32, film: Film) -> Option<JoinHandle<()>> {
    let picture = [0, 0, 255, 255].repeat((size.width * size.height) as usize);
    Some(tokio::spawn(async move {
        let mut ticks = tokio::time::interval(Duration::from_secs(1) / frame_rate);
        loop {
            ticks.tick().await;
            film.take(size, Pixels::Rgba, &picture);
        }
    }))
}

fn stop(painting: &Mutex<Option<JoinHandle<()>>>) {
    if let Some(painting) = painting.lock().take() {
        painting.abort();
    }
}

#[async_trait]
impl Capture for Painted {
    async fn cameras(&self) -> Vec<CameraDevice> {
        Vec::new()
    }

    async fn start_camera(&self, wanted: CameraWanted, film: Film) -> Result<(), String> {
        *self.camera.lock() = paint(wanted.size, wanted.frame_rate, film);
        Ok(())
    }

    async fn stop_camera(&self) {
        stop(&self.camera);
    }

    async fn screens(&self) -> Result<Vec<ScreenSource>, ScreensError> {
        Ok(Vec::new())
    }

    async fn prepare_screen(&self, _: Option<&str>, _: bool) -> Result<bool, String> {
        Ok(true)
    }

    async fn start_screen(&self, wanted: ScreenWanted, film: Film) -> Result<ScreenStarted, String> {
        let screen = Size {
            width: 2560,
            height: 1440,
        };
        if wanted.id.as_deref() == Some(CLOSES_SOON) {
            // The system says so on a thread of its own.
            std::thread::spawn(move || {
                std::thread::sleep(Duration::from_millis(200));
                film.ended();
            });
            return Ok(ScreenStarted::default());
        }
        *self.screen.lock() = paint(screen, wanted.frame_rate, film);
        let can = wanted.id.as_deref() == Some(WITH_SOUND);
        self.can_be_heard.store(can, Ordering::Relaxed);
        Ok(ScreenStarted {
            has_sound: wanted.sound.is_some() && can,
            no_sound: None,
        })
    }

    async fn set_screen_sound(&self, sound: Option<ShareSound>) -> bool {
        sound.is_some() && self.can_be_heard.load(Ordering::Relaxed)
    }

    async fn stop_screen(&self) {
        stop(&self.screen);
    }

    async fn begin_sound(&self, _: bool) -> bool {
        true
    }

    fn set_loud(&self, _: bool) {}

    fn end_sound(&self) {}
}

/// Somebody on a server where there are calls.
struct Caller {
    device: Device,
    open: Arc<OpenServer>,
    server: String,
}

impl Caller {
    async fn new(server: &RaindropServer, username: &str) -> Self {
        let device = Device::first();
        let id = device.add(server, "Home", username).await;
        let open = device.ready(&id).await;
        Self {
            device,
            open,
            server: id,
        }
    }

    async fn makes_a_channel(&self, name: &str) -> String {
        let channels = self.open.channels();
        channels.create(name, ChannelKind::Voice).await.unwrap()
    }

    async fn joins(&self, channel: &str) {
        self.device.app.calls.join(&self.server, channel).await.unwrap();
    }

    fn id(&self) -> &str {
        &self.open.session.user.user_id
    }

    /// Waits until the call is so.
    async fn has(&self, is_so: impl Fn(&Call) -> bool) -> Call {
        let watched = self.device.app.calls.watch();
        let mut waiting = watched.clone();
        if let Ok(Ok(call)) = timeout(SOON, waiting.wait_for(|call| call.as_ref().is_some_and(&is_so))).await {
            return call.clone().expect("it was just there");
        }
        panic!("waited in vain, and the call is {:#?}", watched.borrow());
    }

    /// Waits until both are heard at once.
    async fn hears(&self, other: &Self) {
        self.has(|call| [self.id(), other.id()].iter().all(|id| call.speaking.contains(*id)))
            .await;
    }

    async fn is_out(&self) {
        until(self.device.app.calls.watch(), |call| call.is_none().then_some(())).await;
    }

    /// Waits until the server says so of `user`.
    async fn sees(&self, user: &str, is_so: impl Fn(Option<&Participant>) -> bool) {
        until(self.open.calls().watch(), |roster| {
            let participants = &roster.ready()?.participants;
            is_so(participants.iter().find(|participant| participant.user == user)).then_some(())
        })
        .await;
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn two_people_talk() {
    let Some((server, _media)) = servers(&[]) else {
        return;
    };
    let (ana, bob) = (Caller::new(&server, "ana").await, Caller::new(&server, "bob").await);
    let lounge = ana.makes_a_channel("lounge").await;
    ana.joins(&lounge).await;
    let call = ana.has(|call| call.status == Status::Connected).await;
    assert!(call.connected_at.is_some() && call.camera.is_offered && call.share.is_offered);
    assert_eq!(call.encryption, Encryption::Active);
    bob.joins(&lounge).await;

    // Both hear the other, who has the same key.
    for (caller, other) in [(&ana, &bob), (&bob, &ana)] {
        caller.hears(other).await;
        let call = caller.has(|_| true).await;
        assert_eq!((call.encryption, call.warning), (Encryption::Active, None));
    }
    ana.device.app.shared.voice.change(|voice| voice.toggle_mute()).unwrap();
    bob.has(|call| !call.speaking.contains(ana.id())).await;
    bob.sees(ana.id(), |ana| ana.is_some_and(|ana| ana.is_muted && !ana.is_deafened))
        .await;
    ana.device
        .app
        .shared
        .voice
        .change(|voice| voice.toggle_deafen())
        .unwrap();
    bob.sees(ana.id(), |ana| ana.is_some_and(|ana| ana.is_deafened)).await;
    ana.device.app.shared.voice.change(|voice| voice.toggle_mute()).unwrap();
    bob.hears(&ana).await;

    // The call goes on with other keys.
    let groups = ana.open.groups().borrow().clone().unwrap();
    groups.rotate(&lounge).await.unwrap();
    tokio::time::sleep(Duration::from_secs(1)).await;
    ana.hears(&bob).await;
    bob.hears(&ana).await;
    assert_eq!(ana.has(|_| true).await.encryption, Encryption::Active);

    // A moderator, for everybody. The owner is the first who came.
    raindrop_core::voice::mute_for_everyone(&ana.open, bob.id(), true)
        .await
        .unwrap();
    bob.has(|call| call.is_server_muted).await;
    ana.has(|call| !call.speaking.contains(bob.id())).await;
    raindrop_core::voice::mute_for_everyone(&ana.open, bob.id(), false)
        .await
        .unwrap();
    ana.hears(&bob).await;

    // One call at a time.
    let office = ana.makes_a_channel("office").await;
    bob.joins(&office).await;
    ana.sees(bob.id(), |bob| bob.is_some_and(|bob| bob.channel == office))
        .await;
    bob.device.app.calls.leave().await;
    assert!(bob.device.app.calls.watch().borrow().is_none());
    ana.sees(bob.id(), |bob| bob.is_none()).await;

    // So does whoever leaves the server for good.
    bob.joins(&office).await;
    bob.device.app.leave(&bob.open.session, false).await.unwrap();
    assert!(bob.device.app.calls.watch().borrow().is_none());
    ana.sees(bob.id(), |bob| bob.is_none()).await;

    // Whoever is in a call on a server that is taken off this device hangs up.
    let mut ended = ana.device.app.calls.ended();
    ana.device.app.remove(&ana.server, Removal::Here).await.unwrap();
    ana.is_out().await;
    assert!(ended.try_recv().is_err(), "they know that they did");
}

#[tokio::test(flavor = "multi_thread")]
async fn a_call_is_joined_again_when_the_network_drops_it() {
    let Some((server, mut media)) = servers(&[]) else {
        return;
    };
    let (ana, bob) = (Caller::new(&server, "ana").await, Caller::new(&server, "bob").await);
    let lounge = ana.makes_a_channel("lounge").await;
    ana.joins(&lounge).await;
    bob.joins(&lounge).await;
    ana.hears(&bob).await;
    let since = ana.has(|_| true).await.connected_at;

    media.stop();
    for caller in [&ana, &bob] {
        caller.has(|call| call.status == Status::Reconnecting).await;
    }
    media.start_again();
    for (caller, other) in [(&ana, &bob), (&bob, &ana)] {
        let call = caller.has(|call| call.status == Status::Connected).await;
        assert_eq!(call.encryption, Encryption::Active);
        caller.hears(other).await;
    }
    assert_eq!(ana.has(|_| true).await.connected_at, since, "it is the same call");
}

#[tokio::test(flavor = "multi_thread")]
async fn a_call_that_does_not_come_back_is_given_up() {
    let Some((server, mut media)) = servers(&[]) else {
        return;
    };
    let ana = Caller::new(&server, "ana").await;
    let lounge = ana.makes_a_channel("lounge").await;
    ana.joins(&lounge).await;
    ana.has(|call| call.status == Status::Connected).await;
    let mut ended = ana.device.app.calls.ended();
    media.stop();
    ana.has(|call| call.status == Status::Reconnecting).await;
    let ended = timeout(Duration::from_secs(90), ended.recv()).await;
    assert_eq!(ended.expect("it is given up").unwrap(), Ended::Lost);
    ana.is_out().await;
}

/// The last picture's size and middle, and how high the highest was.
#[derive(Default)]
struct Seen {
    last: watch::Sender<Option<(Size, [u8; 4])>>,
    highest: AtomicU32,
}

impl Canvas for Seen {
    fn draw(&self, size: Size, _: u16, bytes: &[u8]) {
        let middle = (size.height / 2 * size.width + size.width / 2) as usize * 4;
        self.highest.fetch_max(size.height, Ordering::Relaxed);
        self.last
            .send_replace(Some((size, bytes[middle..][..4].try_into().unwrap())));
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn a_camera_and_a_share_reach_whoever_looks() {
    let Some((server, _media)) = servers(&[("voice.maximumScreenShareHeight", "720")]) else {
        return;
    };
    let (ana, bob) = (Caller::new(&server, "ana").await, Caller::new(&server, "bob").await);
    let lounge = ana.makes_a_channel("lounge").await;
    ana.joins(&lounge).await;
    bob.joins(&lounge).await;
    let (calls, theirs) = (&ana.device.app.calls, &bob.device.app.calls);

    calls.start_camera().await;
    let call = ana.has(|call| call.camera.is_on && !call.camera.is_busy).await;
    assert_eq!(call.warning, None);
    let own = call.feed(None, Lens::Camera).expect("the person sees themself").id;
    let canvas = Arc::<Seen>::default();
    let _own = calls.draw(own, Size { width: 96, height: 54 }, canvas.clone());
    until(canvas.last.subscribe(), Clone::clone).await;
    bob.sees(ana.id(), |ana| ana.is_some_and(|ana| ana.has_camera)).await;
    let feed = bob.has(|call| call.feed(Some(ana.id()), Lens::Camera).is_some()).await;
    let feed = feed.feed(Some(ana.id()), Lens::Camera).unwrap().id;
    let canvas = Arc::<Seen>::default();
    let drawing = theirs.draw(
        feed,
        Size {
            width: 320,
            height: 180,
        },
        canvas.clone(),
    );
    let (_, pixel) = until(canvas.last.subscribe(), Clone::clone).await;
    assert!(pixel[2] > 150 && pixel[0] < 90, "{pixel:?}");
    drop(drawing);

    // Bob would rather not see it. Nobody is told.
    let members = &bob.device.app.shared.members;
    let hidden = MemberMedia {
        video_hidden: true,
        ..Default::default()
    };
    members.set(&bob.server, ana.id(), hidden).unwrap();
    bob.has(|call| call.feed(Some(ana.id()), Lens::Camera).is_none()).await;
    members.set(&bob.server, ana.id(), MemberMedia::default()).unwrap();
    bob.has(|call| call.feed(Some(ana.id()), Lens::Camera).is_some()).await;
    calls.stop_camera().await;
    bob.sees(ana.id(), |ana| ana.is_some_and(|ana| !ana.has_camera)).await;
    bob.has(|call| call.feeds.feeds.is_empty()).await;

    // A window that is closed ends its share by itself.
    let window = |id: &str| ShareWanted {
        id: Some(id.into()),
        name: "Notes".into(),
        is_window: true,
        sound: Ok(ShareSound::Window),
        with_sound: true,
    };
    calls.share(window(CLOSES_SOON)).await;
    ana.has(|call| !call.share.is_on && !call.share.is_busy && call.warning == Some(Warning::WindowClosed))
        .await;
    bob.sees(ana.id(), |ana| ana.is_some_and(|ana| ana.share.is_none()))
        .await;

    // One whose sound this device cannot take. The server's owner allows no more than 720p.
    calls.share(window("7")).await;
    let call = ana.has(|call| call.share.is_on && !call.share.is_busy).await;
    let shared = call.shared.unwrap();
    assert!(shared.is_window && !shared.has_sound && shared.name == "Notes");
    assert!(call.warning.is_some(), "the person is told that nobody hears it");
    bob.sees(ana.id(), |ana| {
        ana.is_some_and(|ana| ana.share.is_some_and(|share| share.is_window && !share.has_sound))
    })
    .await;
    let call = bob.has(|call| call.feeds.shares.contains(ana.id())).await;
    assert!(call.feeds.feeds.is_empty(), "nobody receives what they do not watch");
    theirs.watch_share(ana.id(), Some(Default::default()));
    let call = bob.has(|call| call.feed(Some(ana.id()), Lens::Screen).is_some()).await;
    let feed = call.feed(Some(ana.id()), Lens::Screen).unwrap().id;
    let canvas = Arc::<Seen>::default();
    let _drawing = theirs.draw(
        feed,
        Size {
            width: 1920,
            height: 1080,
        },
        canvas.clone(),
    );
    // A computer that is busy with other tests sends the smaller versions first.
    let mut seen = canvas.last.subscribe();
    let is_full = |seen: &Option<(Size, [u8; 4])>| seen.is_some_and(|(size, _)| size.height == 720);
    let in_time = timeout(4 * SOON, seen.wait_for(is_full)).await;
    in_time.expect("the largest version comes").expect("it is drawn");
    assert_eq!(
        canvas.highest.load(Ordering::Relaxed),
        720,
        "no version is better than allowed"
    );
    until(calls.sending(), |sending| {
        sending.filter(|sending| sending.size.is_some())
    })
    .await;

    // Whoever leaves takes their share along, and a later one is offered again.
    calls.leave().await;
    bob.has(|call| call.watching.is_empty() && call.feeds.shares.is_empty())
        .await;
}

#[tokio::test(flavor = "multi_thread")]
async fn what_is_turned_off_and_on_again_at_once_stays_on() {
    let Some((server, _media)) = servers(&[]) else {
        return;
    };
    let (ana, bob) = (Caller::new(&server, "ana").await, Caller::new(&server, "bob").await);
    let lounge = ana.makes_a_channel("lounge").await;
    ana.joins(&lounge).await;
    bob.joins(&lounge).await;
    let calls = &ana.device.app.calls;
    let window = || ShareWanted {
        id: Some(WITH_SOUND.into()),
        name: "Film".into(),
        is_window: true,
        sound: Ok(ShareSound::Window),
        with_sound: true,
    };
    // One after the other: the media server mixes the two up when both change before the first picture is there.
    let camera = |call: &Call| call.feed(Some(ana.id()), Lens::Camera).map(|feed| feed.id);
    let mut before = None;
    calls.start_camera().await;
    for _ in 0..5 {
        let is_new = |call: &Call| camera(call).is_some_and(|feed| Some(feed) != before);
        before = camera(&bob.has(is_new).await);
        calls.stop_camera().await;
        calls.start_camera().await;
    }
    calls.share(window()).await;
    for _ in 0..5 {
        // Nobody is quicker than this, and its sound follows the share only then.
        tokio::time::sleep(Duration::from_millis(400)).await;
        calls.stop_sharing().await;
        calls.share(window()).await;
    }
    // Whatever was still on its way has come by then.
    tokio::time::sleep(Duration::from_secs(1)).await;
    let call = ana.has(|_| true).await;
    assert!(call.camera.is_on && call.share.is_on && call.shared.is_some_and(|shared| shared.has_sound));
    assert_eq!(call.warning, None);
    bob.has(|call| camera(call).is_some() && call.feeds.shares.contains(ana.id()))
        .await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_windows_sound_ends_when_nobody_may_hear_the_sharer() {
    let Some((server, _media)) = servers(&[]) else {
        return;
    };
    let (ana, bob) = (Caller::new(&server, "ana").await, Caller::new(&server, "bob").await);
    let lounge = ana.makes_a_channel("lounge").await;
    ana.joins(&lounge).await;
    bob.joins(&lounge).await;
    let window = ShareWanted {
        id: Some(WITH_SOUND.into()),
        name: "Film".into(),
        is_window: true,
        sound: Ok(ShareSound::Window),
        with_sound: true,
    };
    bob.device.app.calls.share(window).await;
    let has_sound = |call: &Call, wanted: bool| call.shared.as_ref().is_some_and(|shared| shared.has_sound == wanted);
    let call = bob.has(|call| has_sound(call, true) && !call.share.is_busy).await;
    assert_eq!(call.warning, None);
    let shares = |wanted: bool| {
        move |bob: Option<&Participant>| bob.is_some_and(|bob| bob.share.is_some_and(|share| share.has_sound == wanted))
    };
    ana.sees(bob.id(), shares(true)).await;

    raindrop_core::voice::mute_for_everyone(&ana.open, bob.id(), true)
        .await
        .unwrap();
    let call = bob.has(|call| has_sound(call, false)).await;
    assert!(call.share.is_on, "the picture goes on");
    assert_eq!(call.warning, Some(Warning::SoundNotAllowed));
    ana.sees(bob.id(), shares(false)).await;
    bob.device.app.calls.dismiss_warning();
    assert_eq!(bob.has(|_| true).await.warning, None);
}

#[tokio::test(flavor = "multi_thread")]
async fn a_screens_sound_is_switched_while_its_picture_goes_on() {
    let Some((server, _media)) = servers(&[]) else {
        return;
    };
    let (ana, bob) = (Caller::new(&server, "ana").await, Caller::new(&server, "bob").await);
    let lounge = ana.makes_a_channel("lounge").await;
    ana.joins(&lounge).await;
    bob.joins(&lounge).await;
    let calls = &ana.device.app.calls;
    assert!(ana.has(|_| true).await.takes_screen_sound);
    let screen = |id: &str, with_sound| ShareWanted {
        id: Some(id.into()),
        name: "Screen 1".into(),
        is_window: false,
        sound: Ok(ShareSound::Everything),
        with_sound,
    };
    let has_sound = |call: &Call, wanted: bool| {
        !call.share.is_busy && call.shared.as_ref().is_some_and(|shared| shared.has_sound == wanted)
    };
    let shares = |wanted: bool| {
        move |ana: Option<&Participant>| {
            ana.and_then(|ana| ana.share)
                .is_some_and(|share| !share.is_window && share.has_sound == wanted)
        }
    };
    calls.share(screen(WITH_SOUND, true)).await;
    bob.sees(ana.id(), shares(true)).await;
    bob.device.app.calls.watch_share(ana.id(), Some(Default::default()));
    let feed = bob.has(|call| call.feed(Some(ana.id()), Lens::Screen).is_some()).await;
    let feed = feed.feed(Some(ana.id()), Lens::Screen).unwrap().id;
    for wanted in [false, true, false, true] {
        calls.set_share_sound(wanted).await;
        let call = ana.has(|call| has_sound(call, wanted)).await;
        assert!(call.share.is_on && call.warning.is_none(), "{:?}", call.warning);
        bob.sees(ana.id(), shares(wanted)).await;
    }
    let call = bob.has(|call| call.feed(Some(ana.id()), Lens::Screen).is_some()).await;
    let still = call.feed(Some(ana.id()), Lens::Screen).unwrap().id;
    assert_eq!(still, feed, "the picture never stopped");

    // One that begins without, whose sound then does not come. The person is told, and nobody thinks that there is any.
    calls.stop_sharing().await;
    calls.share(screen("1", false)).await;
    bob.sees(ana.id(), shares(false)).await;
    calls.set_share_sound(true).await;
    let call = ana.has(|call| has_sound(call, false)).await;
    assert!(call.share.is_on);
    assert_eq!(call.warning, Some(Warning::SoundNotCaptured));
    bob.sees(ana.id(), shares(false)).await;

    // Nobody who may not be heard can turn it on.
    raindrop_core::voice::mute_for_everyone(&ana.open, ana.id(), true)
        .await
        .unwrap();
    ana.has(|call| call.is_server_muted).await;
    calls.share(screen(WITH_SOUND, false)).await;
    calls.set_share_sound(true).await;
    let call = ana.has(|call| has_sound(call, false)).await;
    assert!(
        call.share.is_on && matches!(call.warning, Some(Warning::Refused(_))),
        "{:?}",
        call.warning
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn what_the_server_refuses_is_said_and_the_call_goes_on() {
    let Some((server, _media)) = servers(&[
        ("voice.maximumCameraPublishers", "1"),
        ("voice.maximumParticipants", "2"),
    ]) else {
        return;
    };
    let (ana, bob) = (Caller::new(&server, "ana").await, Caller::new(&server, "bob").await);
    let lounge = ana.makes_a_channel("lounge").await;
    ana.joins(&lounge).await;
    bob.joins(&lounge).await;
    ana.device.app.calls.start_camera().await;
    ana.has(|call| call.camera.is_on).await;
    bob.device.app.calls.start_camera().await;
    let call = bob.has(|call| call.warning.is_some()).await;
    assert!(!call.camera.is_on && !call.camera.is_busy && call.status == Status::Connected);
    // What was refused is not asked for again by a mute.
    bob.device.app.shared.voice.change(|voice| voice.toggle_mute()).unwrap();
    ana.sees(bob.id(), |bob| bob.is_some_and(|bob| bob.is_muted && !bob.has_camera))
        .await;

    let late = Caller::new(&server, "late").await;
    let refused = late.device.app.calls.join(&late.server, &lounge).await;
    assert!(
        matches!(&refused, Err(JoinError::Refused(ApiError { code, .. })) if code == "channel_full"),
        "{refused:?}"
    );
    assert!(late.device.app.calls.watch().borrow().is_none());

    // The channel goes, and the call with it.
    let mut ended = bob.device.app.calls.ended();
    ana.open.channels().delete(&lounge).await.unwrap();
    bob.is_out().await;
    assert_eq!(ended.recv().await.unwrap(), Ended::ChannelDeleted);
    ana.is_out().await;
}
