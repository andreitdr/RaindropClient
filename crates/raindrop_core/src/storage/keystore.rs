//! The system's keystore: Keychain, Android's Keystore, Credential Manager or the Secret Service.

use std::collections::BTreeMap;

use base64::{Engine, prelude::BASE64_STANDARD};
use parking_lot::Mutex;
use zeroize::Zeroizing;

#[derive(Clone, Debug, PartialEq, thiserror::Error)]
pub enum KeystoreError {
    /// The system did not hand it over, or did not take it.
    #[error("the system's keystore failed: {0}")]
    Failed(String),
    /// It is there and is not what this app writes.
    #[error("what the keystore holds as {0} cannot be read")]
    Damaged(String),
}

type Result<T> = std::result::Result<T, KeystoreError>;

/// Implemented by each platform. Calls may wait for the person, so never make them on a thread that draws.
pub trait Keystore: Send + Sync {
    fn read(&self, key: &str) -> Result<Option<String>>;
    fn write(&self, key: &str, value: &str) -> Result<()>;
    /// Deleting what is not there is no error.
    fn delete(&self, key: &str) -> Result<()>;
}

impl dyn Keystore {
    pub fn read_bytes(&self, key: &str) -> Result<Option<Zeroizing<Vec<u8>>>> {
        let Some(value) = self.read(key)? else {
            return Ok(None);
        };
        let bytes = BASE64_STANDARD.decode(Zeroizing::new(value).as_bytes());
        match bytes {
            Ok(bytes) => Ok(Some(Zeroizing::new(bytes))),
            Err(_) => Err(KeystoreError::Damaged(key.into())),
        }
    }

    /// For a value that always has the same length, such as a key.
    pub fn read_array<const N: usize>(&self, key: &str) -> Result<Option<Zeroizing<[u8; N]>>> {
        let Some(bytes) = self.read_bytes(key)? else {
            return Ok(None);
        };
        match <[u8; N]>::try_from(bytes.as_slice()) {
            Ok(array) => Ok(Some(Zeroizing::new(array))),
            Err(_) => Err(KeystoreError::Damaged(key.into())),
        }
    }

    pub fn write_bytes(&self, key: &str, value: &[u8]) -> Result<()> {
        self.write(key, &Zeroizing::new(BASE64_STANDARD.encode(value)))
    }

    /// `None` deletes it.
    pub fn set_bytes(&self, key: &str, value: Option<&[u8]>) -> Result<()> {
        match value {
            Some(value) => self.write_bytes(key, value),
            None => self.delete(key),
        }
    }

    /// `None` deletes it.
    pub fn set(&self, key: &str, value: Option<&str>) -> Result<()> {
        match value {
            Some(value) => self.write(key, value),
            None => self.delete(key),
        }
    }
}

/// Keeps everything in one item of another keystore: a Mac's login keychain.
///
/// A Mac app signed without a team is refused the data protection keychain, where secrets otherwise go. The login
/// keychain takes any app, but sees each version of one signed that way as another app, and asks for the person's
/// password before handing over an item another version wrote. An item per secret would ask a dozen times after
/// every update.
pub struct SingleItem<K> {
    inner: K,
    /// What the item holds, once read. Still `None` after a read that failed (the person refused, say), so a write
    /// never replaces secrets it did not see. Locked throughout, as each write replaces the whole item.
    secrets: Mutex<Option<BTreeMap<String, String>>>,
}

impl<K: Keystore> SingleItem<K> {
    const ITEM: &str = "raindrop.keystore";

    pub fn new(inner: K) -> Self {
        Self {
            inner,
            secrets: Mutex::new(None),
        }
    }

    fn with<T>(&self, use_them: impl FnOnce(&mut BTreeMap<String, String>) -> Result<T>) -> Result<T> {
        let mut secrets = self.secrets.lock();
        if secrets.is_none() {
            let stored = self.inner.read(Self::ITEM)?.map(Zeroizing::new);
            *secrets = Some(match stored {
                Some(json) => serde_json::from_str(&json).map_err(|_| KeystoreError::Damaged(Self::ITEM.into()))?,
                None => BTreeMap::new(),
            });
        }
        use_them(secrets.get_or_insert_default())
    }

