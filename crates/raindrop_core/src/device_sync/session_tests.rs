//! Two of one person's devices talking: their stores become the same, and one that is not approved learns nothing.

use std::{collections::BTreeSet, fs, path::Path};

use tempfile::TempDir;

use super::*;
use crate::{
    device_sync::{link::tests::joined, peers::SyncKey},
    messages::groups::group_id,
    storage::{CryptoStores, MemoryKeystore, ServerSecrets},
    time::now_ms,
};

const USER: &str = "a11ce000-0000-4000-8000-000000000001";
pub const CHANNEL: &str = "6f1c2d3e-4a5b-4c6d-8e7f-001122334455";

fn group() -> Vec<u8> {
    group_id(CHANNEL, 0).unwrap()
}

/// Waits for `is_so`, far longer than it takes, for a machine that is busy with other things.
async fn until(what: &str, mut is_so: impl AsyncFnMut() -> bool) {
    let waiting = async {
        while !is_so().await {
            sleep(Duration::from_millis(5)).await;
        }
    };
    let waited = timeout(Duration::from_secs(20), waiting).await;
    assert!(waited.is_ok(), "waited too long: {what}");
}

/// Long enough for whatever would happen to have happened.
async fn a_moment() {
    sleep(Duration::from_millis(150)).await;
}

/// Its stores, under any names.
struct Files {
    folder: TempDir,
    stores: CryptoStores,
}

impl Files {
    fn new() -> Self {
        let folder = tempfile::tempdir().unwrap();
        let secrets = ServerSecrets::new(Arc::new(MemoryKeystore::default()));
        let stores = CryptoStores::new(folder.path(), secrets);
        Self { folder, stores }
    }

    /// The store with this number, and with `in_channel` one that can send there.
    async fn open(&self, n: u8, in_channel: bool) -> CryptoStore {
        let store = self.stores.open(&Self::id(n)).unwrap();
        if in_channel {
            enters(&store).await;
        }
        store
    }

    fn id(n: u8) -> String {
        format!("0f8fad5b-d9cb-469f-a165-7086772895{n:02x}")
    }

    fn path(&self, n: u8) -> std::path::PathBuf {
        self.folder.path().join(format!("raindrop-{}.db", Self::id(n)))
    }
}

/// Makes it one that can send in the channel.
pub async fn enters(store: &CryptoStore) {
    let made = store.run(|session| {
        session.create_identity(USER, "d0000000-0000-4000-8000-0000000000d1")?;
        session.create_group(&group())
    });
    made.await.unwrap();
}

pub async fn say(store: &CryptoStore, id: impl Into<String>, at: i64) {
    let id = id.into();
    let said = store.run(move |session| {
        let message = session.encrypt(&group(), id.as_bytes())?;
        session.remember_sent(&group(), &id, at, &message, id.as_bytes())
    });
    said.await.unwrap();
}

pub async fn said(store: &CryptoStore) -> Vec<String> {
    let messages = store.run(|session| session.store().messages(&group(), None, 5000));
    let messages = messages.await.unwrap().into_iter();
    messages.map(|message| message.message_id).collect()
}

type Tickets = (Option<Vec<u8>>, Option<Vec<u8>>);

struct Device {
    name: &'static str,
    key: SyncKey,
    stores: Mutex<Stores>,
    approved: Mutex<BTreeSet<PeerKey>>,
    /// The one it was given out, and the one it was given.
    ticket: Mutex<Tickets>,
    keep_since: Mutex<Option<i64>>,
    /// One that only grows, as the real one.
    vault: Mutex<BTreeSet<String>>,
    /// Who said so, and what.
    learned: Mutex<Vec<(PeerKey, String)>>,
    reveals: AtomicBool,
    /// Messages taken in, over all conversations.
    messages: Mutex<usize>,
}

impl Device {
    fn new(name: &'static str) -> Arc<Self> {
        Arc::new(Self {
            name,
            key: SyncKey::generate().unwrap(),
            stores: Mutex::default(),
            approved: Mutex::default(),
            ticket: Mutex::default(),
            keep_since: Mutex::default(),
            vault: Mutex::default(),
            learned: Mutex::default(),
            reveals: AtomicBool::new(true),
            messages: Mutex::default(),
        })
    }

    fn has(&self, server: &str, store: impl SyncedStore + 'static) {
        self.stores.lock().insert(server.into(), Arc::new(store));
    }

    fn approves(&self, other: &SyncKey) {
        self.approved.lock().insert(other.public);
    }

    fn vault_has(&self, items: &[&str]) -> bool {
        *self.vault.lock() == items.iter().map(|item| (*item).to_owned()).collect()
    }

