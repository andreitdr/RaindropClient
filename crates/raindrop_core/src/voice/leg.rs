//! One stretch of a call: from joining it on the server until the connection is lost for good, or the call is over. A
//! call that is put back together goes on in another.

use std::{
    sync::{
        Arc,
        atomic::{AtomicBool, AtomicU64, Ordering::Relaxed},
    },
    time::Duration,
};

use parking_lot::Mutex;
use raindrop_media_api::{
    Camera, Command, Event as Said, Feeds, Hearing, Join, Left, Lens, MediaKey, Rights, Seeing, Stopped,
};
use raindrop_proto::v1::{
    JoinVoiceRequest, LeaveVoiceRequest, ScreenShareKind, SetVoiceSelfStateRequest, VoiceParticipant,
    server_event::Event,
};
use tokio::{
    sync::{broadcast, mpsc, oneshot, watch},
    time::{MissedTickBehavior, interval_at, timeout},
};

use super::{
    calls::{Inner, Ongoing},
    capture::{Film, NoSound, ScreenWanted, ShareSound},
    engine::Engine,
    members::MemberMedia,
    settings::{CameraSettings, VoiceSettings},
    state::{Call, Ended, JoinError, Shared, Status, Warning},
};
use crate::{
    error::ApiResult,
    messages::groups::{ChannelGroups, GroupEvent},
    net::{Update, Updates},
    servers::{Connection, OpenServer, Standing, capabilities},
};

/// The one way of carrying calls that this app knows.
const TRANSPORT: &str = "livekit";

/// Tells one call from the next to the engine.
static JOINS: AtomicU64 = AtomicU64::new(1);

/// How long the media server has to let this device in, and to take its camera once the server has said so.
const TO_CONNECT: Duration = Duration::from_secs(20);
const TO_BE_ALLOWED: Duration = Duration::from_secs(5);
/// How long it has to take that back.
const TO_SETTLE: Duration = Duration::from_secs(5);

/// How much later than its media server the server may say why a call is over.
const TO_BE_TOLD: Duration = Duration::from_secs(1);

/// How long a session that was just opened may take to set its encryption up.
const TO_BE_SET_UP: Duration = Duration::from_secs(10);

/// How often a call gets new keys by itself, so that one that leaks exposes no more than this much.
const REKEYED_EVERY: Duration = Duration::from_secs(600);

/// What the server was told that this device sends. It is asked for all of it each time, so a mute that left out the
/// camera would end it.
#[derive(Clone, Debug, Default, PartialEq)]
struct Claims {
    camera: bool,
    /// Whether it is a window, and whether its sound comes too.
    share: Option<(bool, bool)>,
}

/// Why a stretch ended.
pub(super) enum End {
    /// The person hung up. Whoever did it for them has told the server.
    HungUp,
    /// The network took it, so it can be put back.
    Lost,
    Over(Ended),
}

/// What came of turning something on, and why it did not go, where the engine knows.
type Outcome = Result<(), Option<Stopped>>;

/// The camera, or a share, as it is turned on and off.
#[derive(Default)]
struct Switch {
    /// Only one of them at a time is.
    turn: tokio::sync::Mutex<()>,
    /// Who waits to hear what came of turning it on.
    waiting: Mutex<Option<oneshot::Sender<Outcome>>>,
    /// As the engine last said. It may end again before the rest of turning it on is done.
    is_sent: AtomicBool,
}

impl Switch {
    /// What the engine will say.
    fn wait(&self) -> oneshot::Receiver<Outcome> {
        let (answer, told) = oneshot::channel();
        *self.waiting.lock() = Some(answer);
        told
    }

    /// Returns whether somebody waited for it.
    fn answer(&self, is_on: bool, why: &Option<Stopped>) -> bool {
        self.is_sent.store(is_on, Relaxed);
        let Some(answer) = self.waiting.lock().take() else {
            return false;
        };
        answer.send(if is_on { Ok(()) } else { Err(why.clone()) }).is_ok()
    }

    fn is_sent(&self) -> bool {
        self.is_sent.load(Relaxed)
    }
}

pub(super) struct Leg {
    calls: Arc<Inner>,
    call: Arc<Ongoing>,
    pub open: Arc<OpenServer>,
    engine: Arc<dyn Engine>,
    groups: Option<Arc<ChannelGroups>>,
    claims: tokio::sync::Mutex<Claims>,
    rights: watch::Sender<Rights>,
    camera: Switch,
    share: Switch,
    /// What is captured for it.
    screen: Mutex<Option<Captured>>,
    /// Whether the share there is now was given its sound.
    sends_sound: AtomicBool,
    /// Whether the person lets the app have the microphone.
    may_be_heard: AtomicBool,
}

/// What is shared, as it is asked of the system again when something about it changes.
struct Captured {
    wanted: ScreenWanted,
    is_window: bool,
    /// What can be heard of it, whether or not it is now.
    sound: Result<ShareSound, NoSound>,
}

