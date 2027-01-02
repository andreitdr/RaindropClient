//! The call: who is in it, what of theirs is received, and what this device sends. One at a time.

use std::{
    collections::{BTreeSet, HashMap},
    sync::Arc,
    time::{Duration, Instant},
};

use livekit::{
    DisconnectReason, RoomError,
    e2ee::{
        E2eeOptions, EncryptionType,
        key_provider::{KeyProvider, KeyProviderOptions},
    },
    id::TrackSid,
    options::{AudioEncoding, TrackPublishOptions},
    prelude::*,
    track::VideoQuality,
    webrtc::{
        audio_source::{RtcAudioSource, native::NativeAudioSource},
        native::frame_cryptor::EncryptionState,
        prelude::RtcVideoSource,
        video_source::native::NativeVideoSource,
    },
};
use raindrop_media_api::{
    Camera, Encryption, Event, Feed, FeedId, Feeds, Hearing, Join, Left, Lens, MediaKey, Rights, Seeing, Sending,
    SentSound, ShareQuality, Sound, Stopped, Version,
};
use tokio::{
    sync::mpsc::{UnboundedReceiver, UnboundedSender, unbounded_channel},
    time::{Interval, MissedTickBehavior, interval, sleep, timeout},
};

use crate::{
    buffer,
    engine::{Lanes, Report},
    lane::Drawn,
    sound::{Devices, ShareSounds},
    steady::{self, Gauge, Ladder},
    trust::Trust,
    versions::{self, Meter, Plan},
    viewer::Viewer,
    volume,
};

/// Slots in the ring, so a frame that was on its way when the key changed can still be read.
const KEY_RING: i32 = 16;

/// How long hanging up may take: everything of this device's has stopped before it begins.
const CLOSING: Duration = Duration::from_secs(2);

/// How much later than its refusal the media server may say that a right is gone.
const TO_BE_TOLD: Duration = Duration::from_millis(500);

const MEASURED_EVERY: Duration = Duration::from_secs(1);

pub enum Occurrence {
    Room(Box<RoomEvent>),
    /// How a track of `member`'s is encrypted, or decrypted.
    Encrypted {
        track: String,
        member: String,
        state: EncryptionState,
    },
    TimeToMeasure,
}

pub struct Call {
    room: Room,
    events: UnboundedReceiver<RoomEvent>,
    keys: Option<KeyProvider>,
    slot: i32,
    report: Arc<dyn Report>,
    lanes: Arc<Lanes>,
    trust: Trust,
    states: (UnboundedSender<Occurrence>, UnboundedReceiver<Occurrence>),
    devices: Devices,
    hearing: Hearing,
    seeing: Seeing,
    rights: Rights,
    wants_microphone: bool,
    microphone: Option<LocalTrackPublication>,
    camera: Option<LocalTrackPublication>,
    share: Option<Share>,
    /// That of what is shared.
    share_sound: Option<ShareSound>,
    /// Whether it may go out in two versions.
    splits_sound: bool,
    /// Which version of the sound of each share is taken, by whose it is.
    picks: HashMap<String, Pick>,
    beat: Interval,
    /// The feeds of others, and those that are drawn.
    feeds: HashMap<FeedId, TheirFeed>,
    ids: HashMap<String, FeedId>,
    drawn: HashMap<FeedId, Drawn>,
    /// Tracks that failed to arrive once.
    asked_twice: BTreeSet<String>,
    told: Told,
}

struct Share {
    publication: LocalTrackPublication,
    meter: Meter,
    /// Every other beat.
    is_due: bool,
    sending: Sending,
}

struct ShareSound {
    whole: LocalTrackPublication,
    small: Option<LocalTrackPublication>,
    /// How much of it goes out (see [`SOUND_BITS`]).
    ladder: Ladder,
}

/// What the whole version may cost at each step, in bits a second. At the last it is the same on both sides.
const SOUND_BITS: [u64; 3] = [128_000, 64_000, SMALL_BITS];

/// What the small version may.
const SMALL_BITS: u64 = 32_000;

/// What the two are called. Nobody but the engine reads it.
const WHOLE: &str = "share sound";
const SMALL: &str = "share sound, small";

/// Up to which height a picture is small: what has to give way before its sound does.
const SMALL_PICTURE: u32 = 360;

/// Which version of somebody's sound is taken.
struct Pick {
    /// 1 is the small one.
    ladder: Ladder,
    gauge: Gauge,
    /// The other one was asked for. Until it is there, the one before goes on.
    is_changing: bool,
}

impl Pick {
    fn new() -> Self {
        Self {
            ladder: Ladder::new(1),
            gauge: Gauge::default(),
            is_changing: false,
        }
    }

    fn hears_small(&self) -> bool {
        (self.ladder.step() == 1) != self.is_changing
    }
}

struct TheirFeed {
    member: String,
    lens: Lens,
    publication: RemoteTrackPublication,
    viewer: Option<Viewer>,
}

/// What was said last, as only news is told.
#[derive(Default)]
struct Told {
    feeds: Option<Feeds>,
    encryption: Option<Encryption>,
    rights: Option<Rights>,
    microphone: Option<bool>,
}

