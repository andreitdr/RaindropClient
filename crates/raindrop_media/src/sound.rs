//! The microphone and the speakers.

use std::{borrow::Cow, time::Duration};

use livekit::{
    AudioProcessingOptions, PlatformAudio, PlayoutDeviceId, RecordingDeviceId,
    webrtc::{
        audio_frame::AudioFrame,
        audio_source::{AudioSourceOptions, RtcAudioSource, native::NativeAudioSource},
    },
};
use raindrop_media_api::{Device, SOUND_RATE, Sound};
use tokio::{sync::mpsc, task::AbortHandle};

const RATE: u32 = SOUND_RATE;

/// Open for as long as a call goes on: WebRTC plays every track there is on them.
pub enum Devices {
    /// Phones route sound by themselves, so what is wanted counts on desktops only.
    Real { audio: PlatformAudio, wanted: Sound },
    Tone {
        source: NativeAudioSource,
        playing: AbortHandle,
    },
    /// A machine without any can still look at what is shown, and be seen.
    None,
}

impl Devices {
    pub fn open(wanted: &Sound) -> Self {
        if wanted.is_tone {
            let source = NativeAudioSource::new(AudioSourceOptions::default(), RATE, 1, 100);
            let playing = tokio::spawn(play_tone(source.clone())).abort_handle();
            return Self::Tone { source, playing };
        }
        match PlatformAudio::new() {
            Ok(audio) => {
                let mut devices = Self::Real {
                    audio,
                    wanted: Sound::default(),
                };
                devices.set(wanted);
                devices
            }
            Err(error) => {
                log::warn!("there are no sound devices: {error}");
                Self::None
            }
        }
    }

    pub fn set(&mut self, next: &Sound) {
        let Self::Real { audio, wanted } = self else {
            return;
        };
        // One that is gone leaves what there is: the choice is kept for when it is back.
        if let Some(id) = next
            .microphone
            .as_deref()
            .filter(|_| next.microphone != wanted.microphone)
            && let Err(error) = audio.switch_recording_device(&RecordingDeviceId::from_unchecked_guid(id))
        {
            log::warn!("the chosen microphone is not used: {error}");
        }
        if let Some(id) = next.speaker.as_deref().filter(|_| next.speaker != wanted.speaker)
            && let Err(error) = audio.switch_playout_device(&PlayoutDeviceId::from_unchecked_guid(id))
        {
            log::warn!("the chosen speaker is not used: {error}");
        }
        let processing = AudioProcessingOptions {
            echo_cancellation: next.cancels_echo,
            noise_suppression: next.suppresses_noise,
            auto_gain_control: next.evens_volume,
            ..Default::default()
        };
        if let Err(error) = audio.configure_audio_processing(processing) {
            log::warn!("the microphone's sound is not processed as chosen: {error}");
        }
        *wanted = next.clone();
    }

    /// What a microphone's track is made of. `None` where there is no microphone.
    pub fn microphone(&self) -> Option<RtcAudioSource> {
        match self {
            Self::Real { audio, .. } => audio.recording_devices().next().map(|_| audio.rtc_source()),
            Self::Tone { source, .. } => Some(RtcAudioSource::Native(source.clone())),
            Self::None => None,
        }
    }

    /// Lets go of the microphone while it is muted, so that the system does not say that it is in use.
    pub fn record(&self, is_on: bool) -> Result<(), String> {
        let Self::Real { audio, .. } = self else {
            return Ok(());
        };
        let done = if is_on {
            audio.start_recording()
        } else {
            audio.stop_recording()
        };
        done.map_err(|error| error.to_string())
    }
}

impl Drop for Devices {
    fn drop(&mut self) {
        if let Self::Tone { playing, .. } = self {
            playing.abort();
        }
    }
}

/// Every microphone, and every speaker.
pub fn list() -> (Vec<Device>, Vec<Device>) {
    let audio = match PlatformAudio::new() {
        Ok(audio) => audio,
        Err(error) => {
            log::warn!("there are no sound devices: {error}");
            return Default::default();
        }
    };
    let microphones = audio.recording_devices().map(|device| Device {
        id: device.id.to_string(),
        name: device.name,
    });
    let speakers = audio.playout_devices().map(|device| Device {
        id: device.id.to_string(),
        name: device.name,
    });
    (microphones.collect(), speakers.collect())
}

/// Takes a shared window's sound into the call, for as long as whoever gives it can.
pub type WindowSound = mpsc::Sender<Vec<i16>>;

/// Pieces that may wait. What comes while there are as many is left out, as late sound is of no use.
const MOST_WAITING: usize = 20;

pub fn of_window() -> (NativeAudioSource, WindowSound) {
    let source = NativeAudioSource::new(AudioSourceOptions::default(), RATE, 2, 100);
    let (sound, mut pieces) = mpsc::channel::<Vec<i16>>(MOST_WAITING);
    let playing = source.clone();
    tokio::spawn(async move {
        while let Some(piece) = pieces.recv().await {
            let frame = AudioFrame {
                samples_per_channel: (piece.len() / 2) as u32,
                data: Cow::Owned(piece),
                sample_rate: RATE,
                num_channels: 2,
            };
            if playing.capture_frame(&frame).await.is_err() {
                return;
            }
        }
    });
    (source, sound)
}

async fn play_tone(source: NativeAudioSource) {
    let step = RATE / 100;
    let mut ticks = tokio::time::interval(Duration::from_millis(10));
    for start in (0..u32::MAX).step_by(step as usize) {
        ticks.tick().await;
        let sample = |at: u32| ((at % RATE) as f32 * 440. * std::f32::consts::TAU / RATE as f32).sin();
        let samples: Vec<_> = (start..start + step).map(|at| (sample(at) * 12_000.) as i16).collect();
        let frame = AudioFrame {
            data: Cow::Owned(samples),
            sample_rate: RATE,
            num_channels: 1,
            samples_per_channel: step,
        };
        if source.capture_frame(&frame).await.is_err() {
            return;
        }
    }
}
