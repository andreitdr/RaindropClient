//! Whole devices of one person, on a network where each finds only what it is shown.

use std::{
    net::Ipv4Addr,
    sync::atomic::{AtomicUsize, Ordering::Relaxed},
};

use async_trait::async_trait;
use tempfile::TempDir;
use tokio::time::timeout;

use super::{
    finding::Service,
    session::tests::{Raw, said, say},
    *,
};
use crate::{
    identity::{
        ClientIdentity, IdentityStore,
        vault::{Vault, VaultDevice},
    },
    net::Fingerprint,
    servers::{KnownServer, ServerProfile, ThisDevice},
    settings::KeepDays,
    storage::{CryptoStore, CryptoStores, Keystore, MemoryKeystore, ServerSecrets},
};

const SERVER: &str = "a11ce000-0000-4000-8000-0000000000aa";
const HOUR: i64 = 60 * 60 * 1000;

/// What the system knows of the network.
#[derive(Default)]
struct Network {
    own: Mutex<Option<(Announcement, Heard)>>,
    starts: AtomicUsize,
    /// Held while the system takes its time.
    turn: tokio::sync::Mutex<()>,
}

#[async_trait]
impl Discovery for Network {
    async fn start(&self, own: Announcement, heard: Heard) -> std::result::Result<(), String> {
        self.starts.fetch_add(1, Relaxed);
        *self.own.lock() = Some((own, heard));
        drop(self.turn.lock().await);
        Ok(())
    }

    async fn stop(&self) {
        drop(self.turn.lock().await);
        *self.own.lock() = None;
    }
}

impl Network {
    fn port(&self) -> Option<u16> {
        self.own.lock().as_ref().map(|(own, _)| own.port)
    }

    /// Says that a device of the person's is on this one.
    fn shows(&self, name: &str, port: u16) {
        let (own, heard) = self.own.lock().clone().expect("it looks");
        heard.found(Service {
            name: name.into(),
            tag: own.tag,
            addresses: vec!["127.0.0.1".into()],
            port,
        });
    }
}

struct Device {
    name: &'static str,
    sync: Arc<DeviceSync>,
    network: Arc<Network>,
    unlocked: watch::Sender<bool>,
    _running: Tasks,
    folder: TempDir,
    keystore: Arc<dyn Keystore>,
}

impl Device {
    /// One that has the identity with this root.
    fn new(name: &'static str, root: u8) -> Self {
        let keystore: Arc<dyn Keystore> = Arc::new(MemoryKeystore::default());
        let store = IdentityStore::new(keystore.clone());
        IdentityKeeper::open(store).unwrap().adopt(person(root)).unwrap();
        Self::on(name, tempfile::tempdir().unwrap(), keystore)
    }

    fn on(name: &'static str, folder: TempDir, keystore: Arc<dyn Keystore>) -> Self {
        let preferences = Arc::new(Preferences::open(folder.path().join("preferences.json")).unwrap());
        let identity = Arc::new(IdentityKeeper::open(IdentityStore::new(keystore.clone())).unwrap());
        let secrets = ServerSecrets::new(keystore.clone());
        let stores = CryptoStores::new(folder.path().join("crypto"), secrets.clone());
        let list = Arc::new(ServerList::new(preferences.clone(), secrets.clone(), stores));
        let device = ThisDevice {
            platform: "linux".into(),
            name: name.into(),
        };
        let vault = VaultKeeper::open(preferences.clone(), secrets, identity.clone(), list.clone(), device);
        let network = Arc::<Network>::default();
        let sync = DeviceSync::new(identity, Arc::new(vault), list, preferences, network.clone());
        let (unlocked, running) = (watch::Sender::new(true), Tasks::default());
        running.spawn(sync.clone().run(unlocked.subscribe()));
        Self {
            name,
            sync,
            network,
            unlocked,
            _running: running,
            folder,
            keystore,
        }
    }

    /// The app is closed and opened again.
    async fn restarts(self) -> Self {
        let Self {
            name,
            sync,
            _running,
            folder,
            keystore,
            ..
        } = self;
        sync.quit();
        sync.list.close_stores();
        drop((sync, _running));
        Self::on(name, folder, keystore)
    }

    fn id(&self) -> String {
        self.sync.identity.store().install_id().unwrap()
    }

    /// Once it has read its list.
    async fn key(&self) -> PeerKey {
        let mut key = None;
        until("the list", async || {
            key = self.sync.state.lock().peers().map(|peers| peers.key.public);
            key.is_some()
        })
        .await;
        key.unwrap()
    }

    fn now(&self) -> SyncStatus {
        self.sync.status().borrow().clone()
    }

