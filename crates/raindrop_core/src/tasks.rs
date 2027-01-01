//! Work that goes on by itself for as long as what it belongs to.

use std::future::Future;

use futures_util::future::BoxFuture;
use parking_lot::Mutex;
use tokio::{sync::oneshot, task::JoinSet};

/// Everything in it stops when this is dropped. The work must not hold what holds this, or neither would ever go.
#[derive(Default)]
pub(crate) struct Tasks(Mutex<JoinSet<()>>);

impl Tasks {
    /// Must be called within a Tokio runtime.
    pub fn spawn(&self, work: impl Future<Output = ()> + Send + 'static) {
        let mut tasks = self.0.lock();
        while tasks.try_join_next().is_some() {}
        tasks.spawn(work);
    }

    /// Does `work` to its end, even when nobody waits for it any more. `None` once these are stopped.
    ///
    /// Boxed, as what is waited for is nested in the type of what waits, deeper than the compiler goes.
    pub async fn finish<T: Send + 'static>(&self, work: BoxFuture<'static, T>) -> Option<T> {
        let (done, result) = oneshot::channel();
        self.spawn(async move {
            let _ = done.send(work.await);
        });
        result.await.ok()
    }

    pub fn stop(&self) {
        self.0.lock().abort_all();
    }
}
