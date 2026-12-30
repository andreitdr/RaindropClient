//! The one key that everything secret is encrypted with: in Windows' Credential Manager, or the keyring of the Linux
//! desktop. Only a key, because Windows takes no more than a few hundred letters.

#[cfg(any(windows, target_os = "linux"))]
mod system {
    use std::sync::Arc;

    use keyring_core::{CredentialStore, Entry, Error};

    fn entry() -> Result<Entry, Error> {
        #[cfg(windows)]
        let store: Arc<CredentialStore> = windows_native_keyring_store::Store::new()?;
        #[cfg(target_os = "linux")]
        let store: Arc<CredentialStore> = zbus_secret_service_keyring_store::Store::new()?;
        Entry::new_in_store(&store, "Raindrop", "secrets")
    }

    /// `None` when there is none yet, which is not the same as one that the system does not hand over.
    pub fn read_key() -> Result<Option<Vec<u8>>, String> {
        match entry().and_then(|entry| entry.get_secret()) {
            Ok(key) => Ok(Some(key)),
            Err(Error::NoEntry) => Ok(None),
            Err(error) => Err(error.to_string()),
        }
    }

    pub fn write_key(key: &[u8]) -> Result<(), String> {
        entry()
            .and_then(|entry| entry.set_secret(key))
            .map_err(|error| error.to_string())
    }
}

#[cfg(not(any(windows, target_os = "linux")))]
mod system {
    //! Forgotten when the program ends.

    use std::sync::Mutex;

    static KEY: Mutex<Option<Vec<u8>>> = Mutex::new(None);

    pub fn read_key() -> Result<Option<Vec<u8>>, String> {
        KEY.lock().map(|key| key.clone()).map_err(|error| error.to_string())
    }

    pub fn write_key(key: &[u8]) -> Result<(), String> {
        *KEY.lock().map_err(|error| error.to_string())? = Some(key.to_vec());
        Ok(())
    }
}

pub use system::{read_key, write_key};