/// What a stretch follows.
pub(super) struct Followed {
    said: mpsc::UnboundedReceiver<Said>,
    updates: Updates,
    epochs: Option<broadcast::Receiver<GroupEvent>>,
    standing: watch::Receiver<Standing>,
    settings: watch::Receiver<()>,
    /// As they were last applied.
    before: (VoiceSettings, Hearing, Seeing),
}

impl Leg {
    /// Joins the call. The server is only told once this device can encrypt what it sends: where calls are encrypted, a
    /// device that cannot does not take part.
    pub async fn join(calls: &Arc<Inner>, call: &Arc<Ongoing>) -> Result<(Arc<Self>, Followed), JoinError> {
        let place = &call.place;
        let server = calls.server(&place.server).ok_or(JoinError::NotSignedIn)?;
        let standing = server.standing();
        let open = server.open().ok_or(JoinError::NotSignedIn)?;
        let session = &open.session;
        calls.change(call, |state| {
            state.camera.is_offered = session.offers(capabilities::VIDEO);
            state.share.is_offered = session.offers(capabilities::SCREEN_SHARING);
            state.takes_screen_sound = session.offers(capabilities::SCREEN_SOUND);
        });

        let (groups, key) = if session.offers(capabilities::ENCRYPTED_CALLS) {
            let groups = groups_of(&open).await?;
            let key = media_key(&groups, &place.channel).await;
            let key = key.map_err(JoinError::NotEncrypted)?;
            (Some(groups), Some(key))
        } else {
            (None, None)
        };
        call.go_on()?;
        // It says how good a share may be and whose turn it is to change the keys, and is read when it is first asked for.
        open.calls();

        // Before anybody is told, as the person may take their time over it.
        let is_loud = calls.voice.get().is_loud;
        let may_be_heard = tokio::select! {
            may_be_heard = calls.capture.begin_sound(is_loud) => may_be_heard,
            () = call.is_over() => return Err(JoinError::GivenUp),
        };
        let settings = calls.voice.get();
        let request = JoinVoiceRequest {
            channel_id: place.channel.clone(),
            self_mute: !settings.speaks(),
            self_deaf: settings.is_deafened,
            picks_share_sound: true,
        };
        // Followed from before this device is in the call, as what is said about it from then on matters.
        let updates = open.events.updates(None);
        let joined = session.api.join_voice(request).await?;
        let leaves = |error: JoinError| async {
            leave(&open, &place.channel).await;
            Err(error)
        };
        if let Err(error) = call.go_on() {
            return leaves(error).await;
        }
        if joined.transport != TRANSPORT {
            return leaves(JoinError::OtherTransport(joined.transport)).await;
        }
        let engine = match calls.engine() {
            Ok(engine) => engine,
            Err(error) => return leaves(error.into()).await,
        };
        let said = calls.listen();
        engine.reach(Some(session.api.channel().pinner().clone()));

        let (hearing, seeing) = calls.wishes(call, &settings);
        let leg = Arc::new(Self {
            calls: calls.clone(),
            call: call.clone(),
            engine: engine.clone(),
            groups,
            claims: Default::default(),
            rights: watch::Sender::default(),
            camera: Default::default(),
            share: Default::default(),
            screen: Mutex::default(),
            sends_sound: AtomicBool::new(false),
            may_be_heard: AtomicBool::new(may_be_heard),
            open: open.clone(),
        });
        leg.take_own(&joined.you.unwrap_or_default());
        let address = &session.server;
        let url = joined.url.unwrap_or_else(|| {
            let path = joined.path.unwrap_or_default();
            format!("wss://{}:{}{path}", bracketed(&address.host), address.port)
        });
        let mut sound = settings.sound();
        sound.is_tone = calls.is_silent;
        let id = JOINS.fetch_add(1, Relaxed);
        engine.say(
            &Command::Join(Join {
                id,
                url,
                token: joined.token,
                key,
                microphone: settings.speaks() && may_be_heard,
                sound,
                hearing: hearing.clone(),
                seeing: seeing.clone(),
            }),
            &[],
        );
        let mut followed = Followed {
            said,
            updates,
            epochs: leg.groups.as_ref().map(|groups| groups.events()),
            standing,
            settings: calls.preferences.watch(),
            before: (settings, hearing, seeing),
        };
        let connecting = timeout(TO_CONNECT, leg.until_connected(id, &mut followed));
        let connected = tokio::select! {
            connected = connecting => connected.unwrap_or(false),
            () = call.is_over() => return Err(JoinError::GivenUp),
        };
        if !connected {
            engine.say(&Command::Leave, &[]);
            return leaves(JoinError::NotConnected).await;
        }
        // The group may have moved on meanwhile.
        leg.refresh_key().await;
        let is_unheard = followed.before.0.speaks() && !may_be_heard;
        leg.change(|call| call.has_no_microphone |= is_unheard);
        Ok((leg, followed))
    }

