//! The copy of the identity that the person may keep where their system brings small secrets to their next phone: iCloud
//! Keychain on Apple's, Block Store on Android. With it, a new phone signed in to the same account gets the identity
//! back without the recovery words. It is as safe as that account is, which is why it is their choice, and off until they
//! make it.

use std::sync::Arc;

use async_trait::async_trait;
use base64::{Engine, prelude::BASE64_STANDARD};
use serde::{Deserialize, Serialize};
use tokio::sync::watch;
use zeroize::Zeroizing;

use crate::{
    identity::{
        ClientIdentity, IdentityKeeper, Secret,
        vault::{Vault, VaultServer},
    },
    servers::{VaultKeeper, sign_in::SignInError},
    storage::blocking,
};

const VERSION: u8 = 1;
/// Block Store's limit for one entry. iCloud Keychain takes far more, and the same bytes go to both.
const MOST_BYTES: usize = 4 * 1024;

/// One entry, written whole. Its errors are the system's own words.
#[async_trait]
pub trait CloudStore: Send + Sync {
    /// Whether what is written now would be encrypted end to end.
    async fn is_encrypted(&self) -> Result<bool, String>;
    async fn read(&self) -> Result<Option<Zeroizing<Vec<u8>>>, String>;
    async fn write(&self, bytes: Zeroizing<Vec<u8>>) -> Result<(), String>;
    /// Takes it out of the cloud too.
    async fn delete(&self) -> Result<(), String>;
}

/// The identity, and enough to find the person's servers again. Never the authenticator's secret, which stays a second
/// factor just as with the recovery words: a device restored from this needs a code, a backup code or the wait.
#[derive(Clone, PartialEq, Eq)]
pub struct Backup {
    pub root: Secret,
    pub recovery_seed: Secret,
    pub recovery_updated_at_ms: i64,
    pub recovery_recipient: Option<[u8; 32]>,
    /// With the pins to trust them by.
    pub servers: Vec<VaultServer>,
}

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct Written {
    root: Zeroizing<String>,
    seed: Zeroizing<String>,
    #[serde(default, skip_serializing_if = "is_zero")]
    seed_updated_at: i64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    recipient: Option<String>,
    #[serde(default)]
    servers: Vec<VaultServer>,
}

fn is_zero(number: &i64) -> bool {
    *number == 0
}

impl Backup {
    /// With as many servers as fit, those last changed first: one that can be reached is enough, as its vault brings
    /// the rest.
    fn to_bytes(&self) -> Zeroizing<Vec<u8>> {
        let text = |bytes: &[u8]| Zeroizing::new(BASE64_STANDARD.encode(bytes));
        let mut servers = self.servers.clone();
        servers.sort_by_key(|server| std::cmp::Reverse(server.updated_at));
        let mut written = Written {
            root: text(self.root.as_slice()),
            seed: text(self.recovery_seed.as_slice()),
            seed_updated_at: self.recovery_updated_at_ms.max(0),
            recipient: self
                .recovery_recipient
                .map(|recipient| BASE64_STANDARD.encode(recipient)),
            servers,
        };
        loop {
            let mut bytes = Zeroizing::new(vec![VERSION]);
            // What it is made of can always be written.
            let _ = serde_json::to_writer(&mut *bytes, &written);
            if bytes.len() <= MOST_BYTES || written.servers.pop().is_none() {
                return bytes;
            }
        }
    }

    /// `None` for anything that this version did not write.
    fn from_bytes(bytes: &[u8]) -> Option<Self> {
        let json = bytes.strip_prefix(&[VERSION])?;
        let read: Written = serde_json::from_slice(json).ok()?;
        let secret = |text: &str| {
            let bytes = Zeroizing::new(BASE64_STANDARD.decode(text).ok()?);
            Some(Zeroizing::new(<[u8; 32]>::try_from(bytes.as_slice()).ok()?))
        };
        let recipient = match &read.recipient {
            Some(text) => Some(*secret(text)?),
            None => None,
        };
        Some(Self {
            root: secret(&read.root)?,
            recovery_seed: secret(&read.seed)?,
            recovery_updated_at_ms: read.seed_updated_at,
            recovery_recipient: recipient,
            servers: read.servers,
        })
    }