impl Call {
    pub async fn join(join: Join, report: Arc<dyn Report>, lanes: Arc<Lanes>) -> Result<Self, RoomError> {
        let keys = join.key.as_ref().map(key_ring);
        let mut options = RoomOptions::default();
        // What is wanted is asked for by itself, so that nothing arrives that nobody looks at.
        options.auto_subscribe = false;
        options.dynacast = true;
        options.flex_fec = false;
        // With one connection for both ways LiveKit now and then stops negotiating for good, right after joining, and then
        // nothing new is sent or received (livekit/rust-sdks#1748).
        options.single_peer_connection = false;
        options.encryption = keys.clone().map(|key_provider| E2eeOptions {
            encryption_type: EncryptionType::Gcm,
            key_provider,
        });
        let (room, events) = Room::connect(&join.url, &join.token, options).await?;
        let mut call = Self {
            trust: Trust::new(keys.is_some()),
            keys,
            slot: join.key.map_or(0, |key| key.slot.into()),
            devices: Devices::open(&join.sound),
            hearing: join.hearing,
            seeing: join.seeing,
            rights: rights_in(&room),
            wants_microphone: join.microphone,
            room,
            events,
            report,
            lanes,
            states: unbounded_channel(),
            microphone: None,
            camera: None,
            share: None,
            share_sound: None,
            splits_sound: false,
            picks: HashMap::new(),
            beat: {
                let mut beat = interval(MEASURED_EVERY);
                beat.set_missed_tick_behavior(MissedTickBehavior::Delay);
                beat
            },
            feeds: HashMap::new(),
            ids: HashMap::new(),
            drawn: HashMap::new(),
            asked_twice: BTreeSet::new(),
            told: Told::default(),
        };
        call.tell_rights();
        call.tell_encryption();
        for participant in call.room.remote_participants().into_values() {
            for publication in participant.track_publications().into_values() {
                call.ask_for(&participant, &publication);
            }
        }
        call.tell_feeds();
        call.apply_microphone().await;
        Ok(call)
    }

    pub async fn next(&mut self) -> Occurrence {
        let is_measured = self.share.is_some() || !self.seeing.watched_shares.is_empty();
        tokio::select! {
            event = self.events.recv() => match event {
                Some(event) => Occurrence::Room(Box::new(event)),
                None => std::future::pending().await,
            },
            Some(state) = self.states.1.recv() => state,
            _ = self.beat.tick(), if is_measured => Occurrence::TimeToMeasure,
        }
    }

    /// Returns why the call is over, once it is.
    pub async fn handle(&mut self, occurrence: Occurrence) -> Option<(Left, String)> {
        match occurrence {
            Occurrence::Room(event) => return self.follow(*event).await,
            Occurrence::Encrypted { track, member, state } => self.note_state(&track, &member, state),
            Occurrence::TimeToMeasure => {
                self.measure_sound().await;
                self.measure_share().await;
                self.measure_shares_of_others().await;
            }
        }
        None
    }

    /// The event names only those who have just begun, so everybody is asked.
    fn tell_speaking(&self) {
        let local = self.room.local_participant();
        let own = local.is_speaking().then(|| local.identity().to_string());
        let others = self.room.remote_participants().into_iter();
        let others = others
            .filter(|(_, member)| member.is_speaking())
            .map(|(id, _)| id.to_string());
        let members = own.into_iter().chain(others).collect();
        self.report.report(Event::Speaking { members }, &[]);
    }

    async fn follow(&mut self, event: RoomEvent) -> Option<(Left, String)> {
        match event {
            RoomEvent::Reconnecting => self.report.report(Event::Connection { is_up: false }, &[]),
            RoomEvent::Reconnected => {
                self.ask_anew();
                self.report.report(Event::Connection { is_up: true }, &[]);
            }
            RoomEvent::Disconnected { reason } => return Some((left(reason), format!("{reason:?}"))),
            RoomEvent::ActiveSpeakersChanged { .. } => self.tell_speaking(),
            RoomEvent::ParticipantPermissionChanged {
                participant: Participant::Local(_),
                permission,
            } => {
                let permission = permission.map(|permission| (permission.can_publish, permission.can_publish_sources));
                self.take_rights(rights_of(permission)).await;
            }
            RoomEvent::ParticipantDisconnected(participant) => {
                self.trust.forget_member(participant.identity().as_str());
                self.picks.remove(participant.identity().as_str());
                self.tell_encryption();
                self.tell_feeds();
            }
            RoomEvent::TrackPublished {
                publication,
                participant,
            } => {
                self.ask_for(&participant, &publication);
                self.tell_feeds();
            }
            RoomEvent::TrackUnpublished {
                publication,
                participant,
            } => {
                self.lose(&publication.sid());
                if publication.source() == TrackSource::ScreenshareAudio {
                    self.picks.remove(participant.identity().as_str());
                    self.settle_sound(&participant);
                }
            }
            RoomEvent::TrackUnsubscribed { publication, .. } => self.lose(&publication.sid()),
            RoomEvent::TrackMuted { .. } | RoomEvent::TrackUnmuted { .. } => self.tell_feeds(),
            RoomEvent::TrackSubscribed {
                publication,
                participant,
                ..
            } => self.receive(&participant, &publication),
            RoomEvent::TrackSubscriptionFailed {
                participant, track_sid, ..
            } => self.ask_again(&participant, &track_sid),
            RoomEvent::E2eeStateChanged { participant, state } => {
                // Before the track had somebody to tell, which is right after it is there.
                let member = participant.identity().to_string();
                for (track, whose) in self.feeds_and_voices() {
                    if whose == member {
                        self.note_state(&track, &member, state);
                    }
                }
            }
            RoomEvent::LocalTrackPublished { publication, .. } => self.has_published(&publication).await,
            RoomEvent::LocalTrackRepublished { publication, .. } => {
                let kept = match publication.source() {
                    TrackSource::Microphone => self.microphone.as_mut(),
                    TrackSource::Camera => self.camera.as_mut(),
                    TrackSource::Screenshare => self.share.as_mut().map(|share| &mut share.publication),
                    TrackSource::ScreenshareAudio => self.share_sound.as_mut().and_then(|sound| {
                        if publication.name() == SMALL {
                            sound.small.as_mut()
                        } else {
                            Some(&mut sound.whole)
                        }
                    }),
                    _ => None,
                };
                if let Some(kept) = kept {
                    *kept = publication.clone();
                }
                self.has_published(&publication).await;
            }
            RoomEvent::LocalTrackUnpublished { publication, .. } if !publication.was_unpublished_for_republish() => {
                self.has_been_withdrawn(&publication.sid());
            }
            _ => {}
        }
        None
    }

