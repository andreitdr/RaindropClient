use std::{
    fs,
    path::PathBuf,
    sync::atomic::{AtomicBool, Ordering},
    time::Duration,
};

use raindrop_crypto::{CryptoError, Session};
use tempfile::TempDir;
use tokio::time::timeout;

use super::*;
use crate::{
    net::Fingerprint,
    storage::{Keystore, KeystoreError, MemoryKeystore},
};

/// The keystore, which does not delete while `stuck`.
#[derive(Default)]
struct Keys {
    kept: MemoryKeystore,
    stuck: AtomicBool,
}

impl Keystore for Keys {
    fn read(&self, key: &str) -> Result<Option<String>, KeystoreError> {
        self.kept.read(key)
    }
    fn write(&self, key: &str, value: &str) -> Result<(), KeystoreError> {
        self.kept.write(key, value)
    }
    fn delete(&self, key: &str) -> Result<(), KeystoreError> {
        if self.stuck.load(Ordering::Relaxed) {
            return Err(KeystoreError::Failed("gone".into()));
        }
        self.kept.delete(key)
    }
}

fn known(fingerprint: &str) -> KnownServer {
    KnownServer {
        fingerprint: Some(Fingerprint::parse(fingerprint)),
        identity_key: vec![4; 65],
        token: None,
    }
}

struct Device {
    folder: TempDir,
    keys: Arc<Keys>,
    list: ServerList,
}

fn home() -> ServerProfile {
    ServerProfile {
        id: "a11ce000-0000-4000-8000-000000000001".into(),
        host: "home.example".into(),
        port: 5001,
        name: "Home".into(),
    }
}

fn garden() -> ServerProfile {
    ServerProfile {
        id: "a11ce000-0000-4000-8000-000000000002".into(),
        host: "garden.example".into(),
        ..home()
    }
}

impl Device {
    /// One that is on both servers, with a message from each.
    async fn new() -> Self {
        let folder = tempfile::tempdir().unwrap();
        let keys = Arc::new(Keys::default());
        let device = Self {
            list: Self::start(&folder, &keys),
            folder,
            keys,
        };
        for server in [home(), garden()] {
            device.list.add(server.clone(), known("AA")).await.unwrap();
            device.write_message(&server).await;
        }
        device
    }

    fn start(folder: &TempDir, keys: &Arc<Keys>) -> ServerList {
        let preferences = Preferences::open(folder.path().join("preferences.json")).unwrap();
        let secrets = ServerSecrets::new(keys.clone());
        let stores = CryptoStores::new(folder.path().join("crypto"), secrets.clone());
        ServerList::new(Arc::new(preferences), secrets, stores)
    }

    /// The app is closed and started again.
    async fn restart(&mut self) {
        self.close_stores();
        self.list = Self::start(&self.folder, &self.keys);
        self.list.finish_removals().await;
    }

    fn close_stores(&self) {
        for slot in self.list.slots.lock().values() {
            if let Some(store) = slot.try_lock().unwrap().take() {
                store.close();
            }
        }
    }

    fn secrets(&self) -> ServerSecrets {
        ServerSecrets::new(self.keys.clone())
    }

    async fn write_message(&self, server: &ServerProfile) {
        let store = self.list.open_store(&server.id).await.unwrap();
        store
            .run(|store| store.store().put_meta("message", b"hello"))
            .await
            .unwrap();
    }

    async fn has_message(&self, server: &ServerProfile) -> bool {
        let store = self.list.open_store(&server.id).await.unwrap();
        let read = |store: &mut Session| store.store().get_meta("message");
        store.run(read).await.unwrap().is_some()
    }

    fn file(&self, server: &ServerProfile) -> PathBuf {
        self.folder.path().join(format!("crypto/raindrop-{}.db", server.id))
    }

    /// From now on the disk refuses to delete this server's store, until it is allowed again.
    fn hold_file(&self, server: &ServerProfile, hold: bool) {
        // What is in the way of deleting it is a folder with something in it, on every system.
        let (file, aside) = (self.file(server), self.folder.path().join("aside.db"));
        if hold {
            fs::rename(&file, &aside).unwrap();
            fs::create_dir_all(file.join("in the way")).unwrap();
        } else {
            fs::remove_dir_all(&file).unwrap();
            fs::rename(&aside, &file).unwrap();
        }
    }

    fn to_erase(&self) -> Vec<String> {
        let marked = self.list.preferences.get(&TO_ERASE).unwrap_or_default();
        marked.into_iter().collect()
    }
}

