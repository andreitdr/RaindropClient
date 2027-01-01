//! The servers this device is on. Raindrop has no directory, so this is the person's list: it is fetched from nowhere.

use std::{
    collections::{BTreeSet, HashMap},
    io,
    sync::Arc,
};

use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use tokio::sync::watch;

use crate::{
    net::Fingerprint,
    storage::{CryptoStore, CryptoStores, Key, Preferences, ServerSecrets, StoreError, blocking},
};

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ServerProfile {
    /// The id of the person's account there, which also names everything this device keeps for the server.
    pub id: String,
    pub host: String,
    pub port: u16,
    pub name: String,
}

impl ServerProfile {
    /// `host:port`, as the vault names it.
    pub fn address(&self) -> String {
        format!("{}:{}", self.host, self.port)
    }
}

/// What a server is trusted by, and a session there if there is one.
#[derive(Clone)]
pub struct KnownServer {
    pub fingerprint: Fingerprint,
    pub identity_key: Vec<u8>,
    pub token: Option<String>,
}

const SERVERS: Key<Vec<ServerProfile>> = Key::new("servers");
const LAST_OPEN: Key<String> = Key::new("servers.last_open");
/// Addresses taken off this device alone. The vault still lists them for the person's other devices, and this is what
/// stops it from putting them straight back.
const HIDDEN: Key<BTreeSet<String>> = Key::new("servers.hidden");
/// Servers taken off this device whose messages and keys may not be erased yet. Written before a server leaves the
/// list and cleared once the erasing is done, so that one that was interrupted is finished at the next start.
const TO_ERASE: Key<BTreeSet<String>> = Key::new("servers.to_erase");

/// Opening and erasing a store take turns on this, so that they never cross.
type StoreSlot = Arc<tokio::sync::Mutex<Option<CryptoStore>>>;

/// A server is being removed for as long as this is held.
pub struct Removing {
    list: Arc<ServerList>,
    id: String,
}

impl Drop for Removing {
    fn drop(&mut self) {
        self.list.count_removal(&self.id, false);
    }
}

pub struct ServerList {
    preferences: Arc<Preferences>,
    secrets: ServerSecrets,
    stores: CryptoStores,
    servers: watch::Sender<Vec<ServerProfile>>,
    slots: Mutex<HashMap<String, StoreSlot>>,
    /// How many are at it, by server.
    removing: Mutex<HashMap<String, usize>>,
}

impl ServerList {
    pub fn new(preferences: Arc<Preferences>, secrets: ServerSecrets, stores: CryptoStores) -> Self {
        let servers = preferences.get(&SERVERS).unwrap_or_default();
        Self {
            preferences,
            secrets,
            stores,
            servers: watch::Sender::new(servers),
            slots: Mutex::default(),
            removing: Mutex::default(),
        }
    }

    pub fn all(&self) -> Vec<ServerProfile> {
        self.servers.borrow().clone()
    }

    pub fn get(&self, id: &str) -> Option<ServerProfile> {
        self.servers.borrow().iter().find(|server| server.id == id).cloned()
    }

    /// Tells of every change from here on.
    pub fn watch(&self) -> watch::Receiver<Vec<ServerProfile>> {
        self.servers.subscribe()
    }

    /// The one that was open last, or the first.
    pub fn last_open(&self) -> Option<String> {
        let last = self.preferences.get(&LAST_OPEN);
        last.filter(|id| self.get(id).is_some())
            .or_else(|| self.servers.borrow().first().map(|server| server.id.clone()))
    }

    pub fn set_last_open(&self, id: &str) -> io::Result<()> {
        self.preferences.set(&LAST_OPEN, &id.to_owned())
    }

    /// Lists a server the person added, in turn with a removal that may still be erasing what was there. Pins this
    /// device already has are kept. Adding a server back undoes having removed it from this device.
    pub async fn add(&self, server: ServerProfile, known: KnownServer) -> Result<(), StoreError> {
        let slot = self.slot(&server.id);
        let _in_turn = slot.lock().await;
        self.pin(&server.id, known).await?;
        let address = server.address();
        self.list(server)?;
        self.preferences.update(&HIDDEN, |hidden| {
            hidden.remove(&address);
        })?;
        Ok(())
    }

