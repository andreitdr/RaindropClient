//! Settings and lists that are no secret, in one JSON file.

use std::{
    fs, io,
    io::Write,
    marker::PhantomData,
    path::{Path, PathBuf},
};

use parking_lot::Mutex;
use serde::{Serialize, de::DeserializeOwned};
use serde_json::{Map, Value};
use tokio::sync::watch;

/// The name of one value and what it is. Each part of the app names its own.
pub struct Key<T>(&'static str, PhantomData<fn() -> T>);

impl<T> Key<T> {
    pub const fn new(name: &'static str) -> Self {
        Self(name, PhantomData)
    }
}

/// Fingerprints, tokens and keys never go here, but in the [`Keystore`](super::Keystore).
pub struct Preferences {
    path: PathBuf,
    values: Mutex<Map<String, Value>>,
    changed: watch::Sender<()>,
}

impl Preferences {
    /// Reads `path`. A file that is not JSON is put aside and everything starts over: nothing in it is worth the app
    /// not starting.
    pub fn open(path: impl Into<PathBuf>) -> io::Result<Self> {
        let path = path.into();
        let values = match fs::read(&path) {
            Ok(bytes) => match serde_json::from_slice(&bytes) {
                Ok(values) => values,
                Err(error) => {
                    log::error!("preferences: starting over, as the file cannot be read: {error}");
                    fs::rename(&path, path.with_extension("damaged"))?;
                    Map::new()
                }
            },
            Err(error) if error.kind() == io::ErrorKind::NotFound => Map::new(),
            Err(error) => return Err(error),
        };
        Ok(Self {
            path,
            values: Mutex::new(values),
            changed: watch::Sender::new(()),
        })
    }

    /// Tells of every change to any value from here on.
    pub fn watch(&self) -> watch::Receiver<()> {
        self.changed.subscribe()
    }

    /// `None` when it was never set, or holds something else than a `T`.
    pub fn get<T: DeserializeOwned>(&self, key: &Key<T>) -> Option<T> {
        let value = self.values.lock().get(key.0)?.clone();
        serde_json::from_value(value).ok()
    }

    /// Returns once it is on the disk.
    pub fn set<T: Serialize>(&self, key: &Key<T>, value: &T) -> io::Result<()> {
        let value = serde_json::to_value(value)?;
        self.change(|values| values.insert(key.0.into(), value.clone()) != Some(value))
    }

    pub fn remove<T>(&self, key: &Key<T>) -> io::Result<()> {
        self.change(|values| values.remove(key.0).is_some())
    }

    /// Changes one value in one step, so that nothing set meanwhile is lost.
    pub fn update<T: Serialize + DeserializeOwned + Default>(
        &self,
        key: &Key<T>,
        change: impl FnOnce(&mut T),
    ) -> io::Result<()> {
        self.change(|values| {
            let before = values.get(key.0).cloned();
            let mut value: T = before
                .clone()
                .and_then(|value| serde_json::from_value(value).ok())
                .unwrap_or_default();
            change(&mut value);
            let Ok(after) = serde_json::to_value(value) else {
                return false;
            };
            let changed = before.as_ref() != Some(&after);
            values.insert(key.0.into(), after);
            changed
        })
    }

    /// Writes the file when `change` says it changed something.
    fn change(&self, change: impl FnOnce(&mut Map<String, Value>) -> bool) -> io::Result<()> {
        let mut values = self.values.lock();
        if !change(&mut values) {
            return Ok(());
        }
        write_whole(&self.path, &serde_json::to_vec_pretty(&*values)?)?;
        self.changed.send_replace(());
        Ok(())
    }
}

/// Writes a file so that the old one is there until the new one is whole.
pub(crate) fn write_whole(path: &Path, bytes: &[u8]) -> io::Result<()> {
    let new = path.with_extension("new");
    let mut file = fs::File::create(&new)?;
    file.write_all(bytes)?;
    file.sync_all()?;
    fs::rename(new, path)
}

#[cfg(test)]
mod tests {
    use std::collections::BTreeSet;

    use super::*;

    const NAME: Key<String> = Key::new("name");
    const HIDDEN: Key<BTreeSet<String>> = Key::new("hidden");

    #[test]
    fn values_last_and_a_damaged_file_starts_over() {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("preferences.json");
        let preferences = Preferences::open(&path).unwrap();
        preferences.set(&NAME, &"Ana's Mac".into()).unwrap();
        for server in ["b:1", "a:1", "a:1"] {
            preferences
                .update(&HIDDEN, |hidden| {
                    hidden.insert(server.into());
                })
                .unwrap();
        }

        let preferences = Preferences::open(&path).unwrap();
        assert_eq!(preferences.get(&NAME).as_deref(), Some("Ana's Mac"));
        assert_eq!(
            preferences.get(&HIDDEN).unwrap().into_iter().collect::<Vec<_>>(),
            ["a:1", "b:1"]
        );
        assert_eq!(
            preferences.get(&Key::<u32>::new("name")),
            None,
            "another type than was stored"
        );
        preferences.remove(&NAME).unwrap();
        assert_eq!(Preferences::open(&path).unwrap().get(&NAME), None);

        fs::write(&path, "{ half").unwrap();
        assert_eq!(Preferences::open(&path).unwrap().get(&HIDDEN), None);
        assert_eq!(fs::read(path.with_extension("damaged")).unwrap(), b"{ half");
    }
}
