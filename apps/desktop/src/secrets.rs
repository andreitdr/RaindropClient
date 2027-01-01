//! Secrets in one file, encrypted with a key that the system's own keystore holds.

use std::{collections::BTreeMap, fs, io, path::PathBuf, sync::Arc};

use aws_lc_rs::{
    aead::{AES_256_GCM, Aad, NONCE_LEN, Nonce, RandomizedNonceKey},
    error::Unspecified,
};
use parking_lot::Mutex;
use raindrop_core::storage::write_whole;

use crate::platform::System;

const KEY_BYTES: usize = 32;

#[derive(Debug, thiserror::Error)]
pub enum SecretsError {
    #[error("The keyring failed: {0}")]
    Keyring(String),
    #[error("The saved secrets cannot be opened with the key that the keyring holds.")]
    Sealed,
    #[error("Could not save secrets: {0}")]
    File(#[from] io::Error),
}

type Result<T> = std::result::Result<T, SecretsError>;

pub struct Secrets {
    file: PathBuf,
    system: Arc<dyn System>,
    /// Once they were read. Still `None` after that failed, so that a write never replaces secrets it did not see.
    open: Mutex<Option<Open>>,
}

struct Open {
    key: RandomizedNonceKey,
    secrets: BTreeMap<String, String>,
}

impl From<Unspecified> for SecretsError {
    fn from(_: Unspecified) -> Self {
        Self::Sealed
    }
}

impl Secrets {
    pub fn new(file: PathBuf, system: Arc<dyn System>) -> Self {
        Self {
            file,
            system,
            open: Mutex::new(None),
        }
    }

    pub fn read(&self, name: &str) -> Result<Option<String>> {
        self.with(|open| Ok(open.secrets.get(name).cloned()))
    }

    /// `None` deletes it.
    pub fn write(&self, name: &str, value: Option<String>) -> Result<()> {
        self.with(|open| {
            if open.secrets.get(name) == value.as_ref() {
                return Ok(());
            }
            let mut after = open.secrets.clone();
            match value {
                Some(value) => after.insert(name.into(), value),
                None => after.remove(name),
            };
            let mut sealed = serde_json::to_vec(&after).map_err(io::Error::from)?;
            let nonce = open.key.seal_in_place_append_tag(Aad::empty(), &mut sealed)?;
            sealed.splice(0..0, *nonce.as_ref());
            write_whole(&self.file, &sealed)?;
            open.secrets = after;
            Ok(())
        })
    }

    fn with<T>(&self, use_them: impl FnOnce(&mut Open) -> Result<T>) -> Result<T> {
        let mut open = self.open.lock();
        if open.is_none() {
            *open = Some(self.open()?);
        }
        match open.as_mut() {
            Some(open) => use_them(open),
            None => Err(SecretsError::Sealed),
        }
    }

    fn open(&self) -> Result<Open> {
        let sealed = match fs::read(&self.file) {
            Ok(sealed) => Some(sealed),
            Err(error) if error.kind() == io::ErrorKind::NotFound => None,
            Err(error) => return Err(error.into()),
        };
        let bytes = match (self.system.read_key().map_err(SecretsError::Keyring)?, &sealed) {
            (Some(key), _) => key,
            // Without its key the file is lost. A new one must not hide that.
            (None, Some(_)) => return Err(SecretsError::Sealed),
            (None, None) => {
                let mut key = vec![0; KEY_BYTES];
                aws_lc_rs::rand::fill(&mut key)?;
                self.system.write_key(&key).map_err(SecretsError::Keyring)?;
                key
            }
        };
        let key = RandomizedNonceKey::new(&AES_256_GCM, &bytes)?;
        let secrets = match sealed {
            Some(mut sealed) => {
                if sealed.len() < NONCE_LEN {
                    return Err(SecretsError::Sealed);
                }
                let mut rest = sealed.split_off(NONCE_LEN);
                let nonce = Nonce::try_assume_unique_for_key(&sealed)?;
                let json = key.open_in_place(nonce, Aad::empty(), &mut rest)?;
                serde_json::from_slice(json).map_err(|_| SecretsError::Sealed)?
            }
            None => BTreeMap::new(),
        };
        Ok(Open { key, secrets })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::platform::FakeSystem;

    #[test]
    fn secrets_are_kept_and_nothing_replaces_those_that_cannot_be_read() {
        let folder = tempfile::tempdir().unwrap();
        let file = folder.path().join("secrets");
        let system = Arc::new(FakeSystem::default());
        let secrets = Secrets::new(file.clone(), system.clone());
        assert_eq!(secrets.read("token").unwrap(), None);
        assert!(!file.exists(), "nothing to keep yet");
        secrets.write("token", Some("a rather long secret".into())).unwrap();
        secrets.write("other", Some("another".into())).unwrap();
        secrets.write("other", None).unwrap();
        let sealed = fs::read(&file).unwrap();
        assert!(!sealed.windows(6).any(|part| part == b"secret"));

        let again = Secrets::new(file.clone(), system.clone());
        assert_eq!(again.read("token").unwrap().as_deref(), Some("a rather long secret"));
        assert_eq!(again.read("other").unwrap(), None);

        let mut damaged = sealed;
        damaged[NONCE_LEN] ^= 1;
        fs::write(&file, &damaged).unwrap();
        let broken = Secrets::new(file.clone(), system);
        assert!(broken.read("token").is_err());
        assert!(broken.write("token", Some("new".into())).is_err());
        assert_eq!(fs::read(&file).unwrap(), damaged);
    }
}