#[tokio::test]
async fn a_removal_erases_everything_and_leaves_nothing_to_do() {
    let mut device = Device::new().await;
    let store = device.list.open_store(&home().id).await.unwrap();
    device.list.remove(&home().id, true).await.unwrap();

    assert_eq!(device.list.all(), [garden()]);
    assert!(!device.file(&home()).exists() && device.file(&garden()).exists());
    assert_eq!(device.to_erase(), [""; 0]);
    assert!(device.secrets().fingerprint(&home().id).unwrap().is_none());
    assert!(device.secrets().fingerprint(&garden().id).unwrap().is_some());
    let closed = store.run(|store| store.store().get_meta("message")).await;
    assert!(
        matches!(closed, Err(CryptoError::Store(_))),
        "nobody goes on writing to it"
    );

    // It stays off this device until it is added again.
    device.restart().await;
    assert!(device.list.is_hidden("home.example:5001"));
    device.list.add(home(), known("BB")).await.unwrap();
    assert!(!device.list.is_hidden("home.example:5001"));
    assert!(!device.has_message(&home()).await);
}

#[tokio::test]
async fn one_removed_everywhere_is_not_hidden_here() {
    let device = Device::new().await;
    device.list.remove(&home().id, false).await.unwrap();
    assert!(!device.list.is_hidden("home.example:5001"));
}

#[tokio::test]
async fn a_removal_the_disk_refused_is_finished_at_the_next_start() {
    let mut device = Device::new().await;
    device.close_stores();
    device.hold_file(&home(), true);
    device.list.remove(&home().id, true).await.unwrap();
    assert_eq!(device.to_erase(), [home().id]);
    assert_eq!(device.list.all(), [garden()], "the other steps were still tried");
    assert!(
        device.secrets().store_key(&home().id).unwrap().is_none(),
        "and the key is gone"
    );

    device.restart().await;
    assert_eq!(device.to_erase(), [home().id], "it stays marked while the disk refuses");
    device.hold_file(&home(), false);
    device.restart().await;
    assert!(!device.file(&home()).exists() && device.file(&garden()).exists());
    assert_eq!(device.to_erase(), [""; 0]);
}

#[tokio::test]
async fn a_server_added_back_after_a_failed_removal_starts_empty_and_stays() {
    let mut device = Device::new().await;
    device.close_stores();
    device.hold_file(&home(), true);
    device.list.remove(&home().id, true).await.unwrap();
    device.hold_file(&home(), false);

    // As connecting does it: the store first, then the list. The start does not erase one that is listed.
    device.list.add(home(), known("BB")).await.unwrap();
    device.restart().await;
    assert_eq!(device.to_erase(), [home().id]);
    assert!(!device.has_message(&home()).await, "the old messages do not come back");
    assert_eq!(device.to_erase(), [""; 0]);

    device.write_message(&home()).await;
    device.restart().await;
    assert!(device.has_message(&home()).await, "and the new ones stay");
}

#[tokio::test]
async fn a_store_whose_old_key_cannot_be_deleted_is_not_opened() {
    let device = Device::new().await;
    device.keys.stuck.store(true, Ordering::Relaxed);
    device.list.remove(&home().id, true).await.unwrap();
    device.list.add(home(), known("BB")).await.unwrap();
    let opened = device.list.open_store(&home().id).await;
    assert!(matches!(opened, Err(StoreError::Keystore(_))));
    assert_eq!(device.to_erase(), [home().id]);

    device.keys.stuck.store(false, Ordering::Relaxed);
    assert!(!device.has_message(&home()).await);
}

#[tokio::test]
async fn removing_adding_and_opening_at_once_all_finish() {
    for _ in 0..10 {
        let device = Device::new().await;
        let (id, wait) = (home().id, Duration::from_secs(5));
        let add_and_open = async {
            device.list.add(home(), known("BB")).await.unwrap();
            device.list.open_store(&id).await.unwrap();
        };
        let (removed, ()) = timeout(wait, async {
            tokio::join!(device.list.remove(&id, true), add_and_open)
        })
        .await
        .expect("neither waits for the other for ever");
        removed.unwrap();
        // Whichever came first, the messages are gone and nothing is left to do.
        assert!(!device.has_message(&home()).await);
        assert_eq!(device.to_erase(), [""; 0]);
        if device.list.get(&id).is_some() {
            assert_eq!(
                device.secrets().fingerprint(&id).unwrap(),
                Some(Fingerprint::parse("BB"))
            );
        }
    }
}

#[tokio::test]
async fn the_server_open_last_is_open_again() {
    let mut device = Device::new().await;
    assert_eq!(device.list.last_open(), Some(home().id));
    device.list.set_last_open(&garden().id).unwrap();
    device.list.rename(&garden().id, "The garden").unwrap();
    device.restart().await;
    assert_eq!(device.list.last_open(), Some(garden().id));
    assert_eq!(device.list.get(&garden().id).unwrap().name, "The garden");
    device.list.remove(&garden().id, true).await.unwrap();
    assert_eq!(device.list.last_open(), Some(home().id));
}
