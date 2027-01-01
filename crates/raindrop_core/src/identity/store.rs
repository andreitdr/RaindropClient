//! The person's identity in the keystore. Its entries belong to the app and not to a server: removing one never
//! touches them.

use std::{fmt, sync::Arc};

use parking_lot::Mutex;
use sha2::{Digest, Sha256};
use zeroize::Zeroizing;

use crate::storage::{Keystore, KeystoreError};

pub type Secret = Zeroizing<[u8; 32]>;

type Result<T> = std::result::Result<T, KeystoreError>;

/// The person's identity, as this device holds it.
#[derive(Clone, PartialEq, Eq)]
pub struct ClientIdentity {
    /// Every server account is derived from it. The person's paired devices hold it, and nobody else.
    pub root: Secret,
    /// What this device keeps of the recovery key: enough to seal the root on a server joined later, not the 24
    /// words themselves.
    pub recovery_seed: Secret,
    /// When the person last made new recovery words, those the seed belongs to; 0 when they never have. The newest
    /// wins between their devices.
    pub recovery_updated_at_ms: i64,
    /// The public half of a key only the 24 words open. With it this device gives each server a recovery authority,
    /// which lets the person replace this identity after a device is stolen; it cannot use one. `None` when it did
    /// not come with the seed: the words have to be typed once for it.
    pub recovery_recipient: Option<[u8; 32]>,
    /// The authenticator's secret, when there is one, so that this device can add itself to a server without a code
    /// being typed. It is never put in the vault: the vault opens with the recovery words, and the authenticator is
    /// what stands between leaked words and the account. It reaches a new device by pairing only.
    pub authenticator: Option<Zeroizing<Vec<u8>>>,
}

impl fmt::Debug for ClientIdentity {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("ClientIdentity(…)")
    }
}

/// A short name for a recovery seed: one-way, and enough to tell two apart.
pub fn recovery_id(seed: &[u8; 32]) -> String {
    id_of("raindrop/recovery-id/v1\n", seed)
}

/// The same of a root, which says whose something is.
pub fn root_id(root: &[u8; 32]) -> String {
    id_of("raindrop/root-id/v1\n", root)
}

/// The same of an authenticator's secret.
pub fn authenticator_id(secret: &[u8]) -> String {
    id_of("raindrop/authenticator-id/v1\n", secret)
}

fn id_of(context: &str, secret: &[u8]) -> String {
    let hash = Sha256::new().chain_update(context).chain_update(secret).finalize();
    hash[..8].iter().map(|byte| format!("{byte:02x}")).collect()
}

const ROOT: &str = "client.root";
const SEED: &str = "client.recovery_seed";
const RECOVERY_TIME: &str = "client.recovery_time";
const RECIPIENT: &str = "client.recovery_recipient";
const REPLACEMENT: &str = "client.identity_replacement";
const AUTHENTICATOR: &str = "client.authenticator";
const INSTALL_ID: &str = "client.install_id";
const PIN_LOCK: &str = "client.pin_lock";
const DEVICE_SYNC: &str = "client.device_sync";

/// Every copy of one is the same.
#[derive(Clone)]
pub struct IdentityStore(Arc<dyn Keystore>, Arc<Mutex<Option<String>>>);

impl IdentityStore {
    pub fn new(keystore: Arc<dyn Keystore>) -> Self {
        Self(keystore, Arc::default())
    }

    pub fn read(&self) -> Result<Option<ClientIdentity>> {
        let (Some(root), Some(recovery_seed)) = (self.0.read_array(ROOT)?, self.0.read_array(SEED)?) else {
            return Ok(None);
        };
        Ok(Some(ClientIdentity {
            root,
            recovery_updated_at_ms: time_for(&recovery_seed, self.0.read(RECOVERY_TIME)?),
            recovery_seed,
            recovery_recipient: self.0.read_array(RECIPIENT)?.map(|recipient| *recipient),
            authenticator: self.0.read_bytes(AUTHENTICATOR)?,
        }))
    }

