//! Each server's encrypted store: keys, groups and decrypted messages, in one SQLCipher file.

use std::{fs, io, path::PathBuf};

use raindrop_crypto::{Session, error::CryptoError};

use super::{CryptoStore, KeystoreError, ServerSecrets};
use crate::random;

#[derive(Debug, thiserror::Error)]
pub enum StoreError {
    #[error(transparent)]
    Keystore(#[from] KeystoreError),
    #[error("the store's file failed: {0}")]
    File(#[from] io::Error),
    #[error(transparent)]
    Crypto(#[from] CryptoError),
}

type Result<T> = std::result::Result<T, StoreError>;

/// A store's key is random and only in the keystore, so a copy of the app's files opens nothing.
#[derive(Clone)]
pub struct CryptoStores {
    folder: PathBuf,
    secrets: ServerSecrets,
}

impl CryptoStores {
    /// `folder` must be one the system neither shows to the person nor copies elsewhere.
    pub fn new(folder: impl Into<PathBuf>, secrets: ServerSecrets) -> Self {
        Self {
            folder: folder.into(),
            secrets,
        }
    }

    /// Opens the store for `server`, or makes it.
    ///
    /// One its key does not open is lost, as the key is nowhere else, so it is replaced by a new one: the keystore was
    /// reset, or the file came back from a backup without its key. The device then sets itself up again.
    pub fn open(&self, server: &str) -> Result<CryptoStore> {
        self.open_session(server).map(CryptoStore::new)
    }

    fn open_session(&self, server: &str) -> Result<Session> {
        let path = self.path(server)?;
        fs::create_dir_all(&self.folder)?;
        let key = match self.secrets.store_key(server) {
            Ok(Some(key)) => key,
            Ok(None) | Err(KeystoreError::Damaged(_)) => {
                self.delete_files(server)?;
                let key = random::secret();
                self.secrets.save_store_key(server, &key)?;
                key
            }
            Err(error) => return Err(error.into()),
        };
        match Session::open(&path, &key) {
            Err(CryptoError::StoreLocked) => {
                self.delete_files(server)?;
                Ok(Session::open(&path, &key)?)
            }
            opened => Ok(opened?),
        }
    }

    /// Erases every private key, group and message this device holds for `server`, for good. The key goes first: what
    /// is left is unreadable if a file cannot be deleted.
    pub fn delete(&self, server: &str) -> Result<()> {
        self.delete_key(server)?;
        self.delete_files(server)
    }

    pub fn delete_key(&self, server: &str) -> Result<()> {
        Ok(self.secrets.delete_store_key(server)?)
    }

    fn delete_files(&self, server: &str) -> Result<()> {
        let path = self.path(server)?;
        for suffix in ["", "-wal", "-shm"] {
            let mut file = path.clone().into_os_string();
            file.push(suffix);
            match fs::remove_file(file) {
                Err(error) if error.kind() != io::ErrorKind::NotFound => return Err(error.into()),
                _ => (),
            }
        }
        Ok(())
    }

    fn path(&self, server: &str) -> Result<PathBuf> {
        // It becomes part of a path, and came from a server or a vault.
        if uuid::Uuid::try_parse(server).is_err() {
            return Err(io::Error::new(io::ErrorKind::InvalidInput, "not an account's id").into());
        }
        Ok(self.folder.join(format!("raindrop-{server}.db")))
    }
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use super::*;
    use crate::storage::MemoryKeystore;

    const SERVER: &str = "0f8fad5b-d9cb-469f-a165-70867728950e";

    #[test]
    fn a_store_opens_again_and_one_without_its_key_is_replaced() {
        let folder = tempfile::tempdir().unwrap();
        let secrets = ServerSecrets::new(Arc::new(MemoryKeystore::default()));
        let stores = CryptoStores::new(folder.path().join("crypto"), secrets.clone());
        let remembers = |session: &Session| session.store().get_meta("mark").unwrap().is_some();

        let session = stores.open_session(SERVER).unwrap();
        session.store().put_meta("mark", b"1").unwrap();
        drop(session);
        assert!(remembers(&stores.open_session(SERVER).unwrap()));

        secrets.save_store_key(SERVER, &[9; 32]).unwrap();
        let session = stores.open_session(SERVER).unwrap();
        assert!(!remembers(&session), "another key's store is replaced");
        session.store().put_meta("mark", b"1").unwrap();
        drop(session);
        secrets.delete_store_key(SERVER).unwrap();
        assert!(
            !remembers(&stores.open_session(SERVER).unwrap()),
            "and so is one whose key is gone"
        );

        stores.delete(SERVER).unwrap();
        assert_eq!(fs::read_dir(folder.path().join("crypto")).unwrap().count(), 0);
        assert!(secrets.store_key(SERVER).unwrap().is_none());
        assert!(stores.open_session("../elsewhere").is_err());
    }
}