    fn fill_vault(&self, item: &str) {
        self.vault.lock().insert(item.into());
    }

    fn taken(&self) -> usize {
        *self.messages.lock()
    }
}

#[async_trait]
impl Host for Device {
    fn own_key(&self) -> PeerKey {
        self.key.public
    }

    fn hello(&self, _: &PeerKey) -> Result<v1::SyncHello, Closed> {
        Ok(v1::SyncHello {
            install_id: self.name.into(),
            device_name: format!("the {}", self.name),
            ticket: self.ticket.lock().1.clone(),
            ..Default::default()
        })
    }

    fn may_reveal(&self, _: &PeerKey) -> Result<bool, Closed> {
        Ok(self.reveals.load(Relaxed))
    }

    async fn admit(&self, peer: &PeerKey, hello: &v1::SyncHello) -> Result<bool, Closed> {
        let mut ticket = self.ticket.lock();
        if hello.ticket.is_some() && hello.ticket == ticket.0 {
            ticket.0 = None;
            self.approved.lock().insert(*peer);
        }
        Ok(self.approved.lock().contains(peer))
    }

    fn peers(&self) -> Result<v1::SyncPeers, Closed> {
        let peer = v1::SyncPeer {
            install_id: format!("{} knows", self.name),
            ..Default::default()
        };
        Ok(v1::SyncPeers {
            peers: vec![peer],
            ..Default::default()
        })
    }

    async fn learn(&self, peer: &PeerKey, told: v1::SyncPeers) -> Result<(), Closed> {
        let told = told.peers.into_iter().map(|one| (*peer, one.install_id));
        self.learned.lock().extend(told);
        Ok(())
    }

    async fn vault(&self) -> Result<Vec<u8>, Closed> {
        let items: Vec<_> = self.vault.lock().iter().cloned().collect();
        Ok(items.join(",").into_bytes())
    }

    async fn take_vault(&self, vault: Vec<u8>) -> Result<bool, Closed> {
        let theirs = String::from_utf8(vault.clone()).unwrap();
        let theirs = theirs.split(',').filter(|item| !item.is_empty()).map(str::to_owned);
        self.vault.lock().extend(theirs);
        Ok(self.vault().await? != vault)
    }

    async fn stores(&self) -> Result<Stores, Closed> {
        Ok(self.stores.lock().clone())
    }

    fn limits(&self) -> Result<SyncLimits, Closed> {
        Ok(SyncLimits {
            now_unix_ms: now_ms(),
            keep_since_unix_ms: *self.keep_since.lock(),
        })
    }

    fn applied(&self, _: &PeerKey, _: &str, applied: &SyncApplied) {
        *self.messages.lock() += applied.messages;
    }
}

/// One side of a conversation that runs by itself.
struct Side(Arc<Session>);

impl Side {
    fn new(link: Link, device: &Arc<Device>) -> Self {
        Self::with(link, device, HEARTBEAT)
    }

    fn with(link: Link, device: &Arc<Device>, heartbeat: Duration) -> Self {
        let session = Session {
            announce_every: Duration::from_millis(20),
            heartbeat,
            ..Session::new(&link, device.clone())
        };
        let session = Arc::new(session);
        let running = session.clone();
        tokio::spawn(async move { running.run(link.frames).await });
        Self(session)
    }

    fn now(&self) -> Standing {
        self.0.standing().borrow().clone()
    }

    fn number(&self) -> Option<String> {
        self.now().check_number
    }

    async fn is_at(&self, stage: Stage) {
        until(&format!("{stage:?}"), async || self.now().stage == stage).await;
    }
}

impl Drop for Side {
    fn drop(&mut self) {
        self.0.close();
    }
}

struct Scene {
    files: Files,
    phone: Arc<Device>,
    laptop: Arc<Device>,
}

impl Scene {
    fn new() -> Self {
        Self {
            files: Files::new(),
            phone: Device::new("phone"),
            laptop: Device::new("laptop"),
        }
    }

    /// Approved on both sides, with a store each for the same server.
    async fn approved() -> (Self, CryptoStore, CryptoStore) {
        let scene = Self::new();
        scene.phone.approves(&scene.laptop.key);
        scene.laptop.approves(&scene.phone.key);
        let (phones, laptops) = (scene.files.open(1, true).await, scene.files.open(2, true).await);
        scene.phone.has("server", phones.clone());
        scene.laptop.has("server", laptops.clone());
        (scene, phones, laptops)
    }

    /// The phone's side and the laptop's.
    async fn meet(&self) -> (Side, Side) {
        let (laptop, phone) = joined(&self.laptop.key, &self.phone.key).await;
        (Side::new(phone, &self.phone), Side::new(laptop, &self.laptop))
    }
}