    /// The app can close between any two of these, so they go in an order that leaves nothing wrong behind. The root
    /// last: a new one must never be found with the old seed, which somebody holding a stolen device knows. The
    /// recipient is gone while the seed changes: without one the person is asked for the words, while one of other
    /// words would be used.
    pub fn write(&self, identity: &ClientIdentity) -> Result<()> {
        let seed = &identity.recovery_seed;
        if !matches!(self.0.read_array::<32>(SEED), Ok(Some(stored)) if stored == *seed) {
            self.0.delete(RECIPIENT)?;
        }
        // Before the seed, and naming it: a close in between leaves a time that is not taken for the old seed's.
        let time = identity.recovery_updated_at_ms;
        let time = (time > 0).then(|| format!("{}:{time}", recovery_id(seed)));
        self.0.set(RECOVERY_TIME, time.as_deref())?;
        self.0.write_bytes(SEED, seed.as_slice())?;
        let recipient = identity.recovery_recipient.as_ref();
        self.0.set_bytes(RECIPIENT, recipient.map(<[u8; 32]>::as_slice))?;
        let authenticator = identity.authenticator.as_ref();
        self.0
            .set_bytes(AUTHENTICATOR, authenticator.map(|secret| secret.as_slice()))?;
        self.0.write_bytes(ROOT, identity.root.as_slice())
    }

    /// Forgets the identity on this device. The accounts stay on their servers; without a paired device or the
    /// recovery words they are out of reach for good.
    pub fn clear(&self) -> Result<()> {
        for key in [
            ROOT,
            SEED,
            RECOVERY_TIME,
            RECIPIENT,
            REPLACEMENT,
            AUTHENTICATOR,
            PIN_LOCK,
            DEVICE_SYNC,
        ] {
            self.0.delete(key)?;
        }
        Ok(())
    }

    /// A random id for this install, made on first use, so the vault's device list can tell this device from the
    /// person's others. No secret, and sent to no server.
    pub fn install_id(&self) -> Result<String> {
        // One at a time: several may ask for it first at the same moment, and it is only one device.
        let mut known = self.1.lock();
        if let Some(id) = &*known {
            return Ok(id.clone());
        }
        let id = match self.0.read(INSTALL_ID)? {
            Some(id) => id,
            None => {
                let id = uuid::Uuid::new_v4().to_string();
                self.0.write(INSTALL_ID, &id)?;
                id
            }
        };
        Ok(known.insert(id).clone())
    }

    /// A small value sealed under the app's PIN, only on a device the system cannot unlock for us. Opening it is what
    /// proves the PIN.
    pub fn pin_lock(&self) -> Result<Option<Zeroizing<Vec<u8>>>> {
        self.0.read_bytes(PIN_LOCK)
    }

    pub fn save_pin_lock(&self, sealed: Option<&[u8]>) -> Result<()> {
        self.0.set_bytes(PIN_LOCK, sealed)
    }

    /// What is in progress of replacing the identity, as
    /// [`Replacement`](crate::identity::replacement::Replacement) wrote it.
    pub fn replacement(&self) -> Result<Option<Zeroizing<String>>> {
        Ok(self.0.read(REPLACEMENT)?.map(Zeroizing::new))
    }

    pub fn save_replacement(&self, replacement: Option<&str>) -> Result<()> {
        self.0.set(REPLACEMENT, replacement)
    }

    /// Which of the person's devices this one syncs with, as [`SyncPeers`](crate::device_sync::peers::SyncPeers) wrote
    /// it.
    pub fn sync_peers(&self) -> Result<Option<Zeroizing<String>>> {
        Ok(self.0.read(DEVICE_SYNC)?.map(Zeroizing::new))
    }

    pub fn save_sync_peers(&self, peers: &str) -> Result<()> {
        self.0.write(DEVICE_SYNC, peers)
    }
}