    /// Lists a server the person added on another device, unless they took it off this one, or are doing so now.
    /// `wanted` has the last word, asked when nothing can come between the answer and the adding.
    pub async fn adopt(
        &self,
        server: ServerProfile,
        known: KnownServer,
        wanted: impl Fn() -> bool,
    ) -> Result<(), StoreError> {
        let slot = self.slot(&server.id);
        let _in_turn = slot.lock().await;
        let address = server.address();
        let is_new = || {
            let servers = self.servers.borrow();
            !self.is_hidden(&address)
                && !self.is_being_removed(&server.id)
                && !servers
                    .iter()
                    .any(|one| one.id == server.id || one.address() == address)
        };
        if !is_new() || !wanted() {
            return Ok(());
        }
        self.pin(&server.id, known).await?;
        if is_new() && wanted() {
            self.list(server)?;
        }
        Ok(())
    }

    async fn pin(&self, id: &str, known: KnownServer) -> Result<(), StoreError> {
        let (secrets, id) = (self.secrets.clone(), id.to_owned());
        let pinned = blocking(move || {
            if secrets.fingerprint(&id)?.is_none() {
                secrets.pin_fingerprint(&id, &known.fingerprint)?;
            }
            if secrets.identity_key(&id)?.is_none() {
                secrets.pin_identity_key(&id, &known.identity_key)?;
            }
            match &known.token {
                Some(token) => secrets.save_session_token(&id, Some(token)),
                None => Ok(()),
            }
        });
        Ok(pinned.await?)
    }

    fn list(&self, server: ServerProfile) -> io::Result<()> {
        if self.get(&server.id).is_some() {
            return Ok(());
        }
        self.change(|servers| servers.push(server))
    }

    pub fn rename(&self, id: &str, name: &str) -> io::Result<()> {
        self.change(|servers| {
            for server in servers.iter_mut().filter(|server| server.id == id) {
                name.clone_into(&mut server.name);
            }
        })
    }

    /// Every address that was taken off this device alone.
    pub fn hidden(&self) -> BTreeSet<String> {
        self.preferences.get(&HIDDEN).unwrap_or_default()
    }

    pub fn is_hidden(&self, address: &str) -> bool {
        self.preferences.get(&HIDDEN).unwrap_or_default().contains(address)
    }

    /// Says that a server is being removed, for longer than [`remove`](Self::remove) takes: the vault may say so before
    /// the list does. `None` when somebody else is at it already.
    pub fn begin_removal(self: &Arc<Self>, id: &str) -> Option<Removing> {
        if self.is_being_removed(id) {
            return None;
        }
        self.count_removal(id, true);
        Some(Removing {
            list: self.clone(),
            id: id.to_owned(),
        })
    }

    fn count_removal(&self, id: &str, begins: bool) {
        let mut removing = self.removing.lock();
        let count = removing.entry(id.to_owned()).or_default();
        *count = if begins { *count + 1 } else { *count - 1 };
        if *count == 0 {
            removing.remove(id);
        }
    }

    /// Whether this one is being taken off this device right now.
    pub fn is_being_removed(&self, id: &str) -> bool {
        self.removing.lock().contains_key(id)
    }

    /// Takes a server off this device and erases what was kept for it. Entirely local, so it works when the server is
    /// gone: the account stays there, for the person's paired devices and recovery words, and adding the server again
    /// comes back to it. With `hide` the person's other devices keep it and it stays off this one.
    ///
    /// Fails only when nothing was done. What could not be erased is tried again at the next start.
    pub async fn remove(&self, id: &str, hide: bool) -> io::Result<()> {
        self.count_removal(id, true);
        let removed = self.remove_in_turn(id, hide).await;
        self.count_removal(id, false);
        removed
    }

    async fn remove_in_turn(&self, id: &str, hide: bool) -> io::Result<()> {
        let slot = self.slot(id);
        let mut store = slot.lock().await;
        // Before the list changes: if the app stops from here on, the next start still knows what is left to erase.
        self.mark(id, true)?;
        if let Some(server) = self.get(id)
            && hide
        {
            self.preferences.update(&HIDDEN, |hidden| {
                hidden.insert(server.address());
            })?;
        }
        self.change(|servers| servers.retain(|server| server.id != id))?;
        if let Some(store) = store.take() {
            store.close();
        }
        self.erase(id).await;
        Ok(())
    }