#[tokio::test]
async fn a_device_just_paired_gets_the_whole_history_by_its_ticket() {
    let scene = Scene::new();
    let (phones, laptops) = (scene.files.open(1, true).await, scene.files.open(2, false).await);
    for n in 0..300 {
        say(&phones, format!("m{n}"), n).await;
    }
    scene.phone.has("server", phones.clone());
    scene.phone.fill_vault("a server");
    scene.laptop.has("server", laptops.clone());
    scene.phone.ticket.lock().0 = Some(vec![7; 16]);
    scene.laptop.ticket.lock().1 = Some(vec![7; 16]);
    scene.laptop.approves(&scene.phone.key);

    let (phone, laptop) = scene.meet().await;
    until("the history", async || scene.laptop.taken() == 300).await;
    laptop.is_at(Stage::UpToDate).await;
    assert_eq!(said(&laptops).await.len(), 300);
    // The position is the phone's own, by the key it proved, not by the store id it named.
    let (id, head) = (phones.id().await.unwrap(), phones.head().await.unwrap());
    assert_eq!(
        laptops.received(scene.phone.key.public, id.clone()).await.unwrap(),
        head
    );
    assert_eq!(laptops.received(scene.laptop.key.public, id).await.unwrap(), 0);
    assert!(scene.laptop.vault_has(&["a server"]));
    assert_eq!(
        *scene.laptop.learned.lock(),
        [(scene.phone.key.public, "phone knows".to_owned())]
    );
    until("the phone to hear it is done", async || phone.now().gave_everything).await;
    assert_eq!(phone.now().given, phone.now().to_give);
}

#[tokio::test]
async fn a_device_that_is_not_approved_is_told_nothing_and_not_listened_to() {
    let scene = Scene::new();
    let (phones, laptops) = (scene.files.open(1, true).await, scene.files.open(2, false).await);
    say(&phones, "private", 1).await;
    scene.phone.has("server", phones);
    scene.laptop.has("server", laptops.clone());
    scene.phone.fill_vault("private");
    // It approves the phone; the phone does not approve it.
    scene.laptop.approves(&scene.phone.key);
    scene.laptop.fill_vault("planted");

    let (phone, laptop) = scene.meet().await;
    laptop.is_at(Stage::WaitingThere).await;
    phone.is_at(Stage::WaitingHere).await;
    assert_eq!(phone.now().peer.unwrap(), ("laptop".into(), "the laptop".into()));
    a_moment().await;
    assert_eq!(said(&laptops).await, [""; 0]);
    assert!(scene.laptop.vault_has(&["planted"]) && scene.phone.vault_has(&["private"]));

    // The person approves it while it is there: nothing has to reconnect.
    scene.phone.approves(&scene.laptop.key);
    phone.0.approve();
    until("the message", async || said(&laptops).await == ["private"]).await;
    until("the vault", async || scene.phone.vault_has(&["planted", "private"])).await;
}

#[tokio::test]
async fn approved_one_after_the_other_each_hears_everything() {
    for phone_is_first in [true, false] {
        let scene = Scene::new();
        let (phones, laptops) = (scene.files.open(1, true).await, scene.files.open(2, true).await);
        say(&phones, "from phone", 1).await;
        say(&laptops, "from laptop", 2).await;
        scene.phone.has("server", phones);
        scene.laptop.has("server", laptops);
        scene.phone.fill_vault("p");
        scene.laptop.fill_vault("l");
        let (phone, laptop) = scene.meet().await;
        until("the numbers", async || {
            phone.number().is_some() && phone.number() == laptop.number()
        })
        .await;
        scene.phone.approves(&scene.laptop.key);
        scene.laptop.approves(&scene.phone.key);
        let (one, other) = if phone_is_first {
            (&phone, &laptop)
        } else {
            (&laptop, &phone)
        };
        one.0.approve();
        one.is_at(Stage::WaitingThere).await;
        a_moment().await;
        assert_eq!((scene.phone.taken(), scene.laptop.taken()), (0, 0));

        other.0.approve();
        until("both messages", async || {
            (scene.phone.taken(), scene.laptop.taken()) == (1, 1)
        })
        .await;
        until("both vaults", async || {
            scene.phone.vault_has(&["l", "p"]) && scene.laptop.vault_has(&["l", "p"])
        })
        .await;
        phone.is_at(Stage::UpToDate).await;
        laptop.is_at(Stage::UpToDate).await;
    }
}

