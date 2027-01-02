//! The one call that this device may be in, and what the person does in it.

use std::{
    collections::HashMap,
    future::Future,
    sync::{
        Arc, Weak,
        atomic::{AtomicU64, Ordering::Relaxed},
    },
    time::{Duration, SystemTime},
};

use parking_lot::Mutex;
use raindrop_media_api::{
    Command, Device, EffectState, Event as Said, FeedId, Hearing, Lens, Pixels, Seeing, Sending, ShareQuality, Size,
    Version,
};
use raindrop_proto::v1::MuteVoiceMemberRequest;
use tokio::{
    sync::{broadcast, mpsc, watch},
    time::{sleep, timeout},
};

use super::{
    cameras::Cameras,
    capture::{CameraDevice, Capture, NoCapture, NoSound, Program, ScreenSource, ScreensError},
    engine::{Engine, EngineError, Engines, MediaEngines},
    engine_capture::EngineCapture,
    leg::{self, End, Followed, Leg, ShareWanted},
    members::{Members, key},
    pictures::{Canvas, Drawing, Pictures},
    quality::{Ceiling, Quality},
    settings::{CameraSettings, Voice, VoiceSettings},
    state::{Call, Ended, JoinError, Place, Status},
    tab::{Browsers, NoBrowsers, WithTabs},
};
use crate::{
    error::ApiResult,
    servers::{OpenServer, Server, Shared},
    storage::Preferences,
    tasks::Tasks,
};

/// How long to wait before each try to put a call back that the network took: long enough for a tunnel in all, and
/// not so long that somebody goes on talking to nobody.
const TRIES: [Duration; 5] = [
    Duration::from_secs(1),
    Duration::from_secs(3),
    Duration::from_secs(6),
    Duration::from_secs(10),
    Duration::from_secs(10),
];

/// How long the engine may take to say which sound devices there are.
const TO_LIST: Duration = Duration::from_secs(5);

/// What calls need of the program and its system.
pub struct CallHost {
    pub engines: Arc<dyn Engines>,
    /// `None` where the engine takes the pictures itself: on Windows and Linux.
    pub capture: Option<Arc<dyn Capture>>,
    /// Whose tabs can be shared.
    pub browsers: Arc<dyn Browsers>,
    /// How the app draws pictures.
    pub pixels: Pixels,
    /// The most that this device can share at.
    pub ceiling: Ceiling,
    /// For tests: no sound device is opened.
    pub is_silent: bool,
}

type Servers = watch::Receiver<HashMap<String, Arc<Server>>>;

impl CallHost {
    /// Of a program that nobody looks at, listens to or speaks into: others hear a steady tone.
    pub fn silent() -> Self {
        Self {
            engines: Arc::new(MediaEngines),
            capture: Some(Arc::new(NoCapture)),
            browsers: Arc::new(NoBrowsers),
            pixels: Pixels::Rgba,
            ceiling: Ceiling::NONE,
            is_silent: true,
        }
    }
}

/// Everything goes on until this is dropped.
pub struct Calls(Arc<Inner>);

pub(super) struct Inner {
    servers: Servers,
    pub preferences: Arc<Preferences>,
    pub voice: Voice,
    members: Members,
    engines: Arc<dyn Engines>,
    /// Started for the first call, or preview, and kept from then on: starting another would be slow, and in LiveKit
    /// also a way to lose all sound.
    engine: Mutex<Option<Arc<dyn Engine>>>,
    pub capture: Arc<dyn Capture>,
    /// The same, where that is the engine, which has to be listened to.
    engine_capture: Option<Arc<EngineCapture>>,
    pub cameras: Cameras,
    pictures: Arc<Pictures>,
    ceiling: Ceiling,
    pub is_silent: bool,
    /// Whoever hears what the engine says of the call.
    listener: Mutex<Option<mpsc::UnboundedSender<Said>>>,
    devices: watch::Sender<Option<(Vec<Device>, Vec<Device>)>>,
    effects: watch::Sender<HashMap<Lens, EffectState>>,
    current: Mutex<Option<Current>>,
    next: AtomicU64,
    state: watch::Sender<Option<Call>>,
    /// Apart from the state, as it changes every two seconds.
    pub sending: watch::Sender<Option<Sending>>,
    ended: broadcast::Sender<Ended>,
    pub tasks: Tasks,
}

