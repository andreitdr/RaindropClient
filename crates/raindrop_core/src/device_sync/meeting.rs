//! This device as a conversation sees it: the one that has this root and this sync key. The conversation was opened
//! under them and stays with them. Once this device goes by others, or is kept off the network, everything here ends
//! the conversation instead of answering it: a stolen device that is still connected would otherwise be told the
//! identity that replaces the one it has, or plant something in it.

use std::sync::{Arc, Weak};

use async_trait::async_trait;
use raindrop_crypto::{
    error::CryptoError,
    root::RootSecret,
    sync::{SyncApplied, SyncLimits},
};
use raindrop_proto::v1;
use tokio::time::{Instant, sleep};

use super::{
    DeviceSync, MOST_REVEALS, State, TELL_AFTER, approved_now,
    link::Closed,
    peers::{PeerKey, SyncKey, SyncPeer, Told},
    session::{Host, Session, Stores, SyncedStore},
};
use crate::{identity::Secret, messages::groups::channel_of, time::now_ms};

const DAY_MS: i64 = 24 * 60 * 60 * 1000;

pub(super) struct Meeting {
    sync: Weak<DeviceSync>,
    pub root: Secret,
    pub key: SyncKey,
}

impl Meeting {
    pub fn new(sync: Weak<DeviceSync>, root: Secret, key: SyncKey) -> Self {
        Self { sync, root, key }
    }

    pub fn root_secret(&self) -> Result<RootSecret, CryptoError> {
        RootSecret::from_bytes(self.root.as_slice())
    }

    /// The other parts of this device, while it is still the same.
    fn current(&self) -> Result<Arc<DeviceSync>, Closed> {
        let sync = self.sync.upgrade().ok_or(Closed)?;
        let is_current = sync.is_current(&sync.state.lock(), self);
        is_current.then_some(sync).ok_or(Closed)
    }

    fn with<T>(&self, ask: impl FnOnce(&DeviceSync, &mut State) -> T) -> Result<T, Closed> {
        let sync = self.sync.upgrade().ok_or(Closed)?;
        let mut state = sync.state.lock();
        if sync.is_current(&state, self) {
            Ok(ask(&sync, &mut state))
        } else {
            Err(Closed)
        }
    }

    /// Saves the list after a change of it, and tells the others.
    async fn pass_on(&self, sync: &DeviceSync) {
        if let Err(error) = sync.save().await {
            log::error!("device sync: {error}");
        }
        sync.each_talk(Session::share_peers);
    }
}

#[async_trait]
impl Host for Meeting {
    fn own_key(&self) -> PeerKey {
        self.key.public
    }

    fn hello(&self, peer: &PeerKey) -> Result<v1::SyncHello, Closed> {
        let sync = self.current()?;
        let install_id = sync.identity.store().install_id().map_err(|_| Closed)?;
        let ticket = self.with(|_, state| {
            state
                .peers()
                .and_then(|peers| peers.ticket_for(peer))
                .map(|it| it.to_vec())
        })?;
        Ok(v1::SyncHello {
            install_id,
            device_name: sync.vault.device_name(),
            ticket,
            ..Default::default()
        })
    }

    fn may_reveal(&self, peer: &PeerKey) -> Result<bool, Closed> {
        let (most, within) = MOST_REVEALS;
        self.with(|_, state| {
            // Approved devices are not counted, nor held up.
            let is_approved = state.peers().is_some_and(|peers| peers.is_approved(peer));
            is_approved || state.reveals.allows(most, within, Instant::now())
        })
    }

    async fn admit(&self, peer: &PeerKey, hello: &v1::SyncHello) -> Result<bool, Closed> {
        let device = approved_now(hello.install_id.clone(), *peer, hello.device_name.clone());
        let (is_admitted, has_changed) = self.with(|sync, state| {
            let admitted = sync.change(state, |peers| {
                let known = peers.with_key(peer);
                // A ticket is the person's own approval: it counts for more than the word of the device that named this
                // one before.
                let was_approved_here = known.is_some_and(|known| known.introduced_by.is_empty());
                let ticket = hello.ticket.as_ref().filter(|_| !was_approved_here);
                if ticket.is_some_and(|ticket| peers.redeem(ticket, now_ms())) {
                    peers.approve(device);
                }
                peers.is_approved(peer)
            });
            admitted.unwrap_or_default()
        })?;
        if has_changed {
            self.pass_on(&*self.current()?).await;
        }
        self.current().map(|_| is_admitted)
    }

