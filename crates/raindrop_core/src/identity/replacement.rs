//! Replacing the person's identity after a device was stolen while unlocked: what is in progress, or what came of it
//! until the person has seen it.
//!
//! It is written down before the new identity is this device's, and read again at every start, so that a crash loses
//! nothing and a server that cannot be reached is seen to the moment it can.

use std::{
    collections::{BTreeMap, BTreeSet, HashMap},
    sync::Arc,
};

use base64::{Engine, prelude::BASE64_STANDARD};
use parking_lot::Mutex;
use serde::{Deserialize, Serialize};
use tokio::sync::watch;
use zeroize::Zeroizing;

use super::{ClientIdentity, IdentityStore, Secret};
use crate::storage::KeystoreError;

/// Where replacing the identity stands on one server.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Status {
    /// The server has not been reached, or wants a code first.
    Pending,
    /// The new identity has the account, and the old one is shut out.
    Done,
    /// The server is too old for it. This device goes on signing in there with the old identity, and so does a stolen
    /// one.
    Unsupported,
    /// The account's recovery authority belongs to other words: an earlier set, or one that a stolen device put there
    /// first.
    Refused,
}

#[derive(Clone, PartialEq, Eq)]
pub struct Replacement {
    /// This device's identity from the moment this is written.
    pub next: ClientIdentity,
    /// By account id.
    pub servers: BTreeMap<String, Status>,
    /// The old recovery words, which approve the new identity.
    pub words: Vec<Zeroizing<String>>,
    /// For giving an account an authority that it never had, and for opening the old profile. `None` when it is not
    /// known: the words are enough.
    pub old_root: Option<Secret>,
    /// The old authenticator's secret when this device held it, so that no code has to be typed for each server.
    pub old_authenticator: Option<Zeroizing<Vec<u8>>>,
    /// Enrolled with the new authenticator on each server.
    pub backup_codes: Vec<String>,
    /// The accounts that have the new identity and still lack the new authenticator, by id.
    pub unenrolled: BTreeSet<String>,
}

impl Replacement {
    pub fn is_finished(&self) -> bool {
        !self.servers.values().any(|status| *status == Status::Pending)
    }

    pub fn is_pending_on(&self, server: &str) -> bool {
        self.servers.get(server) == Some(&Status::Pending)
    }

    /// Who this device was, for a server that stays with the old identity.
    pub fn previous(&self) -> ClientIdentity {
        ClientIdentity {
            root: self.old_root.clone().unwrap_or_else(|| self.next.root.clone()),
            recovery_seed: self.next.recovery_seed.clone(),
            recovery_updated_at_ms: 0,
            recovery_recipient: None,
            authenticator: self.old_authenticator.clone(),
        }
    }

    /// Lets go of every secret of the old identity once no server needs it. The backup codes stay while one lacks the
    /// authenticator. `None` when nothing is left to say.
    fn tidied(mut self) -> Option<Self> {
        if self.is_finished() {
            self.words.clear();
            (self.old_root, self.old_authenticator) = (None, None);
            if self.unenrolled.is_empty() {
                self.backup_codes.clear();
            }
        }
        (!self.servers.is_empty()).then_some(self)
    }

    fn to_text(&self) -> Zeroizing<String> {
        let next = &self.next;
        let written = Written {
            v: 1,
            next: WrittenIdentity {
                root: text(next.root.as_slice()),
                seed: text(next.recovery_seed.as_slice()),
                seed_updated_at: next.recovery_updated_at_ms,
                recipient: next.recovery_recipient.map(|recipient| text(&recipient)),
                authenticator: next.authenticator.as_ref().map(|secret| text(secret)),
            },
            servers: self.servers.clone(),
            words: self.words.clone(),
            old_root: self.old_root.as_ref().map(|root| text(root.as_slice())),
            old_authenticator: self.old_authenticator.as_ref().map(|secret| text(secret)),
            backup_codes: self.backup_codes.clone(),
            unenrolled: self.unenrolled.clone(),
        };
        Zeroizing::new(serde_json::to_string(&written).unwrap_or_default())
    }

    fn from_text(text: &str) -> Option<Self> {
        let read: Written = serde_json::from_str(text).ok()?;
        let whole = |text: Option<Zeroizing<String>>| match text {
            Some(text) => bytes(&text).map(Some),
            None => Some(None),
        };
        let recipient = match &read.next.recipient {
            Some(text) => Some(*secret(text)?),
            None => None,
        };
        let old_root = match &read.old_root {
            Some(text) => Some(secret(text)?),
            None => None,
        };
        Some(Self {
            next: ClientIdentity {
                root: secret(&read.next.root)?,
                recovery_seed: secret(&read.next.seed)?,
                recovery_updated_at_ms: read.next.seed_updated_at,
                recovery_recipient: recipient,
                authenticator: whole(read.next.authenticator)?,
            },
            servers: read.servers,
            words: read.words,
            old_root,
            old_authenticator: whole(read.old_authenticator)?,
            backup_codes: read.backup_codes,
            unenrolled: read.unenrolled,
        })
    }
}