    /// Every track of others that is received, and whose it is.
    fn feeds_and_voices(&self) -> Vec<(String, String)> {
        let participants = self.room.remote_participants().into_values();
        let tracks = participants.flat_map(|participant| {
            let member = participant.identity().to_string();
            let subscribed = participant.track_publications().into_values();
            let subscribed = subscribed.filter(RemoteTrackPublication::is_subscribed);
            subscribed.map(move |publication| (publication.sid().to_string(), member.clone()))
        });
        tracks.collect()
    }

    // What others send.

    fn ask_for(&mut self, participant: &RemoteParticipant, publication: &RemoteTrackPublication) {
        let member = participant.identity().to_string();
        if !self
            .trust
            .allows(publication.encryption_type(), &publication.mime_type())
            && self.trust.sent_in_the_clear(&member)
        {
            // What they sent before is not to be trusted either.
            log::warn!("a member sends something that is not encrypted");
            self.tell_encryption();
            self.apply_hearing();
            self.apply_seeing();
        }
        self.settle(&member, publication);
    }

    /// Where LiveKit has to begin anew, it names what the others send before the new connection is in use, and whatever is
    /// asked for then goes out on the old one, to nobody.
    fn ask_anew(&self) {
        for participant in self.room.remote_participants().into_values() {
            for publication in participant.track_publications().into_values() {
                if publication.is_desired() && publication.track().is_none() {
                    publication.set_subscribed(true);
                }
            }
        }
    }

    /// Has a track sent to this device, or not. One that was wanted once stays subscribed and is only paused: LiveKit
    /// loses a track that is given up and soon asked for again. What is not to be trusted is given up for good.
    fn settle(&mut self, member: &str, publication: &RemoteTrackPublication) {
        let is_video = publication.kind() == TrackKind::Video;
        if is_video && !self.trust.trusts_member(member) {
            if publication.is_desired() {
                publication.set_subscribed(false);
                self.lose(&publication.sid());
            }
            return;
        }
        let is_wanted = self.wants(member, publication);
        if is_wanted && !publication.is_desired() {
            publication.set_subscribed(true);
        } else if !is_video {
            publication.set_enabled(is_wanted);
        }
    }

    fn wants(&self, member: &str, publication: &RemoteTrackPublication) -> bool {
        match publication.source() {
            // Silent when it is not to be trusted, but still there, as who speaks is told from it.
            TrackSource::Microphone => true,
            TrackSource::Camera => !self.seeing.hidden_cameras.contains(member),
            TrackSource::Screenshare => self.seeing.watched_shares.contains_key(member),
            TrackSource::ScreenshareAudio => {
                let is_changing = self.picks.get(member).is_some_and(|pick| pick.is_changing);
                self.seeing.watched_shares.contains_key(member) && (is_changing || self.is_heard(member, publication))
            }
            TrackSource::Unknown => false,
        }
    }

    /// Whether this is the version of their share's sound that is played, if there are two.
    fn is_heard(&self, member: &str, sound: &RemoteTrackPublication) -> bool {
        let hears_small = self.picks.get(member).is_some_and(Pick::hears_small);
        (sound.name() == SMALL) == hears_small
    }

    fn settle_sound(&mut self, participant: &RemoteParticipant) {
        let member = participant.identity().to_string();
        for publication in participant.track_publications().into_values() {
            if publication.source() == TrackSource::ScreenshareAudio {
                self.settle(&member, &publication);
                self.set_volume(&member, &publication);
            }
        }
    }

    /// Takes the other version of a sound that breaks up, and has the share wait longer before it is played.
    async fn measure_shares_of_others(&mut self) {
        let watched = &self.seeing.watched_shares;
        self.picks.retain(|member, _| watched.contains_key(member));
        for participant in self.room.remote_participants().into_values() {
            let member = participant.identity().to_string();
            if !self.seeing.watched_shares.contains_key(&member) {
                continue;
            }
            let sounds = participant.track_publications().into_values();
            let sounds = sounds.filter(|publication| publication.source() == TrackSource::ScreenshareAudio);
            let (small, whole): (Vec<_>, Vec<_>) = sounds.partition(|sound| sound.name() == SMALL);
            let (Some(small), Some(whole)) = (small.first(), whole.first()) else {
                continue;
            };
            let pick = self.picks.entry(member).or_insert_with(Pick::new);
            let other = if pick.hears_small() { whole } else { small };
            let heard = if pick.hears_small() { small } else { whole };
            if pick.is_changing {
                if other.track().is_some() {
                    (pick.is_changing, pick.gauge) = (false, Gauge::default());
                    self.settle_sound(&participant);
                }
                continue;
            }
            let Some(RemoteTrack::Audio(track)) = heard.track() else {
                continue;
            };
            let Ok(stats) = track.get_stats().await else {
                continue;
            };
            if let Some(is_bad) = pick.gauge.read(&stats)
                && pick.ladder.note(is_bad, Instant::now())
            {
                pick.is_changing = true;
                let is_short = pick.ladder.step() == 1;
                log::info!(
                    "the sound of a share is taken {}",
                    if is_short {
                        "small, as it broke up"
                    } else {
                        "whole again"
                    }
                );
                self.settle_sound(&participant);
                for publication in participant.track_publications().into_values() {
                    self.hold(&publication, is_short);
                }
            }
        }
    }

