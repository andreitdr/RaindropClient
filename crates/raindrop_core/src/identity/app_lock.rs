//! Proving that whoever holds the device is its owner: once per launch, and again before each thing that cannot be
//! taken back.
//!
//! The system's keystore guards the root at rest. This is the check that the person at the device is the one it
//! belongs to, made by the system (a face, a fingerprint, the passcode) or, where it has nothing to offer, by a PIN of
//! the app's own.

use raindrop_crypto::root::{PinCost, open_with_pin, seal_with_pin};
use tokio::sync::watch;

use super::{IdentityError, IdentityStore};
use crate::random;

/// How this device unlocks.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum UnlockMethod {
    /// Face ID, Touch ID, a fingerprint, Windows Hello, or the device's own passcode.
    System,
    /// An app PIN, for a device the system cannot unlock for us: Linux, or a phone with no screen lock.
    Pin,
    /// Neither yet: the person has to choose a PIN before going further.
    NothingYet,
}

pub struct AppLock {
    store: IdentityStore,
    unlocked: watch::Sender<bool>,
}

impl AppLock {
    /// Locked, as every launch begins.
    pub fn new(store: IdentityStore) -> Self {
        Self {
            store,
            unlocked: watch::Sender::new(false),
        }
    }

    pub fn is_unlocked(&self) -> bool {
        *self.unlocked.borrow()
    }

    pub fn watch(&self) -> watch::Receiver<bool> {
        self.unlocked.subscribe()
    }

    /// `system_can` is whether the system can check the person here, which only the platform knows.
    pub fn method(&self, system_can: bool) -> Result<UnlockMethod, IdentityError> {
        Ok(if system_can {
            UnlockMethod::System
        } else if self.store.pin_lock()?.is_some() {
            UnlockMethod::Pin
        } else {
            UnlockMethod::NothingYet
        })
    }

    /// The system says that this is the owner, or the person has just made a new identity here, which makes them the
    /// one it is locked for.
    pub fn unlock(&self) {
        self.unlocked.send_replace(true);
    }

    pub fn lock(&self) {
        self.unlocked.send_replace(false);
    }

    /// Whether `pin` is the one, which also unlocks. Slow on purpose, so that a copy of the lock cannot be tried with
    /// every PIN in a moment: not for a thread that draws.
    pub fn unlock_with_pin(&self, pin: &str) -> Result<bool, IdentityError> {
        let Some(lock) = self.store.pin_lock()? else {
            return Ok(false);
        };
        let right = open_with_pin(&lock, pin).is_ok();
        if right {
            self.unlock();
        }
        Ok(right)
    }

    /// Sets or replaces the PIN, and unlocks.
    pub fn set_pin(&self, pin: &str) -> Result<(), IdentityError> {
        // Only that it opens matters, not what is inside.
        let sealed = seal_with_pin(random::secret::<32>().as_slice(), pin, PinCost::default())?;
        self.store.save_pin_lock(Some(&sealed))?;
        self.unlock();
        Ok(())
    }
}

/// Why `pin` is not worth having, or `None` for a good one: six digits, or anything longer with letters.
pub fn pin_problem(pin: &str) -> Option<&'static str> {
    let first = pin.chars().next();
    if pin.encode_utf16().count() < 6 {
        Some("Use at least 6 characters.")
    } else if first.is_some_and(|first| first.is_ascii_digit() && pin.chars().all(|digit| digit == first)) {
        Some("Not the same digit repeated.")
    } else {
        None
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use super::*;
    use crate::storage::MemoryKeystore;

    #[test]
    fn a_pin_unlocks_where_the_system_cannot() {
        let store = IdentityStore::new(Arc::new(MemoryKeystore::default()));
        let lock = AppLock::new(store.clone());
        assert_eq!(lock.method(true).unwrap(), UnlockMethod::System);
        assert_eq!(lock.method(false).unwrap(), UnlockMethod::NothingYet);
        assert!(!lock.unlock_with_pin("482913").unwrap(), "there is none yet");
        lock.set_pin("482913").unwrap();
        assert!(lock.is_unlocked());

        let next_launch = AppLock::new(store);
        assert_eq!(next_launch.method(false).unwrap(), UnlockMethod::Pin);
        assert!(!next_launch.is_unlocked());
        assert!(!next_launch.unlock_with_pin("482914").unwrap() && !next_launch.is_unlocked());
        assert!(next_launch.unlock_with_pin("482913").unwrap() && next_launch.is_unlocked());
        next_launch.lock();
        assert!(!next_launch.is_unlocked());
    }

    #[test]
    fn weak_pins_are_refused() {
        for (pin, good) in [
            ("12345", false),
            ("777777", false),
            ("777778", true),
            ("aaaaaa", true),
            ("horse battery", true),
        ] {
            assert_eq!(pin_problem(pin).is_none(), good, "{pin}");
        }
    }
}