#[derive(Serialize, Deserialize)]
struct Written {
    v: u32,
    next: WrittenIdentity,
    servers: BTreeMap<String, Status>,
    words: Vec<Zeroizing<String>>,
    old_root: Option<Zeroizing<String>>,
    old_authenticator: Option<Zeroizing<String>>,
    backup_codes: Vec<String>,
    unenrolled: BTreeSet<String>,
}

#[derive(Serialize, Deserialize)]
struct WrittenIdentity {
    root: Zeroizing<String>,
    seed: Zeroizing<String>,
    seed_updated_at: i64,
    recipient: Option<Zeroizing<String>>,
    authenticator: Option<Zeroizing<String>>,
}

fn text(bytes: &[u8]) -> Zeroizing<String> {
    Zeroizing::new(BASE64_STANDARD.encode(bytes))
}

fn bytes(text: &str) -> Option<Zeroizing<Vec<u8>>> {
    BASE64_STANDARD.decode(text).map(Zeroizing::new).ok()
}

fn secret(text: &str) -> Option<Secret> {
    Some(Zeroizing::new(bytes(text)?.as_slice().try_into().ok()?))
}

type Result<T> = std::result::Result<T, KeystoreError>;

/// Keeps it in the keystore. Its calls that change it wait for that.
pub struct ReplacementKeeper {
    store: IdentityStore,
    current: watch::Sender<Option<Arc<Replacement>>>,
    changing: Mutex<()>,
    /// The code the person typed, for each server to be tried with once. Never written down: it lapses.
    codes: Mutex<HashMap<String, String>>,
}

impl ReplacementKeeper {
    pub fn open(store: IdentityStore) -> Result<Self> {
        let kept = store.replacement()?;
        let read = kept.as_ref().and_then(|text| Replacement::from_text(text));
        if kept.is_some() && read.is_none() {
            log::error!("identity: what was written about replacing it cannot be read");
        }
        Ok(Self {
            store,
            current: watch::Sender::new(read.map(Arc::new)),
            changing: Mutex::default(),
            codes: Mutex::default(),
        })
    }

    pub fn current(&self) -> Option<Arc<Replacement>> {
        self.current.borrow().clone()
    }

    pub fn watch(&self) -> watch::Receiver<Option<Arc<Replacement>>> {
        self.current.subscribe()
    }

    /// The replacement, while `server` still has to be seen to.
    pub fn pending_on(&self, server: &str) -> Option<Arc<Replacement>> {
        self.current().filter(|current| current.is_pending_on(server))
    }

    /// Writes down what is about to be done.
    pub fn begin(&self, replacement: Replacement) -> Result<()> {
        let _one_at_a_time = self.changing.lock();
        self.save(Some(replacement))
    }