    /// Has what belongs to a share wait before it is played.
    fn hold(&self, publication: &RemoteTrackPublication, is_short: bool) {
        if !matches!(
            publication.source(),
            TrackSource::Screenshare | TrackSource::ScreenshareAudio
        ) {
            return;
        }
        let transceiver = match publication.track() {
            Some(RemoteTrack::Audio(track)) => track.transceiver(),
            Some(RemoteTrack::Video(track)) => track.transceiver(),
            None => None,
        };
        if let Some(transceiver) = transceiver {
            let least = if is_short { buffer::IN_TROUBLE } else { buffer::USUAL };
            buffer::hold(&transceiver.receiver(), least);
        }
    }

    fn receive(&mut self, participant: &RemoteParticipant, publication: &RemoteTrackPublication) {
        let (member, track) = (participant.identity().to_string(), publication.sid().to_string());
        let cryptors = self.room.e2ee_manager().frame_cryptors();
        if let Some(cryptor) = cryptors.get(&(participant.identity(), publication.sid())) {
            // LiveKit tells whose track it is, and not which of theirs.
            let (told, track, member) = (self.states.0.clone(), track.clone(), member.clone());
            cryptor.on_state_change(Some(Box::new(move |_, state| {
                let (track, member) = (track.clone(), member.clone());
                let _ = told.send(Occurrence::Encrypted { track, member, state });
            })));
        }
        self.set_volume(&member, publication);
        let is_short = self.picks.get(&member).is_some_and(|pick| pick.ladder.step() == 1);
        self.hold(publication, is_short);
        let lens = match publication.source() {
            TrackSource::Camera => Lens::Camera,
            TrackSource::Screenshare => Lens::Screen,
            _ => return,
        };
        let feed = TheirFeed {
            member,
            lens,
            publication: publication.clone(),
            viewer: None,
        };
        // Nothing comes of it until it is drawn.
        publication.set_enabled(false);
        let id = *self.ids.entry(track).or_insert_with(|| self.lanes.new_feed());
        self.feeds.insert(id, feed);
        self.show(id);
        self.tell_feeds();
    }

    fn lose(&mut self, track: &TrackSid) {
        self.trust.forget_track(track.as_str());
        self.asked_twice.remove(track.as_str());
        if let Some(id) = self.ids.get(track.as_str()) {
            self.feeds.remove(id);
        }
        self.tell_encryption();
        self.tell_feeds();
    }

    fn ask_again(&mut self, participant: &RemoteParticipant, track: &TrackSid) {
        let publication = participant.get_track_publication(track);
        if self.asked_twice.insert(track.to_string()) {
            if let Some(publication) = publication {
                publication.set_subscribed(true);
            }
            return;
        }
        let member = participant.identity().to_string();
        self.report.report(Event::NotReceived { member }, &[]);
    }

    fn note_state(&mut self, track: &str, member: &str, state: EncryptionState) {
        if self.trust.state(track, member, state) {
            self.apply_hearing();
            self.tell_encryption();
            self.tell_feeds();
        }
    }

    pub fn hear(&mut self, hearing: Hearing) {
        self.hearing = hearing;
        self.apply_hearing();
    }

    fn apply_hearing(&self) {
        for participant in self.room.remote_participants().into_values() {
            for publication in participant.track_publications().into_values() {
                self.set_volume(participant.identity().as_str(), &publication);
            }
        }
    }

    fn set_volume(&self, member: &str, publication: &RemoteTrackPublication) {
        let Some(RemoteTrack::Audio(track)) = publication.track() else {
            return;
        };
        let own = match publication.source() {
            TrackSource::ScreenshareAudio => &self.hearing.shares,
            _ => &self.hearing.voices,
        };
        let is_trusted = self.trust.trusts(publication.sid().as_str(), member)
            && (publication.source() != TrackSource::ScreenshareAudio || self.is_heard(member, publication));
        let wanted = own.get(member).copied().unwrap_or(self.hearing.usual);
        volume::set(&track.rtc_track(), if is_trusted { wanted } else { 0. });
    }

    pub fn see(&mut self, seeing: Seeing) {
        self.seeing = seeing;
        self.apply_seeing();
        for id in Vec::from_iter(self.feeds.keys().copied()) {
            self.show(id);
        }
        self.tell_feeds();
    }

    fn apply_seeing(&mut self) {
        for participant in self.room.remote_participants().into_values() {
            let member = participant.identity().to_string();
            for publication in participant.track_publications().into_values() {
                self.settle(&member, &publication);
            }
        }
    }

    /// `None` once nobody sees it.
    pub fn draw(&mut self, id: FeedId, drawn: Option<Drawn>) {
        match drawn {
            Some(drawn) => drop(self.drawn.insert(id, drawn)),
            None => drop(self.drawn.remove(&id)),
        }
        self.show(id);
    }