    fn approved(&self) -> BTreeSet<String> {
        self.now().approved.into_keys().collect()
    }

    fn list(&self) -> SyncPeers {
        self.sync.state.lock().peers().unwrap().clone()
    }

    /// What it would go by after a restart.
    fn kept(&self) -> SyncPeers {
        let store = self.sync.identity.store();
        let root = self.sync.identity.current().unwrap().root.clone();
        SyncPeers::from_json(&store.sync_peers().unwrap().unwrap(), &root_id(&root)).unwrap()
    }

    /// On the server, where it can write in the channel.
    async fn joins(&self) {
        let server = ServerProfile {
            id: SERVER.into(),
            host: "one.example".into(),
            port: 5001,
            name: "One".into(),
        };
        let known = KnownServer {
            fingerprint: Fingerprint::parse(&"ab".repeat(32)),
            identity_key: vec![9; 32],
            token: None,
        };
        self.sync.list.add(server.clone(), known).await.unwrap();
        self.sync.vault.added_here(&server, &[9; 32]).unwrap();
        session::tests::enters(&self.store().await).await;
    }

    async fn store(&self) -> CryptoStore {
        self.sync.list.open_store(SERVER).await.unwrap()
    }

    async fn says(&self, id: &str, at: i64) {
        say(&self.store().await, id, at).await;
    }

    async fn has(&self, messages: usize) {
        until("the messages", async || {
            self.sync.list.get(SERVER).is_some() && said(&self.store().await).await.len() == messages
        })
        .await;
    }

    async fn port(&self) -> u16 {
        until("it to look", async || self.network.port().is_some()).await;
        self.network.port().unwrap()
    }

    async fn is_off(&self) {
        until("it to leave the network", async || self.network.port().is_none()).await;
        assert!(!self.now().is_looking);
    }

    /// Pairs `other` with this one, which then connects to it where it said it was.
    async fn pairs(&self, other: &Self) {
        let mut invitation = self.sync.invite().await.unwrap().unwrap();
        invitation.addresses = vec!["127.0.0.1".into()];
        // One that was only just made may not have been on the network when it was asked.
        invitation.port = self.port().await;
        other.sync.accept(invitation).await.unwrap();
        self.is_level_with(other).await;
        other.is_level_with(self).await;
    }

    async fn finds(&self, other: &Self) {
        self.port().await;
        self.network.shows(other.name, other.port().await);
    }

    async fn is_level_with(&self, other: &Self) {
        until("the two to be level", async || {
            let now = self.now();
            now.connection_of(&other.id())
                .is_some_and(|it| it.stage == Stage::UpToDate)
        })
        .await;
    }

    async fn is_alone(&self) {
        until("the connections to end", async || self.now().connected.is_empty()).await;
    }

    /// The connection of whoever says that it is `id`, with its number.
    async fn number_of(&self, id: &str) -> Connected {
        let mut shown = None;
        until("a number", async || {
            let now = self.now();
            shown = now.connected_as(id).find(|it| it.check_number.is_some()).cloned();
            shown.is_some()
        })
        .await;
        shown.unwrap()
    }

    /// What the vault says of the devices with these ids, as whoever holds the root can write it.
    async fn reads_in_the_vault(&self, ids: &[&str], updated_at: i64, removed: bool) {
        let vault = ids.iter().fold(Vault::default(), |vault, id| {
            vault.with_device(VaultDevice {
                install_id: (*id).into(),
                name: (*id).into(),
                platform: "ios".into(),
                updated_at,
                device_ids: BTreeMap::new(),
                removed,
            })
        });
        let root = self.sync.identity.current().unwrap().root.clone();
        let vault = vault.to_bytes();
        self.sync.vault.take_from_device(&vault, &root, || true).await.unwrap();
        a_moment().await;
    }

    /// Somebody with the root and a key of their own connects, saying that it is `install_id`.
    async fn meets(&self, install_id: &'static str) -> Raw {
        let key = SyncKey::generate().unwrap();
        self.meets_with(install_id, &key).await
    }

    async fn meets_with(&self, install_id: &'static str, key: &SyncKey) -> Raw {
        let root = self.sync.identity.current().unwrap().root.clone();
        let root = RootSecret::from_bytes(root.as_slice()).unwrap();
        let link = Link::dial((Ipv4Addr::LOCALHOST, self.port().await).into(), &root, key).await;
        Raw {
            install_id,
            ..Raw::over(link.unwrap(), key)
        }
    }
}