    async fn until_connected(&self, id: u64, followed: &mut Followed) -> bool {
        // Whoever hangs up and joins again at once would hear that the last call has ended, and take it for this one.
        let mut begins = false;
        while !begins {
            let Some(said) = followed.said.recv().await else {
                return false;
            };
            begins = matches!(said, Said::Joining { id: begun } if begun == id);
        }
        while let Some(said) = followed.said.recv().await {
            match said {
                Said::Joined => return true,
                Said::Left { reason, .. } => {
                    log::warn!("the call was not joined: {reason}");
                    return false;
                }
                said => self.note(said).await,
            }
        }
        false
    }

    /// Goes on for as long as the call does, or its connection.
    pub async fn follow(self: &Arc<Self>, mut followed: Followed) -> End {
        let mut rekeying = interval_at(tokio::time::Instant::now() + REKEYED_EVERY, REKEYED_EVERY);
        rekeying.set_missed_tick_behavior(MissedTickBehavior::Delay);
        let mut roster = self.open.calls().watch();
        roster.mark_changed();
        let mut splits_sound = false;
        loop {
            let epoch = async {
                match &mut followed.epochs {
                    Some(epochs) => epochs.recv().await,
                    None => std::future::pending().await,
                }
            };
            tokio::select! {
                () = self.call.is_over() => return End::HungUp,
                said = followed.said.recv() => match said {
                    Some(Said::Left { why, reason }) => {
                        log::info!("the call ended: {why:?} {reason}");
                        match why {
                            Left::HungUp => return End::HungUp,
                            Left::Replaced => return End::Over(Ended::Replaced),
                            Left::Removed => return self.why(&mut followed.updates, Ended::Removed).await,
                            Left::Ended => return self.why(&mut followed.updates, Ended::Over).await,
                            // The engine has tried for long to get it back.
                            Left::Lost => return End::Lost,
                        }
                    }
                    Some(said) => self.note(said).await,
                    None => return End::Lost,
                },
                update = followed.updates.next() => match update {
                    Some(Update::Event(event)) => {
                        if let Some(ended) = self.hear(&event) {
                            return ended;
                        }
                    }
                    Some(Update::Resync) => {}
                    None => return End::Over(Ended::SignedOut),
                },
                Ok(()) = followed.standing.changed() => {
                    let standing = followed.standing.borrow_and_update().clone();
                    let is_same = match &standing.connection {
                        Connection::Open(open) => Arc::ptr_eq(open, &self.open),
                        _ => standing.trying,
                    };
                    if !is_same {
                        return End::Over(Ended::SignedOut);
                    }
                }
                Ok(()) = roster.changed() => {
                    let splits = roster.borrow_and_update().ready().is_some_and(|roster| {
                        roster.in_channel(&self.call.place.channel).all(|person| person.picks_share_sound)
                    });
                    if splits != splits_sound {
                        splits_sound = splits;
                        self.engine.say(&Command::SplitShareSound(splits), &[]);
                    }
                }
                Ok(()) = followed.settings.changed() => self.follow_settings(&mut followed.before).await,
                epoch = epoch => match epoch {
                    Ok(GroupEvent::Epoch(channel)) if channel != self.call.place.channel => {}
                    Ok(GroupEvent::ProfileKey(_)) => {}
                    // Also when some were missed.
                    Ok(GroupEvent::Epoch(_)) | Err(broadcast::error::RecvError::Lagged(_)) => self.refresh_key().await,
                    Err(broadcast::error::RecvError::Closed) => followed.epochs = None,
                },
                _ = rekeying.tick() => self.rekey_if_first().await,
            }
        }
    }

    /// The media server only says that it is over. The server says why, and may be the later of the two.
    async fn why(&self, updates: &mut Updates, otherwise: Ended) -> End {
        let told = async {
            while let Some(update) = updates.next().await {
                let Update::Event(event) = update else { continue };
                match self.hear(&event) {
                    // It has noticed that this device is gone, and knows no more than that.
                    None | Some(End::Over(Ended::Lost)) => {}
                    Some(end) => return end,
                }
            }
            End::Over(otherwise)
        };
        tokio::select! {
            () = self.call.is_over() => End::HungUp,
            told = timeout(TO_BE_TOLD, told) => told.unwrap_or(End::Over(otherwise)),
        }
    }

    fn change(&self, change: impl FnOnce(&mut Call)) {
        self.calls.change(&self.call, change);
    }

    // What the engine says.