/// The time in `stored` if it was written for `seed`, else 0.
fn time_for(seed: &[u8; 32], stored: Option<String>) -> i64 {
    let time = stored.and_then(|stored| {
        let (id, time) = stored.split_once(':')?;
        (id == recovery_id(seed)).then(|| time.parse().ok())?
    });
    time.unwrap_or(0).max(0)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::storage::MemoryKeystore;

    fn secret(value: u8) -> Secret {
        Zeroizing::new([value; 32])
    }

    fn identity() -> ClientIdentity {
        ClientIdentity {
            root: secret(1),
            recovery_seed: secret(2),
            recovery_updated_at_ms: 5,
            recovery_recipient: Some([3; 32]),
            authenticator: Some(Zeroizing::new(vec![4; 20])),
        }
    }

    /// One that takes its time, as a phone's does.
    #[derive(Default)]
    struct SlowKeystore(MemoryKeystore);

    impl Keystore for SlowKeystore {
        fn read(&self, key: &str) -> Result<Option<String>> {
            let read = self.0.read(key);
            std::thread::sleep(std::time::Duration::from_millis(20));
            read
        }

        fn write(&self, key: &str, value: &str) -> Result<()> {
            self.0.write(key, value)
        }

        fn delete(&self, key: &str) -> Result<()> {
            self.0.delete(key)
        }
    }

    #[test]
    fn a_device_is_only_one_however_many_ask_at_once() {
        let store = IdentityStore::new(Arc::new(SlowKeystore::default()));
        let ids: std::collections::BTreeSet<_> = std::thread::scope(|threads| {
            let asking: Vec<_> = (0..8)
                .map(|_| threads.spawn(|| store.clone().install_id().unwrap()))
                .collect();
            asking.into_iter().map(|one| one.join().unwrap()).collect()
        });
        assert_eq!(ids.len(), 1);
        assert_eq!(store.0.read(INSTALL_ID).unwrap(), ids.into_iter().next());
    }

    #[test]
    fn the_time_of_the_words_is_kept_with_their_seed_and_cleared_with_it() {
        let keystore = Arc::new(MemoryKeystore::default());
        let store = IdentityStore::new(keystore.clone());
        store.write(&identity()).unwrap();
        assert_eq!(store.read().unwrap(), Some(identity()));

        let plain = ClientIdentity {
            recovery_updated_at_ms: 0,
            recovery_recipient: None,
            authenticator: None,
            ..identity()
        };
        store.write(&plain).unwrap();
        assert_eq!(store.read().unwrap(), Some(plain));

        store.write(&identity()).unwrap();
        store.clear().unwrap();
        assert_eq!(keystore.keys(), [""; 0]);
    }

    #[test]
    fn the_time_counts_for_no_other_seed_nor_when_it_cannot_be_read() {
        let keystore: Arc<dyn Keystore> = Arc::new(MemoryKeystore::default());
        let store = IdentityStore::new(keystore.clone());
        store.write(&identity()).unwrap();
        // As a close between the two writes leaves it.
        keystore.write_bytes(SEED, &[9; 32]).unwrap();
        let read = store.read().unwrap().unwrap();
        assert_eq!((read.recovery_seed, read.recovery_updated_at_ms), (secret(9), 0));

        let id = recovery_id(&[9; 32]);
        for time in ["", "5", &format!("{id}:soon"), &format!("{id}:-4")] {
            keystore.write(RECOVERY_TIME, time).unwrap();
            assert_eq!(store.read().unwrap().unwrap().recovery_updated_at_ms, 0, "{time}");
        }
    }

    #[test]
    fn an_identity_that_cannot_be_read_is_not_a_missing_one() {
        let keystore: Arc<dyn Keystore> = Arc::new(MemoryKeystore::default());
        let store = IdentityStore::new(keystore.clone());
        store.write(&identity()).unwrap();
        keystore.write(ROOT, "?").unwrap();
        assert!(store.read().is_err());
    }

    #[test]
    fn the_install_id_stays_and_the_identity_is_never_printed() {
        let store = IdentityStore::new(Arc::new(MemoryKeystore::default()));
        assert_eq!(store.install_id(), store.install_id());
        store.clear().unwrap();
        assert_eq!(format!("{:?}", identity()), "ClientIdentity(…)");
    }
}