struct Current {
    call: Arc<Ongoing>,
    /// `None` while it is joined, or put back.
    leg: Option<Arc<Leg>>,
}

/// A call from when the person joins it until it is over, however often its connection is lost.
pub(super) struct Ongoing {
    number: u64,
    pub place: Place,
    over: watch::Sender<bool>,
}

impl Ongoing {
    pub async fn is_over(&self) {
        let mut over = self.over.subscribe();
        let _ = over.wait_for(|is_over| *is_over).await;
    }

    pub fn go_on(&self) -> Result<(), JoinError> {
        if *self.over.borrow() {
            Err(JoinError::GivenUp)
        } else {
            Ok(())
        }
    }
}

impl Calls {
    pub(crate) fn new(host: CallHost, shared: &Shared, servers: Servers) -> Self {
        let inner = Arc::new_cyclic(|me: &Weak<Inner>| {
            let (saying, asking, taking) = (me.clone(), me.clone(), me.clone());
            let engine = move || match taking.upgrade() {
                Some(inner) => inner.engine(),
                None => Err(EngineError::NotLoaded("the app is closing".into())),
            };
            let (capture, engine_capture) = match host.capture {
                Some(capture) => (capture, None),
                None => {
                    let capture = Arc::new(EngineCapture::new(engine));
                    (capture.clone() as Arc<dyn Capture>, Some(capture))
                }
            };
            let capture: Arc<dyn Capture> = Arc::new(WithTabs::new(capture, host.browsers));
            Inner {
                servers,
                preferences: shared.preferences.clone(),
                voice: shared.voice.clone(),
                members: shared.members.clone(),
                engines: host.engines,
                engine: Mutex::default(),
                cameras: Cameras::new(capture.clone(), move || asking.upgrade()?.engine().ok()),
                capture,
                engine_capture,
                pictures: Pictures::new(host.pixels, move |command| {
                    if let Some(engine) = saying.upgrade().and_then(|inner| inner.engine.lock().clone()) {
                        engine.say(command, &[]);
                    }
                }),
                ceiling: host.ceiling,
                is_silent: host.is_silent,
                listener: Mutex::default(),
                devices: watch::Sender::default(),
                effects: watch::Sender::default(),
                current: Mutex::default(),
                next: AtomicU64::default(),
                state: watch::Sender::default(),
                sending: watch::Sender::default(),
                ended: broadcast::Sender::new(16),
                tasks: Tasks::default(),
            }
        });
        Self(inner)
    }

    /// `None` as long as there is no call.
    pub fn watch(&self) -> watch::Receiver<Option<Call>> {
        self.0.state.subscribe()
    }

    /// What really goes out of the person's own share. `None` until it was measured.
    pub fn sending(&self) -> watch::Receiver<Option<Sending>> {
        self.0.sending.subscribe()
    }

    /// Why calls ended that the person did not end here.
    pub fn ended(&self) -> broadcast::Receiver<Ended> {
        self.0.ended.subscribe()
    }

    /// Joins the call in `channel`, and leaves any other first.
    pub async fn join(&self, server: &str, channel: &str) -> Result<(), JoinError> {
        let place = Place {
            server: server.to_owned(),
            channel: channel.to_owned(),
        };
        let is_in_it = |call: &Call| call.place == place;
        if self.0.state.borrow().as_ref().is_some_and(is_in_it) {
            return Ok(());
        }
        self.leave().await;
        let call = self.0.begin(place);
        match self.0.connect(&call).await {
            Ok((leg, followed)) => {
                let (inner, call) = (self.0.clone(), call.clone());
                // Not in the call's own tasks, which are stopped with it.
                self.0.tasks.spawn(inner.go_on(call, leg, followed));
                Ok(())
            }
            Err(error) => {
                self.0.settle(&call, None).await;
                Err(error)
            }
        }
    }