    async fn note(&self, said: Said) {
        match said {
            Said::Connection { is_up } => self.change(|call| {
                call.status = if is_up { Status::Connected } else { Status::Reconnecting };
            }),
            Said::Rights(rights) => {
                self.rights.send_replace(rights);
                self.change(|call| call.rights = rights);
            }
            Said::Microphone { works } => self.change(|call| call.has_no_microphone = !works),
            Said::Encryption(encryption) => self.change(|call| call.encryption = encryption),
            Said::Speaking { members } => self.change(|call| call.speaking = members),
            Said::Feeds(feeds) => self.take_feeds(feeds),
            Said::Camera { is_on, why } => {
                if !self.camera.answer(is_on, &why) && !is_on {
                    self.camera_stopped(why.and_then(Warning::of_camera)).await;
                }
            }
            Said::Share { is_on, why } => {
                if !self.share.answer(is_on, &why) && !is_on {
                    self.share_stopped(why.and_then(Warning::of_share)).await;
                }
            }
            Said::ShareSoundStopped { why } => self.share_sound_stopped(why).await,
            Said::Sending(sending) => {
                self.calls.sending.send_replace(Some(sending));
            }
            Said::NotReceived { .. } => self.warn(Warning::NotReceived),
            _ => {}
        }
    }

    fn take_feeds(&self, feeds: Feeds) {
        self.change(|call| call.feeds = feeds);
    }

    fn warn(&self, warning: Warning) {
        self.change(|call| call.warning = Some(warning));
    }

    // What the server says.

    fn hear(&self, event: &Event) -> Option<End> {
        let (me, channel) = (&self.open.session.user.user_id, &self.call.place.channel);
        match event {
            Event::VoiceState(participant) if participant.user_id == *me => {
                if participant.channel_id == *channel {
                    self.take_own(participant);
                }
            }
            Event::VoiceLeft(left) if left.channel_id == *channel => {
                if left.user_id == *me {
                    // Said about the stretch before this one, which was left to begin again.
                    return Ended::of(&left.reason).map(End::Over);
                }
                self.stop_watching(&left.user_id);
            }
            _ => {}
        }
        None
    }

    /// What the server says of this device. What it was told is not corrected from it: it may be older than the last
    /// thing it was told, and what it takes away by itself it also takes from the media server, whose word the engine
    /// passes on.
    fn take_own(&self, participant: &VoiceParticipant) {
        self.change(|call| {
            call.is_server_muted = participant.server_mute;
            call.is_suppressed = participant.suppressed;
            call.camera.is_suppressed = participant.camera_suppressed;
            call.share.is_suppressed = participant.screen_share_suppressed;
        });
    }

    /// Whoever left has ended their share. If they come back with another, it is offered again: LiveKit also says that
    /// somebody is gone who only lost their connection for a moment, and theirs goes on.
    fn stop_watching(&self, member: &str) {
        self.change(|call| {
            call.watching.remove(member);
        });
        self.calls.apply_wishes(&self.call);
    }

    /// Says what this device sends, with `change` to it. A claim that is refused is not made again by the next mute.
    async fn claim(&self, change: impl FnOnce(&mut Claims)) -> ApiResult<()> {
        let mut claims = self.claims.lock().await;
        let mut next = claims.clone();
        change(&mut next);
        let settings = self.calls.voice.get();
        let kind = |is_window| {
            if is_window {
                ScreenShareKind::Window
            } else {
                ScreenShareKind::Screen
            }
        };
        let request = SetVoiceSelfStateRequest {
            self_mute: !settings.speaks(),
            self_deaf: settings.is_deafened,
            camera_on: next.camera,
            screen_share_on: next.share.is_some(),
            screen_share_kind: next
                .share
                .map_or(ScreenShareKind::Unspecified, |(is_window, _)| kind(is_window))
                .into(),
            screen_share_audio: next.share.is_some_and(|(_, has_sound)| has_sound),
        };
        self.open.session.api.set_voice_self_state(request).await?;
        *claims = next;
        Ok(())
    }

    /// For when nobody can do anything about it: this device is out of the call, or the server does not answer.
    async fn claim_quietly(&self, change: impl FnOnce(&mut Claims)) {
        if let Err(error) = self.claim(change).await {
            log::debug!("the server was not told what is sent: {error}");
        }
    }

    // What the person sets.

    async fn follow_settings(&self, before: &mut (VoiceSettings, Hearing, Seeing)) {
        let settings = self.calls.voice.get();
        let (hearing, seeing) = self.calls.wishes(&self.call, &settings);
        if before.1 != hearing {
            self.engine.say(&Command::Hear(hearing.clone()), &[]);
        }
        if before.2 != seeing {
            self.engine.say(&Command::See(seeing.clone()), &[]);
        }
        let was = std::mem::replace(&mut before.0, settings.clone());
        (before.1, before.2) = (hearing, seeing);
        if was.speaks() != settings.speaks() {
            self.apply_microphone().await;
        }
        if was.sound() != settings.sound() {
            let mut sound = settings.sound();
            sound.is_tone = self.calls.is_silent;
            self.engine.say(&Command::SetSound(sound), &[]);
        }
        if was.is_loud != settings.is_loud {
            self.calls.capture.set_loud(settings.is_loud);
        }
        if (was.is_muted, was.is_deafened) != (settings.is_muted, settings.is_deafened) {
            // Only what everybody sees beside the person's name: the sound has stopped already.
            self.claim_quietly(|_| {}).await;
        }
    }