    fn show(&mut self, id: FeedId) {
        let is_wanted = |feed: &TheirFeed| self.wants(&feed.member, &feed.publication);
        let drawn = self.drawn.get(&id).copied();
        let drawn = drawn.filter(|_| self.feeds.get(&id).is_some_and(is_wanted));
        let Some(feed) = self.feeds.get_mut(&id) else {
            return;
        };
        let Some(drawn) = drawn else {
            feed.viewer = None;
            feed.publication.set_enabled(false);
            return;
        };
        feed.publication.set_enabled(true);
        let version = match feed.lens {
            Lens::Screen => self
                .seeing
                .watched_shares
                .get(&feed.member)
                .copied()
                .unwrap_or_default(),
            _ => Version::Automatic,
        };
        // The media server never sends more than the connection carries, so this is the most there may be.
        match version {
            Version::Automatic => {
                let size = drawn.size;
                feed.publication
                    .update_video_dimensions(TrackDimension(size.width, size.height));
            }
            Version::High => feed.publication.set_video_quality(VideoQuality::High),
            Version::Medium => feed.publication.set_video_quality(VideoQuality::Medium),
            Version::Low => feed.publication.set_video_quality(VideoQuality::Low),
        }
        match (&feed.viewer, feed.publication.track()) {
            (Some(viewer), _) => viewer.set(drawn),
            (None, Some(RemoteTrack::Video(track))) => {
                feed.viewer = Some(Viewer::open(&track, id, drawn, self.report.clone()));
            }
            _ => {}
        }
    }

    fn tell_feeds(&mut self) {
        let mut feeds = Feeds::default();
        for (lens, is_sent) in [
            (Lens::Camera, self.camera.is_some()),
            (Lens::Screen, self.share.is_some()),
        ] {
            if is_sent {
                feeds.feeds.push(Feed {
                    id: lens.feed(),
                    member: None,
                    of: lens,
                });
            }
        }
        for participant in self.room.remote_participants().into_values() {
            let member = participant.identity().to_string();
            for publication in participant.track_publications().into_values() {
                let is_trusted = self.trust.trusts(publication.sid().as_str(), &member);
                match (publication.source(), is_trusted) {
                    (TrackSource::Camera, false) => drop(feeds.untrusted_cameras.insert(member.clone())),
                    (TrackSource::Screenshare, false) => drop(feeds.untrusted_shares.insert(member.clone())),
                    (TrackSource::Screenshare, true) => drop(feeds.shares.insert(member.clone())),
                    _ => {}
                }
            }
        }
        let theirs = self.feeds.iter().filter(|(_, feed)| {
            let track = feed.publication.sid();
            let is_trusted = self.trust.trusts(track.as_str(), &feed.member);
            is_trusted && self.wants(&feed.member, &feed.publication) && !feed.publication.is_muted()
        });
        let mut theirs: Vec<_> = theirs
            .map(|(id, feed)| Feed {
                id: *id,
                member: Some(feed.member.clone()),
                of: feed.lens,
            })
            .collect();
        theirs.sort_by_key(|feed| feed.id);
        feeds.feeds.extend(theirs);
        if self.told.feeds.as_ref() != Some(&feeds) {
            self.report.report(Event::Feeds(feeds.clone()), &[]);
            self.told.feeds = Some(feeds);
        }
    }

    fn tell_encryption(&mut self) {
        let encryption = self.trust.encryption();
        if self.told.encryption != Some(encryption) {
            self.told.encryption = Some(encryption);
            self.report.report(Event::Encryption(encryption), &[]);
        }
    }

    // What this device sends.

    fn tell_rights(&mut self) {
        if self.told.rights != Some(self.rights) {
            self.told.rights = Some(self.rights);
            self.report.report(Event::Rights(self.rights), &[]);
        }
    }

    async fn take_rights(&mut self, rights: Rights) {
        let before = std::mem::replace(&mut self.rights, rights);
        // Before the app hears of it, who may ask for the camera again at once.
        if before.camera && !rights.camera && self.camera.is_some() {
            self.end_camera(Some(Stopped::NotAllowed)).await;
        }
        if before.screen && !rights.screen && self.share.is_some() {
            self.end_share(Some(Stopped::NotAllowed)).await;
        }
        if before.screen_sound && !rights.screen_sound {
            self.end_share_sound(Some(Stopped::NotAllowed)).await;
        }
        self.tell_rights();
        if rights.microphone != before.microphone {
            // The media server drops the track without a word, so there is another once it is allowed again.
            if let Some(publication) = self.microphone.take().filter(|_| !rights.microphone) {
                self.unpublish(&publication).await;
                let _ = self.devices.record(false);
            }
            self.apply_microphone().await;
        }
    }

    pub async fn set_microphone(&mut self, is_on: bool) {
        self.wants_microphone = is_on;
        // It is another try, whatever came of the last one.
        self.told.microphone = None;
        self.apply_microphone().await;
    }

    pub fn set_sound(&mut self, sound: &Sound) {
        self.devices.set(sound);
    }

    async fn apply_microphone(&mut self) {
        let is_on = self.wants_microphone && self.rights.microphone;
        if !is_on {
            if let Some(publication) = &self.microphone {
                publication.mute();
                if let Err(error) = self.devices.record(false) {
                    log::warn!("the microphone is muted, but still open: {error}");
                }
            }
            return;
        }
        let opened = match &self.microphone {
            Some(publication) => {
                let recording = self.devices.record(true);
                publication.unmute();
                recording
            }
            None => self.publish_microphone().await,
        };
        let works = opened.is_ok();
        if let Err(error) = opened {
            log::warn!("the microphone could not be opened: {error}");
        }
        if self.told.microphone != Some(works) {
            self.told.microphone = Some(works);
            self.report.report(Event::Microphone { works }, &[]);
        }
    }

