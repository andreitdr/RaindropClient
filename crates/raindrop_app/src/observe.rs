//! How a UI hears that something it shows has changed.

use std::sync::Arc;

use tokio::{runtime::Handle, sync::watch, task::AbortHandle};

/// Implemented by the UI.
#[uniffi::export(with_foreign)]
pub trait Listener: Send + Sync {
    /// Something changed, maybe more than once: read it again. Called on any thread, so the UI goes to its own first.
    fn changed(&self);
}

/// Goes on until it is let go.
#[derive(uniffi::Object)]
pub struct Subscription(AbortHandle);

impl Subscription {
    pub(crate) fn start<T: Send + Sync + 'static>(
        runtime: &Handle,
        mut watched: watch::Receiver<T>,
        listener: Arc<dyn Listener>,
    ) -> Arc<Self> {
        let listening = runtime.spawn(async move {
            while watched.changed().await.is_ok() {
                listener.changed();
            }
        });
        Arc::new(Self(listening.abort_handle()))
    }
}

impl Drop for Subscription {
    fn drop(&mut self) {
        self.0.abort();
    }
}