    /// Whatever had the microphone may have let go of it.
    pub async fn retry_microphone(&self) {
        self.apply_microphone().await;
    }

    /// Each time is another try. The engine says so if it fails again.
    async fn apply_microphone(&self) {
        let settings = self.calls.voice.get();
        let mut may_be_heard = self.may_be_heard.load(Relaxed);
        if settings.speaks() && !may_be_heard {
            may_be_heard = self.calls.capture.begin_sound(settings.is_loud).await;
            self.may_be_heard.store(may_be_heard, Relaxed);
        }
        self.change(|call| call.has_no_microphone = settings.speaks() && !may_be_heard);
        let on = settings.speaks() && may_be_heard;
        self.engine.say(&Command::SetMicrophone { on }, &[]);
    }

    // The keys.

    async fn refresh_key(&self) {
        let Some(groups) = &self.groups else {
            return;
        };
        match media_key(groups, &self.call.place.channel).await {
            Ok(key) => self.engine.say(&Command::SetKey(key), &[]),
            // The old one stays: whoever has moved on is silent until the next one is there, and nothing goes out in
            // the clear.
            Err(error) => log::warn!("the call keeps its key: {error}"),
        }
    }

    /// One device does it for everybody: that of the member whose id is the lowest.
    async fn rekey_if_first(&self) {
        let (Some(groups), Some(roster)) = (&self.groups, self.open.calls().get()) else {
            return;
        };
        let channel = &self.call.place.channel;
        let first = roster.in_channel(channel).map(|participant| &participant.user).min();
        if first == Some(&self.open.session.user.user_id)
            && let Err(error) = groups.rotate(channel).await
        {
            log::warn!("the call could not be given new keys: {error}");
        }
    }

    // The camera.

    /// The server is told first, as it is where the permission and the number of places are looked at. It has the media
    /// server take a camera from this device, and only then one is opened: nobody's light comes on for a picture that
    /// goes nowhere.
    pub async fn start_camera(self: &Arc<Self>) {
        let Ok(_turn) = self.camera.turn.try_lock() else {
            return;
        };
        self.change(|call| (call.camera.is_busy, call.warning) = (true, None));
        let started = tokio::select! {
            started = self.open_camera() => started,
            () = self.call.is_over() => return,
        };
        if let Err(warning) = &started {
            log::info!("the camera did not start: {warning}");
            self.calls.cameras.stop(Lens::Camera).await;
            self.engine.say(&Command::StopCamera, &[]);
            self.claim_quietly(|claims| claims.camera = false).await;
        }
        self.change(|call| {
            (call.camera.is_busy, call.camera.is_on) = (false, started.is_ok() && self.camera.is_sent());
            call.warning = started.err().or(call.warning.take());
        });
    }

    async fn open_camera(self: &Arc<Self>) -> Result<(), Warning> {
        self.settles(|rights| !rights.camera).await;
        self.claim(|claims| claims.camera = true).await?;
        if !self.is_allowed(|rights| rights.camera).await {
            return Err(Warning::CameraNotStarted);
        }
        let wanted = self.calls.voice.get().camera;
        let told = self.camera.wait();
        let camera = Camera {
            height: wanted.quality.height(),
            effect: wanted.effect(),
        };
        self.engine.say(&Command::StartCamera(camera), &[]);
        let leg = Arc::downgrade(self);
        let ended = move || {
            if let Some(leg) = leg.upgrade() {
                leg.calls.clone().tasks.spawn(async move { leg.stop_camera().await });
            }
        };
        let opening = self.calls.cameras.start(Lens::Camera, &wanted, ended).await;
        opening.map_err(Warning::CameraNotOpened)?;
        match told.await {
            Ok(Ok(())) => Ok(()),
            Ok(Err(why)) => Err(why.and_then(Warning::of_camera).unwrap_or(Warning::CameraNotStarted)),
            Err(_) => Err(Warning::CameraNotStarted),
        }
    }

    /// The other way round: nothing is sent any more when the server hears of it, so it takes nothing from under a
    /// picture.
    pub async fn stop_camera(&self) {
        let Ok(_turn) = self.camera.turn.try_lock() else {
            return;
        };
        self.change(|call| call.camera.is_busy = true);
        self.engine.say(&Command::StopCamera, &[]);
        self.calls.cameras.stop(Lens::Camera).await;
        self.claim_quietly(|claims| claims.camera = false).await;
        self.change(|call| (call.camera.is_busy, call.camera.is_on) = (false, false));
    }

    /// Another camera, another size or another effect, for one that is on.
    pub async fn change_camera(self: &Arc<Self>, was: &CameraSettings) {
        let now = self.calls.voice.get().camera;
        if !self.calls.is_camera_on() || now == *was {
            return;
        }
        if (&now.device, now.quality) != (&was.device, was.quality) {
            // Others see it stand still for a moment.
            self.stop_camera().await;
            self.start_camera().await;
        } else {
            let (on, effect) = (Lens::Camera, now.effect());
            self.engine.say(&Command::SetEffect { on, effect }, &[]);
        }
    }

