//! The themes to choose from, and the chosen one.

use std::{
    io,
    sync::{Arc, LazyLock},
};

use tokio::sync::watch;

use super::Theme;
use crate::storage::{Key, Preferences};

/// The chosen "theme" that follows the system's light or dark.
pub const SYSTEM: &str = "system";

const ACTIVE: Key<String> = Key::new("theme.active");
const CUSTOM: Key<Vec<Theme>> = Key::new("theme.custom");

static BUILT_IN: LazyLock<[Theme; 2]> = LazyLock::new(|| {
    [
        include_str!("../../../../assets/themes/light.json"),
        include_str!("../../../../assets/themes/dark.json"),
    ]
    .map(|file| Theme {
        built_in: true,
        ..serde_json::from_str(file).expect("a shipped theme is one")
    })
});

/// The person's choices about themes.
#[derive(Clone, Debug, PartialEq)]
pub struct Kept {
    active: String,
    custom: Vec<Theme>,
}

pub struct Themes {
    preferences: Arc<Preferences>,
    kept: watch::Sender<Kept>,
}

impl Themes {
    pub fn new(preferences: Arc<Preferences>) -> Self {
        let kept = Kept {
            active: preferences.get(&ACTIVE).unwrap_or_else(|| SYSTEM.into()),
            custom: preferences.get(&CUSTOM).unwrap_or_default(),
        };
        Self {
            preferences,
            kept: watch::Sender::new(kept),
        }
    }

    /// The shipped ones, then the person's own.
    pub fn all(&self) -> Vec<Theme> {
        BUILT_IN.iter().cloned().chain(self.custom()).collect()
    }

    pub fn custom(&self) -> Vec<Theme> {
        self.kept.borrow().custom.clone()
    }

    /// [`SYSTEM`], or a theme's id.
    pub fn active_id(&self) -> String {
        self.kept.borrow().active.clone()
    }

    /// Tells when the themes, or which one is chosen, change.
    pub fn watch(&self) -> watch::Receiver<Kept> {
        self.kept.subscribe()
    }

    /// What to draw with. A chosen theme that is gone, deleted on another device, gives way to the light one.
    pub fn active(&self, system_dark: bool) -> Theme {
        let kept = self.kept.borrow();
        let [light, dark] = &*BUILT_IN;
        let chosen = kept.custom.iter().find(|theme| theme.id == kept.active);
        chosen.cloned().unwrap_or_else(|| {
            let is_dark = kept.active == dark.id || kept.active == SYSTEM && system_dark;
            if is_dark { dark } else { light }.clone()
        })
    }

    pub fn select(&self, id: &str) -> io::Result<()> {
        self.change(|kept| id.clone_into(&mut kept.active))
    }

    /// Adds one of the person's own, or replaces the one with its id. A shipped theme's id is left alone, whoever asks:
    /// a copy from the vault cannot change what the app ships.
    pub fn save(&self, theme: Theme) -> io::Result<()> {
        if is_built_in(&theme.id) {
            return Ok(());
        }
        self.change(|kept| {
            kept.custom.retain(|other| other.id != theme.id);
            kept.custom.push(theme);
        })
    }

    pub fn remove(&self, id: &str) -> io::Result<()> {
        self.change(|kept| kept.custom.retain(|theme| theme.id != id))
    }

    /// The person deletes one of their own. When it was the chosen one, the system's light or dark is.
    pub fn delete(&self, id: &str) -> io::Result<()> {
        self.remove(id)?;
        if self.active_id() == id && !is_built_in(id) {
            self.select(SYSTEM)?;
        }
        Ok(())
    }

    fn change(&self, change: impl FnOnce(&mut Kept)) -> io::Result<()> {
        let mut saved = Ok(());
        self.kept.send_if_modified(|kept| {
            let before = kept.clone();
            change(kept);
            saved = self.preferences.set(&CUSTOM, &kept.custom);
            if saved.is_ok() {
                saved = self.preferences.set(&ACTIVE, &kept.active);
            }
            *kept != before
        });
        saved
    }
}

/// What the app looks like before anything the person chose is known.
pub fn shipped(dark: bool) -> Theme {
    BUILT_IN[usize::from(dark)].clone()
}

pub fn is_built_in(id: &str) -> bool {
    BUILT_IN.iter().any(|theme| theme.id == id)
}