    /// Hangs up. Every device is let go of at once, and then the server is told.
    pub async fn leave(&self) {
        let Some(Current { call, leg }) = self.0.current.lock().take() else {
            return;
        };
        call.over.send_replace(true);
        self.0.let_go().await;
        if let Some(leg) = leg {
            leg.leave().await;
        }
    }

    /// Hangs up if the call is on this server.
    pub async fn leave_on(&self, server: &str) {
        let is_there = |call: &Call| call.place.server == server;
        if self.0.state.borrow().as_ref().is_some_and(is_there) {
            self.leave().await;
        }
    }

    /// For when the program ends: a server that cannot be reached does not hold that up.
    pub async fn leave_within(&self, limit: Duration) {
        if timeout(limit, self.leave()).await.is_err() {
            log::warn!("the server may not have heard that the call ended");
        }
    }

    pub fn dismiss_warning(&self) {
        self.0.change_now(|call| call.warning = None);
    }

    pub async fn retry_microphone(&self) {
        if let Some(leg) = self.0.leg() {
            leg.retry_microphone().await;
        }
    }

    pub async fn start_camera(&self) {
        if let Some(leg) = self.0.leg() {
            leg.start_camera().await;
        }
    }

    pub async fn stop_camera(&self) {
        if let Some(leg) = self.0.leg() {
            leg.stop_camera().await;
        }
    }

    /// Remembers what the person chose, and changes a camera that is on to it.
    pub async fn choose_camera(&self, camera: CameraSettings) -> std::io::Result<()> {
        let was = self.0.voice.get().camera;
        self.0.voice.change(|settings| settings.camera = camera)?;
        if let Some(leg) = self.0.leg() {
            leg.change_camera(&was).await;
        }
        Ok(())
    }

    pub async fn cameras(&self) -> Vec<CameraDevice> {
        self.0.capture.cameras().await
    }

    /// Everything that a computer can share right now.
    pub async fn screens(&self) -> Result<Vec<ScreenSource>, ScreensError> {
        self.0.capture.screens().await
    }

    /// Whether the person's own camera looks at them.
    pub fn is_mirrored(&self) -> bool {
        self.0.cameras.is_front()
    }

    /// Shows the camera to the person alone, whether or not they are in a call. Its feed is that of [`Lens::Preview`].
    /// Called again, it changes to other `settings`.
    pub async fn preview(&self, settings: &CameraSettings) -> Result<(), String> {
        let engine = self.0.engine().map_err(|error| error.to_string())?;
        self.0
            .effects
            .send_modify(|effects| drop(effects.remove(&Lens::Preview)));
        engine.say(&Command::StartPreview(settings.effect()), &[]);
        self.0.cameras.start(Lens::Preview, settings, || {}).await
    }

    pub async fn end_preview(&self) {
        self.0.cameras.stop(Lens::Preview).await;
        if let Some(engine) = &*self.0.engine.lock() {
            engine.say(&Command::StopPreview, &[]);
        }
    }

    /// How the effects are doing, for as long as there are any.
    pub fn effects(&self) -> watch::Receiver<HashMap<Lens, EffectState>> {
        self.0.effects.subscribe()
    }

    pub async fn share(&self, wanted: ShareWanted) {
        if let Some(leg) = self.0.leg() {
            leg.start_share(wanted).await;
        }
    }

    /// Gives the share that is running its sound, or takes it away. The picture goes on.
    pub async fn set_share_sound(&self, on: bool) {
        if let Some(leg) = self.0.leg() {
            leg.set_share_sound(on).await;
        }
    }