    async fn camera_stopped(&self, warning: Option<Warning>) {
        self.calls.cameras.stop(Lens::Camera).await;
        self.change(|call| {
            call.camera.is_on = false;
            call.warning = warning.or(call.warning.take());
        });
        self.claim_quietly(|claims| claims.camera = false).await;
    }

    // A share.

    /// Like the camera, with one step before it on a phone: the system's own question. Whoever says no there was never
    /// announced as sharing.
    pub async fn start_share(self: &Arc<Self>, wanted: ShareWanted) {
        let Ok(_turn) = self.share.turn.try_lock() else {
            return;
        };
        self.change(|call| (call.share.is_busy, call.warning) = (true, None));
        self.calls.sending.send_replace(None);
        // The one before stops first: the server may take back what only that one needed.
        if self.calls.is_sharing() {
            self.stop_sending();
            self.calls.capture.stop_screen().await;
            self.change(|call| (call.share.is_on, call.shared) = (false, None));
        }
        let started = tokio::select! {
            started = self.open_share(&wanted) => started,
            () = self.call.is_over() => return self.calls.capture.stop_screen().await,
        };
        let (shared, warning) = match started {
            Ok(None) => (None, None),
            Ok(Some(shared)) => {
                let lost_sound = wanted.with_sound && !shared.has_sound;
                (Some(shared), lost_sound.then_some(Warning::SoundNotCaptured))
            }
            Err(warning) => (None, Some(warning)),
        };
        let shared = shared.filter(|_| self.share.is_sent());
        if shared.is_none() {
            self.stop_sending();
            self.calls.capture.stop_screen().await;
        }
        let claimed = shared.as_ref().map(|shared| (shared.is_window, shared.has_sound));
        if self.claims.lock().await.share != claimed {
            self.claim_quietly(|claims| claims.share = claimed).await;
        }
        self.change(|call| {
            // Whatever ended it has said why.
            call.shared = shared.filter(|_| self.share.is_sent());
            (call.share.is_busy, call.share.is_on) = (false, call.shared.is_some());
            call.warning = warning.or(call.warning.take());
        });
        if claimed.is_some() && !self.share.is_sent() {
            self.claim_quietly(|claims| claims.share = None).await;
        }
    }

    /// `None` when the person said no to the system.
    async fn open_share(self: &Arc<Self>, wanted: &ShareWanted) -> Result<Option<Shared>, Warning> {
        let mut sound = wanted.sound.clone();
        if !wanted.is_window && !self.open.session.offers(capabilities::SCREEN_SOUND) {
            sound = Err(NoSound::OldServer);
        }
        let heard = sound.clone().ok().filter(|_| wanted.with_sound);
        let with_sound = heard.is_some();
        let prepared = self
            .calls
            .capture
            .prepare_screen(wanted.id.as_deref(), with_sound)
            .await;
        if !prepared.map_err(Warning::ShareNotCaptured)? {
            return Ok(None);
        }
        let (has_share, has_sound) = {
            let share = self.claims.lock().await.share;
            (share.is_some(), share.is_some_and(|(_, has_sound)| has_sound))
        };
        self.settles(|rights| (has_share || !rights.screen) && (has_sound || !rights.screen_sound))
            .await;
        self.claim(|claims| claims.share = Some((wanted.is_window, with_sound)))
            .await?;
        if !self
            .is_allowed(|rights| rights.screen && (!with_sound || rights.screen_sound))
            .await
        {
            return Err(Warning::ShareNotStarted);
        }
        self.know_the_ceiling().await;
        let quality = self.calls.share_quality(&self.open);
        let told = self.share.wait();
        self.engine.say(&Command::StartShare { quality }, &[]);
        match told.await {
            Ok(Ok(())) => {}
            Ok(Err(why)) => return Err(why.and_then(Warning::of_share).unwrap_or(Warning::ShareNotStarted)),
            Err(_) => return Err(Warning::ShareNotStarted),
        }
        let screen = ScreenWanted {
            id: wanted.id.clone(),
            size: quality.room(),
            frame_rate: quality.frame_rate,
            sound: heard,
        };
        let film = self.film_of_screen(wanted.is_window);
        let started = self.calls.capture.start_screen(screen.clone(), film).await;
        let started = started.map_err(Warning::ShareNotCaptured)?;
        if let Some(why) = started.no_sound {
            sound = Err(why);
        }
        let no_sound = sound.as_ref().err().copied();
        *self.screen.lock() = Some(Captured {
            wanted: ScreenWanted {
                sound: screen.sound.filter(|_| started.has_sound),
                ..screen
            },
            is_window: wanted.is_window,
            sound,
        });
        if started.has_sound {
            self.sends_sound.store(true, Relaxed);
            self.engine.say(&Command::SetShareSound { on: true }, &[]);
        }
        Ok(Some(Shared {
            name: wanted.name.clone(),
            is_window: wanted.is_window,
            has_sound: started.has_sound,
            no_sound,
        }))
    }

