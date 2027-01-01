//! How a UI hears that something it shows has changed.

use std::{future::pending, sync::Arc};

use futures_util::future::{BoxFuture, FutureExt, select_all};
use raindrop_core::servers::OpenServer;
use tokio::{runtime::Handle, sync::watch, task::AbortHandle};

use crate::app::App;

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

/// Several things a screen shows, to draw it again when any of them changes. Made before they are read, so that nothing
/// falls between the two.
pub(crate) struct Changes(Vec<BoxFuture<'static, ()>>);

impl Changes {
    pub fn new() -> Self {
        Self(Vec::new())
    }

    /// Everything this device holds for the person, and how things stand with each server.
    pub fn of(app: &App) -> Self {
        let core = app.core();
        let shared = &core.shared;
        let mut changes = Self::new()
            .and(app.room())
            .and(shared.identity.watch())
            .and(shared.list.watch())
            .and(shared.older_words())
            .and(shared.preferences.watch())
            .and(shared.sync.status())
            .and(shared.lost.watch())
            .and(shared.replacing.watch())
            .and(shared.cloud.status())
            .and(shared.themes.watch())
            .and(shared.vault.watch())
            .and(core.servers());
        for server in core.servers().borrow().values() {
            changes = changes.and(server.standing());
            if let Some(open) = server.open() {
                changes = changes
                    .and(open.device())
                    .and(open.recoveries())
                    .and(open.username())
                    .and(open.names().watch())
                    .and_identities(&open);
            }
        }
        changes
    }

    pub fn and<T: Send + Sync + 'static>(mut self, mut watched: watch::Receiver<T>) -> Self {
        let changed = async move {
            if watched.changed().await.is_err() {
                // It is gone, and says no more.
                pending().await
            }
        };
        self.0.push(changed.boxed());
        self
    }

    /// The changed identity keys that wait for the person, now and once this device is set up.
    pub fn and_identities(self, open: &OpenServer) -> Self {
        let groups = open.groups();
        let changes = groups.borrow().as_ref().map(|groups| groups.identity_changes());
        let changed = self.and(groups);
        match changes {
            Some(changes) => changed.and(changes),
            None => changed,
        }
    }

    /// Waits for the first of them.
    pub async fn any(self) {
        select_all(self.0).await;
    }
}