/// Somebody with the root, moved by hand.
pub struct Raw {
    pub link: Link,
    pub own: PeerKey,
    pub nonce: Nonce,
    pub heard: Vec<Frame>,
    pub install_id: &'static str,
}

impl Raw {
    async fn meets(device: &Arc<Device>) -> (Self, Side) {
        Self::meets_with(device, &SyncKey::generate().unwrap(), HEARTBEAT).await
    }

    async fn meets_with(device: &Arc<Device>, key: &SyncKey, heartbeat: Duration) -> (Self, Side) {
        let (theirs, link) = joined(&device.key, key).await;
        (Self::over(link, key), Side::with(theirs, device, heartbeat))
    }

    pub fn over(link: Link, key: &SyncKey) -> Self {
        Self {
            link,
            own: key.public,
            nonce: random::bytes(),
            heard: Vec::new(),
            install_id: "somebody",
        }
    }

    pub async fn says(&self, frame: Frame) {
        let frame = v1::DeviceSyncFrame { frame: Some(frame) };
        // It may have been cut off.
        let _ = self.link.sender.send(&frame.encode_to_vec()).await;
    }

    async fn greets(&self, check_commitment: Vec<u8>) {
        let hello = v1::SyncHello {
            version: VERSION,
            install_id: self.install_id.into(),
            check_commitment,
            ..Default::default()
        };
        self.says(Frame::Hello(hello)).await;
    }

    pub async fn greets_well(&self) {
        let commitment = number::commitment(&self.own, &self.link.peer_key, &self.nonce);
        self.greets(commitment.to_vec()).await;
    }

    pub async fn reveals(&self, nonce: Nonce) {
        self.says(Frame::Reveal(v1::SyncReveal { nonce: nonce.to_vec() })).await;
    }

    /// What is said next. `None` once it is cut off.
    pub async fn hears(&mut self) -> Option<&Frame> {
        let next = timeout(Duration::from_secs(20), self.link.frames.next()).await;
        let frame = next.expect("something is heard")?;
        self.heard
            .extend(v1::DeviceSyncFrame::decode(frame.as_slice()).unwrap().frame);
        self.heard.last()
    }

    /// The nonce that the other side shows, after its greeting.
    pub async fn their_nonce(&mut self) -> Nonce {
        loop {
            if let Some(Frame::Reveal(reveal)) = self.heard.iter().find(|frame| matches!(frame, Frame::Reveal(_))) {
                return reveal.nonce.as_slice().try_into().unwrap();
            }
            self.hears().await.expect("a nonce");
        }
    }

    pub async fn is_cut_off(&mut self) {
        while self.hears().await.is_some() {}
    }

    async fn is_quiet(&mut self) {
        let next = timeout(Duration::from_millis(100), self.link.frames.next()).await;
        assert!(next.is_err(), "nothing more is said");
    }
}

mod the_number {
    use super::*;

    #[tokio::test]
    async fn it_is_the_same_on_both_and_new_for_each_connection() {
        let scene = Scene::new();
        let mut seen = BTreeSet::new();
        for _ in 0..3 {
            let (phone, laptop) = scene.meet().await;
            until("the numbers", async || {
                phone.number().is_some() && phone.number() == laptop.number()
            })
            .await;
            seen.extend(phone.number());
        }
        assert_eq!(seen.len(), 3);
        // Also between two that are approved.
        let (scene, ..) = Scene::approved().await;
        let (phone, laptop) = scene.meet().await;
        until("the numbers", async || {
            phone.number().is_some() && phone.number() == laptop.number()
        })
        .await;
    }

    #[tokio::test]
    async fn it_is_not_there_before_both_have_shown_their_part() {
        let laptop = Device::new("laptop");
        let (mut raw, side) = Raw::meets(&laptop).await;
        // Nothing is shown to one that has not bound itself.
        let Some(Frame::Hello(hello)) = raw.hears().await.cloned() else {
            panic!("no greeting")
        };
        raw.is_quiet().await;

        raw.greets_well().await;
        let theirs = raw.their_nonce().await;
        let bound = number::commitment(&laptop.key.public, &raw.own, &theirs);
        assert_eq!(hello.check_commitment, bound);
        side.is_at(Stage::WaitingHere).await;
        assert_eq!(side.number(), None);

        raw.reveals(raw.nonce).await;
        until("the number", async || side.number().is_some()).await;
        let expected = number::number((&raw.own, &raw.nonce), (&laptop.key.public, &theirs));
        assert_eq!(side.number().unwrap(), expected);
    }