    fn film_of_screen(self: &Arc<Self>, is_window: bool) -> Film {
        let (engine, hearing, leg) = (self.engine.clone(), self.engine.clone(), Arc::downgrade(self));
        Film::new(
            move |size, pixels, bytes| {
                let from = Lens::Screen;
                engine.say(&Command::Frame { from, size, pixels }, bytes);
            },
            move || {
                if let Some(leg) = leg.upgrade() {
                    let closed = is_window.then_some(Warning::WindowClosed);
                    leg.calls
                        .clone()
                        .tasks
                        .spawn(async move { leg.end_share(closed).await });
                }
            },
        )
        .hearing(move |sound| hearing.say(&Command::Heard, sound))
    }

    pub async fn end_share(&self, warning: Option<Warning>) {
        let Ok(_turn) = self.share.turn.try_lock() else {
            return;
        };
        self.change(|call| call.share.is_busy = true);
        self.stop_sending();
        self.share_stopped(warning).await;
        self.change(|call| call.share.is_busy = false);
    }

    /// The picture goes on either way.
    pub async fn set_share_sound(&self, on: bool) {
        let Ok(_turn) = self.share.turn.try_lock() else {
            return;
        };
        let sound = self.screen.lock().as_ref().and_then(|shared| shared.sound.clone().ok());
        let Some(sound) = sound.filter(|_| self.sends_sound.load(Relaxed) != on) else {
            return;
        };
        self.change(|call| (call.share.is_busy, call.warning) = (true, None));
        let warning = if on {
            let opened = self.open_sound(sound).await.err();
            if opened.is_some() {
                self.close_sound().await;
            }
            opened
        } else {
            self.close_sound().await;
            None
        };
        self.change(|call| {
            call.share.is_busy = false;
            call.warning = warning.or(call.warning.take());
        });
    }

    async fn open_sound(&self, sound: ShareSound) -> Result<(), Warning> {
        // What the last one was allowed is still being taken back.
        self.settles(|rights| !rights.screen_sound).await;
        // The share may end by itself meanwhile, and is not to be brought back by this.
        self.claim(|claims| claims.share = claims.share.map(|(is_window, _)| (is_window, true)))
            .await?;
        if !self.is_allowed(|rights| rights.screen_sound).await {
            return Err(Warning::SoundNotCaptured);
        }
        if !self.calls.capture.set_screen_sound(Some(sound.clone())).await {
            return Err(Warning::SoundNotCaptured);
        }
        if !self.share.is_sent() {
            return Ok(());
        }
        self.hears(Some(sound));
        self.sends_sound.store(true, Relaxed);
        self.engine.say(&Command::SetShareSound { on: true }, &[]);
        Ok(())
    }

    async fn close_sound(&self) {
        self.sends_sound.store(false, Relaxed);
        self.engine.say(&Command::SetShareSound { on: false }, &[]);
        self.hears(None);
        self.calls.capture.set_screen_sound(None).await;
        self.claim_quietly(|claims| claims.share = claims.share.map(|(is_window, _)| (is_window, false)))
            .await;
    }

    /// What is heard of the share from now on, for the person and for when it is asked of the system again.
    fn hears(&self, sound: Option<ShareSound>) {
        self.change(|call| {
            if let Some(shared) = &mut call.shared {
                shared.has_sound = sound.is_some();
            }
        });
        if let Some(captured) = &mut *self.screen.lock() {
            captured.wanted.sound = sound;
        }
    }

    fn stop_sending(&self) {
        self.sends_sound.store(false, Relaxed);
        self.engine.say(&Command::StopShare, &[]);
    }

    /// The picture goes on.
    async fn share_sound_stopped(&self, why: Stopped) {
        // That of a share which is over may be refused, as the media server took back what only that one needed. The
        // engine says so before it answers about the next, which has no sound until then.
        if !self.sends_sound.swap(false, Relaxed) {
            log::debug!("the sound of a share that is over stopped: {why:?}");
            return;
        }
        log::warn!("the sound of the share stopped: {why:?}");
        self.hears(None);
        self.warn(Warning::of_sound(&why));
        self.calls.capture.set_screen_sound(None).await;
        self.claim_quietly(|claims| {
            claims.share = claims.share.map(|(is_window, _)| (is_window, false));
        })
        .await;
    }

    async fn share_stopped(&self, warning: Option<Warning>) {
        self.screen.lock().take();
        self.calls.capture.stop_screen().await;
        self.calls.sending.send_replace(None);
        self.change(|call| {
            (call.share.is_on, call.shared) = (false, None);
            call.warning = warning.or(call.warning.take());
        });
        self.claim_quietly(|claims| claims.share = None).await;
    }