    async fn publish_microphone(&mut self) -> Result<(), String> {
        let source = self.devices.microphone().ok_or("there is none")?;
        let track = LocalAudioTrack::create_audio_track("microphone", source);
        let options = TrackPublishOptions {
            source: TrackSource::Microphone,
            // Enough for speech. Silence is sent as nothing, which most of a call is.
            audio_encoding: Some(AudioEncoding { max_bitrate: 24_000 }),
            dtx: true,
            ..Default::default()
        };
        let participant = self.room.local_participant();
        let published = participant.publish_track(LocalTrack::Audio(track), options);
        let publication = published.await.map_err(|error| error.to_string())?;
        self.use_slot();
        self.microphone = Some(publication);
        self.devices.record(true)
    }

    pub async fn start_camera(&mut self, camera: &Camera) {
        self.end_camera(None).await;
        let plan = versions::of_camera(camera.height);
        match self.publish(plan, "camera", false).await {
            Ok((publication, source)) => {
                self.lanes.set(Lens::Camera, |course| course.to = Some(source));
                self.camera = Some(publication);
                // First what there is to draw, and then that it is on.
                self.tell_feeds();
                self.report.report(Event::Camera { is_on: true, why: None }, &[]);
            }
            Err(why) => self.report.report(
                Event::Camera {
                    is_on: false,
                    why: Some(why),
                },
                &[],
            ),
        }
        self.tell_feeds();
    }

    /// Without `why` the app said so, and needs not be told.
    pub async fn end_camera(&mut self, why: Option<Stopped>) {
        let Some(publication) = self.camera.take() else {
            return;
        };
        self.lanes.set(Lens::Camera, |course| course.to = None);
        self.unpublish(&publication).await;
        if why.is_some() {
            self.report.report(Event::Camera { is_on: false, why }, &[]);
        }
        self.tell_feeds();
    }

    pub async fn start_share(&mut self, quality: ShareQuality) {
        self.end_share(None).await;
        match self.publish(versions::of_share(quality), "screen", true).await {
            Ok((publication, source)) => {
                self.lanes.set(Lens::Screen, |course| course.to = Some(source));
                self.share = Some(Share {
                    publication,
                    meter: Meter::new(),
                    is_due: false,
                    sending: Sending::default(),
                });
                self.tell_feeds();
                self.report.report(Event::Share { is_on: true, why: None }, &[]);
            }
            Err(why) => self.report.report(
                Event::Share {
                    is_on: false,
                    why: Some(why),
                },
                &[],
            ),
        }
        self.tell_feeds();
    }

    pub async fn end_share(&mut self, why: Option<Stopped>) {
        let Some(share) = self.share.take() else {
            return;
        };
        self.lanes.set(Lens::Screen, |course| course.to = None);
        self.unpublish(&share.publication).await;
        if why.is_some() {
            self.end_share_sound(None).await;
            self.report.report(Event::Share { is_on: false, why }, &[]);
        }
        self.tell_feeds();
    }

    pub async fn start_share_sound(&mut self) {
        self.end_share_sound(None).await;
        if let Err(why) = self.publish_share_sound().await {
            self.report.report(Event::ShareSoundStopped { why }, &[]);
        }
    }

    async fn publish_share_sound(&mut self) -> Result<(), Stopped> {
        let (source, sounds) = ShareSounds::new();
        let whole = self.send_sound(WHOLE, source, SOUND_BITS[0]).await?;
        self.lanes.set_share_sound(Some(sounds));
        self.share_sound = Some(ShareSound {
            whole,
            small: None,
            ladder: Ladder::new(SOUND_BITS.len() - 1),
        });
        self.split_share_sound(self.splits_sound).await;
        Ok(())
    }

    async fn send_sound(
        &self,
        name: &str,
        source: NativeAudioSource,
        bits: u64,
    ) -> Result<LocalTrackPublication, Stopped> {
        let track = LocalAudioTrack::create_audio_track(name, RtcAudioSource::Native(source));
        let options = TrackPublishOptions {
            source: TrackSource::ScreenshareAudio,
            // As music: what is right for speech would cut a film's quiet passages to nothing.
            audio_encoding: Some(AudioEncoding { max_bitrate: bits }),
            dtx: false,
            stream: versions::SHARE.into(),
            ..Default::default()
        };
        let track = LocalTrack::Audio(track);
        self.send(track, options, |rights| rights.screen_sound).await
    }

    /// Whether the sound may go out in two versions, of which everybody takes the one that their connection carries.
    pub async fn split_share_sound(&mut self, may: bool) {
        self.splits_sound = may;
        let Some(sound) = &mut self.share_sound else {
            return;
        };
        if !may {
            if let Some(small) = sound.small.take() {
                self.lanes.change_share_sound(ShareSounds::join);
                self.unpublish(&small).await;
            }
            return;
        }
        if sound.small.is_some() {
            return;
        }
        let Some(source) = self.lanes.change_share_sound(ShareSounds::split) else {
            return;
        };
        match self.send_sound(SMALL, source, SMALL_BITS).await {
            Ok(small) => {
                if let Some(sound) = &mut self.share_sound {
                    sound.small = Some(small);
                }
            }
            // The whole one goes on.
            Err(why) => {
                log::warn!("the small version of the share's sound is not sent: {why:?}");
                self.lanes.change_share_sound(ShareSounds::join);
            }
        }
    }

