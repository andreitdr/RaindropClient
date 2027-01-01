//! Something read from a server and then kept current by what the server pushes.

use std::sync::Arc;

use futures_util::future::BoxFuture;
use raindrop_proto::v1::server_event::Event;
use tokio::sync::{Notify, watch};

use crate::{
    error::{ApiError, ApiResult},
    net::{Update, Updates},
};

#[derive(Clone, Debug, PartialEq)]
pub enum Reading<T> {
    /// Not here yet.
    Loading,
    /// It could not be read, and never was.
    Failed(ApiError),
    Ready(T),
}

impl<T> Reading<T> {
    pub fn ready(&self) -> Option<&T> {
        match self {
            Self::Ready(value) => Some(value),
            _ => None,
        }
    }
}

/// What an event meant for a value.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Applied {
    Nothing,
    Changed,
    /// More changed than the event says, so it is read again.
    ReadAgain,
}

pub struct Followed<T> {
    value: watch::Sender<Reading<T>>,
    again: Notify,
    own: watch::Sender<Own>,
}

/// What this device itself does to a value. What is read in the meantime may be from before it.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
struct Own {
    changes: u64,
    /// Changes that are shown already and that the server has not answered yet.
    ahead: usize,
}

/// See [`Followed::ahead`].
#[must_use]
pub struct Ahead<'a>(&'a watch::Sender<Own>);

impl Drop for Ahead<'_> {
    fn drop(&mut self) {
        self.0.send_modify(|own| {
            own.ahead -= 1;
            own.changes += 1;
        });
    }
}

impl<T> Default for Followed<T> {
    fn default() -> Self {
        Self {
            value: watch::Sender::new(Reading::Loading),
            again: Notify::new(),
            own: watch::Sender::default(),
        }
    }
}

impl<T: Clone + PartialEq + Send + Sync + 'static> Followed<T> {
    pub fn watch(&self) -> watch::Receiver<Reading<T>> {
        self.value.subscribe()
    }

    /// `None` until it was read.
    pub fn get(&self) -> Option<T> {
        self.value.borrow().ready().cloned()
    }

    pub fn read_again(&self) {
        self.again.notify_one();
    }

    /// Changes the value, if it is here, and tells its followers if that made it another.
    pub fn change(&self, change: impl FnOnce(&mut T)) {
        self.value.send_if_modified(|reading| {
            let Reading::Ready(value) = reading else {
                return false;
            };
            self.own.send_modify(|own| own.changes += 1);
            let before = value.clone();
            change(value);
            *value != before
        });
    }

    /// To hold from before a change that is shown at once until the server has answered: what is read meanwhile does
    /// not undo it.
    pub fn ahead(&self) -> Ahead<'_> {
        self.own.send_modify(|own| own.ahead += 1);
        Ahead(&self.own)
    }

    /// Reads it, and again if this device changed it meanwhile.
    async fn refresh(&self, read: &impl Fn() -> BoxFuture<'static, ApiResult<T>>) {
        loop {
            let before = match self.own.subscribe().wait_for(|own| own.ahead == 0).await {
                Ok(own) => own.changes,
                Err(_) => return,
            };
            if self.take(read().await, before) {
                return;
            }
        }
    }

    /// Returns false for what may be from before a change of this device's, and leaves the value as it is. `before` is
    /// how many there were when the reading began.
    fn take(&self, read: ApiResult<T>, before: u64) -> bool {
        let mut is_current = true;
        let read = match read {
            Ok(value) => Reading::Ready(value),
            Err(error) => {
                log::warn!("could not read what is shown again: {error}");
                Reading::Failed(error)
            }
        };
        self.value.send_if_modified(|now| {
            let own = *self.own.borrow();
            is_current = own.ahead == 0 && own.changes == before;
            if !is_current {
                return false;
            }
            // What was read before is still the best there is.
            let is_worse = matches!(read, Reading::Failed(_)) && matches!(now, Reading::Ready(_));
            let is_new = !is_worse && *now != read;
            if is_new {
                *now = read;
            }
            is_new
        });
        is_current
    }

    /// Reads it at once and whenever something may have changed unheard, and has `apply` do what each event says.
    pub(crate) async fn follow(
        self: Arc<Self>,
        mut updates: Updates,
        read: impl Fn() -> BoxFuture<'static, ApiResult<T>> + Send,
        apply: impl Fn(&mut T, &Event) -> Applied + Send,
    ) {
        loop {
            self.refresh(&read).await;
            loop {
                tokio::select! {
                    () = self.again.notified() => break,
                    update = updates.next() => match update {
                        Some(Update::Resync) => break,
                        Some(Update::Event(event)) => {
                            let mut applied = Applied::Nothing;
                            self.value.send_if_modified(|reading| {
                                if let Reading::Ready(value) = reading {
                                    applied = apply(value, &event);
                                }
                                applied == Applied::Changed
                            });
                            if applied == Applied::ReadAgain {
                                break;
                            }
                        }
                        None => return,
                    },
                }
            }
        }
    }
}

/// Whether an event may change what the person is allowed to do.
pub fn changes_permissions(event: &Event) -> bool {
    matches!(
        event,
        Event::RoleCreated(_) | Event::RoleUpdated(_) | Event::RoleDeleted(_) | Event::MemberRoles(_)
    )
}

#[cfg(test)]
mod tests {
    use std::{
        sync::atomic::{AtomicU32, Ordering},
        time::Duration,
    };

    use super::*;

    /// What a server says, which takes a second and is then from a second ago.
    fn server(says: &Arc<AtomicU32>) -> impl Fn() -> BoxFuture<'static, ApiResult<u32>> + use<> {
        let says = says.clone();
        move || {
            let said = says.load(Ordering::Relaxed);
            Box::pin(async move {
                tokio::time::sleep(Duration::from_secs(1)).await;
                Ok(said)
            })
        }
    }

    async fn after(half_seconds: u64) {
        tokio::time::sleep(Duration::from_millis(500 * half_seconds)).await;
    }

    #[tokio::test(start_paused = true)]
    async fn a_change_is_not_undone_by_what_was_read_before_it() {
        let says = Arc::new(AtomicU32::new(1));
        let (followed, read) = (Followed::default(), server(&says));
        followed.refresh(&read).await;
        assert_eq!(followed.get(), Some(1));

        let changing = async {
            after(1).await;
            says.store(2, Ordering::Relaxed);
            followed.change(|value| *value = 2);
            // When the first answer is here, and the second is not.
            after(2).await;
            assert_eq!(followed.get(), Some(2));
        };
        tokio::join!(followed.refresh(&read), changing);
        assert_eq!(followed.get(), Some(2));
    }

    #[tokio::test(start_paused = true)]
    async fn a_change_stays_until_the_server_has_it() {
        let says = Arc::new(AtomicU32::new(1));
        let (followed, read) = (Followed::default(), server(&says));
        followed.refresh(&read).await;

        let changing = async {
            let ahead = followed.ahead();
            followed.change(|value| *value = 2);
            after(6).await;
            assert_eq!(followed.get(), Some(2));
            // Another device was faster.
            says.store(3, Ordering::Relaxed);
            drop(ahead);
        };
        tokio::join!(changing, followed.refresh(&read));
        assert_eq!(followed.get(), Some(3));
    }
}