    fn change(&self, key: &str, value: Option<&str>) -> Result<()> {
        self.with(|secrets| {
            if secrets.get(key).map(String::as_str) == value {
                return Ok(());
            }
            let mut after = secrets.clone();
            match value {
                Some(value) => after.insert(key.into(), value.into()),
                None => after.remove(key),
            };
            let json = serde_json::to_string(&after).map_err(|error| KeystoreError::Failed(error.to_string()))?;
            self.inner.write(Self::ITEM, &Zeroizing::new(json))?;
            *secrets = after;
            Ok(())
        })
    }
}

impl<K: Keystore> Keystore for SingleItem<K> {
    fn read(&self, key: &str) -> Result<Option<String>> {
        self.with(|secrets| Ok(secrets.get(key).cloned()))
    }

    fn write(&self, key: &str, value: &str) -> Result<()> {
        self.change(key, Some(value))
    }

    fn delete(&self, key: &str) -> Result<()> {
        self.change(key, None)
    }
}

/// Keeps nothing past the end of the program: for tests.
#[derive(Default)]
pub struct MemoryKeystore(Mutex<BTreeMap<String, String>>);

impl MemoryKeystore {
    pub fn keys(&self) -> Vec<String> {
        self.0.lock().keys().cloned().collect()
    }
}

impl Keystore for MemoryKeystore {
    fn read(&self, key: &str) -> Result<Option<String>> {
        Ok(self.0.lock().get(key).cloned())
    }

    fn write(&self, key: &str, value: &str) -> Result<()> {
        self.0.lock().insert(key.into(), value.into());
        Ok(())
    }

    fn delete(&self, key: &str) -> Result<()> {
        self.0.lock().remove(key);
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use std::sync::{
        Arc,
        atomic::{AtomicBool, Ordering},
    };

    use super::*;

    #[test]
    fn a_damaged_value_is_told_from_a_missing_one() {
        let store: Arc<dyn Keystore> = Arc::new(MemoryKeystore::default());
        assert_eq!(store.read_array::<32>("a"), Ok(None));
        store.write_bytes("a", &[1; 32]).unwrap();
        assert_eq!(store.read_array::<32>("a").unwrap().unwrap()[..], [1; 32]);
        store.write_bytes("a", &[1; 31]).unwrap();
        assert_eq!(store.read_array::<32>("a"), Err(KeystoreError::Damaged("a".into())));
        store.write("a", "not base64!").unwrap();
        assert_eq!(store.read_bytes("a"), Err(KeystoreError::Damaged("a".into())));
    }

    /// Refuses to be read until it is allowed.
    struct Locked(MemoryKeystore, AtomicBool);

    impl Keystore for Locked {
        fn read(&self, key: &str) -> Result<Option<String>> {
            if self.1.load(Ordering::Relaxed) {
                self.0.read(key)
            } else {
                Err(KeystoreError::Failed("the person said no".into()))
            }
        }
        fn write(&self, key: &str, value: &str) -> Result<()> {
            self.0.write(key, value)
        }
        fn delete(&self, key: &str) -> Result<()> {
            self.0.delete(key)
        }
    }

    #[test]
    fn one_item_holds_every_secret_and_is_never_written_unread() {
        let inner = Locked(MemoryKeystore::default(), AtomicBool::new(true));
        let store = SingleItem::new(inner);
        store.write("a", "1").unwrap();
        store.write("b", "2").unwrap();
        store.delete("a").unwrap();
        store.delete("never there").unwrap();
        let inner = store.inner;
        assert_eq!(inner.0.keys(), ["raindrop.keystore"]);

        inner.1.store(false, Ordering::Relaxed);
        let store = SingleItem::new(inner);
        assert!(store.read("b").is_err());
        assert!(store.write("c", "3").is_err(), "it would have replaced b");
        store.inner.1.store(true, Ordering::Relaxed);
        store.write("c", "3").unwrap();
        assert_eq!((store.read("b"), store.read("a")), (Ok(Some("2".into())), Ok(None)));
    }
}
