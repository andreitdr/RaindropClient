//! How each member sounds and looks in calls on this person's devices. Nobody is told, the member included.

use std::{collections::BTreeMap, io, sync::Arc};

use serde::{Deserialize, Deserializer, Serialize};
use serde_json::Value;

use crate::storage::{Key, Preferences};

/// By [`key`]. Only members who differ from the usual are kept.
const MEMBERS: Key<BTreeMap<String, Value>> = Key::new("voice.members");

/// 1 is as sent. More than this would only distort.
pub const MAXIMUM_VOLUME: f64 = 2.0;

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct MemberMedia {
    /// From 0, silent, to [`MAXIMUM_VOLUME`].
    #[serde(deserialize_with = "volume")]
    pub volume: f64,
    pub muted: bool,
    /// Their camera is not even received, which saves the bandwidth too.
    pub video_hidden: bool,
    /// How loud a window they share plays, apart from their voice: a film usually wants turning down, and they do not.
    #[serde(deserialize_with = "volume")]
    pub screen_volume: f64,
}

impl Default for MemberMedia {
    fn default() -> Self {
        Self {
            volume: 1.0,
            muted: false,
            video_hidden: false,
            screen_volume: 1.0,
        }
    }
}

impl MemberMedia {
    /// What their voice plays at, for somebody whose own output is at `output`. Two boosts do not multiply into
    /// distortion.
    pub fn voice_at(&self, output: f64, deafened: bool) -> f64 {
        if deafened || self.muted {
            return 0.0;
        }
        (output * self.volume).clamp(0.0, MAXIMUM_VOLUME)
    }

    /// The same for a window they share. Muting them does not silence it.
    pub fn screen_at(&self, output: f64, deafened: bool) -> f64 {
        if deafened {
            return 0.0;
        }
        (output * self.screen_volume).clamp(0.0, MAXIMUM_VOLUME)
    }
}

/// A member's id means something on one server only.
pub fn key(server: &str, user: &str) -> String {
    format!("{server}/{user}")
}

#[derive(Clone)]
pub struct Members(Arc<Preferences>);

impl Members {
    pub fn new(preferences: Arc<Preferences>) -> Self {
        Self(preferences)
    }

    pub fn get(&self, server: &str, user: &str) -> MemberMedia {
        self.all().remove(&key(server, user)).unwrap_or_default()
    }

    /// Everybody who differs from the usual, by [`key`].
    pub fn all(&self) -> BTreeMap<String, MemberMedia> {
        let kept = self.0.get(&MEMBERS).unwrap_or_default().into_iter();
        kept.filter_map(|(key, media)| Some((key, serde_json::from_value(media).ok()?)))
            .collect()
    }

    pub fn set(&self, server: &str, user: &str, media: MemberMedia) -> io::Result<()> {
        self.replace(&key(server, user), media)
    }

    pub(crate) fn replace(&self, key: &str, media: MemberMedia) -> io::Result<()> {
        let value = serde_json::to_value(media)?;
        self.0.update(&MEMBERS, |members| {
            if media == MemberMedia::default() {
                members.remove(key);
            } else {
                members.insert(key.to_owned(), value);
            }
        })
    }
}

/// What is no number is as sent.
fn volume<'de, D: Deserializer<'de>>(value: D) -> Result<f64, D::Error> {
    let volume = Value::deserialize(value)?.as_f64().unwrap_or(1.0);
    Ok(volume.clamp(0.0, MAXIMUM_VOLUME))
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[test]
    fn a_member_is_heard_as_the_person_wants() {
        let loud = MemberMedia {
            volume: 2.0,
            screen_volume: 0.5,
            ..Default::default()
        };
        assert_eq!(
            (loud.voice_at(0.5, false), loud.voice_at(2.0, false)),
            (1.0, MAXIMUM_VOLUME)
        );
        assert_eq!((loud.voice_at(1.0, true), loud.screen_at(1.0, true)), (0.0, 0.0));
        let muted = MemberMedia { muted: true, ..loud };
        assert_eq!((muted.voice_at(1.0, false), muted.screen_at(1.0, false)), (0.0, 0.5));
    }

    #[test]
    fn only_what_differs_is_kept_and_odd_values_are_put_right() {
        let folder = tempfile::tempdir().unwrap();
        let preferences = Arc::new(Preferences::open(folder.path().join("preferences.json")).unwrap());
        let members = Members::new(preferences);
        let quiet = MemberMedia {
            volume: 0.25,
            ..Default::default()
        };
        members.set("home", "ana", quiet).unwrap();
        members.set("home", "bo", MemberMedia::default()).unwrap();
        assert_eq!(members.all(), BTreeMap::from([("home/ana".into(), quiet)]));
        assert_eq!(members.get("club", "ana"), MemberMedia::default());
        members.set("home", "ana", MemberMedia::default()).unwrap();
        assert!(members.all().is_empty());

        let read = |value| serde_json::from_value::<MemberMedia>(value).unwrap();
        let written = json!({"volume": 0.25, "muted": false, "videoHidden": false, "screenVolume": 1.0});
        assert_eq!(serde_json::to_value(quiet).unwrap(), written);
        assert_eq!(
            read(json!({"volume": 9, "screenVolume": "loud"})).volume,
            MAXIMUM_VOLUME
        );
        assert_eq!(read(json!({"screenVolume": "loud"})), MemberMedia::default());
    }
}