    /// Phones: why the sound of the whole screen cannot be shared.
    pub fn no_sound(&self) -> Option<NoSound> {
        self.0.capture.no_sound()
    }

    /// The programs that play something, where the person has to say which is meant.
    pub async fn playing(&self) -> Vec<Program> {
        self.0.capture.playing().await
    }

    pub async fn stop_sharing(&self) {
        if let Some(leg) = self.0.leg() {
            leg.end_share(None).await;
        }
    }

    /// For the share that is running, and every one after it.
    pub fn choose_share_quality(&self, quality: Quality) -> std::io::Result<()> {
        self.0.voice.change(|settings| settings.share_quality = quality)?;
        if let Some(leg) = self.0.leg() {
            leg.apply_share_quality();
        }
        Ok(())
    }

    /// The most a share may be sent at in this call: what the server's owner allows, and what this device can.
    pub fn ceiling(&self) -> Ceiling {
        let leg = self.0.leg();
        leg.map_or(self.0.ceiling, |leg| self.0.ceiling_on(&leg.open))
    }

    /// Receives what `member` shares, or no longer. They are not told.
    pub fn watch_share(&self, member: &str, version: Option<Version>) {
        self.0.change_now(|call| {
            match version {
                Some(version) => call.watching.insert(member.to_owned(), version),
                None => call.watching.remove(member),
            };
        });
        let call = self.0.current.lock().as_ref().map(|current| current.call.clone());
        if let Some(call) = call {
            self.0.apply_wishes(&call);
        }
    }

    /// Draws a feed in a place of this size, for as long as what it returns is kept.
    pub fn draw(&self, feed: FeedId, size: Size, canvas: Arc<dyn Canvas>) -> Drawing {
        self.0.pictures.draw(feed, size, canvas)
    }

    /// Every microphone and every speaker there is.
    pub async fn sound_devices(&self) -> Result<(Vec<Device>, Vec<Device>), EngineError> {
        let engine = self.0.engine()?;
        self.0.devices.send_replace(None);
        let mut devices = self.0.devices.subscribe();
        engine.say(&Command::ListDevices, &[]);
        let listed = timeout(TO_LIST, devices.wait_for(Option::is_some)).await;
        let listed = listed.ok().and_then(Result::ok).and_then(|listed| listed.clone());
        Ok(listed.unwrap_or_default())
    }

    /// A phone stops the camera of an app that nobody sees, and others would look at a picture that stands still.
    pub async fn set_in_background(&self, is_in_background: bool) {
        if is_in_background && self.0.is_camera_on() {
            self.stop_camera().await;
        }
    }
}

impl Drop for Calls {
    fn drop(&mut self) {
        self.0.tasks.stop();
        // Here and not wherever the last of it goes, as that waits for the engine's threads.
        let engine = self.0.engine.lock().take();
        if let Some(engine) = engine {
            std::thread::spawn(move || drop(engine));
        }
    }
}

/// Mutes somebody in every call on the server for everybody, or no longer.
pub async fn mute_for_everyone(open: &OpenServer, user: &str, is_muted: bool) -> ApiResult<()> {
    let request = MuteVoiceMemberRequest {
        user_id: user.to_owned(),
        muted: is_muted,
    };
    open.session.api.mute_voice_member(request).await.map(drop)
}

impl Inner {
    pub fn server(&self, id: &str) -> Option<Arc<Server>> {
        self.servers.borrow().get(id).cloned()
    }

    pub fn engine(self: &Arc<Self>) -> Result<Arc<dyn Engine>, EngineError> {
        let mut engine = self.engine.lock();
        if let Some(engine) = &*engine {
            return Ok(engine.clone());
        }
        self.capture.load_engine();
        let me = Arc::downgrade(self);
        let started = self.engines.start(Arc::new(move |said, data: &[u8]| {
            if let Some(me) = me.upgrade() {
                me.hear(said, data);
            }
        }))?;
        *engine = Some(started.clone());
        drop(engine);
        self.pictures.tell_all();
        Ok(started)
    }