    /// Finishes the removals the last run did not. A server that is listed again was added back, and its store has not
    /// been opened since: [`open_store`](Self::open_store) erases the old one.
    pub async fn finish_removals(&self) {
        for id in self.preferences.get(&TO_ERASE).unwrap_or_default() {
            let slot = self.slot(&id);
            let store = slot.lock().await;
            if store.is_none() && self.is_marked(&id) && self.get(&id).is_none() {
                self.erase(&id).await;
            }
        }
    }

    /// The server's store, opened when it is not yet. What an earlier removal left of it is erased first, so the old
    /// messages never come back under a server that was added again. When its key cannot be deleted this fails, as the
    /// old store could still be opened; without the key, a new one takes its place whatever becomes of the file.
    pub async fn open_store(&self, id: &str) -> Result<CryptoStore, StoreError> {
        let slot = self.slot(id);
        let mut open = slot.lock().await;
        if let Some(store) = &*open {
            return Ok(store.clone());
        }
        let left_over = self.is_marked(id);
        let (stores, server) = (self.stores.clone(), id.to_owned());
        let store = blocking(move || {
            if left_over {
                stores.delete_key(&server)?;
            }
            stores.open(&server)
        })
        .await?;
        if left_over {
            self.mark(id, false)?;
        }
        *open = Some(store.clone());
        Ok(store)
    }

    /// Erases the store of a listed server, whose keys the server refuses for good. The next one to open it makes a new
    /// one.
    pub async fn renew_store(&self, id: &str) -> Result<(), StoreError> {
        let slot = self.slot(id);
        let mut store = slot.lock().await;
        if let Some(store) = store.take() {
            store.close();
        }
        let (stores, server) = (self.stores.clone(), id.to_owned());
        blocking(move || stores.delete(&server)).await
    }

    /// Closes every store, once what each is at is done. Nothing can be read or written from then on.
    pub fn close_stores(&self) {
        for slot in self.slots.lock().values() {
            // One that is just being opened has nothing in it to lose.
            if let Ok(mut store) = slot.try_lock()
                && let Some(store) = store.take()
            {
                store.close();
            }
        }
    }

    /// Closes the store and erases it, for a server that was never listed: signing in was given up.
    pub async fn discard_store(&self, id: &str) {
        let slot = self.slot(id);
        let mut store = slot.lock().await;
        if let Some(store) = store.take() {
            store.close();
        }
        self.erase(id).await;
    }

    /// Erases messages, private keys, pins and the session. Each step is tried whatever becomes of the others, and the
    /// server stays marked until all of them worked. Called with the server's slot held.
    async fn erase(&self, id: &str) {
        // Added back meanwhile: what is there besides the store was made for that.
        let listed = self.get(id).is_some();
        let (stores, secrets, server) = (self.stores.clone(), self.secrets.clone(), id.to_owned());
        let erased = blocking(move || {
            let store = stores.delete(&server);
            let secrets = if listed { Ok(()) } else { secrets.forget(&server) };
            store.and(secrets.map_err(StoreError::from))
        });
        let erased = match erased.await {
            Ok(()) => self.mark(id, false).map_err(StoreError::from),
            failed => failed,
        };
        if let Err(error) = erased {
            log::error!("servers: could not erase everything of {id}, so the next start tries again: {error}");
        }
    }

    fn is_marked(&self, id: &str) -> bool {
        self.preferences.get(&TO_ERASE).unwrap_or_default().contains(id)
    }

    fn mark(&self, id: &str, to_erase: bool) -> io::Result<()> {
        self.preferences.update(&TO_ERASE, |marked| {
            if to_erase {
                marked.insert(id.to_owned());
            } else {
                marked.remove(id);
            }
        })
    }

    fn slot(&self, id: &str) -> StoreSlot {
        self.slots.lock().entry(id.to_owned()).or_default().clone()
    }

    fn change(&self, change: impl FnOnce(&mut Vec<ServerProfile>)) -> io::Result<()> {
        let mut saved = Ok(());
        self.servers.send_modify(|servers| {
            change(servers);
            saved = self.preferences.set(&SERVERS, servers);
        });
        saved
    }
}

#[cfg(test)]
#[path = "list_tests.rs"]
mod tests;