    pub fn identity(&self) -> ClientIdentity {
        ClientIdentity {
            root: self.root.clone(),
            recovery_seed: self.recovery_seed.clone(),
            recovery_updated_at_ms: self.recovery_updated_at_ms,
            recovery_recipient: self.recovery_recipient,
            authenticator: None,
        }
    }

    /// The servers, for adding them the way a synced vault's are.
    pub fn vault(&self) -> Vault {
        self.servers.iter().cloned().fold(Vault::default(), Vault::with_server)
    }
}

/// Where the copy stands on this device.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub enum CloudStatus {
    /// There is nowhere to keep one.
    #[default]
    Unsupported,
    Off,
    /// This identity is kept.
    On,
    /// A different one is kept there: an older one, or somebody else's who uses the same account. Turning it on
    /// replaces it.
    OtherIdentity,
    /// Android without a screen lock: Block Store would not encrypt it end to end, so nothing is kept until there is
    /// one.
    NeedsScreenLock,
    /// The system refused, in its own words.
    Unavailable(String),
}

pub struct CloudBackup {
    store: Option<Arc<dyn CloudStore>>,
    identity: Arc<IdentityKeeper>,
    vault: Arc<VaultKeeper>,
    status: watch::Sender<CloudStatus>,
    /// Reading and writing it take turns.
    turn: tokio::sync::Mutex<()>,
}

impl CloudBackup {
    pub fn new(store: Option<Arc<dyn CloudStore>>, identity: Arc<IdentityKeeper>, vault: Arc<VaultKeeper>) -> Self {
        Self {
            store,
            identity,
            vault,
            status: watch::Sender::default(),
            turn: tokio::sync::Mutex::default(),
        }
    }

    /// As it was when it was last looked at.
    pub fn status(&self) -> watch::Receiver<CloudStatus> {
        self.status.subscribe()
    }

    /// Looks at what is there. The first look says whether this device can have a copy at all.
    pub async fn look(&self) -> CloudStatus {
        let _in_turn = self.turn.lock().await;
        match &self.store {
            Some(store) => self.look_at(&**store).await,
            None => CloudStatus::Unsupported,
        }
    }

    async fn look_at(&self, store: &dyn CloudStore) -> CloudStatus {
        let status = match read(store).await {
            Err(why) => CloudStatus::Unavailable(why),
            Ok(None) => CloudStatus::Off,
            Ok(Some(kept)) if self.is_own(&kept) => CloudStatus::On,
            Ok(Some(_)) => CloudStatus::OtherIdentity,
        };
        self.tell(status)
    }

    fn is_own(&self, kept: &Backup) -> bool {
        self.identity
            .current()
            .is_some_and(|identity| identity.root == kept.root)
    }

    fn tell(&self, status: CloudStatus) -> CloudStatus {
        self.status.send_if_modified(|shown| {
            let is_new = *shown != status;
            shown.clone_from(&status);
            is_new
        });
        status
    }

    /// Keeps this identity there, in the place of whatever was.
    pub async fn turn_on(&self) -> CloudStatus {
        let _in_turn = self.turn.lock().await;
        let Some(store) = &self.store else {
            return CloudStatus::Unsupported;
        };
        let writing = async {
            if !store.is_encrypted().await? {
                return Ok(CloudStatus::NeedsScreenLock);
            }
            let bytes = self.bytes().await?;
            store.write(bytes).await?;
            Ok(CloudStatus::On)
        };
        let status = writing.await.unwrap_or_else(CloudStatus::Unavailable);
        self.tell(status)
    }