    fn hear(&self, said: Said, data: &[u8]) {
        let said = match &self.engine_capture {
            Some(capture) => match capture.hear(said, data) {
                Some(said) => said,
                None => return,
            },
            None => said,
        };
        match said {
            Said::Picture { feed, size, turned } => self.pictures.picture(feed, size, turned, data),
            Said::Devices { microphones, speakers } => {
                self.devices.send_replace(Some((microphones, speakers)));
            }
            Said::Effect { on, state } => self.effects.send_modify(|effects| drop(effects.insert(on, state))),
            said => {
                if let Some(listener) = &*self.listener.lock() {
                    let _ = listener.send(said);
                }
            }
        }
    }

    /// What the engine says of the call from now on.
    pub fn listen(&self) -> mpsc::UnboundedReceiver<Said> {
        let (listener, heard) = mpsc::unbounded_channel();
        *self.listener.lock() = Some(listener);
        heard
    }

    fn begin(&self, place: Place) -> Arc<Ongoing> {
        let call = Arc::new(Ongoing {
            number: self.next.fetch_add(1, Relaxed),
            place: place.clone(),
            over: watch::Sender::default(),
        });
        *self.current.lock() = Some(Current {
            call: call.clone(),
            leg: None,
        });
        self.state.send_replace(Some(Call::new(place, Status::Joining)));
        call
    }

    async fn connect(self: &Arc<Self>, call: &Arc<Ongoing>) -> Result<(Arc<Leg>, Followed), JoinError> {
        let (leg, followed) = Leg::join(self, call).await?;
        let is_kept = match &mut *self.current.lock() {
            Some(current) if current.call.number == call.number => {
                current.leg = Some(leg.clone());
                true
            }
            _ => false,
        };
        if !is_kept {
            leg.leave().await;
            return Err(JoinError::GivenUp);
        }
        self.change(call, |state| {
            state.status = Status::Connected;
            state.connected_at.get_or_insert_with(SystemTime::now);
        });
        Ok((leg, followed))
    }

    /// Boxed, as what is waited for in it is nested deeper than the compiler goes.
    fn go_on(
        self: Arc<Self>,
        call: Arc<Ongoing>,
        mut leg: Arc<Leg>,
        mut followed: Followed,
    ) -> std::pin::Pin<Box<dyn Future<Output = ()> + Send>> {
        Box::pin(async move {
            loop {
                let ended = match leg.follow(followed).await {
                    End::HungUp => None,
                    End::Over(ended) => Some(ended),
                    End::Lost => match self.put_back(&call, &leg).await {
                        Ok(again) => {
                            (leg, followed) = again;
                            continue;
                        }
                        Err(ended) => ended,
                    },
                };
                return self.settle(&call, ended).await;
            }
        })
    }

    /// Joins the call again that the network took. Each try is a join of its own, with a new key and a new token.
    /// `Err` is why there is nothing to be put back.
    async fn put_back(
        self: &Arc<Self>,
        call: &Arc<Ongoing>,
        lost: &Arc<Leg>,
    ) -> Result<(Arc<Leg>, Followed), Option<Ended>> {
        if let Some(current) = &mut *self.current.lock()
            && current.call.number == call.number
        {
            current.leg = None;
        }
        self.cameras.stop(Lens::Camera).await;
        self.capture.stop_screen().await;
        self.sending.send_replace(None);
        self.change(call, |state| {
            let watching = std::mem::take(&mut state.watching);
            let connected_at = state.connected_at;
            *state = Call::new(state.place.clone(), Status::Reconnecting);
            // Whoever was sharing may still be, and it is the same call.
            (state.watching, state.connected_at) = (watching, connected_at);
        });
        // The server notices by itself, but later, and would show this device twice.
        lost.leave().await;
        for wait in TRIES {
            tokio::select! {
                () = sleep(wait) => {}
                () = call.is_over() => return Err(None),
            }
            match self.connect(call).await {
                Ok(again) => return Ok(again),
                Err(JoinError::GivenUp) => return Err(None),
                // It said no, and would say so again.
                Err(JoinError::Refused(error)) if !error.is_network() => {
                    return Err(Some(match error.code.as_str() {
                        "channel_full" => Ended::Full,
                        "missing_permission" => Ended::NotAllowedBack,
                        _ => Ended::Lost,
                    }));
                }
                Err(error) => log::info!("the call is not back yet: {error}"),
            }
        }
        Err(Some(Ended::Lost))
    }