    #[tokio::test]
    async fn it_is_not_the_same_past_somebody_in_the_middle() {
        let scene = Scene::new();
        // One key for each side, which they can choose at leisure.
        let (to_phone, to_laptop) = (SyncKey::generate().unwrap(), SyncKey::generate().unwrap());
        let mut seen = BTreeSet::new();
        for _ in 0..3 {
            for (device, key) in [(&scene.phone, &to_phone), (&scene.laptop, &to_laptop)] {
                let (mut raw, side) = Raw::meets_with(device, key, HEARTBEAT).await;
                raw.greets_well().await;
                raw.their_nonce().await;
                raw.reveals(raw.nonce).await;
                until("the number", async || side.number().is_some()).await;
                seen.extend(side.number());
            }
        }
        assert_eq!(seen.len(), 6, "the same keys, each time");
    }

    #[tokio::test]
    async fn whatever_is_out_of_turn_or_was_not_agreed_ends_it() {
        let laptop = Device::new("laptop");
        // A part before the greeting.
        let (mut raw, side) = Raw::meets(&laptop).await;
        raw.reveals(raw.nonce).await;
        raw.is_cut_off().await;
        assert_eq!((raw.heard.len(), side.number()), (1, None));

        // One that is not what was bound to, as somebody in the middle would show who now knows the laptop's.
        let (mut raw, side) = Raw::meets(&laptop).await;
        raw.greets_well().await;
        raw.their_nonce().await;
        raw.reveals([1; 32]).await;
        raw.is_cut_off().await;
        assert_eq!(side.number(), None);

        // One that comes twice.
        let (mut raw, side) = Raw::meets(&laptop).await;
        raw.greets_well().await;
        raw.reveals(raw.nonce).await;
        until("the number", async || side.number().is_some()).await;
        raw.reveals(raw.nonce).await;
        raw.is_cut_off().await;

        // A second greeting, with what would fit the laptop's part.
        let (mut raw, _side) = Raw::meets(&laptop).await;
        raw.greets_well().await;
        raw.their_nonce().await;
        raw.greets(number::commitment(&raw.own, &laptop.key.public, &[2; 32]).to_vec())
            .await;
        raw.is_cut_off().await;

        // One that binds to nothing that can be a nonce.
        for length in [0, 31, 33] {
            let (mut raw, _side) = Raw::meets(&laptop).await;
            raw.greets(vec![0; length]).await;
            raw.is_cut_off().await;
            assert_eq!(raw.heard.len(), 1);
        }

        // The laptop's own words sent back, and then its own part.
        let (mut raw, side) = Raw::meets(&laptop).await;
        let Some(Frame::Hello(hello)) = raw.hears().await.cloned() else {
            panic!("no greeting")
        };
        raw.greets(hello.check_commitment).await;
        let theirs = raw.their_nonce().await;
        raw.reveals(theirs).await;
        raw.is_cut_off().await;
        assert_eq!(side.number(), None);
    }

    #[tokio::test]
    async fn when_it_may_not_be_shown_nothing_is_learned_of_the_device() {
        let laptop = Device::new("laptop");
        laptop.reveals.store(false, Relaxed);
        let (mut raw, side) = Raw::meets(&laptop).await;
        raw.greets_well().await;
        raw.is_cut_off().await;
        assert_eq!((raw.heard.len(), side.now().peer), (1, None));
    }

    #[tokio::test]
    async fn it_is_all_that_a_device_that_is_not_approved_gets_whatever_it_asks() {
        let files = Files::new();
        let laptop = Device::new("laptop");
        let store = files.open(1, true).await;
        say(&store, "private", 1).await;
        laptop.has("server", store);
        laptop.fill_vault("private");
        let key = SyncKey::generate().unwrap();
        let (mut raw, side) = Raw::meets_with(&laptop, &key, Duration::from_millis(30)).await;
        raw.greets_well().await;
        raw.reveals(raw.nonce).await;
        raw.says(Frame::Peers(v1::SyncPeers::default())).await;
        raw.says(Frame::Vault(v1::SyncVault { vault: b"x".to_vec() })).await;
        raw.says(Frame::Stores(v1::SyncStores::default())).await;
        let account_id = "server".to_owned();
        let pull = v1::SyncPull {
            request_id: 1,
            account_id,
            after: 0,
        };
        raw.says(Frame::Pull(pull)).await;
        side.0.share_vault();
        side.0.share_peers();
        side.0.compare_again();
        // It goes on hearing that it is refused, so that the connection, and the number the person compares, lasts.
        while raw.heard.len() < 6 {
            raw.hears().await.expect("it goes on");
        }
        assert!(matches!(
            raw.heard[..],
            [
                Frame::Hello(_),
                Frame::Reveal(_),
                Frame::Refused(_),
                Frame::Refused(_),
                Frame::Refused(_),
                Frame::Refused(_)
            ]
        ));
        assert!(side.number().is_some());
        assert!(laptop.learned.lock().is_empty() && laptop.vault_has(&["private"]));

        // Once another device vouches for it, it is let in as it is.
        laptop.approves(&key);
        while !matches!(raw.hears().await, Some(Frame::Stores(_))) {}
        let told = raw
            .heard
            .iter()
            .position(|frame| matches!(frame, Frame::Peers(_)))
            .unwrap();
        assert!(!raw.heard[told..].iter().any(|frame| matches!(frame, Frame::Refused(_))));
    }