    fn peers(&self) -> Result<v1::SyncPeers, Closed> {
        let told = |peer: SyncPeer| v1::SyncPeer {
            install_id: peer.install_id,
            public_key: peer.key.to_vec(),
            device_name: peer.device_name,
            introduced_by: peer.introduced_by.iter().map(|key| key.to_vec()).collect(),
            earlier_keys: peer.earlier_keys.iter().map(|key| key.to_vec()).collect(),
            approved_at_ms: peer.approved_at_ms,
        };
        self.with(|_, state| {
            let Some(peers) = state.peers() else {
                return v1::SyncPeers::default();
            };
            let removed = peers.removed_devices.iter().map(|(id, at)| v1::SyncRemovedDevice {
                install_id: id.clone(),
                removed_at_ms: *at,
            });
            v1::SyncPeers {
                peers: peers.told().into_iter().map(told).collect(),
                removed_keys: peers.removed_keys.iter().map(|key| key.to_vec()).collect(),
                removed_devices: removed.collect(),
            }
        })
    }

    async fn learn(&self, peer: &PeerKey, told: v1::SyncPeers) -> Result<(), Closed> {
        let own_id = self.current()?.identity.store().install_id().map_err(|_| Closed)?;
        // One with a key that is none is over a limit, like any other that is passed over.
        let keys = |keys: Vec<Vec<u8>>| {
            keys.into_iter()
                .map(|key| key.try_into().ok())
                .collect::<Option<Vec<PeerKey>>>()
        };
        let named = told.peers.into_iter().filter_map(|peer| {
            Some(SyncPeer {
                install_id: peer.install_id,
                key: peer.public_key.try_into().ok()?,
                device_name: peer.device_name,
                approved_at_ms: peer.approved_at_ms,
                introduced_by: keys(peer.introduced_by)?,
                earlier_keys: keys(peer.earlier_keys)?,
            })
        });
        let removed = told.removed_devices.into_iter();
        let told = Told {
            peers: named.collect(),
            removed_keys: told
                .removed_keys
                .into_iter()
                .filter_map(|key| key.try_into().ok())
                .collect(),
            removed_devices: removed
                .map(|device| (device.install_id, device.removed_at_ms))
                .collect(),
        };
        let has_changed = self.with(|sync, state| {
            let learned = sync.change(state, |peers| {
                peers.learn(told, peer, &own_id, now_ms());
                // It sends its list only to a device it has admitted, so the ticket it was given has done its work.
                peers.hold(*peer, None);
            });
            learned.is_some_and(|((), has_changed)| has_changed)
        })?;
        if has_changed {
            self.pass_on(&*self.current()?).await;
        }
        self.current().map(drop)
    }

    async fn vault(&self) -> Result<Vec<u8>, Closed> {
        let vault = self.current()?.vault.for_device(&self.root).await;
        let vault = vault.map_err(|error| {
            log::error!("device sync: {error}");
            Closed
        })?;
        self.current()?;
        vault.ok_or(Closed)
    }

    async fn take_vault(&self, vault: Vec<u8>) -> Result<bool, Closed> {
        let keeper = self.current()?.vault.clone();
        let taken = keeper.take_from_device(&vault, &self.root, || self.current().is_ok());
        let says_more = taken.await.unwrap_or_else(|error| {
            log::error!("device sync: {error}");
            false
        });
        self.current().map(|_| says_more)
    }

    async fn stores(&self) -> Result<Stores, Closed> {
        let list = self.current()?.list.clone();
        let mut stores = Stores::new();
        for server in list.all() {
            match list.open_store(&server.id).await {
                Ok(store) => drop(stores.insert(server.id, Arc::new(store) as Arc<dyn SyncedStore>)),
                Err(error) => log::warn!("device sync: {} has no store: {error}", server.host),
            }
        }
        self.current().map(|_| stores)
    }

    fn limits(&self) -> Result<SyncLimits, Closed> {
        let now = now_ms();
        let kept = self.current()?.settings.keep_days();
        Ok(SyncLimits {
            now_unix_ms: now,
            keep_since_unix_ms: kept.map(|days| now - days.get() * DAY_MS),
        })
    }

    fn applied(&self, peer: &PeerKey, account: &str, applied: &SyncApplied) {
        let Some(sync) = self.sync.upgrade() else {
            return;
        };
        let mut state = sync.state.lock();
        *state.messages.entry(*peer).or_default() += applied.messages;
        let is_first = state.arrival == Default::default();
        let channels = applied.group_ids.iter().filter_map(|group| channel_of(group));
        state
            .arrival
            .channels
            .entry(account.to_owned())
            .or_default()
            .extend(channels);
        if applied.people > 0 {
            state.arrival.people.insert(account.to_owned());
        }
        sync.publish(&state);
        if is_first {
            let telling = self.sync.clone();
            sync.tasks.spawn(async move {
                sleep(TELL_AFTER).await;
                if let Some(sync) = telling.upgrade() {
                    let arrival = std::mem::take(&mut sync.state.lock().arrival);
                    let _ = sync.arrivals.send(arrival);
                }
            });
        }
    }
}