    /// The call is over, if it is still this one.
    async fn settle(&self, call: &Ongoing, ended: Option<Ended>) {
        let is_current = {
            let mut current = self.current.lock();
            let is_current = current
                .as_ref()
                .is_some_and(|current| current.call.number == call.number);
            is_current.then(|| current.take());
            is_current
        };
        call.over.send_replace(true);
        if !is_current {
            return;
        }
        self.let_go().await;
        if let Some(ended) = ended {
            let _ = self.ended.send(ended);
        }
    }

    /// Lets go of everything that a call holds.
    async fn let_go(&self) {
        if let Some(engine) = &*self.engine.lock() {
            engine.say(&Command::Leave, &[]);
            engine.reach(None);
        }
        *self.listener.lock() = None;
        self.state.send_replace(None);
        self.sending.send_replace(None);
        self.effects.send_modify(|effects| drop(effects.remove(&Lens::Camera)));
        self.cameras.stop(Lens::Camera).await;
        self.capture.stop_screen().await;
        self.capture.end_sound();
    }

    fn leg(&self) -> Option<Arc<Leg>> {
        self.current.lock().as_ref()?.leg.clone()
    }

    /// Changes how the call is doing, if it is still this one.
    pub fn change(&self, call: &Ongoing, change: impl FnOnce(&mut Call)) {
        let current = self.current.lock();
        if current
            .as_ref()
            .is_some_and(|current| current.call.number == call.number)
        {
            self.change_now(change);
        }
    }

    fn change_now(&self, change: impl FnOnce(&mut Call)) {
        self.state.send_if_modified(|state| {
            let Some(call) = state else {
                return false;
            };
            let before = call.clone();
            change(call);
            *call != before
        });
    }

    pub fn is_camera_on(&self) -> bool {
        self.state.borrow().as_ref().is_some_and(|call| call.camera.is_on)
    }

    pub fn is_sharing(&self) -> bool {
        self.state.borrow().as_ref().is_some_and(|call| call.share.is_on)
    }

    fn ceiling_on(&self, open: &OpenServer) -> Ceiling {
        let owners = open.calls().get().map_or(Ceiling::NONE, |roster| roster.ceiling);
        self.ceiling.and(owners)
    }

    /// Never more than allowed, whoever asks for it.
    pub fn share_quality(&self, open: &OpenServer) -> ShareQuality {
        self.voice.get().share_quality.under(self.ceiling_on(open))
    }

    /// What the person hears and sees of others in this call.
    pub fn wishes(&self, call: &Ongoing, settings: &VoiceSettings) -> (Hearing, Seeing) {
        let of_server = key(&call.place.server, "");
        let all = self.members.all();
        let members = all
            .iter()
            .filter_map(|(key, media)| Some((key.strip_prefix(&of_server)?, *media)));
        match &*self.state.borrow() {
            Some(state) => leg::wishes(settings, members, state),
            None => Default::default(),
        }
    }

    pub fn apply_wishes(&self, call: &Ongoing) {
        let (_, seeing) = self.wishes(call, &self.voice.get());
        if let Some(engine) = &*self.engine.lock() {
            engine.say(&Command::See(seeing), &[]);
        }
    }
}