    pub async fn turn_off(&self) -> CloudStatus {
        let _in_turn = self.turn.lock().await;
        let Some(store) = &self.store else {
            return CloudStatus::Unsupported;
        };
        self.delete(&**store).await
    }

    async fn delete(&self, store: &dyn CloudStore) -> CloudStatus {
        let status = match store.delete().await {
            Ok(()) => CloudStatus::Off,
            Err(why) => CloudStatus::Unavailable(why),
        };
        self.tell(status)
    }

    /// Deletes the copy if it is of the identity with `root`, which is being replaced. Another person's, kept in the
    /// same account, stays.
    pub(crate) async fn delete_copy_of(&self, root: &Secret) {
        let Some(store) = &self.store else {
            return;
        };
        let _in_turn = self.turn.lock().await;
        match read(&**store).await {
            Ok(Some(kept)) if kept.root == *root => drop(self.delete(&**store).await),
            Ok(_) => {}
            Err(why) => log::warn!("cloud backup: could not look for one: {why}"),
        }
    }

    /// Brings a copy that is on up to date: new recovery words, servers joined since. On a phone whose screen lock was
    /// removed it is deleted rather than left to be uploaded in the clear.
    pub(crate) async fn refresh(&self) {
        let Some(store) = &self.store else {
            return;
        };
        // One turn for all of it: a copy that is turned off meanwhile must not be written again.
        let _in_turn = self.turn.lock().await;
        if self.look_at(&**store).await != CloudStatus::On {
            return;
        }
        let refreshing = async {
            if !store.is_encrypted().await? {
                store.delete().await?;
                self.tell(CloudStatus::NeedsScreenLock);
                return Ok(());
            }
            let bytes = self.bytes().await?;
            // Another of the person's phones may have deleted it since.
            match store.read().await? {
                Some(kept) if kept != bytes => store.write(bytes).await,
                _ => Ok(()),
            }
        };
        if let Err::<(), String>(why) = refreshing.await {
            log::warn!("cloud backup: could not bring it up to date: {why}");
        }
    }

    /// A copy that a fresh install could restore the identity from.
    pub async fn restorable(&self) -> Option<Backup> {
        let store = self.store.as_ref()?;
        let _in_turn = self.turn.lock().await;
        read(&**store).await.unwrap_or_else(|why| {
            log::warn!("cloud backup: could not look for one: {why}");
            None
        })
    }

    async fn bytes(&self) -> Result<Zeroizing<Vec<u8>>, String> {
        let identity = self.identity.current().ok_or("This device has no identity.")?;
        let vault = self.vault.clone();
        let servers = blocking(move || {
            vault.up_to_date()?;
            vault.active_and_listed()
        });
        let servers = servers.await.map_err(|error: SignInError| error.to_string())?;
        let backup = Backup {
            root: identity.root.clone(),
            recovery_seed: identity.recovery_seed.clone(),
            recovery_updated_at_ms: identity.recovery_updated_at_ms,
            recovery_recipient: identity.recovery_recipient,
            servers,
        };
        Ok(backup.to_bytes())
    }
}

async fn read(store: &dyn CloudStore) -> Result<Option<Backup>, String> {
    Ok(store.read().await?.and_then(|bytes| Backup::from_bytes(&bytes)))
}

#[cfg(test)]
mod tests {
    use parking_lot::Mutex;

    use super::*;
    use crate::{
        identity::IdentityStore,
        servers::{ServerList, ThisDevice},
        storage::{CryptoStores, Keystore, MemoryKeystore, Preferences, ServerSecrets},
    };

    /// A cloud that takes its time.
    #[derive(Default)]
    struct Slow(Mutex<Option<Zeroizing<Vec<u8>>>>);

    async fn take_time() {
        for _ in 0..20 {
            tokio::task::yield_now().await;
        }
    }

    #[async_trait]
    impl CloudStore for Slow {
        async fn is_encrypted(&self) -> Result<bool, String> {
            take_time().await;
            Ok(true)
        }

