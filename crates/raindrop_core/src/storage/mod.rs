//! What this device keeps: secrets in the system's keystore, encrypted messages and keys in a store per server, and
//! everything that is no secret in one file.

mod crypto_store;
mod crypto_stores;
mod keystore;
mod preferences;
mod server_secrets;

pub use crypto_store::CryptoStore;
pub use crypto_stores::{CryptoStores, StoreError};
pub use keystore::{Keystore, KeystoreError, MemoryKeystore, SingleItem};
pub(crate) use preferences::write_whole;
pub use preferences::{Key, Preferences};
pub use server_secrets::{PushTarget, ServerSecrets};

/// Runs `work` where it may wait for the disk and the keystore.
pub(crate) async fn blocking<T: Send + 'static>(work: impl FnOnce() -> T + Send + 'static) -> T {
    let done = tokio::task::spawn_blocking(work).await;
    // Only a panic in `work` gets here, as nothing cancels it, and it goes on as one.
    done.unwrap_or_else(|error| std::panic::resume_unwind(error.into_panic()))
}
