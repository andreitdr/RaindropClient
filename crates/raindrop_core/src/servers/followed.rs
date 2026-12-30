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
}

impl<T> Default for Followed<T> {
    fn default() -> Self {
        Self {
            value: watch::Sender::new(Reading::Loading),
            again: Notify::new(),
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
            let before = value.clone();
            change(value);
            *value != before
        });
    }

    fn take(&self, read: ApiResult<T>) {
        let read = match read {
            Ok(value) => Reading::Ready(value),
            Err(error) => {
                log::warn!("could not read what is shown again: {error}");
                Reading::Failed(error)
            }
        };
        self.value.send_if_modified(|now| {
            // What was read before is still the best there is.
            let is_worse = matches!(read, Reading::Failed(_)) && matches!(now, Reading::Ready(_));
            let is_new = !is_worse && *now != read;
            if is_new {
                *now = read;
            }
            is_new
        });
    }

    /// Reads it at once and whenever something may have changed unheard, and has `apply` do what each event says.
    pub(crate) async fn follow(
        self: Arc<Self>,
        mut updates: Updates,
        read: impl Fn() -> BoxFuture<'static, ApiResult<T>> + Send,
        apply: impl Fn(&mut T, &Event) -> Applied + Send,
    ) {
        loop {
            self.take(read().await);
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