    #[tokio::test]
    async fn a_device_that_is_turned_away_can_tell() {
        let laptop = Device::new("laptop");
        for (greets_first, turned_away) in [(false, true), (true, false)] {
            let key = SyncKey::generate().unwrap();
            let (theirs, link) = joined(&laptop.key, &key).await;
            let session = Session::new(&theirs, laptop.clone());
            let raw = Raw::over(link, &key);
            if greets_first {
                raw.greets(vec![0; 32]).await;
            }
            let ends = async {
                a_moment().await;
                drop(raw);
            };
            let (was_turned_away, ()) = tokio::join!(session.run(theirs.frames), ends);
            assert_eq!(was_turned_away, turned_away);
        }
        // Nor does it matter whether it was there for the greeting.
        let key = SyncKey::generate().unwrap();
        let (theirs, link) = joined(&laptop.key, &key).await;
        let session = Session::new(&theirs, laptop.clone());
        theirs.sender.close();
        drop(link);
        assert!(session.run(theirs.frames).await);
        // Not by itself.
        let (theirs, _link) = joined(&laptop.key, &SyncKey::generate().unwrap()).await;
        let session = Session::new(&theirs, laptop.clone());
        let ends = async {
            a_moment().await;
            session.close();
        };
        assert!(!tokio::join!(session.run(theirs.frames), ends).0);
    }
}

mod approved_on_both_sides {
    use super::*;

    #[tokio::test]
    async fn both_end_up_with_what_either_had_and_hear_of_what_is_new() {
        let (scene, phones, laptops) = Scene::approved().await;
        say(&phones, "from phone", 1).await;
        say(&laptops, "from laptop", 2).await;
        let (_phone, _laptop) = scene.meet().await;
        until("both messages", async || {
            (scene.phone.taken(), scene.laptop.taken()) == (1, 1)
        })
        .await;
        say(&phones, "later", 3).await;
        until("what came later", async || scene.laptop.taken() == 2).await;
        let deleted = laptops.run(|session| session.store().delete_message(&group(), "from phone"));
        deleted.await.unwrap();
        until("the deletion", async || said(&phones).await == ["later", "from laptop"]).await;
        assert_eq!(said(&laptops).await, ["later", "from laptop"]);
    }

    #[tokio::test]
    async fn it_settles() {
        let (scene, phones, laptops) = Scene::approved().await;
        say(&phones, "m", 1).await;
        scene.phone.fill_vault("x");
        scene.laptop.fill_vault("y");
        let (phone, laptop) = scene.meet().await;
        until("all of it", async || {
            phone.now().gave_everything && laptop.now().gave_everything
        })
        .await;
        until("the vaults", async || scene.phone.vault_has(&["x", "y"])).await;
        a_moment().await;
        let heads = (phones.head().await.unwrap(), laptops.head().await.unwrap());
        phone.0.share_vault();
        a_moment().await;
        assert_eq!((phones.head().await.unwrap(), laptops.head().await.unwrap()), heads);
        assert_eq!(
            (phone.now().stage, laptop.now().stage),
            (Stage::UpToDate, Stage::UpToDate)
        );
    }

    #[tokio::test]
    async fn many_changes_to_the_devices_at_once_are_told_as_one() {
        let (scene, ..) = Scene::approved().await;
        let (_phone, laptop) = scene.meet().await;
        until("the first list", async || !scene.phone.learned.lock().is_empty()).await;
        a_moment().await;
        scene.phone.learned.lock().clear();
        for _ in 0..20 {
            laptop.0.share_peers();
        }
        a_moment().await;
        assert_eq!(scene.phone.learned.lock().len(), 1);
    }

