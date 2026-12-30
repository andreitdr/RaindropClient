//! One server's open store, shared by everything that works with that server.

use std::sync::Arc;

use parking_lot::Mutex;
use raindrop_crypto::Session;

/// A store has one owner of its file: this is cloned instead of opened twice.
#[derive(Clone)]
pub struct CryptoStore(Arc<Mutex<Session>>);

impl CryptoStore {
    pub(super) fn new(session: Session) -> Self {
        Self(Arc::new(Mutex::new(session)))
    }

    /// Runs `work` with the store on a thread that may wait for the disk. Whatever is running when this is dropped
    /// is finished all the same: a message whose key was used must be stored.
    pub async fn run<T: Send + 'static>(&self, work: impl FnOnce(&mut Session) -> T + Send + 'static) -> T {
        let session = self.0.clone();
        let done = tokio::task::spawn_blocking(move || work(&mut session.lock())).await;
        // Only a panic in `work` gets here, as nothing cancels it, and it goes on as one.
        done.unwrap_or_else(|error| std::panic::resume_unwind(error.into_panic()))
    }
}
