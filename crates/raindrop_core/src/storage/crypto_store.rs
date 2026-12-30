//! One server's open store, shared by everything that works with that server.

use std::sync::Arc;

use parking_lot::Mutex;
use raindrop_crypto::{CryptoError, Session};

/// A store has one owner of its file: this is cloned instead of opened twice.
#[derive(Clone)]
pub struct CryptoStore(Arc<Mutex<Option<Session>>>);

impl CryptoStore {
    pub(super) fn new(session: Session) -> Self {
        Self(Arc::new(Mutex::new(Some(session))))
    }

    /// Runs `work` with the store on a thread that may wait for the disk. Once begun it is finished, even when this is
    /// dropped: a message whose key was used must be stored. Fails once the store is closed.
    pub async fn run<T, E>(&self, work: impl FnOnce(&mut Session) -> Result<T, E> + Send + 'static) -> Result<T, E>
    where
        T: Send + 'static,
        E: From<CryptoError> + Send + 'static,
    {
        let session = self.0.clone();
        let done = tokio::task::spawn_blocking(move || match &mut *session.lock() {
            Some(session) => work(session),
            None => Err(CryptoError::Store("the store is closed".into()).into()),
        });
        // Only a panic in `work` gets here, as nothing cancels it, and it goes on as one.
        done.await
            .unwrap_or_else(|error| std::panic::resume_unwind(error.into_panic()))
    }

    /// Closes the file for everybody who has this store, once what is running is done.
    pub fn close(&self) {
        *self.0.lock() = None;
    }
}