    #[tokio::test]
    async fn a_server_that_only_one_has_is_left_alone_until_it_turns_up() {
        let (scene, ..) = Scene::approved().await;
        let another = scene.files.open(3, true).await;
        say(&another, "m", 1).await;
        scene.phone.has("another", another);
        let (phone, laptop) = scene.meet().await;
        laptop.is_at(Stage::UpToDate).await;
        until("the phone to hear it is done", async || phone.now().gave_everything).await;
        assert_eq!(scene.laptop.taken(), 0);
        scene.laptop.has("another", scene.files.open(4, false).await);
        laptop.0.compare_again();
        until("its history", async || scene.laptop.taken() == 1).await;
    }

    #[tokio::test]
    async fn a_device_that_keeps_less_takes_less_until_it_keeps_more() {
        let (scene, phones, laptops) = Scene::approved().await;
        say(&phones, "old", 1000).await;
        say(&phones, "new", 5000).await;
        *scene.laptop.keep_since.lock() = Some(3000);
        let (_phone, laptop) = scene.meet().await;
        until("the new one", async || scene.laptop.taken() == 1).await;
        laptop.is_at(Stage::UpToDate).await;
        assert_eq!(said(&laptops).await, ["new"]);

        // The positions are forgotten then, and the connected devices asked again.
        *scene.laptop.keep_since.lock() = None;
        laptops.run(|session| session.store().sync_restart()).await.unwrap();
        laptop.0.compare_again();
        until("the one passed over", async || said(&laptops).await == ["new", "old"]).await;
    }

    #[tokio::test]
    async fn a_store_closed_under_it_does_not_end_the_conversation() {
        let (scene, phones, _) = Scene::approved().await;
        say(&phones, "m", 1).await;
        let (there, gone) = (scene.files.open(3, true).await, scene.files.open(4, true).await);
        say(&there, "m", 1).await;
        gone.close();
        // It comes before the other.
        scene.phone.has("gone", there);
        scene.laptop.has("gone", gone);
        let (phone, laptop) = scene.meet().await;
        until("the other", async || scene.laptop.taken() == 1).await;
        until("the phone to hear it is done", async || phone.now().gave_everything).await;
        assert!(laptop.now().is_admitted);
    }

    fn copy_store(from: &Path, to: &Path) {
        for suffix in ["-wal", "-shm"] {
            let mut file = to.as_os_str().to_owned();
            file.push(suffix);
            let _ = fs::remove_file(file);
        }
        fs::copy(from, to).unwrap();
    }

    #[tokio::test]
    async fn a_store_restored_from_an_older_copy_is_read_from_the_start_and_only_once() {
        let (scene, phones, laptops) = Scene::approved().await;
        say(&phones, "m0", 1).await;
        say(&phones, "m1", 2).await;
        phones.close();
        let (path, backup) = (scene.files.path(1), scene.files.folder.path().join("backup"));
        copy_store(&path, &backup);
        let phones = scene.files.open(1, false).await;
        for n in 2..10 {
            say(&phones, format!("m{n}"), n + 1).await;
        }
        scene.phone.has("server", phones.clone());
        let sides = scene.meet().await;
        until("the first copy", async || scene.laptop.taken() == 10).await;
        drop(sides);
        a_moment().await;

        // The phone goes back to the backup, then says new things under positions the laptop has already read past.
        phones.close();
        copy_store(&backup, &path);
        let phones = scene.files.open(1, false).await;
        for n in 0..3 {
            say(&phones, format!("n{n}"), 100 + n).await;
        }
        scene.phone.has("server", phones.clone());
        let id = phones.id().await.unwrap();
        let position = async || laptops.received(scene.phone.key.public, id.clone()).await.unwrap();
        assert!(position().await > phones.head().await.unwrap());

        let (_phone, _laptop) = scene.meet().await;
        until("what the phone said since", async || scene.laptop.taken() == 13).await;
        until("what the phone lost", async || said(&phones).await.len() == 13).await;
        // The position settles at the phone's head, which still moves while the phone takes in what it lost.
        until("the position to settle", async || {
            position().await == phones.head().await.unwrap()
        })
        .await;
        assert_eq!((said(&laptops).await.len(), said(&phones).await.len()), (13, 13));
    }

    /// The real one, with something done before one of its steps is applied.
    struct Spy {
        inner: CryptoStore,
        applies: AtomicU32,
    }

