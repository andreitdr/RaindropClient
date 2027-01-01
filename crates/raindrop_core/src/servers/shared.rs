//! What this device holds for the person, whichever server it is about.

use std::{collections::BTreeSet, sync::Arc};

use raindrop_crypto::root::RootSecret;
use tokio::sync::watch;

use super::{Follower, LostDevice, ServerList, ServerSession, Sessions, VaultKeeper};
use crate::{
    device_sync::DeviceSync,
    files::{FileCache, Stills},
    identity::{IdentityKeeper, replacement::ReplacementKeeper},
    layout::Layouts,
    look::Themes,
    notifications::Pushes,
    person::cloud::CloudBackup,
    settings::Settings,
    storage::Preferences,
    voice::{members::Members, settings::Voice},
};

pub struct Shared {
    pub preferences: Arc<Preferences>,
    pub identity: Arc<IdentityKeeper>,
    pub list: Arc<ServerList>,
    pub sessions: Sessions,
    pub vault: Arc<VaultKeeper>,
    pub follower: Arc<Follower>,
    pub sync: Arc<DeviceSync>,
    pub replacing: Arc<ReplacementKeeper>,
    pub lost: Arc<LostDevice>,
    pub cloud: CloudBackup,
    pub themes: Arc<Themes>,
    pub settings: Settings,
    pub layouts: Arc<Layouts>,
    pub members: Members,
    /// How the person takes part in calls from this device.
    pub voice: Voice,
    pub files: FileCache,
    pub pushes: Pushes,
    /// How this system takes a picture from a video that is sent.
    pub stills: Arc<dyn Stills>,
    pub(crate) older_words: watch::Sender<BTreeSet<String>>,
}

impl Shared {
    /// The servers where the identity can still be replaced with recovery words the person has replaced since, by id.
    pub fn older_words(&self) -> watch::Receiver<BTreeSet<String>> {
        self.older_words.subscribe()
    }

    /// What the person's profile on a server is sealed with. Every device of theirs has the same.
    pub(crate) fn profile_key(&self, session: &ServerSession) -> Option<Vec<u8>> {
        let identity = self.identity.current()?;
        let root = RootSecret::from_bytes(identity.root.as_slice());
        match root.and_then(|root| root.profile_key(&session.server_key)) {
            Ok(key) => Some(key.to_vec()),
            Err(error) => {
                log::warn!("profiles: there is no key to the person's own: {error}");
                None
            }
        }
    }

    pub(crate) fn record_words(&self, server: &str, older: bool) {
        self.older_words.send_if_modified(|servers| {
            if older {
                servers.insert(server.to_owned())
            } else {
                servers.remove(server)
            }
        });
    }
}
