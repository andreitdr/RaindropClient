//! What this device holds for the person, whichever server it is about.

use std::{collections::BTreeSet, sync::Arc};

use tokio::sync::watch;

use super::{Follower, ServerList, Sessions, VaultKeeper};
use crate::{
    files::{FileCache, Stills},
    identity::IdentityKeeper,
    layout::Layouts,
    look::Themes,
    settings::Settings,
    storage::Preferences,
    voice::members::Members,
};

pub struct Shared {
    pub preferences: Arc<Preferences>,
    pub identity: Arc<IdentityKeeper>,
    pub list: Arc<ServerList>,
    pub sessions: Sessions,
    pub vault: Arc<VaultKeeper>,
    pub follower: Arc<Follower>,
    pub themes: Arc<Themes>,
    pub settings: Settings,
    pub layouts: Arc<Layouts>,
    pub members: Members,
    pub files: FileCache,
    /// How this system takes a picture from a video that is sent.
    pub stills: Arc<dyn Stills>,
    pub(crate) older_words: watch::Sender<BTreeSet<String>>,
}

impl Shared {
    /// The servers where the identity can still be replaced with recovery words the person has replaced since, by id.
    pub fn older_words(&self) -> watch::Receiver<BTreeSet<String>> {
        self.older_words.subscribe()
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
