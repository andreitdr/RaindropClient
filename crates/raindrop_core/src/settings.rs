//! The plain settings of this device. Themes, the layout and the voice settings are with what they are of.

use std::{io, sync::Arc};

use serde::{Deserialize, Serialize};

use crate::storage::{Key, Preferences};

const SEND_TYPING: Key<bool> = Key::new("chat.send_typing");
const KEEP_DAYS: Key<i64> = Key::new("chat.keep_messages_days");
const BACKGROUND: Key<Background> = Key::new("background");

/// What the app does when it is not the window in front. On until the person turns it off.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct Background {
    /// Desktops: closing the window hides it, and the app stays signed in and in any call until it is quit from the
    /// menu bar or the tray.
    pub keep_running_when_closed: bool,
    /// Phones: a call is shown prominently outside the app. Android still shows its ongoing notification without it,
    /// which a call needs to keep running.
    pub show_call_outside_app: bool,
}

impl Default for Background {
    fn default() -> Self {
        Self {
            keep_running_when_closed: true,
            show_call_outside_app: true,
        }
    }
}

/// The days that messages may be kept for, besides for ever. Fewer would erase nearly everything, and a vault can bring
/// any number, so every value is held to this.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub struct KeepDays(u16);

impl KeepDays {
    /// What Settings offers.
    pub const CHOICES: [Self; 3] = [Self(30), Self(90), Self(365)];

    pub fn new(days: i64) -> Option<Self> {
        let days = u16::try_from(days).ok()?;
        (30..=36_500).contains(&days).then_some(Self(days))
    }

    pub fn get(self) -> i64 {
        self.0.into()
    }
}

#[derive(Clone)]
pub struct Settings(Arc<Preferences>);

impl Settings {
    pub fn new(preferences: Arc<Preferences>) -> Self {
        Self(preferences)
    }

    /// Whether others are told when the person is writing.
    pub fn sends_typing(&self) -> bool {
        self.0.get(&SEND_TYPING).unwrap_or(true)
    }

    pub fn set_sends_typing(&self, send: bool) -> io::Result<()> {
        self.0.set(&SEND_TYPING, &send)
    }

    /// How long this device keeps the messages it has read. `None` for as long as they last.
    pub fn keep_days(&self) -> Option<KeepDays> {
        self.0.get(&KEEP_DAYS).and_then(KeepDays::new)
    }

    /// What is older is erased for good. The person's own choice goes through
    /// [`Follower::choose_keep_days`](crate::servers::Follower::choose_keep_days), which tells their other devices.
    pub(crate) fn set_keep_days(&self, days: Option<KeepDays>) -> io::Result<()> {
        match days {
            Some(days) => self.0.set(&KEEP_DAYS, &days.get()),
            None => self.0.remove(&KEEP_DAYS),
        }
    }

    pub fn background(&self) -> Background {
        self.0.get(&BACKGROUND).unwrap_or_default()
    }

    pub fn set_background(&self, background: Background) -> io::Result<()> {
        self.0.set(&BACKGROUND, &background)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn messages_are_never_kept_for_an_absurd_time() {
        for days in [i64::MIN, -1, 0, 1, 29, 36_501, i64::MAX] {
            assert_eq!(KeepDays::new(days), None, "{days}");
        }
        for days in KeepDays::CHOICES {
            assert_eq!(KeepDays::new(days.get()), Some(days));
        }
        assert!(KeepDays::new(36_500).is_some());
    }

    #[test]
    fn a_setting_added_later_starts_as_it_is_for_everybody() {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("preferences.json");
        let older = r#"{"background": {"keep_running_when_closed": false}, "chat.keep_messages_days": 1}"#;
        std::fs::write(&path, older).unwrap();
        let settings = Settings::new(Arc::new(Preferences::open(path).unwrap()));
        let background = settings.background();
        assert!(!background.keep_running_when_closed && background.show_call_outside_app);
        assert!(settings.sends_typing());
        assert_eq!(settings.keep_days(), None, "one that cannot be erases nothing");
    }
}
