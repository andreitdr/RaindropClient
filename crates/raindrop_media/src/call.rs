//! One call at a time.

use std::sync::Arc;

use livekit::{
    PlatformAudio, RoomError,
    e2ee::{
        E2eeOptions, EncryptionType,
        key_provider::{KeyProvider, KeyProviderOptions},
    },
    options::TrackPublishOptions,
    prelude::*,
    webrtc::native::frame_cryptor::EncryptionState,
};
use raindrop_media_api::{Command, Event, Join, MediaKey};
use tokio::sync::mpsc::{UnboundedReceiver, unbounded_channel};

use crate::engine::Report;

/// Slots in the ring, so a frame that was on its way when the key changed can still be read.
const KEY_RING: i32 = 16;

struct Call {
    room: Room,
    keys: Option<KeyProvider>,
    slot: i32,
    /// Keeps the microphone and the speakers open.
    _audio: Option<PlatformAudio>,
}

/// Follows commands until nobody can send any.
pub async fn run(mut commands: UnboundedReceiver<Command>, report: Arc<dyn Report>) {
    let mut call: Option<Call> = None;
    // Never closed by itself: the sender lives as long as this function.
    let (_silence, silent) = unbounded_channel();
    let mut events = silent;
    loop {
        tokio::select! {
            command = commands.recv() => match command {
                Some(Command::Join(join)) => {
                    leave(call.take()).await;
                    match Call::join(join, &*report).await {
                        Ok((joined, room_events)) => {
                            call = Some(joined);
                            events = room_events;
                            report.report(Event::Joined, &[]);
                        }
                        Err(error) => report.report(Event::Left { reason: error.to_string() }, &[]),
                    }
                }
                Some(Command::SetKey(key)) => {
                    if let Some(call) = &mut call {
                        call.set_key(&key);
                    }
                }
                Some(Command::Leave) => {
                    if call.is_some() {
                        leave(call.take()).await;
                        report.report(Event::Left { reason: "left".into() }, &[]);
                    }
                }
                Some(_) => {}
                None => return leave(call.take()).await,
            },
            Some(event) = events.recv() => {
                if let (Some(call), RoomEvent::LocalTrackPublished { .. }) = (&call, &event) {
                    call.use_slot();
                }
                match event {
                    RoomEvent::E2eeStateChanged { participant, state } => report.report(
                        Event::Encryption {
                            member: participant.identity().to_string(),
                            trusted: matches!(state, EncryptionState::Ok | EncryptionState::New),
                        },
                        &[],
                    ),
                    RoomEvent::ActiveSpeakersChanged { speakers } => {
                        let members = speakers.iter().map(|speaker| speaker.identity().to_string()).collect();
                        report.report(Event::Speaking { members }, &[]);
                    }
                    RoomEvent::Disconnected { reason } if call.take().is_some() => {
                        report.report(Event::Left { reason: format!("{reason:?}") }, &[]);
                    }
                    _ => {}
                }
            }
        }
    }
}

async fn leave(call: Option<Call>) {
    if let Some(call) = call
        && let Err(error) = call.room.close().await
    {
        log::warn!("the call did not end cleanly: {error}");
    }
}

impl Call {
    async fn join(join: Join, report: &dyn Report) -> Result<(Self, UnboundedReceiver<RoomEvent>), RoomError> {
        // A machine without a sound device can still listen in on what is shown, and be seen.
        let audio = PlatformAudio::new();
        let keys = join.key.as_ref().map(key_ring);
        let mut options = RoomOptions::default();
        options.dynacast = true;
        options.flex_fec = false;
        options.encryption = keys.clone().map(|key_provider| E2eeOptions {
            encryption_type: EncryptionType::Gcm,
            key_provider,
        });
        let (room, events) = Room::connect(&join.url, &join.token, options).await?;
        let call = Self {
            room,
            keys,
            slot: join.key.map_or(0, |key| key.slot.into()),
            _audio: audio.as_ref().ok().cloned(),
        };
        if join.microphone {
            let audio = match audio {
                Ok(audio) => audio,
                Err(error) => {
                    let reason = error.to_string();
                    report.report(Event::MicrophoneFailed { reason }, &[]);
                    return Ok((call, events));
                }
            };
            let track = LocalAudioTrack::create_audio_track("microphone", audio.rtc_source());
            let options = TrackPublishOptions {
                source: TrackSource::Microphone,
                ..Default::default()
            };
            call.room
                .local_participant()
                .publish_track(LocalTrack::Audio(track), options)
                .await?;
            call.use_slot();
        }
        Ok((call, events))
    }

    fn set_key(&mut self, key: &MediaKey) {
        if let Some(keys) = &self.keys {
            self.slot = key.slot.into();
            keys.set_shared_key(key.key.clone(), self.slot);
            self.use_slot();
        }
    }

    /// A new track always starts on slot 0, whatever key came last, so every one is told after it is published.
    fn use_slot(&self) {
        for cryptor in self.room.e2ee_manager().frame_cryptors().values() {
            cryptor.set_key_index(self.slot);
        }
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