    /// Nobody has to choose the screen again for it.
    pub fn apply_share_quality(self: &Arc<Self>) {
        if !self.calls.is_sharing() {
            return;
        }
        let quality = self.calls.share_quality(&self.open);
        self.engine.say(&Command::SetShareQuality(quality), &[]);
        // A computer gives its screen as often as it was asked to. A phone would ask the person again.
        let again = match &mut *self.screen.lock() {
            Some(Captured { wanted, is_window, .. })
                if wanted.id.is_some() && wanted.frame_rate < quality.frame_rate =>
            {
                wanted.frame_rate = quality.frame_rate;
                Some((wanted.clone(), *is_window))
            }
            _ => None,
        };
        if let Some((screen, is_window)) = again {
            let leg = self.clone();
            self.calls.tasks.spawn(async move {
                let film = leg.film_of_screen(is_window);
                let has_sound = screen.sound.is_some();
                match leg.calls.capture.start_screen(screen, film).await {
                    Ok(started) if has_sound && !started.has_sound => {
                        let reason = "it did not come back".into();
                        leg.share_sound_stopped(Stopped::Failed { reason }).await;
                    }
                    Ok(_) => {}
                    Err(why) => leg.end_share(Some(Warning::ShareNotCaptured(why))).await,
                }
            });
        }
    }

    /// The server cannot see how good a share is, so it is this device that has to hold itself to what its owner allows.
    async fn know_the_ceiling(&self) {
        let mut roster = self.open.calls().watch();
        let read = roster.wait_for(|roster| roster.ready().is_some());
        if timeout(TO_BE_ALLOWED, read).await.is_err() {
            log::warn!("the server does not say how good a share may be");
        }
    }

    /// Waits until the media server takes what the server was just told of.
    async fn is_allowed(&self, is_enough: impl Fn(&Rights) -> bool) -> bool {
        let mut rights = self.rights.subscribe();
        let allowed = timeout(TO_BE_ALLOWED, rights.wait_for(is_enough)).await;
        allowed.is_ok_and(|allowed| allowed.is_ok())
    }

    /// Whoever turns something off and on again is quicker than the media server, which takes back what the first was
    /// allowed. That would end the second, so it comes first.
    async fn settles(&self, is_taken_back: impl Fn(&Rights) -> bool) {
        let mut rights = self.rights.subscribe();
        if timeout(TO_SETTLE, rights.wait_for(is_taken_back)).await.is_err() {
            log::warn!("the media server still allows what was turned off");
        }
    }

    /// Tells the server, for good.
    pub async fn leave(&self) {
        leave(&self.open, &self.call.place.channel).await;
    }
}

/// What the person chose to share.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ShareWanted {
    /// `None` on a phone.
    pub id: Option<String>,
    pub name: String,
    pub is_window: bool,
    /// What could be heard of it, or why nothing can.
    pub sound: Result<ShareSound, NoSound>,
    /// Whether it is from the start. The person can change their mind later.
    pub with_sound: bool,
}

async fn groups_of(open: &OpenServer) -> Result<Arc<ChannelGroups>, JoinError> {
    let mut groups = open.groups();
    let found = timeout(TO_BE_SET_UP, groups.wait_for(Option::is_some)).await;
    let found = found.ok().and_then(Result::ok).and_then(|groups| groups.clone());
    found.ok_or_else(|| JoinError::NotEncrypted("this device is not set up for encryption on this server.".into()))
}

async fn media_key(groups: &ChannelGroups, channel: &str) -> Result<MediaKey, String> {
    let (key, slot) = groups.media_key(channel).await.map_err(|error| error.to_string())?;
    Ok(MediaKey {
        key: key.to_vec(),
        slot: slot as u8,
    })
}

/// It may be out of it already, or the server out of reach. That one finds out by itself.
pub(super) async fn leave(open: &OpenServer, channel: &str) {
    let request = LeaveVoiceRequest {
        channel_id: channel.to_owned(),
    };
    if let Err(error) = open.session.api.leave_voice(request).await {
        log::debug!("the server was not told of leaving the call: {error}");
    }
}

fn bracketed(host: &str) -> String {
    if host.contains(':') {
        format!("[{host}]")
    } else {
        host.to_owned()
    }
}

/// What somebody hears and sees of others with these settings.
pub(super) fn wishes<'a>(
    settings: &VoiceSettings,
    members: impl Iterator<Item = (&'a str, MemberMedia)>,
    call: &Call,
) -> (Hearing, Seeing) {
    let (volume, is_deafened) = (settings.volume, settings.is_deafened);
    let usual = MemberMedia::default();
    let mut hearing = Hearing {
        usual: usual.voice_at(volume, is_deafened),
        ..Default::default()
    };
    let mut seeing = Seeing {
        watched_shares: call.watching.clone(),
        ..Default::default()
    };
    for (member, media) in members {
        hearing
            .voices
            .insert(member.to_owned(), media.voice_at(volume, is_deafened));
        hearing
            .shares
            .insert(member.to_owned(), media.screen_at(volume, is_deafened));
        if media.video_hidden {
            seeing.hidden_cameras.insert(member.to_owned());
        }
    }
    (hearing, seeing)
}
