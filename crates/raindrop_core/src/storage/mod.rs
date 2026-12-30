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
pub use preferences::{Key, Preferences};
pub use server_secrets::{PushTarget, ServerSecrets};
