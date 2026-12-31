//! What this device keeps: secrets in the system's keystore, encrypted messages and keys in a store per server, and
//! everything that is no secret in one file.

mod crypto_store;
mod crypto_stores;
mod keystore;
mod preferences;
mod server_secrets;

use tokio::task::JoinError;

pub use crypto_store::CryptoStore;
pub use crypto_stores::{CryptoStores, StoreError};
pub use keystore::{Keystore, KeystoreError, MemoryKeystore, SingleItem};
pub use preferences::{Key, Preferences, write_whole};
pub use server_secrets::{PushTarget, ServerSecrets};

/// Runs `work` where it may wait for the disk and the keystore.
pub(crate) async fn blocking<T: Send + 'static>(work: impl FnOnce() -> T + Send + 'static) -> T {
    match tokio::task::spawn_blocking(work)
        .await
        .map_err(JoinError::try_into_panic)
    {
        Ok(done) => done,
        // It goes on as one.
        Err(Ok(panic)) => std::panic::resume_unwind(panic),
        // Only the end of the app cancels it, and with it whoever waits here.
        Err(Err(_)) => std::future::pending().await,
    }
}