    async fn measure_share(&mut self) {
        let Some(share) = &mut self.share else {
            return;
        };
        share.is_due = !share.is_due;
        if share.is_due
            && let Some(LocalTrack::Video(track)) = share.publication.track()
            && let Some(sending) = share.meter.read(&track).await
        {
            let sound = self.share_sound.as_ref().map(|sound| {
                if sound.ladder.step() + 1 == SOUND_BITS.len() {
                    SentSound::Mono
                } else {
                    SentSound::Stereo
                }
            });
            share.sending = Sending { sound, ..sending };
            self.report.report(Event::Sending(share.sending), &[]);
        }
    }

    /// Sends less of a share's sound when the connection is short, and the picture has given way already.
    async fn measure_sound(&mut self) {
        let picture = self.share.as_ref().and_then(|share| share.sending.size);
        let (Some(picture), Some(sound)) = (picture, &mut self.share_sound) else {
            return;
        };
        let Some(LocalTrack::Audio(track)) = sound.whole.track() else {
            return;
        };
        let Ok(stats) = track.get_stats().await else {
            return;
        };
        let is_small = picture.width.min(picture.height) <= SMALL_PICTURE;
        if !sound.ladder.note(is_small && steady::is_short(&stats), Instant::now()) {
            return;
        }
        let step = sound.ladder.step();
        log::info!("the share's sound goes out at step {step}");
        self.lanes
            .change_share_sound(|sounds| sounds.is_mono = step + 1 == SOUND_BITS.len());
        let Some(sender) = track.transceiver().map(|transceiver| transceiver.sender()) else {
            return;
        };
        let mut parameters = sender.parameters();
        for encoding in &mut parameters.encodings {
            encoding.max_bitrate = Some(SOUND_BITS[step]);
        }
        if let Err(error) = sender.set_parameters(parameters) {
            log::warn!("the share's sound goes out as it did: {error}");
        }
    }

    /// Without `why` the app said so, or knows that the share is over.
    pub async fn end_share_sound(&mut self, why: Option<Stopped>) {
        let Some(sound) = self.share_sound.take() else {
            return;
        };
        self.lanes.set_share_sound(None);
        for publication in [Some(sound.whole), sound.small].into_iter().flatten() {
            self.unpublish(&publication).await;
        }
        if let Some(why) = why {
            self.report.report(Event::ShareSoundStopped { why }, &[]);
        }
    }

    pub fn is_sharing(&self) -> bool {
        self.share.is_some()
    }

    async fn publish(
        &self,
        plan: Plan,
        name: &str,
        is_screen: bool,
    ) -> Result<(LocalTrackPublication, NativeVideoSource), Stopped> {
        let source = NativeVideoSource::new(plan.resolution(), is_screen);
        let track = LocalVideoTrack::create_video_track(name, RtcVideoSource::Native(source.clone()));
        let is_allowed = |rights: Rights| if is_screen { rights.screen } else { rights.camera };
        let publication = self.send(LocalTrack::Video(track), plan.options, is_allowed).await?;
        Ok((publication, source))
    }

    async fn send(
        &self,
        track: LocalTrack,
        options: TrackPublishOptions,
        is_allowed: impl Fn(Rights) -> bool,
    ) -> Result<LocalTrackPublication, Stopped> {
        if !is_allowed(self.rights) {
            return Err(Stopped::NotAllowed);
        }
        let published = self.room.local_participant().publish_track(track, options).await;
        let publication = match published {
            Ok(publication) => publication,
            Err(error) => return Err(self.why_not(&error.to_string(), is_allowed).await),
        };
        if !self
            .trust
            .allows(publication.encryption_type(), &publication.mime_type())
        {
            self.unpublish(&publication).await;
            return Err(Stopped::NotEncrypted);
        }
        self.use_slot();
        Ok(publication)
    }

    /// The right to send may be taken away in the middle of it, and then the refusal can be quicker than the news of that.
    async fn why_not(&self, reason: &str, is_allowed: impl Fn(Rights) -> bool) -> Stopped {
        // The reason's name in LiveKit's protocol, which it puts into its error.
        if reason.contains("NOT_ALLOWED") {
            return Stopped::NotAllowed;
        }
        let told = async {
            while is_allowed(rights_in(&self.room)) {
                sleep(Duration::from_millis(20)).await;
            }
        };
        match timeout(TO_BE_TOLD, told).await {
            Ok(()) => Stopped::NotAllowed,
            Err(_) => Stopped::Failed { reason: reason.into() },
        }
    }

    async fn unpublish(&self, publication: &LocalTrackPublication) {
        let gone = self.room.local_participant().unpublish_track(&publication.sid()).await;
        if let Err(error) = gone {
            log::debug!("a track was gone already: {error}");
        }
    }

    /// What goes out in the clear would be seen by the media server, so it does not stay. This is the only thing
    /// between the two, and also looks at what LiveKit publishes again by itself.
    async fn has_published(&mut self, publication: &LocalTrackPublication) {
        self.use_slot();
        if self
            .trust
            .allows(publication.encryption_type(), &publication.mime_type())
        {
            return;
        }
        let track = publication.sid();
        let is = |kept: Option<&LocalTrackPublication>| kept.is_some_and(|kept| kept.sid() == track);
        if is(self.camera.as_ref()) {
            self.end_camera(Some(Stopped::NotEncrypted)).await;
        } else if is(self.share.as_ref().map(|share| &share.publication)) {
            self.end_share(Some(Stopped::NotEncrypted)).await;
        } else if self
            .share_sound
            .as_ref()
            .is_some_and(|sound| is(Some(&sound.whole)) || is(sound.small.as_ref()))
        {
            self.end_share_sound(Some(Stopped::NotEncrypted)).await;
        } else if is(self.microphone.as_ref()) {
            self.microphone = None;
            self.unpublish(publication).await;
            self.report.report(Event::Microphone { works: false }, &[]);
        }
    }

