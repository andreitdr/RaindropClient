//! The microphone and the speakers.

use std::{borrow::Cow, time::Duration};

use livekit::{
    AudioProcessingOptions, PlatformAudio,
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
    Real {
        audio: PlatformAudio,
        /// `None` until the first was set.
        wanted: Option<Sound>,
    },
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
                let mut devices = Self::Real { audio, wanted: None };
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
        #[cfg(not(any(target_os = "ios", target_os = "android")))]
        choice::apply(audio, wanted.as_ref(), next);
        let processing = AudioProcessingOptions {
            echo_cancellation: next.cancels_echo,
            noise_suppression: next.suppresses_noise,
            auto_gain_control: next.evens_volume,
            ..Default::default()
        };
        if let Err(error) = audio.configure_audio_processing(processing) {
            log::warn!("the microphone's sound is not processed as chosen: {error}");
        }
        *wanted = Some(next.clone());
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

/// Every microphone, and every speaker. Whichever the system takes by itself is for the app to offer.
pub fn list() -> (Vec<Device>, Vec<Device>) {
    let audio = match PlatformAudio::new() {
        Ok(audio) => audio,
        Err(error) => {
            log::warn!("there are no sound devices: {error}");
            return Default::default();
        }
    };
    (
        microphones(&audio).filter(|device| !is_usual(device)).collect(),
        speakers(&audio).filter(|device| !is_usual(device)).collect(),
    )
}

fn microphones(audio: &PlatformAudio) -> impl Iterator<Item = Device> {
    audio.recording_devices().map(|device| Device {
        id: device.id.to_string(),
        name: device.name,
    })
}

fn speakers(audio: &PlatformAudio) -> impl Iterator<Item = Device> {
    audio.playout_devices().map(|device| Device {
        id: device.id.to_string(),
        name: device.name,
    })
}

/// WebRTC also lists the system's default as if it were a device, before the real ones. A Mac's has an id of its own.
/// Linux gives no ids, so there it is the first, by its name. Windows lists none.
fn is_usual(device: &Device) -> bool {
    device.id == "default" || (device.id == "index:0" && device.name.starts_with("default"))
}

/// Which devices a call uses, on a computer.
#[cfg(not(any(target_os = "ios", target_os = "android")))]
mod choice {
    use livekit::{PlatformAudio, PlayoutDeviceId, RecordingDeviceId};
    use raindrop_media_api::{Device, Sound};

    use super::{is_usual, microphones, speakers};

    /// One that is gone leaves what there is: the choice is kept for when it is back.
    pub fn apply(audio: &PlatformAudio, had: Option<&Sound>, next: &Sound) {
        let microphone = switch_to(had.map(|had| &had.microphone), &next.microphone, || {
            usual(microphones(audio)).or_else(raindrop_window_sound::usual_microphone)
        });
        if let Some(id) = microphone
            && let Err(error) = audio.switch_recording_device(&RecordingDeviceId::from_unchecked_guid(&id))
        {
            log::warn!("the chosen microphone is not used: {error}");
        }
        let speaker = switch_to(had.map(|had| &had.speaker), &next.speaker, || {
            usual(speakers(audio)).or_else(raindrop_window_sound::usual_speaker)
        });
        if let Some(id) = speaker
            && let Err(error) = audio.switch_playout_device(&PlayoutDeviceId::from_unchecked_guid(&id))
        {
            log::warn!("the chosen speaker is not used: {error}");
        }
    }

    /// The device to switch to, if any. WebRTC keeps the last one from call to call, so each call says at its start
    /// which it wants, and the system's default has to be asked for like any other.
    pub fn switch_to(
        had: Option<&Option<String>>,
        next: &Option<String>,
        usual: impl FnOnce() -> Option<String>,
    ) -> Option<String> {
        if had == Some(next) {
            return None;
        }
        next.clone().or_else(usual)
    }

    fn usual(mut devices: impl Iterator<Item = Device>) -> Option<String> {
        devices.find(is_usual).map(|device| device.id)
    }
}

type Pieces = mpsc::Sender<Vec<i16>>;

/// Takes a share's sound into the call, for as long as whoever gives it can.
pub struct ShareSounds {
    whole: Pieces,
    /// The small version, in one channel.
    small: Option<Pieces>,
    /// The connection carries no more, so both channels are the same, which costs hardly more than one.
    pub is_mono: bool,
}

/// Pieces that may wait. What comes while there are as many is left out, as late sound is of no use.
const MOST_WAITING: usize = 20;

impl ShareSounds {
    /// With what its track is made of.
    pub fn new() -> (NativeAudioSource, Self) {
        let (source, whole) = open(2);
        let sounds = Self {
            whole,
            small: None,
            is_mono: false,
        };
        (source, sounds)
    }

    /// The small version, from now on.
    pub fn split(&mut self) -> NativeAudioSource {
        let (source, small) = open(1);
        self.small = Some(small);
        source
    }

    pub fn join(&mut self) {
        self.small = None;
    }

    /// Two channels in turns.
    pub fn take(&self, bytes: &[u8]) {
        let samples: Vec<_> = bytes.as_chunks().0.iter().copied().map(i16::from_ne_bytes).collect();
        let needs_middle = self.is_mono || self.small.is_some();
        let middle: Vec<_> = if needs_middle { middle(&samples) } else { Vec::new() };
        let whole = if self.is_mono {
            middle.iter().flat_map(|sample| [*sample; 2]).collect()
        } else {
            samples
        };
        let _ = self.whole.try_send(whole);
        if let Some(small) = &self.small {
            let _ = small.try_send(middle);
        }
    }
}

fn middle(samples: &[i16]) -> Vec<i16> {
    let (both, _) = samples.as_chunks::<2>();
    both.iter().map(|[left, right]| i16::midpoint(*left, *right)).collect()
}

fn open(channels: u32) -> (NativeAudioSource, Pieces) {
    let source = NativeAudioSource::new(AudioSourceOptions::default(), RATE, channels, 100);
    let (sound, mut pieces) = mpsc::channel::<Vec<i16>>(MOST_WAITING);
    let playing = source.clone();
    tokio::spawn(async move {
        while let Some(piece) = pieces.recv().await {
            let frame = AudioFrame {
                samples_per_channel: piece.len() as u32 / channels,
                data: Cow::Owned(piece),
                sample_rate: RATE,
                num_channels: channels,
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn one_channel_has_what_is_in_both() {
        assert_eq!(
            middle(&[100, 300, i16::MAX, i16::MAX, i16::MIN, 0]),
            [200, i16::MAX, -16_384]
        );
    }

    #[test]
    fn the_systems_default_is_not_a_device() {
        let is_usual = |id: &str, name: &str| {
            super::is_usual(&Device {
                id: id.into(),
                name: name.into(),
            })
        };
        assert!(is_usual("default", "default (Mac Studio Speakers)"));
        assert!(is_usual("index:0", "default: Built-in Audio"));
        assert!(!is_usual("71", "Mac Studio Speakers"));
        assert!(!is_usual("index:1", "Built-in Audio"));
        assert!(!is_usual("index:0", "Built-in Audio"));
    }

    #[test]
    fn the_systems_default_is_switched_to_like_any_other() {
        let switch_to = |had: Option<Option<&str>>, next: Option<&str>| {
            let had = had.map(|had| had.map(str::to_owned));
            choice::switch_to(had.as_ref(), &next.map(str::to_owned), || Some("usual".into()))
        };
        // What the call before this one used is not known.
        assert_eq!(switch_to(None, None).as_deref(), Some("usual"));
        assert_eq!(switch_to(None, Some("71")).as_deref(), Some("71"));
        assert_eq!(switch_to(Some(None), Some("71")).as_deref(), Some("71"));
        assert_eq!(switch_to(Some(Some("71")), None).as_deref(), Some("usual"));
        // Another setting was changed, and the sound is not to be interrupted.
        assert_eq!(switch_to(Some(Some("71")), Some("71")), None);
        assert_eq!(switch_to(Some(None), None), None);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn no_device_is_listed_twice() {
        let (microphones, speakers) = list();
        for devices in [microphones, speakers] {
            let ids: std::collections::HashSet<_> = devices.iter().map(|device| &device.id).collect();
            assert_eq!(ids.len(), devices.len());
            assert!(!devices.iter().any(is_usual));
        }
    }
}
