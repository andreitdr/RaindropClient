//! How the person takes part in calls from this device: whichever call it is, and across restarts, as a headset's mute
//! switch would.

use std::{io, sync::Arc};

use raindrop_media_api::{Effect, Sound};
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use serde_json::Value;

use super::{members::MAXIMUM_VOLUME, quality::Quality};
use crate::storage::{Key, Preferences};

const VOICE: Key<Value> = Key::new("voice.settings");

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct VoiceSettings {
    pub is_muted: bool,
    pub is_deafened: bool,
    /// What the microphone was before deafening took it along.
    pub was_muted_before: bool,
    /// How loud everybody is, from 0 to [`MAXIMUM_VOLUME`].
    #[serde(deserialize_with = "or_default_volume")]
    pub volume: f64,
    /// `None` for the system's own.
    pub microphone: Option<String>,
    pub speaker: Option<String>,
    pub cancels_echo: bool,
    pub suppresses_noise: bool,
    pub evens_volume: bool,
    /// Phones: calls come out of the loudspeaker, unless something is plugged in or connected. Otherwise the earpiece.
    pub is_loud: bool,
    #[serde(deserialize_with = "or_default")]
    pub camera: CameraSettings,
    #[serde(deserialize_with = "or_default")]
    pub share_quality: Quality,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct CameraSettings {
    pub device: Option<String>,
    #[serde(deserialize_with = "or_default")]
    pub quality: CameraQuality,
    #[serde(deserialize_with = "or_default")]
    pub effect: EffectKind,
    /// From 0 to 1.
    #[serde(deserialize_with = "or_default_strength")]
    pub strength: Strength,
    /// The person's own file, for a background of their own.
    pub background: Option<String>,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub enum CameraQuality {
    #[serde(rename = "360p")]
    P360,
    #[default]
    #[serde(rename = "540p")]
    P540,
    #[serde(rename = "720p")]
    P720,
}

impl CameraQuality {
    pub const ALL: [Self; 3] = [Self::P360, Self::P540, Self::P720];

    pub fn height(self) -> u32 {
        match self {
            Self::P360 => 360,
            Self::P540 => 540,
            Self::P720 => 720,
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EffectKind {
    #[default]
    None,
    Blur,
    Picture,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
#[serde(transparent)]
pub struct Strength(pub f32);

impl Default for Strength {
    fn default() -> Self {
        Self(0.7)
    }
}

impl Default for VoiceSettings {
    fn default() -> Self {
        Self {
            is_muted: false,
            is_deafened: false,
            was_muted_before: false,
            volume: 1.,
            microphone: None,
            speaker: None,
            cancels_echo: true,
            suppresses_noise: true,
            evens_volume: true,
            is_loud: true,
            camera: CameraSettings::default(),
            share_quality: Quality::default(),
        }
    }
}

impl VoiceSettings {
    /// Whether others are to hear the person.
    pub fn speaks(&self) -> bool {
        !self.is_muted && !self.is_deafened
    }

    /// Unmuting while deafened ends that too, as somebody who speaks wants to hear the answer.
    pub fn toggle_mute(&mut self) {
        if self.is_deafened {
            self.is_deafened = false;
            self.is_muted = false;
        } else {
            self.is_muted = !self.is_muted;
        }
    }

    /// Deafening mutes. Ending it leaves the microphone as it was before.
    pub fn toggle_deafen(&mut self) {
        if self.is_deafened {
            self.is_deafened = false;
            self.is_muted = self.was_muted_before;
        } else {
            self.was_muted_before = self.is_muted;
            self.is_deafened = true;
            self.is_muted = true;
        }
    }

    pub fn sound(&self) -> Sound {
        Sound {
            microphone: self.microphone.clone(),
            speaker: self.speaker.clone(),
            cancels_echo: self.cancels_echo,
            suppresses_noise: self.suppresses_noise,
            evens_volume: self.evens_volume,
            is_tone: false,
        }
    }
}

impl CameraSettings {
    pub fn effect(&self) -> Effect {
        match (self.effect, &self.background) {
            (EffectKind::Blur, _) => Effect::Blur {
                strength: self.strength.0,
            },
            (EffectKind::Picture, Some(path)) => Effect::Picture { path: path.clone() },
            // There is nothing to put there yet.
            (EffectKind::Picture, None) | (EffectKind::None, _) => Effect::None,
        }
    }
}

/// The settings of this device.
#[derive(Clone)]
pub struct Voice(Arc<Preferences>);

impl Voice {
    pub fn new(preferences: Arc<Preferences>) -> Self {
        Self(preferences)
    }

    pub fn get(&self) -> VoiceSettings {
        let kept = self.0.get(&VOICE);
        kept.and_then(|kept| serde_json::from_value(kept).ok())
            .unwrap_or_default()
    }

    /// Whoever follows the preferences hears of it, a call that goes on included.
    pub fn change(&self, change: impl FnOnce(&mut VoiceSettings)) -> io::Result<()> {
        self.0.update(&VOICE, |kept| {
            let mut settings = serde_json::from_value(kept.take()).unwrap_or_default();
            change(&mut settings);
            *kept = serde_json::to_value(settings).unwrap_or_default();
        })
    }
}

fn or_default<'de, D: serde::Deserializer<'de>, T: DeserializeOwned + Default>(value: D) -> Result<T, D::Error> {
    let value = Value::deserialize(value)?;
    Ok(serde_json::from_value(value).unwrap_or_default())
}

fn or_default_volume<'de, D: serde::Deserializer<'de>>(value: D) -> Result<f64, D::Error> {
    let volume = Value::deserialize(value)?.as_f64().unwrap_or(1.);
    Ok(volume.clamp(0., MAXIMUM_VOLUME))
}

fn or_default_strength<'de, D: serde::Deserializer<'de>>(value: D) -> Result<Strength, D::Error> {
    let strength: Strength = or_default(value)?;
    Ok(Strength(strength.0.clamp(0., 1.)))
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[test]
    fn deafening_takes_the_microphone_along_and_gives_it_back() {
        let mut settings = VoiceSettings::default();
        settings.toggle_deafen();
        assert!(settings.is_muted && settings.is_deafened && !settings.speaks());
        settings.toggle_deafen();
        assert!(settings.speaks());

        settings.toggle_mute();
        settings.toggle_deafen();
        settings.toggle_deafen();
        assert!(settings.is_muted, "it was muted before");

        settings.toggle_deafen();
        settings.toggle_mute();
        assert!(settings.speaks(), "who speaks wants to hear the answer");
    }

    #[test]
    fn settings_last_and_what_is_odd_is_as_usual() {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("preferences.json");
        let open = || Voice::new(Arc::new(Preferences::open(path.clone()).unwrap()));
        let change = |settings: &mut VoiceSettings| {
            settings.is_muted = true;
            settings.volume = 1.5;
            settings.camera.effect = EffectKind::Blur;
            settings.camera.quality = CameraQuality::P720;
        };
        open().change(change).unwrap();
        let mut wanted = VoiceSettings::default();
        change(&mut wanted);
        assert_eq!(open().get(), wanted);
        assert_eq!(open().get().camera.effect(), Effect::Blur { strength: 0.7 });

        let read = |value| serde_json::from_value::<VoiceSettings>(value).unwrap();
        assert_eq!(read(json!({})), VoiceSettings::default());
        let odd = read(json!({
            "volume": 90, "share_quality": "best",
            "camera": {"quality": "8k", "effect": "sparkles", "strength": 7, "device": "front"},
        }));
        assert_eq!((odd.volume, odd.share_quality), (MAXIMUM_VOLUME, Quality::Automatic));
        assert_eq!((odd.camera.quality, odd.camera.effect), Default::default());
        assert_eq!(
            (odd.camera.strength.0, odd.camera.device.as_deref()),
            (1., Some("front"))
        );
    }

    #[test]
    fn a_background_that_was_not_chosen_yet_changes_nothing() {
        let mut camera = CameraSettings {
            effect: EffectKind::Picture,
            ..Default::default()
        };
        assert_eq!(camera.effect(), Effect::None);
        camera.background = Some("/beach.jpg".into());
        assert_eq!(
            camera.effect(),
            Effect::Picture {
                path: "/beach.jpg".into()
            }
        );
    }
}