        async fn read(&self) -> Result<Option<Zeroizing<Vec<u8>>>, String> {
            take_time().await;
            Ok(self.0.lock().clone())
        }

        async fn write(&self, bytes: Zeroizing<Vec<u8>>) -> Result<(), String> {
            take_time().await;
            *self.0.lock() = Some(bytes);
            Ok(())
        }

        async fn delete(&self) -> Result<(), String> {
            take_time().await;
            *self.0.lock() = None;
            Ok(())
        }
    }

    #[tokio::test]
    async fn what_is_turned_off_while_it_is_brought_up_to_date_stays_off() {
        let folder = tempfile::tempdir().unwrap();
        let keystore: Arc<dyn Keystore> = Arc::new(MemoryKeystore::default());
        let preferences = Arc::new(Preferences::open(folder.path().join("preferences.json")).unwrap());
        let identity = Arc::new(IdentityKeeper::open(IdentityStore::new(keystore.clone())).unwrap());
        let person = backup(0).identity();
        identity.adopt(person.clone()).unwrap();
        let secrets = ServerSecrets::new(keystore);
        let stores = CryptoStores::new(folder.path().join("crypto"), secrets.clone());
        let list = Arc::new(ServerList::new(preferences.clone(), secrets.clone(), stores));
        let device = ThisDevice {
            platform: "ios".into(),
            name: "Phone".into(),
        };
        let vault = VaultKeeper::open(preferences, secrets, identity.clone(), list, device);
        let store = Arc::new(Slow::default());
        let cloud = CloudBackup::new(Some(store.clone()), identity.clone(), Arc::new(vault));

        assert_eq!(cloud.turn_on().await, CloudStatus::On);
        // Something changed, so there is something to write.
        identity
            .take_recovery_seed(&Zeroizing::new([9; 32]), i64::MAX / 2, &person.root)
            .unwrap();
        tokio::join!(cloud.refresh(), cloud.turn_off());
        assert!(store.0.lock().is_none());
        assert_eq!(*cloud.status().borrow(), CloudStatus::Off);
    }

    fn backup(servers: usize) -> Backup {
        let server = |number: usize| VaultServer {
            host: format!("server-{number}.example.com"),
            port: 5001,
            name: format!("Server {number}"),
            fingerprint: "AB:".repeat(32),
            identity_key: vec![7; 65],
            updated_at: number as i64,
            account_id: Some("a11ce000-0000-4000-8000-000000000001".into()),
            removed: false,
        };
        Backup {
            root: Zeroizing::new([1; 32]),
            recovery_seed: Zeroizing::new([2; 32]),
            recovery_updated_at_ms: 5,
            recovery_recipient: Some([3; 32]),
            servers: (0..servers).map(server).collect(),
        }
    }

    #[test]
    fn it_comes_back_as_it_was_and_never_with_the_authenticator() {
        let whole = backup(3);
        let back = Backup::from_bytes(&whole.to_bytes()).unwrap();
        assert_eq!(back.identity().root, whole.root);
        assert!(back.identity().authenticator.is_none());
        assert_eq!(back.vault().servers.len(), 3);
        let least = Backup {
            recovery_updated_at_ms: 0,
            recovery_recipient: None,
            servers: Vec::new(),
            ..whole
        };
        assert!(Backup::from_bytes(&least.to_bytes()).unwrap() == least);
        for odd in [
            &b""[..],
            b"\x01",
            b"\x02{}",
            b"\x01{\"root\":\"AAAA\",\"seed\":\"AAAA\"}",
        ] {
            assert!(Backup::from_bytes(odd).is_none());
        }
    }

    #[test]
    fn the_servers_last_changed_are_kept_when_not_all_fit() {
        let bytes = backup(40).to_bytes();
        assert!(bytes.len() <= MOST_BYTES);
        let kept = Backup::from_bytes(&bytes).unwrap().servers;
        assert!(kept.len() > 5 && kept.len() < 40);
        assert_eq!(kept[0].name, "Server 39");
    }
}