    /// The media server took it, or its room was made anew.
    fn has_been_withdrawn(&mut self, track: &TrackSid) {
        let is = |kept: Option<&LocalTrackPublication>| kept.is_some_and(|kept| kept.sid() == *track);
        let why = Some(Stopped::NotAllowed);
        if is(self.camera.as_ref()) {
            self.camera = None;
            self.lanes.set(Lens::Camera, |course| course.to = None);
            self.report.report(Event::Camera { is_on: false, why }, &[]);
        } else if is(self.share.as_ref().map(|share| &share.publication)) {
            self.share = None;
            self.lanes.set(Lens::Screen, |course| course.to = None);
            self.report.report(Event::Share { is_on: false, why }, &[]);
        } else if let Some(sound) = self.share_sound.as_mut().filter(|sound| is(sound.small.as_ref())) {
            sound.small = None;
            self.lanes.change_share_sound(ShareSounds::join);
        } else if is(self.share_sound.as_ref().map(|sound| &sound.whole)) {
            self.share_sound = None;
            self.lanes.set_share_sound(None);
            let why = Stopped::NotAllowed;
            self.report.report(Event::ShareSoundStopped { why }, &[]);
        } else if is(self.microphone.as_ref()) {
            self.microphone = None;
        }
        self.trust.forget_track(track.as_str());
        self.tell_feeds();
    }

    // The key.

    pub fn set_key(&mut self, key: &MediaKey) {
        if let Some(keys) = &self.keys {
            self.slot = key.slot.into();
            keys.set_shared_key(key.key.clone(), self.slot);
            self.use_slot();
            self.trust.has_new_key();
            self.apply_hearing();
            self.tell_encryption();
            self.tell_feeds();
        }
    }

    /// A new track always starts on slot 0, whatever key came last, so every one is told after it is published.
    fn use_slot(&self) {
        for cryptor in self.room.e2ee_manager().frame_cryptors().values() {
            cryptor.set_key_index(self.slot);
        }
    }

    // The end.

    /// Every device is let go of at once. Only then the media server is told, which may take a moment.
    pub fn end(self) {
        self.lanes.set(Lens::Camera, |course| course.to = None);
        self.lanes.set(Lens::Screen, |course| course.to = None);
        self.lanes.set_share_sound(None);
        if self.microphone.is_some() {
            let _ = self.devices.record(false);
        }
        let Self {
            room, feeds, devices, ..
        } = self;
        drop((feeds, devices));
        tokio::spawn(async move {
            match timeout(CLOSING, room.close()).await {
                Ok(Ok(())) | Ok(Err(RoomError::AlreadyClosed)) => {}
                Ok(Err(error)) => log::warn!("the call did not end cleanly: {error}"),
                Err(_) => log::warn!("the media server did not hear that the call ended"),
            }
        });
    }
}

fn left(reason: DisconnectReason) -> Left {
    match reason {
        DisconnectReason::ClientInitiated => Left::HungUp,
        DisconnectReason::DuplicateIdentity => Left::Replaced,
        DisconnectReason::ParticipantRemoved => Left::Removed,
        DisconnectReason::RoomDeleted | DisconnectReason::ServerShutdown | DisconnectReason::RoomClosed => Left::Ended,
        _ => Left::Lost,
    }
}

fn rights_in(room: &Room) -> Rights {
    let permission = room.local_participant().permission();
    rights_of(permission.map(|permission| (permission.can_publish, permission.can_publish_sources)))
}

/// `permission` is whether anything may be sent at all, and which sources may.
fn rights_of(permission: Option<(bool, Vec<i32>)>) -> Rights {
    let everything = Rights {
        microphone: true,
        camera: true,
        screen: true,
        screen_sound: true,
    };
    let Some((may_send, sources)) = permission else {
        return everything;
    };
    if !may_send {
        return Rights::default();
    }
    // LiveKit means all of them by naming none.
    if sources.is_empty() {
        return everything;
    }
    // The numbers of its `TrackSource`.
    Rights {
        camera: sources.contains(&1),
        microphone: sources.contains(&2),
        screen: sources.contains(&3),
        screen_sound: sources.contains(&4),
    }
}

/// The call's key in its slot. LiveKit always fills slot 0 too, so that one gets a key nobody knows: until a new
/// track is moved to the right slot, nobody hears it, instead of anybody who ever had the key of slot 0.
fn key_ring(key: &MediaKey) -> KeyProvider {
    let options = KeyProviderOptions {
        // An old key never derives a new one: only the group hands those out.
        ratchet_window_size: 0,
        failure_tolerance: -1,
        key_ring_size: KEY_RING,
        ..Default::default()
    };
    let mut unknown = [0; 32];
    getrandom::fill(&mut unknown).expect("the system has random numbers");
    let keys = KeyProvider::with_shared_key(options, unknown.to_vec());
    keys.set_shared_key(key.key.clone(), key.slot.into());
    keys
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn what_may_be_sent_is_read_source_by_source() {
        let rights = |may_send, sources: &[i32]| rights_of(Some((may_send, sources.to_vec())));
        assert_eq!(rights(false, &[1, 2, 3, 4]), Rights::default());
        let window = rights(true, &[2, 3, 4]);
        assert!(window.microphone && window.screen && window.screen_sound && !window.camera);
        assert!(!rights(true, &[2, 3]).screen_sound);
        assert!(rights(true, &[]).camera && rights_of(None).screen);
    }
}
