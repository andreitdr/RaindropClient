//! Work that goes on by itself for as long as what it belongs to.

use std::future::Future;

use parking_lot::Mutex;
use tokio::task::JoinSet;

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

    pub fn stop(&self) {
        self.0.lock().abort_all();
    }
}