    #[async_trait]
    impl SyncedStore for Spy {
        async fn id(&self) -> Result<Vec<u8>, CryptoError> {
            self.inner.id().await
        }
        async fn head(&self) -> Result<u64, CryptoError> {
            self.inner.head().await
        }
        async fn received(&self, peer: PeerKey, id: Vec<u8>) -> Result<u64, CryptoError> {
            self.inner.received(peer, id).await
        }
        async fn offer(&self, after: u64, now_ms: i64) -> Result<SyncOffer, CryptoError> {
            self.inner.offer(after, now_ms).await
        }
        async fn want(&self, offer: Vec<u8>, limits: SyncLimits) -> Result<Option<Vec<u8>>, CryptoError> {
            self.inner.want(offer, limits).await
        }
        async fn records(&self, want: Vec<u8>) -> Result<Vec<u8>, CryptoError> {
            self.inner.records(want).await
        }
        async fn apply(
            &self,
            peer: PeerKey,
            offer: Vec<u8>,
            records: Option<Vec<u8>>,
            limits: SyncLimits,
        ) -> Result<SyncApplied, CryptoError> {
            // As accepting a contact's changed key does, under the second step.
            if self.applies.fetch_add(1, Relaxed) == 1 {
                self.inner.run(|session| session.store().sync_restart()).await?;
            }
            self.inner.apply(peer, offer, records, limits).await
        }
    }

    #[tokio::test]
    async fn positions_forgotten_in_the_middle_leave_nothing_out() {
        let (scene, phones, laptops) = Scene::approved().await;
        // More than one step, of 2000 entries each.
        for n in 0..2100 {
            say(&phones, format!("m{n}"), n).await;
        }
        let spy = Spy {
            inner: laptops.clone(),
            applies: AtomicU32::new(0),
        };
        scene.laptop.has("server", spy);
        let (_phone, laptop) = scene.meet().await;
        until("all of it", async || said(&laptops).await.len() == 2100).await;
        laptop.is_at(Stage::UpToDate).await;
        let id = phones.id().await.unwrap();
        let position = laptops.received(scene.phone.key.public, id).await.unwrap();
        assert_eq!(position, phones.head().await.unwrap());
    }

    /// One whose position never settles: every step it takes says that it went back by one and there is more.
    #[derive(Clone, Default)]
    struct Restless(Arc<AtomicU32>);

    #[async_trait]
    impl SyncedStore for Restless {
        async fn id(&self) -> Result<Vec<u8>, CryptoError> {
            Ok(vec![7; 16])
        }
        async fn head(&self) -> Result<u64, CryptoError> {
            Ok(0)
        }
        async fn received(&self, _: PeerKey, _: Vec<u8>) -> Result<u64, CryptoError> {
            Ok(0)
        }
        async fn offer(&self, _: u64, _: i64) -> Result<SyncOffer, CryptoError> {
            Err(CryptoError::Store("not asked for".into()))
        }
        async fn want(&self, _: Vec<u8>, _: SyncLimits) -> Result<Option<Vec<u8>>, CryptoError> {
            Ok(None)
        }
        async fn records(&self, _: Vec<u8>) -> Result<Vec<u8>, CryptoError> {
            Err(CryptoError::Store("not asked for".into()))
        }
        async fn apply(
            &self,
            _: PeerKey,
            _: Vec<u8>,
            _: Option<Vec<u8>>,
            _: SyncLimits,
        ) -> Result<SyncApplied, CryptoError> {
            let applies = self.0.fetch_add(1, Relaxed);
            Ok(SyncApplied {
                received: 1000 - u64::from(applies),
                more: true,
                ..Default::default()
            })
        }
    }

    #[tokio::test]
    async fn one_whose_position_never_moves_is_given_up_after_a_few_tries() {
        let (scene, phones, _) = Scene::approved().await;
        for n in 0..1100 {
            say(&phones, format!("m{n}"), n).await;
        }
        let restless = Restless::default();
        scene.laptop.has("server", restless.clone());
        let (_phone, laptop) = scene.meet().await;
        until("an end of it", async || {
            restless.0.load(Relaxed) > 0 && laptop.now().stage == Stage::UpToDate
        })
        .await;
        a_moment().await;
        let applies = restless.0.load(Relaxed);
        // The first step, each restart, and the one too many. The announcements may have started another round.
        assert!(
            applies.is_multiple_of(2 + RESTARTS as u32) && applies <= 3 * (2 + RESTARTS as u32),
            "{applies}"
        );
        a_moment().await;
        assert_eq!(restless.0.load(Relaxed), applies);
    }

    #[tokio::test]
    async fn it_carries_on_after_the_connection_is_lost() {
        let (scene, phones, laptops) = Scene::approved().await;
        for n in 0..50 {
            say(&phones, format!("m{n}"), n).await;
        }
        let sides = scene.meet().await;
        until("the first ones", async || scene.laptop.taken() == 50).await;
        drop(sides);
        say(&phones, "while apart", 100).await;
        let (_phone, _laptop) = scene.meet().await;
        until("the last one", async || scene.laptop.taken() == 51).await;
        assert_eq!(said(&laptops).await.len(), 51);
    }
}
