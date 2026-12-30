//! The identity the app runs with, and every change to it.

use std::sync::Arc;

use parking_lot::Mutex;
use raindrop_crypto::{
    CryptoError,
    recovery::RecoveryKey,
    root::{RecoverySeed, RootSecret},
};
use tokio::sync::watch;
use zeroize::Zeroizing;

use super::{ClientIdentity, IdentityStore, Secret, recovery_check::normalize_words};
use crate::{storage::KeystoreError, time::now_ms};

#[derive(Debug, thiserror::Error)]
pub enum IdentityError {
    #[error("This device has no identity yet.")]
    Missing,
    #[error(transparent)]
    Keystore(#[from] KeystoreError),
    /// The words are not recovery words: a typo, most likely, as they carry a checksum.
    #[error(transparent)]
    Words(#[from] CryptoError),
}

type Result<T> = std::result::Result<T, IdentityError>;

/// One identity, however many servers: every account is derived from its root, so signing in anywhere, adding a server
/// and coming back to one that was removed need nothing more.
///
/// Its calls wait for the keystore, so they are not for a thread that draws.
pub struct IdentityKeeper {
    store: IdentityStore,
    current: watch::Sender<Option<Arc<ClientIdentity>>>,
    /// Each change reads the identity and writes all of it back, so they run one at a time.
    changing: Mutex<()>,
}

impl ClientIdentity {
    /// The one with this root, as far as its recovery words can say.
    pub(crate) fn with_key(root: &RootSecret, recovery: &RecoveryKey) -> Self {
        Self {
            root: Zeroizing::new(*root.as_bytes()),
            recovery_seed: seed_of(recovery),
            recovery_updated_at_ms: 0,
            recovery_recipient: Some(*recovery.recipient().as_bytes()),
            authenticator: None,
        }
    }
}

impl IdentityKeeper {
    /// Fails when there is an identity that cannot be read, which must never be taken for having none.
    pub fn open(store: IdentityStore) -> Result<Self> {
        let current = store.read()?.map(Arc::new);
        Ok(Self {
            store,
            current: watch::Sender::new(current),
            changing: Mutex::new(()),
        })
    }

    pub fn current(&self) -> Option<Arc<ClientIdentity>> {
        self.current.borrow().clone()
    }

    /// Tells of every change from here on.
    pub fn watch(&self) -> watch::Receiver<Option<Arc<ClientIdentity>>> {
        self.current.subscribe()
    }

    pub fn store(&self) -> &IdentityStore {
        &self.store
    }

    /// Makes a new person. Returns the 24 words, which are nowhere else from here on.
    pub fn create(&self) -> Result<Zeroizing<String>> {
        let _one_at_a_time = self.changing.lock();
        let recovery = RecoveryKey::generate();
        self.install(ClientIdentity::with_key(&RootSecret::generate(), &recovery))?;
        Ok(Zeroizing::new(recovery.to_words()))
    }

    /// Takes on an identity from another device, from the recovery words, or in place of this one.
    pub fn adopt(&self, identity: ClientIdentity) -> Result<()> {
        let _one_at_a_time = self.changing.lock();
        self.install(identity)
    }

    /// Whether `words` are the current ones: they make the seed this device keeps. Nothing is sent anywhere.
    pub fn words_match(&self, words: &str) -> Result<bool> {
        let recovery = RecoveryKey::from_words(&normalize_words(words))?;
        Ok(self.require()?.recovery_seed == seed_of(&recovery))
    }

    /// Keeps what later makes recovery authorities, from the current `words`. Nothing happens when they have stopped
    /// being the current ones since they were checked.
    pub fn keep_recipient(&self, words: &str) -> Result<()> {
        let recovery = RecoveryKey::from_words(&normalize_words(words))?;
        self.change(|identity| {
            let current = identity.recovery_seed == seed_of(&recovery);
            if current {
                identity.recovery_recipient = Some(*recovery.recipient().as_bytes());
            }
            current
        })
    }

    /// Replaces the recovery key with `recovery`, whose words the person has confirmed. The old words stop recovering
    /// the account once the sealed root on every server has been replaced, which the vault does as it next reaches
    /// each.
    pub fn change_recovery_key(&self, recovery: &RecoveryKey) -> Result<()> {
        self.change(|identity| {
            identity.recovery_seed = seed_of(recovery);
            // Just after the last change when the device that made it had a clock ahead of this one's.
            identity.recovery_updated_at_ms = now_ms().max(identity.recovery_updated_at_ms + 1);
            identity.recovery_recipient = Some(*recovery.recipient().as_bytes());
            true
        })
    }

    /// Takes on the seed of words the person made on another device at `updated_at_ms`.
    ///
    /// Nothing happens unless that is newer than what this device holds and its identity still has `root`: a vault of
    /// the identity this one replaced must not bring its seed into this one. The recipient does not come with a new
    /// seed: a stolen device could otherwise have this one make recovery authorities for words of the thief's. So the
    /// person is asked to type the words here once.
    pub fn take_recovery_seed(&self, seed: &Secret, updated_at_ms: i64, root: &Secret) -> Result<()> {
        let taken = self.change(|identity| {
            if identity.root != *root || updated_at_ms <= identity.recovery_updated_at_ms {
                return false;
            }
            if identity.recovery_seed != *seed {
                identity.recovery_seed = seed.clone();
                identity.recovery_recipient = None;
            }
            identity.recovery_updated_at_ms = updated_at_ms;
            true
        });
        match taken {
            Err(IdentityError::Missing) => Ok(()),
            taken => taken,
        }
    }

    /// Records the authenticator's secret, or that there is none any more. With `root`, only while the identity is the
    /// one with it; with `replacing`, only while that is the secret held.
    pub fn set_authenticator(
        &self,
        secret: Option<Zeroizing<Vec<u8>>>,
        root: Option<&Secret>,
        replacing: Option<&[u8]>,
    ) -> Result<()> {
        self.change(|identity| {
            let held = identity.authenticator.as_ref().map(|secret| secret.as_slice());
            let meant = root.is_none_or(|root| identity.root == *root) && (replacing.is_none() || held == replacing);
            if meant {
                identity.authenticator = secret;
            }
            meant
        })
    }

    /// Writes what `change` made of the identity, when it says that it changed something.
    fn change(&self, change: impl FnOnce(&mut ClientIdentity) -> bool) -> Result<()> {
        let _one_at_a_time = self.changing.lock();
        let mut identity = (*self.require()?).clone();
        if change(&mut identity) {
            self.install(identity)?;
        }
        Ok(())
    }

    fn install(&self, identity: ClientIdentity) -> Result<()> {
        self.store.write(&identity)?;
        self.current.send_replace(Some(Arc::new(identity)));
        Ok(())
    }

    fn require(&self) -> Result<Arc<ClientIdentity>> {
        self.current().ok_or(IdentityError::Missing)
    }
}

fn seed_of(recovery: &RecoveryKey) -> Secret {
    Zeroizing::new(*RecoverySeed::from_recovery_key(recovery).as_bytes())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::storage::MemoryKeystore;

    fn secret(value: u8) -> Secret {
        Zeroizing::new([value; 32])
    }

    fn authenticator(value: u8) -> Option<Zeroizing<Vec<u8>>> {
        Some(Zeroizing::new(vec![value; 20]))
    }

    fn identity() -> ClientIdentity {
        ClientIdentity {
            root: secret(1),
            recovery_seed: secret(2),
            recovery_updated_at_ms: 5,
            recovery_recipient: Some([3; 32]),
            authenticator: authenticator(4),
        }
    }

    fn keeper() -> IdentityKeeper {
        let keeper = IdentityKeeper::open(IdentityStore::new(Arc::new(MemoryKeystore::default()))).unwrap();
        keeper.adopt(identity()).unwrap();
        keeper
    }

    /// What the app runs with, checked against what the next start will find.
    fn kept(keeper: &IdentityKeeper) -> ClientIdentity {
        let current = keeper.current().unwrap();
        assert_eq!(keeper.store().read().unwrap().as_ref(), Some(&*current));
        (*current).clone()
    }

    #[test]
    fn a_new_person_is_known_by_their_words() {
        let keeper = IdentityKeeper::open(IdentityStore::new(Arc::new(MemoryKeystore::default()))).unwrap();
        assert!(keeper.current().is_none());
        let watching = keeper.watch();
        let words = keeper.create().unwrap();
        assert!(watching.has_changed().unwrap());
        assert_eq!(words.split(' ').count(), 24);

        let numbered: Vec<_> = words
            .split(' ')
            .enumerate()
            .map(|(index, word)| format!("{}. {}", index + 1, word.to_uppercase()))
            .collect();
        assert!(keeper.words_match(&numbered.join("\n")).unwrap());
        assert!(!keeper.words_match(&RecoveryKey::generate().to_words()).unwrap());
        assert!(keeper.words_match("not the words").is_err());

        let recipient = kept(&keeper).recovery_recipient;
        let mut without = kept(&keeper);
        without.recovery_recipient = None;
        keeper.adopt(without).unwrap();
        keeper.keep_recipient(&RecoveryKey::generate().to_words()).unwrap();
        assert_eq!(kept(&keeper).recovery_recipient, None, "of other words");
        keeper.keep_recipient(&words).unwrap();
        assert_eq!(kept(&keeper).recovery_recipient, recipient);
    }

    #[test]
    fn new_words_are_refused_for_another_identity_than_the_one_they_are_of() {
        let keeper = keeper();
        keeper.take_recovery_seed(&secret(7), 9, &secret(8)).unwrap();
        assert_eq!(kept(&keeper), identity());
    }

    #[test]
    fn nothing_meant_for_the_identity_before_reaches_the_one_that_replaced_it() {
        let keeper = keeper();
        let next = ClientIdentity {
            root: secret(8),
            recovery_seed: secret(9),
            recovery_updated_at_ms: 0,
            recovery_recipient: None,
            authenticator: None,
        };
        keeper.adopt(next.clone()).unwrap();
        keeper.take_recovery_seed(&secret(7), 9, &secret(1)).unwrap();
        keeper
            .set_authenticator(authenticator(6), Some(&secret(1)), None)
            .unwrap();
        assert_eq!(kept(&keeper), next);
    }

    #[test]
    fn the_newer_words_win_whichever_come_first() {
        let (older, newer) = ((secret(6), 8), (secret(7), 9));
        for order in [[&older, &newer], [&newer, &older]] {
            let keeper = keeper();
            for (seed, at) in order {
                keeper.take_recovery_seed(seed, *at, &secret(1)).unwrap();
            }
            let kept = kept(&keeper);
            assert_eq!((kept.recovery_seed, kept.recovery_updated_at_ms), newer);
            assert_eq!(kept.recovery_recipient, None);
        }
    }

    #[test]
    fn the_recipient_stays_when_only_the_time_is_news() {
        let keeper = keeper();
        keeper.take_recovery_seed(&secret(2), 9, &secret(1)).unwrap();
        let kept = kept(&keeper);
        assert_eq!(
            (kept.recovery_updated_at_ms, kept.recovery_recipient),
            (9, Some([3; 32]))
        );
    }

    #[test]
    fn changes_made_at_once_lose_nothing() {
        let keeper = keeper();
        std::thread::scope(|scope| {
            scope.spawn(|| keeper.set_authenticator(authenticator(6), None, None).unwrap());
            scope.spawn(|| keeper.take_recovery_seed(&secret(7), 9, &secret(1)).unwrap());
        });
        assert_eq!(kept(&keeper).authenticator, authenticator(6));
        assert_eq!(kept(&keeper).recovery_seed, secret(7));

        // Dropping the one held before does not touch the one set since.
        keeper.set_authenticator(None, None, Some(&[4; 20])).unwrap();
        assert_eq!(kept(&keeper).authenticator, authenticator(6));
        keeper.set_authenticator(None, None, Some(&[6; 20])).unwrap();
        assert_eq!(kept(&keeper).authenticator, None);
    }

    #[test]
    fn new_words_are_always_newer_than_the_ones_before() {
        const AHEAD: i64 = 4_000_000_000_000;
        let keeper = keeper();
        keeper.take_recovery_seed(&secret(2), AHEAD, &secret(1)).unwrap();
        let recovery = RecoveryKey::generate();
        keeper.change_recovery_key(&recovery).unwrap();
        assert_eq!(kept(&keeper).recovery_updated_at_ms, AHEAD + 1);
        assert!(keeper.words_match(&recovery.to_words()).unwrap());
    }

    #[test]
    fn a_change_that_fails_does_not_hold_up_the_next() {
        let keeper = IdentityKeeper::open(IdentityStore::new(Arc::new(MemoryKeystore::default()))).unwrap();
        let failed = keeper.set_authenticator(authenticator(6), None, None);
        assert!(matches!(failed, Err(IdentityError::Missing)));
        keeper.take_recovery_seed(&secret(7), 9, &secret(1)).unwrap();
        keeper.adopt(identity()).unwrap();
        assert_eq!(kept(&keeper), identity());
    }
}
