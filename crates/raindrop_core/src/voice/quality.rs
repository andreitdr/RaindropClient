//! How good a share is sent: what the sharer picked, held to what the server's owner and this device allow. Both are
//! ceilings and not promises, as each viewer gets the version that their own connection carries.

use raindrop_media_api::ShareQuality;
use serde::{Deserialize, Deserializer, Serialize, Serializer};
use serde_json::{Value, json};

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Height {
    P480,
    P720,
    P1080,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum FrameRate {
    F15,
    F24,
    F30,
    F60,
}

impl Height {
    pub const ALL: [Self; 3] = [Self::P480, Self::P720, Self::P1080];

    pub fn get(self) -> u32 {
        match self {
            Self::P480 => 480,
            Self::P720 => 720,
            Self::P1080 => 1080,
        }
    }
}

impl FrameRate {
    pub const ALL: [Self; 4] = [Self::F15, Self::F24, Self::F30, Self::F60];

    pub fn get(self) -> u32 {
        match self {
            Self::F15 => 15,
            Self::F24 => 24,
            Self::F30 => 30,
            Self::F60 => 60,
        }
    }
}

/// What the sharer picked. It is remembered, being about this device and its connection.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Quality {
    /// 1080p with 30 pictures a second. Sixty cost half as much again, for what is mostly a document.
    #[default]
    Automatic,
    Most(Height, FrameRate),
}

/// The most there may be.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Ceiling {
    pub height: Height,
    pub frame_rate: FrameRate,
}

impl Ceiling {
    pub const NONE: Self = Self {
        height: Height::P1080,
        frame_rate: FrameRate::F60,
    };

    /// 0 means that none was stated. A number between two steps is the lower one, though never less than the lowest,
    /// so that a share stays possible.
    pub fn of(height: i32, frame_rate: i32) -> Self {
        fn step<T: Copy>(steps: &[T], get: impl Fn(T) -> u32, most: i32) -> T {
            let most = u32::try_from(most).ok().filter(|most| *most > 0).unwrap_or(u32::MAX);
            let below = steps.iter().rev().find(|step| get(**step) <= most);
            *below.unwrap_or(&steps[0])
        }
        Self {
            height: step(&Height::ALL, Height::get, height),
            frame_rate: step(&FrameRate::ALL, FrameRate::get, frame_rate),
        }
    }

    /// The lower of each half.
    pub fn and(self, other: Self) -> Self {
        Self {
            height: self.height.min(other.height),
            frame_rate: self.frame_rate.min(other.frame_rate),
        }
    }
}

impl Quality {
    pub fn under(self, ceiling: Ceiling) -> ShareQuality {
        let (height, frame_rate) = match self {
            Self::Automatic => (Height::P1080, FrameRate::F30),
            Self::Most(height, frame_rate) => (height, frame_rate),
        };
        let held = ceiling.and(Ceiling { height, frame_rate });
        ShareQuality {
            height: held.height.get(),
            frame_rate: held.frame_rate.get(),
            // Picked for text, which is unreadable when soft and not when late. Whatever else serves both.
            is_document: self == Self::Most(height, FrameRate::F15),
        }
    }
}

impl Serialize for Quality {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        match self {
            Self::Automatic => json!({"auto": true}),
            Self::Most(height, frame_rate) => json!({"height": height.get(), "fps": frame_rate.get()}),
        }
        .serialize(serializer)
    }
}

impl<'de> Deserialize<'de> for Quality {
    /// What cannot be read is automatic, and no guess.
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let value = Value::deserialize(deserializer)?;
        let height = Height::ALL.into_iter().find(|height| value["height"] == height.get());
        let frame_rate = FrameRate::ALL.into_iter().find(|rate| value["fps"] == rate.get());
        Ok(height
            .zip(frame_rate)
            .map_or(Self::Automatic, |(height, frame_rate)| Self::Most(height, frame_rate)))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sent(quality: Quality, ceiling: Ceiling) -> (u32, u32, bool) {
        let sent = quality.under(ceiling);
        (sent.height, sent.frame_rate, sent.is_document)
    }

    #[test]
    fn a_ceiling_brings_down_and_never_raises() {
        use {FrameRate::*, Height::*};
        assert_eq!(sent(Quality::Automatic, Ceiling::NONE), (1080, 30, false));
        assert_eq!(sent(Quality::Most(P1080, F60), Ceiling::NONE), (1080, 60, false));
        assert_eq!(sent(Quality::Most(P480, F60), Ceiling::of(720, 24)), (480, 24, false));
        // It is still for both, only lower. What was picked for text stays that.
        assert_eq!(sent(Quality::Automatic, Ceiling::of(720, 15)), (720, 15, false));
        assert_eq!(sent(Quality::Most(P1080, F15), Ceiling::of(720, 0)), (720, 15, true));
    }

    #[test]
    fn a_ceiling_is_read_in_steps() {
        use {FrameRate::*, Height::*};
        let ceiling = |height, frame_rate| Ceiling { height, frame_rate };
        assert_eq!(Ceiling::of(0, 0), Ceiling::NONE);
        assert_eq!(Ceiling::of(1000, 29), ceiling(P720, F24));
        assert_eq!(Ceiling::of(100, 1), ceiling(P480, F15));
        assert_eq!(Ceiling::of(4000, 240), Ceiling::NONE);
        assert_eq!(Ceiling::of(-5, 30), ceiling(P1080, F30));
        assert_eq!(ceiling(P720, F60).and(ceiling(P1080, F15)), ceiling(P720, F15));
    }

    #[test]
    fn a_choice_is_remembered_and_what_cannot_be_read_is_automatic() {
        for quality in [Quality::Automatic, Quality::Most(Height::P720, FrameRate::F60)] {
            let written = serde_json::to_value(quality).unwrap();
            assert_eq!(serde_json::from_value::<Quality>(written).unwrap(), quality);
        }
        for odd in [
            json!(null),
            json!({"height": 720}),
            json!({"height": 721, "fps": 30}),
            json!("best"),
        ] {
            assert_eq!(serde_json::from_value::<Quality>(odd).unwrap(), Quality::Automatic);
        }
    }
}