    /// `code` is what the person typed for each of `servers`.
    pub fn keep_code<'a>(&self, servers: impl IntoIterator<Item = &'a str>, code: &str) {
        let codes = servers.into_iter().map(|server| (server.to_owned(), code.to_owned()));
        self.codes.lock().extend(codes);
    }

    /// The code for `server`, if it has not been tried.
    pub fn take_code(&self, server: &str) -> Option<String> {
        self.codes.lock().remove(server)
    }

    /// How it went on `server`. `is_enrolled` when that has the new authenticator, or needs none.
    pub fn record(&self, server: &str, status: Status, is_enrolled: bool) -> Result<()> {
        self.change(|mut current| {
            if let Some(known) = current.servers.get_mut(server) {
                *known = status;
                current.unenrolled.remove(server);
                if !is_enrolled {
                    current.unenrolled.insert(server.to_owned());
                }
            }
            current.tidied()
        })
    }

    /// The new authenticator is on `server`, or is no longer to be put there.
    pub fn enrolled(&self, server: &str) -> Result<()> {
        self.change(|mut current| {
            current.unenrolled.remove(server);
            current.tidied()
        })
    }

    /// `server` is to be tried again, with an earlier set of the person's words.
    pub fn use_words(&self, server: &str, words: Zeroizing<String>) -> Result<()> {
        self.change(|mut current| {
            current.servers.insert(server.to_owned(), Status::Pending);
            current.words.retain(|known| *known != words);
            current.words.insert(0, words);
            current.unenrolled.remove(server);
            Some(current)
        })
    }

    /// `server` was taken off this device.
    pub fn forget(&self, server: &str) -> Result<()> {
        self.change(|mut current| {
            current.servers.remove(server);
            current.unenrolled.remove(server);
            current.tidied()
        })
    }

    /// The person has seen how it ended. Nothing happens while a server still lacks the new authenticator: the backup
    /// codes are kept for it.
    pub fn dismiss(&self) -> Result<()> {
        self.change(|current| (!current.is_finished() || !current.unenrolled.is_empty()).then_some(current))
    }

    /// Another identity is taken on, in the place of whatever was being done.
    pub fn clear(&self) -> Result<()> {
        self.change(|_| None)
    }

    fn change(&self, change: impl FnOnce(Replacement) -> Option<Replacement>) -> Result<()> {
        let _one_at_a_time = self.changing.lock();
        let Some(before) = self.current() else {
            return Ok(());
        };
        let after = change((*before).clone());
        if after.as_ref() == Some(&*before) {
            return Ok(());
        }
        self.save(after)
    }

    fn save(&self, replacement: Option<Replacement>) -> Result<()> {
        let text = replacement.as_ref().map(Replacement::to_text);
        self.store.save_replacement(text.as_ref().map(|text| text.as_str()))?;
        self.current.send_replace(replacement.map(Arc::new));
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::storage::MemoryKeystore;

    fn identity(value: u8) -> ClientIdentity {
        ClientIdentity {
            root: Zeroizing::new([value; 32]),
            recovery_seed: Zeroizing::new([value + 1; 32]),
            recovery_updated_at_ms: 5,
            recovery_recipient: Some([value + 2; 32]),
            authenticator: Some(Zeroizing::new(vec![value + 3; 20])),
        }
    }

    fn replacement(servers: &[&str]) -> Replacement {
        Replacement {
            next: identity(10),
            servers: servers.iter().map(|id| ((*id).to_owned(), Status::Pending)).collect(),
            words: vec![Zeroizing::new("old words".into())],
            old_root: Some(Zeroizing::new([1; 32])),
            old_authenticator: Some(Zeroizing::new(vec![2; 20])),
            backup_codes: vec!["one".into(), "two".into()],
            unenrolled: BTreeSet::new(),
        }
    }

    fn keeper(store: &IdentityStore) -> ReplacementKeeper {
        ReplacementKeeper::open(store.clone()).unwrap()
    }

    #[test]
    fn it_is_there_after_a_restart_with_all_that_the_servers_to_come_need() {
        let store = IdentityStore::new(Arc::new(MemoryKeystore::default()));
        assert!(keeper(&store).current().is_none());
        keeper(&store).begin(replacement(&["a", "b"])).unwrap();
        let again = keeper(&store);
        assert!(*again.current().unwrap() == replacement(&["a", "b"]));
        assert!(again.pending_on("a").is_some() && again.pending_on("c").is_none());
        let previous = again.current().unwrap().previous();
        assert_eq!((*previous.root, previous.authenticator.unwrap()[0]), ([1; 32], 2));
        // Without the root the next one stands in, which the server then refuses.
        let unknown = Replacement {
            old_root: None,
            ..replacement(&[])
        };
        assert_eq!(*unknown.previous().root, [10; 32]);
    }

    #[test]
    fn what_is_secret_of_the_old_identity_goes_with_the_last_server() {
        let store = IdentityStore::new(Arc::new(MemoryKeystore::default()));
        let keeper = keeper(&store);
        keeper.begin(replacement(&["a", "b", "c"])).unwrap();
        keeper.record("a", Status::Done, true).unwrap();
        keeper.record("unknown", Status::Done, true).unwrap();
        assert_eq!(keeper.current().unwrap().servers.len(), 3);
        keeper.record("b", Status::Refused, true).unwrap();
        assert_eq!(keeper.current().unwrap().words.len(), 1);
        // Tried again with other words, which come first.
        keeper.use_words("b", Zeroizing::new("older words".into())).unwrap();
        let words: Vec<_> = keeper
            .current()
            .unwrap()
            .words
            .iter()
            .map(|words| words.to_string())
            .collect();
        assert_eq!(words, ["older words", "old words"]);
        keeper.record("b", Status::Unsupported, true).unwrap();
        keeper.dismiss().unwrap();
        assert!(!keeper.current().unwrap().is_finished());

        keeper.record("c", Status::Done, false).unwrap();
        let ended = keeper.current().unwrap();
        assert!(ended.is_finished() && ended.words.is_empty());
        assert!(ended.old_root.is_none() && ended.old_authenticator.is_none());
        assert_eq!(
            ended.backup_codes.len(),
            2,
            "for the server that lacks the authenticator"
        );
        keeper.dismiss().unwrap();
        assert!(keeper.current().is_some());
        keeper.enrolled("c").unwrap();
        assert!(keeper.current().unwrap().backup_codes.is_empty());
        keeper.dismiss().unwrap();
        assert!(keeper.current().is_none() && store.replacement().unwrap().is_none());
    }

    #[test]
    fn a_server_that_is_taken_off_needs_nothing_more() {
        let store = IdentityStore::new(Arc::new(MemoryKeystore::default()));
        let keeper = keeper(&store);
        keeper.begin(replacement(&["a", "b"])).unwrap();
        keeper.keep_code(["a", "b"], "123456");
        assert_eq!(keeper.take_code("a").as_deref(), Some("123456"));
        assert_eq!(keeper.take_code("a"), None, "a code is good once");
        keeper.record("a", Status::Done, true).unwrap();
        keeper.forget("b").unwrap();
        assert!(keeper.current().unwrap().is_finished() && keeper.current().unwrap().words.is_empty());
        keeper.forget("a").unwrap();
        assert!(keeper.current().is_none());
    }
}