fn person(root: u8) -> ClientIdentity {
    ClientIdentity {
        root: Secret::new([root; 32]),
        recovery_seed: Secret::new([root + 1; 32]),
        recovery_updated_at_ms: 5,
        recovery_recipient: None,
        authenticator: None,
    }
}

/// Waits for `is_so`, far longer than it takes, for a machine that is busy with other things.
async fn until(what: &str, mut is_so: impl AsyncFnMut() -> bool) {
    let waiting = async {
        while !is_so().await {
            sleep(Duration::from_millis(5)).await;
        }
    };
    assert!(
        timeout(Duration::from_secs(30), waiting).await.is_ok(),
        "waited in vain for {what}"
    );
}

/// Long enough for whatever would happen to have happened.
async fn a_moment() {
    sleep(Duration::from_millis(250)).await;
}

fn two() -> (Device, Device) {
    (Device::new("phone", 7), Device::new("laptop", 7))
}

#[tokio::test(flavor = "multi_thread")]
async fn it_is_off_the_network_until_there_is_a_device_to_meet() {
    let phone = Device::new("phone", 7);
    phone.key().await;
    a_moment().await;
    assert_eq!(phone.network.starts.load(Relaxed), 0);
    assert!(!phone.now().is_looking);

    let invitation = phone.sync.invite().await.unwrap().unwrap();
    assert_eq!(Some(invitation.port), phone.network.port());
    assert!(phone.now().is_looking);
    // Only while the person can see the app, and it is unlocked.
    phone.sync.set_in_front(false);
    phone.is_off().await;
    phone.sync.set_in_front(true);
    phone.port().await;
    phone.unlocked.send_replace(false);
    phone.is_off().await;
    phone.unlocked.send_replace(true);
    phone.port().await;

    phone.sync.take_back(&invitation).await.unwrap();
    phone.sync.settle().await.unwrap();
    phone.is_off().await;
    let searching = phone.sync.search();
    phone.port().await;
    drop(searching);
    phone.is_off().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn the_person_is_told_when_the_system_does_not_let_it_look() {
    let phone = Device::new("phone", 7);
    let searching = phone.sync.search();
    phone.port().await;
    until("it to start", async || phone.now().is_looking).await;
    assert!(!phone.now().is_unavailable);
    phone.network.own.lock().as_ref().unwrap().1.refused();
    until("the refusal", async || phone.now().is_unavailable).await;
    // They may have allowed it since.
    drop(searching);
    phone.is_off().await;
    let _searching = phone.sync.search();
    phone.port().await;
    until("another try", async || !phone.now().is_unavailable).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_device_paired_from_here_gets_the_history_and_is_kept() {
    let (phone, laptop) = two();
    phone.joins().await;
    for n in 0..20 {
        phone.says(&format!("m{n}"), n).await;
    }
    let mut arrivals = laptop.sync.arrivals();
    phone.pairs(&laptop).await;
    // It learned of the server on the way.
    laptop.has(20).await;
    assert_eq!(laptop.sync.list.get(SERVER).unwrap().name, "One");
    let arrival = timeout(Duration::from_secs(20), arrivals.recv())
        .await
        .unwrap()
        .unwrap();
    let channels: Vec<_> = arrival.channels[SERVER].iter().map(String::as_str).collect();
    assert_eq!(channels, [session::tests::CHANNEL]);

    let (phones, laptops) = (phone.kept(), laptop.kept());
    assert!(phones.is_approved(&laptop.key().await) && laptops.is_approved(&phone.key().await));
    assert!(!phones.awaits_a_ticket(now_ms()), "a ticket works once");
    assert!(
        laptops.ticket_for(&phone.key().await).is_none(),
        "and is not shown again"
    );
    assert!(laptop.sync.state.lock().invitation.is_none());
    assert_eq!(laptop.now().arriving, Some(phone.id()));
    laptop.sync.stop_watching();
    assert_eq!(laptop.now().arriving, None);

    // And what is new follows.
    phone.says("later", 100).await;
    laptop.has(21).await;
    until("the time", async || phone.now().last_synced.contains_key(&laptop.id())).await;
    let (phone, laptop) = (phone.restarts().await, laptop.restarts().await);
    assert!(phone.now().last_synced.contains_key(&laptop.id()));
    laptop.finds(&phone).await;
    phone.is_level_with(&laptop).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_device_nobody_approved_gets_nothing_until_the_person_approves_it() {
    let (phone, laptop) = two();
    phone.joins().await;
    phone.says("private", 1).await;
    let _searching = (phone.sync.search(), laptop.sync.search());
    phone.finds(&laptop).await;
    let (laptops, phones) = (phone.number_of(&laptop.id()).await, laptop.number_of(&phone.id()).await);
    assert_eq!(laptops.check_number, phones.check_number);
    assert_eq!(
        (laptops.stage, laptops.device_name.as_str()),
        (Stage::WaitingHere, "laptop")
    );
    assert!(laptop.sync.approve(&phones).await.unwrap());
    a_moment().await;
    assert!(phone.approved().is_empty() && laptop.sync.list.all().is_empty());

    assert!(phone.sync.approve(&laptops).await.unwrap());
    laptop.has(1).await;
    drop(_searching);
    a_moment().await;
    assert!(phone.now().is_looking, "there is a device to meet now");
}

#[tokio::test(flavor = "multi_thread")]
async fn there_is_nothing_to_approve_before_there_is_a_number() {
    let phone = Device::new("phone", 7);
    let _searching = phone.sync.search();
    let mut somebody = phone.meets("laptop").await;
    somebody.greets_well().await;
    let shown = async || phone.now().connected_as("laptop").next().cloned();
    until("the device", async || shown().await.is_some()).await;
    let device = shown().await.unwrap();
    assert_eq!(device.check_number, None);
    assert!(!phone.sync.approve(&device).await.unwrap() && phone.approved().is_empty());

    somebody.their_nonce().await;
    somebody.reveals(somebody.nonce).await;
    phone.number_of("laptop").await;
    // It goes with the connection.
    drop(somebody);
    phone.is_alone().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn somebody_who_says_it_is_the_laptop_does_not_take_its_place() {
    let (phone, laptop) = two();
    phone.pairs(&laptop).await;
    // Only the key tells the two apart.
    let id: &'static str = laptop.id().leak();
    let mut somebody = phone.meets(id).await;
    somebody.greets_well().await;
    somebody.their_nonce().await;
    somebody.reveals(somebody.nonce).await;
    assert_eq!(phone.number_of(id).await.key, somebody.own);
    let now = phone.now();
    assert_eq!((now.connected.len(), now.connected_as(id).count()), (2, 1));
    let laptops = now.connection_of(id).unwrap();
    assert_eq!((laptops.key, laptops.stage), (laptop.key().await, Stage::UpToDate));

    drop(somebody);
    until("it to go", async || phone.now().connected.len() == 1).await;
    phone.is_level_with(&laptop).await;
    assert!(phone.now().last_synced.into_keys().eq([id]));
    // One that nobody approved is nobody's connection.
    let other = Device::new("other", 7);
    let _searching = other.sync.search();
    let raw = other.meets("laptop").await;
    raw.greets_well().await;
    until("it to show", async || !other.now().connected.is_empty()).await;
    assert_eq!(other.now().connection_of("laptop"), None);
}

#[tokio::test(flavor = "multi_thread")]
async fn a_number_is_shown_ten_times_a_minute_to_devices_nobody_approved() {
    let (phone, laptop) = two();
    phone.pairs(&laptop).await;
    // Each with a key of its own, as somebody in the middle would.
    let is_shown = async || {
        let mut somebody = phone.meets("tablet").await;
        somebody.greets_well().await;
        while let Some(frame) = somebody.hears().await {
            if matches!(frame, raindrop_proto::v1::device_sync_frame::Frame::Reveal(_)) {
                return true;
            }
        }
        false
    };
    // The laptop was not approved yet when it came with its ticket.
    let mut shown = 1;
    while is_shown().await {
        shown += 1;
        until("it to go", async || phone.now().connected.len() == 1).await;
    }
    assert_eq!(shown, MOST_REVEALS.0);
    // That does not hold up one that is approved.
    phone.unlocked.send_replace(false);
    laptop.is_alone().await;
    phone.is_off().await;
    phone.unlocked.send_replace(true);
    laptop.finds(&phone).await;
    phone.is_level_with(&laptop).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_number_approves_the_key_it_was_made_with_and_not_the_connection() {
    let (phone, laptop) = two();
    phone.joins().await;
    phone.says("private", 1).await;
    let _searching = (phone.sync.search(), laptop.sync.search());
    phone.finds(&laptop).await;
    let compared = phone.number_of(&laptop.id()).await;
    laptop.sync.approve(&laptop.number_of(&phone.id()).await).await.unwrap();
    // The connection is lost while the person unlocks, and they find each other again.
    phone.sync.each_talk(Session::close);
    phone.is_alone().await;
    phone.finds(&laptop).await;
    let now = phone.number_of(&laptop.id()).await;
    assert_ne!(now.check_number, compared.check_number);
    assert!(phone.sync.approve(&compared).await.unwrap());
    laptop.has(1).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn the_number_of_a_connection_goes_as_soon_as_another_takes_its_place() {
    let phone = Device::new("phone", 7);
    let _searching = phone.sync.search();
    let own = phone.key().await;
    // Of the two, the connection this device makes is kept.
    let key = std::iter::repeat_with(|| SyncKey::generate().unwrap()).find(|key| own < key.public);
    let key = key.unwrap();
    let root = RootSecret::from_bytes(&[7; 32]).unwrap();
    let mut listener = Listener::start(root, key.clone()).unwrap();
    let mut tablet = phone.meets_with("tablet", &key).await;
    tablet.greets_well().await;
    tablet.their_nonce().await;
    tablet.reveals(tablet.nonce).await;
    phone.number_of("tablet").await;

    // The other end of the new one says nothing yet.
    phone.network.shows("tablet", listener.port);
    let _silent = listener.next().await.unwrap();
    tablet.is_cut_off().await;
    assert!(phone.now().connected.is_empty());
}

#[tokio::test(flavor = "multi_thread")]
async fn one_that_stops_reading_cannot_hold_up_its_own_removal() {
    let phone = Device::new("phone", 7);
    let key = SyncKey::generate().unwrap();
    let approved = |peers: &mut SyncPeers| peers.approve(approved_now("silent".into(), key.public, String::new()));
    phone.key().await;
    phone.sync.change(&mut phone.sync.state.lock(), approved);
    phone.sync.settle().await.unwrap();
    let silent = phone.meets_with("silent", &key).await;
    silent.greets_well().await;
    until("it to be let in", async || {
        phone.now().connection_of("silent").is_some()
    })
    .await;
    // More than the buffers hold, for everybody who is connected.
    let large = "x".repeat(8 << 20);
    let filler = crate::identity::vault::VaultSetting {
        value: large.into(),
        updated_at: 1,
    };
    let vault = Vault::default().with_setting("large", filler);
    phone.sync.vault.take(vault).await.unwrap();
    sleep(SHARE_VAULT_AFTER * 2).await;
    let removing = timeout(Duration::from_secs(1), phone.sync.forget(Some("silent")));
    removing.await.expect("at once").unwrap();
    phone.is_alone().await;
    assert!(phone.approved().is_empty());
}

mod two_that_find_each_other {
    use super::*;

    /// The numbers each shows from now on, one after the other.
    fn numbers(device: &Device) -> Arc<Mutex<Vec<Option<String>>>> {
        let (seen, mut status) = (Arc::<Mutex<Vec<_>>>::default(), device.sync.status());
        let writing = seen.clone();
        tokio::spawn(async move {
            while status.changed().await.is_ok() {
                let shown = status.borrow_and_update().connected.values().next().cloned();
                let shown = shown.and_then(|device| device.check_number);
                let mut seen = writing.lock();
                if seen.last() != Some(&shown) {
                    seen.push(shown);
                }
            }
        });
        seen
    }

    /// Both searching: the one whose connection is kept, and the other.
    async fn searching() -> (Device, Device) {
        let (phone, laptop) = two();
        // For as long as the test.
        std::mem::forget((phone.sync.search(), laptop.sync.search()));
        phone.port().await;
        laptop.port().await;
        if phone.key().await < laptop.key().await {
            (phone, laptop)
        } else {
            (laptop, phone)
        }
    }

    async fn show_one_number(keeper: &Device, other: &Device) -> String {
        let shown = |device: &Device| device.now().connected.into_values().next()?.check_number;
        let mut number = None;
        until("one number", async || {
            number = shown(keeper);
            number.is_some() && number == shown(other)
        })
        .await;
        // Longer than the number of a connection that goes is held back.
        sleep(OTHER_COMES_WITHIN + Duration::from_millis(500)).await;
        assert_eq!((shown(keeper), shown(other)), (number.clone(), number.clone()));
        number.unwrap()
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn at_about_the_same_time_show_one_number_that_does_not_change() {
        for gap in [0, 5, 40, 300] {
            let (keeper, other) = searching().await;
            let seen = [numbers(&keeper), numbers(&other)];
            // First the connection that the other of the two replaces.
            other.finds(&keeper).await;
            sleep(Duration::from_millis(gap)).await;
            keeper.finds(&other).await;
            show_one_number(&keeper, &other).await;
            for seen in seen {
                assert_eq!(seen.lock().iter().flatten().count(), 1, "{gap} ms: {:?}", seen.lock());
            }
        }
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn one_long_after_the_other_both_leave_the_old_number() {
        let (keeper, other) = searching().await;
        let seen = [numbers(&keeper), numbers(&other)];
        other.finds(&keeper).await;
        let old = show_one_number(&keeper, &other).await;
        keeper.finds(&other).await;
        until("another number", async || {
            seen.iter().all(|seen| seen.lock().iter().flatten().count() == 2)
        })
        .await;
        let new = show_one_number(&keeper, &other).await;
        assert_ne!(old, new);
        // The old one is gone before the new one is there, on both.
        for seen in seen {
            let seen = seen.lock();
            let from = seen.iter().position(|shown| shown.as_ref() == Some(&old)).unwrap();
            assert_eq!(seen[from..], [Some(old.clone()), None, Some(new.clone())]);
        }
    }
}

mod a_device_that_was_removed {
    use super::*;

    #[tokio::test(flavor = "multi_thread")]
    async fn is_cut_off_for_good() {
        let (phone, laptop) = two();
        phone.joins().await;
        phone.pairs(&laptop).await;
        phone.sync.forget(Some(&laptop.id())).await.unwrap();
        assert!(phone.approved().is_empty());
        assert!(phone.now().removed.contains(&laptop.id()));
        phone.is_alone().await;
        laptop.is_alone().await;
        phone.says("after", 5).await;

        // It still holds the root, and tries again with what it knows.
        let _searching = phone.sync.search();
        laptop.finds(&phone).await;
        a_moment().await;
        assert!(phone.now().connected.is_empty() && laptop.now().connected.is_empty());
        assert!(said(&laptop.store().await).await.is_empty());
        // What is on the screen was made with a key that is banned meanwhile.
        let shown = Connected {
            key: laptop.key().await,
            install_id: laptop.id(),
            device_name: "laptop".into(),
            stage: Stage::WaitingHere,
            check_number: Some("11111".into()),
            done: 0,
            total: 0,
            messages: 0,
            given: 0,
            to_give: 0,
            gave_everything: false,
        };
        assert!(!phone.sync.approve(&shown).await.unwrap() && phone.approved().is_empty());
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn sees_so_after_three_times_and_asks_less() {
        let (phone, laptop) = two();
        phone.pairs(&laptop).await;
        phone.sync.forget(Some(&laptop.id())).await.unwrap();
        laptop.is_alone().await;
        let _searching = phone.sync.search();
        let is_turned_away = || laptop.now().is_turned_away_by(&phone.id());
        let turned_away = || laptop.sync.state.lock().turned_away.values().sum::<u32>();
        // Being cut off as it was removed says nothing: the two had talked.
        assert_eq!(turned_away(), 0);
        for times in 1..=TURNED_AWAY_AFTER {
            assert!(!is_turned_away(), "{times} may be bad luck");
            laptop.finds(&phone).await;
            until("another time", async || turned_away() == times).await;
        }
        assert!(is_turned_away());
        // Once more, and from then on not every few seconds.
        laptop.finds(&phone).await;
        until("the last", async || turned_away() == TURNED_AWAY_AFTER + 1).await;
        a_moment().await;
        laptop.finds(&phone).await;
        a_moment().await;
        assert_eq!(turned_away(), TURNED_AWAY_AFTER + 1);
        assert_eq!(laptop.approved().len(), 1, "nothing is taken back on its account");

        laptop.sync.start_over().await.unwrap();
        assert!(laptop.now().turned_away_by.is_empty() && laptop.approved().is_empty());
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn starts_over_and_is_let_in_by_its_number() {
        let (phone, laptop) = two();
        phone.joins().await;
        phone.pairs(&laptop).await;
        laptop.has(0).await;
        phone.says("before", 1).await;
        laptop.has(1).await;
        phone.sync.forget(Some(&laptop.id())).await.unwrap();
        laptop.is_alone().await;
        phone.says("since", 2).await;
        let banned = phone.kept().removed_keys;
        assert!(banned.contains(&laptop.key().await));

        let before = laptop.key().await;
        laptop.sync.start_over().await.unwrap();
        assert_ne!(laptop.key().await, before);
        assert!(laptop.kept().peers.is_empty() && laptop.kept().key.public == laptop.key().await);
        let _searching = (phone.sync.search(), laptop.sync.search());
        laptop.finds(&phone).await;
        let (laptops, phones) = (phone.number_of(&laptop.id()).await, laptop.number_of(&phone.id()).await);
        assert_eq!(laptops.check_number, phones.check_number);
        assert!(phone.now().removed.contains(&laptop.id()));
        laptop.sync.approve(&phones).await.unwrap();
        a_moment().await;
        assert_eq!(said(&laptop.store().await).await, ["before"]);
        assert!(phone.sync.approve(&laptops).await.unwrap());
        laptop.has(2).await;
        assert_eq!(phone.kept().removed_keys, banned, "the old key stays out");
        assert_eq!(phone.now().approved[&laptop.id()].key, laptop.key().await);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn takes_those_along_that_it_introduced() {
        let (phone, laptop) = two();
        let (tablet, friend) = (Device::new("tablet", 7), Device::new("friend", 7));
        phone.pairs(&laptop).await;
        laptop.pairs(&tablet).await;
        phone.pairs(&friend).await;
        let all = [&phone, &laptop, &tablet, &friend];
        for device in all {
            until("the others", async || device.approved().len() == 3).await;
        }
        // The laptop has not heard of the friend from anybody but the phone, nor the friend of the tablet.
        let through = phone.sync.introduced_through(&laptop.id());
        assert_eq!(
            through.iter().map(|peer| peer.install_id.clone()).collect::<Vec<_>>(),
            [tablet.id()]
        );
        phone.finds(&tablet).await;
        phone.is_level_with(&tablet).await;

        phone.sync.forget(Some(&laptop.id())).await.unwrap();
        assert!(phone.approved().into_iter().eq([friend.id()]));
        // The friend hears it from the phone.
        until("the friend to hear", async || {
            friend.approved().into_iter().eq([phone.id()])
        })
        .await;
        until("the end", async || phone.now().connected.len() == 1).await;
        phone.is_level_with(&friend).await;
        assert!(friend.kept().is_removed(&laptop.key().await));
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn leaves_no_ticket_that_nobody_used() {
        let (phone, laptop) = two();
        for how in ["every other", "another", "taken back"] {
            let mut invitation = phone.sync.invite().await.unwrap().unwrap();
            invitation.addresses = vec!["127.0.0.1".into()];
            match how {
                "every other" => phone.sync.forget(None).await.unwrap(),
                "another" => phone.sync.forget(Some("some other device")).await.unwrap(),
                _ => phone.sync.take_back(&invitation).await.unwrap(),
            }
            // Still there from the time before, or gone since.
            let _searching = phone.sync.search();
            phone.sync.settle().await.unwrap();
            invitation.port = phone.port().await;
            laptop.sync.accept(invitation).await.unwrap();
            until("it to come", async || {
                phone
                    .now()
                    .connected
                    .values()
                    .any(|device| device.stage == Stage::WaitingHere)
            })
            .await;
            a_moment().await;
            assert!(phone.approved().is_empty(), "{how}");
            laptop.sync.each_talk(Session::close);
            phone.is_alone().await;
        }
    }
}

mod a_device_the_vault_calls_removed {
    use super::*;

    #[tokio::test(flavor = "multi_thread")]
    async fn is_taken_off_and_can_be_approved_again() {
        let (phone, laptop) = two();
        phone.pairs(&laptop).await;
        let (own, id) = (phone.id(), laptop.id());
        let all = [own.as_str(), id.as_str()];
        // All of the person's devices at once, as a thief would, far ahead.
        let ahead = now_ms() + 23 * HOUR;
        phone.reads_in_the_vault(&all, ahead, true).await;
        assert!(phone.approved().is_empty());
        phone.is_alone().await;
        assert!(phone.kept().removed_keys.is_empty(), "nothing is banned");

        let _searching = phone.sync.search();
        laptop.finds(&phone).await;
        let asked = phone.number_of(&id).await;
        assert_eq!(asked.stage, Stage::WaitingHere, "not refused, but asked about");
        assert!(phone.sync.approve(&asked).await.unwrap());
        // The entry comes back with another server's copy, and after a restart.
        phone.reads_in_the_vault(&all, ahead, true).await;
        assert!(phone.approved().into_iter().eq([id.clone()]));
        let phone = phone.restarts().await;
        phone.key().await;
        phone.reads_in_the_vault(&all, ahead, true).await;
        assert!(phone.approved().into_iter().eq([id]));
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn cancels_the_tickets_given_out_up_to_then_once() {
        let phone = Device::new("phone", 7);
        phone.sync.invite().await.unwrap();
        assert!(phone.list().awaits_a_ticket(now_ms()));
        phone.reads_in_the_vault(&["watch"], now_ms() + HOUR, true).await;
        assert!(!phone.list().awaits_a_ticket(now_ms()));
        // One given out since lives, though the entry comes again.
        phone.sync.invite().await.unwrap();
        phone
            .reads_in_the_vault(&["watch", "other"], now_ms() - HOUR, true)
            .await;
        assert!(phone.list().awaits_a_ticket(now_ms()));
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn while_the_app_was_closed_is_gone_at_the_next_start() {
        let (phone, laptop) = two();
        phone.pairs(&laptop).await;
        phone.unlocked.send_replace(false);
        phone.is_off().await;
        let (id, vault) = (laptop.id(), phone.sync.vault.clone());
        let phone = phone.restarts().await;
        // Written by whatever ran before this could follow it.
        drop(vault);
        phone.reads_in_the_vault(&[&id], now_ms() + HOUR, true).await;
        let phone = phone.restarts().await;
        phone.key().await;
        assert!(phone.approved().is_empty());
        assert_eq!(phone.kept().dropped.len(), 1);
    }
}

mod another_identity {
    use super::*;

    /// What a device that has the old identity heard of the new one.
    fn has_heard(device: &Device) -> bool {
        let identity = device.sync.identity.current().unwrap();
        identity.recovery_seed != person(7).recovery_seed
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn ends_every_connection_and_tells_the_old_devices_nothing() {
        let (phone, laptop) = two();
        phone.pairs(&laptop).await;
        // The other device goes on talking all the while.
        let talking = {
            let laptop = laptop.sync.clone();
            tokio::spawn(async move {
                loop {
                    laptop.each_talk(Session::share_vault);
                    laptop.each_talk(Session::share_peers);
                    sleep(Duration::from_millis(1)).await;
                }
            })
        };
        let next = ClientIdentity {
            recovery_updated_at_ms: now_ms(),
            ..person(20)
        };
        phone.sync.identity.adopt(next).unwrap();
        // Before it has got round to it: nothing goes through from this moment on.
        phone.sync.each_talk(Session::share_vault);
        laptop.is_alone().await;
        until("the new list", async || {
            let state = phone.sync.state.lock();
            state.who.as_ref().is_some_and(|(root, _)| **root == [20; 32])
        })
        .await;
        phone.is_off().await;
        talking.abort();
        assert!(!has_heard(&laptop));
        let identity = phone.sync.identity.current().unwrap();
        assert_eq!((*identity.root, *identity.recovery_seed), ([20; 32], [21; 32]));
        assert!(phone.approved().is_empty() && phone.kept().peers.is_empty());
        assert_ne!(phone.key().await, laptop.now().approved[&phone.id()].key);
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn on_its_way_keeps_everybody_out() {
        let (phone, laptop) = two();
        phone.pairs(&laptop).await;
        let port = phone.port().await;
        // The system still says that this device is there.
        let system = phone.network.clone();
        let busy = system.turn.lock().await;
        let off = phone.sync.stay_off();
        laptop.is_alone().await;
        assert!(phone.now().connected.is_empty());
        for _ in 0..3 {
            laptop.network.shows("phone", port);
            a_moment().await;
        }
        assert!(phone.now().connected.is_empty() && laptop.now().connected.is_empty());
        drop(busy);
        phone.is_off().await;

        // It did not come about, and everything is as it was.
        drop(off);
        laptop.finds(&phone).await;
        phone.is_level_with(&laptop).await;
    }

    #[tokio::test(flavor = "multi_thread")]
    async fn or_the_same_one_paired_again_starts_afresh() {
        let (phone, laptop) = two();
        phone.pairs(&laptop).await;
        let tablet = Device::new("tablet", 7);
        let before = laptop.key().await;
        tablet.pairs(&laptop).await;
        assert_ne!(laptop.key().await, before);
        assert!(laptop.approved().into_iter().eq([tablet.id()]));
        phone.is_alone().await;
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn connections_end_at_once_whatever_the_system_takes_its_time_over() {
    let (phone, laptop) = two();
    phone.pairs(&laptop).await;
    let system = phone.network.clone();
    let busy = system.turn.lock().await;
    phone.unlocked.send_replace(false);
    laptop.is_alone().await;
    // Nor does that keep a device from being removed.
    let id = laptop.id();
    let removing = phone.sync.forget(Some(&id));
    timeout(Duration::from_secs(5), removing)
        .await
        .expect("at once")
        .unwrap();
    drop(busy);
    phone.is_off().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn keeping_messages_longer_lets_in_what_was_refused() {
    let (phone, laptop) = two();
    phone.joins().await;
    let day = DAY_MS;
    phone.says("old", now_ms() - 60 * day).await;
    phone.says("new", now_ms() - day).await;
    laptop.sync.settings.set_keep_days(KeepDays::new(30)).unwrap();
    phone.pairs(&laptop).await;
    laptop.has(1).await;
    a_moment().await;
    assert_eq!(said(&laptop.store().await).await, ["new"]);
    laptop.sync.settings.set_keep_days(KeepDays::new(90)).unwrap();
    laptop.has(2).await;
}
