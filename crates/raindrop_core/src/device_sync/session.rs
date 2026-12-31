//! One conversation with another of the person's devices (`RaindropProto/raindrop/v1/device_sync.proto`).
//!
//! **Nothing is said to a device that is not approved**, beyond a greeting, its part of the [number](super::number) and
//! that it is refused, and nothing else it says is listened to. Each side decides that for itself, and either may
//! decide later: the first list of devices from one that had refused this device is answered with everything once more,
//! since what was sent before the other side approved this one went unheard.
//!
//! After that each side tells the other what it has, and takes what it lacks by itself: the devices the person
//! approved, the vault, then each server's store, one step at a time. Whatever changes later is announced soon.

use std::{
    collections::{BTreeMap, HashMap},
    sync::{
        Arc,
        atomic::{AtomicBool, AtomicU32, Ordering::Relaxed},
    },
    time::Duration,
};

use async_trait::async_trait;
use parking_lot::Mutex;
use prost::Message;
use raindrop_crypto::{
    error::CryptoError,
    sync::{SyncApplied, SyncLimits, SyncOffer},
};
use raindrop_proto::v1::{self, device_sync_frame::Frame};
use tokio::{
    sync::{Notify, oneshot, watch},
    time::{Instant, MissedTickBehavior, interval, interval_at, sleep, timeout},
};

use super::{
    link::{Closed, Frames, Link, Sender},
    number::{self, Commitment, Nonce},
    peers::PeerKey,
};
use crate::{random, storage::CryptoStore};

const VERSION: u32 = 1;

/// How soon what changed is announced.
const ANNOUNCE: Duration = Duration::from_secs(2);
/// With nothing new to say, something is said this often all the same, and a connection that nothing is heard over for
/// long is given up: a device that leaves the network does not say so. One that is not approved hears that again, or
/// the number would change while the person compares it.
const HEARTBEAT: Duration = Duration::from_secs(30);
const SILENCE: Duration = Duration::from_secs(100);
/// How long the other device has for an answer.
const ANSWERING: Duration = Duration::from_secs(60);
/// How many times a step may find the positions forgotten under it before a store is given up until the next
/// announcement.
const RESTARTS: usize = 3;

/// One server's store, as another of the person's devices compares itself with it. The bytes are RaindropCrypto's own.
///
/// The one that wants to learn something drives: an offer there, what it wants here, the records there, and here they
/// are applied. A step that is cut short changed nothing.
#[async_trait]
pub trait SyncedStore: Send + Sync {
    /// Random, made with the store: what a position in its log belongs to.
    async fn id(&self) -> Result<Vec<u8>, CryptoError>;
    /// The newest position in its log.
    async fn head(&self) -> Result<u64, CryptoError>;
    /// How far this one has read the log that the device with the key `peer` showed as that of the store `id`. The id
    /// is only the other device's word, so the position is kept by key.
    async fn received(&self, peer: PeerKey, id: Vec<u8>) -> Result<u64, CryptoError>;
    async fn offer(&self, after: u64, now_ms: i64) -> Result<SyncOffer, CryptoError>;
    async fn want(&self, offer: Vec<u8>, limits: SyncLimits) -> Result<Option<Vec<u8>>, CryptoError>;
    async fn records(&self, want: Vec<u8>) -> Result<Vec<u8>, CryptoError>;
    async fn apply(
        &self,
        peer: PeerKey,
        offer: Vec<u8>,
        records: Option<Vec<u8>>,
        limits: SyncLimits,
    ) -> Result<SyncApplied, CryptoError>;
}

#[async_trait]
impl SyncedStore for CryptoStore {
    async fn id(&self) -> Result<Vec<u8>, CryptoError> {
        self.run(|session| session.store().sync_store_id()).await
    }

    async fn head(&self) -> Result<u64, CryptoError> {
        self.run(|session| session.store().sync_head()).await
    }

    async fn received(&self, peer: PeerKey, id: Vec<u8>) -> Result<u64, CryptoError> {
        self.run(move |session| session.sync_received(&peer, &id)).await
    }

    async fn offer(&self, after: u64, now_ms: i64) -> Result<SyncOffer, CryptoError> {
        self.run(move |session| session.sync_offer(after, now_ms)).await
    }

    async fn want(&self, offer: Vec<u8>, limits: SyncLimits) -> Result<Option<Vec<u8>>, CryptoError> {
        self.run(move |session| session.store().sync_want(&offer, limits)).await
    }

    async fn records(&self, want: Vec<u8>) -> Result<Vec<u8>, CryptoError> {
        self.run(move |session| session.store().sync_records(&want)).await
    }

    async fn apply(
        &self,
        peer: PeerKey,
        offer: Vec<u8>,
        records: Option<Vec<u8>>,
        limits: SyncLimits,
    ) -> Result<SyncApplied, CryptoError> {
        self.run(move |session| session.sync_apply(&peer, &offer, records.as_deref(), limits))
            .await
    }
}

/// By account id.
pub type Stores = BTreeMap<String, Arc<dyn SyncedStore>>;

/// What a conversation needs of this device: who it syncs with, its vault and its stores. Any of it may say that the
/// connection is [`Closed`]: this device is no longer the one the other was talking to.
#[async_trait]
pub trait Host: Send + Sync {
    /// What this device proved itself by.
    fn own_key(&self) -> PeerKey;

    /// What this device says of itself, with the ticket for the other one when it has one.
    fn hello(&self, peer: &PeerKey) -> Result<v1::SyncHello, Closed>;

    /// Whether this device may show its part of the number to the other one now. When not, the conversation ends
    /// without showing it.
    fn may_reveal(&self, peer: &PeerKey) -> Result<bool, Closed>;

    /// Whether the other device is approved: already, or by the ticket it shows.
    async fn admit(&self, peer: &PeerKey, hello: &v1::SyncHello) -> Result<bool, Closed>;

    fn peers(&self) -> Result<v1::SyncPeers, Closed>;

    /// Takes in what the device with the key `peer`, which the connection proved, says of the person's other devices.
    async fn learn(&self, peer: &PeerKey, told: v1::SyncPeers) -> Result<(), Closed>;

    async fn vault(&self) -> Result<Vec<u8>, Closed>;

    /// Takes the other device's vault on. Returns whether this device's says more than it does.
    async fn take_vault(&self, vault: Vec<u8>) -> Result<bool, Closed>;

    async fn stores(&self) -> Result<Stores, Closed>;

    fn limits(&self) -> Result<SyncLimits, Closed>;

    /// A step changed the store of `account`.
    fn applied(&self, peer: &PeerKey, account: &str, applied: &SyncApplied);
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Stage {
    /// The connection is up; nobody has said who they are yet.
    #[default]
    Greeting,
    /// The other device is not approved here.
    WaitingHere,
    /// It is approved here, and this one is not approved there.
    WaitingThere,
    /// Taking in what the other device has.
    Copying,
    /// Both hold the same.
    UpToDate,
}

/// Where a conversation has got to.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Standing {
    pub stage: Stage,
    /// The other device's install id and name, once it has introduced itself.
    pub peer: Option<(String, String)>,
    /// What the person compares before they approve the other device. `None` until both sides have shown their part.
    pub check_number: Option<String>,
    pub is_admitted: bool,
    /// How much of what the other device has was looked at, over every server, and how much there is: entries in logs,
    /// not messages.
    pub done: u64,
    pub total: u64,
    /// The same seen from its side.
    pub given: u64,
    pub to_give: u64,
    /// Whether the other device says that it has taken in all there is here.
    pub gave_everything: bool,
}

pub struct Session {
    pub peer_key: PeerKey,
    pub is_dialled: bool,
    host: Arc<dyn Host>,
    sender: Sender,
    announce_every: Duration,
    heartbeat: Duration,
    standing: watch::Sender<Standing>,
    shared: Mutex<Shared>,
    /// What this device wants to say or do, as soon as it gets to it.
    wants: Mutex<Wants>,
    wanted: Notify,
    pull: Notify,
    is_over: AtomicBool,
    requests: AtomicU32,
    /// For the answers to them.
    asked: Mutex<HashMap<u32, oneshot::Sender<Option<Vec<u8>>>>>,
}

#[derive(Default)]
struct Shared {
    refused_there: bool,
    /// What the other device has, by account id.
    theirs: BTreeMap<String, v1::SyncStore>,
    /// How far the other device has read each store here, and how far each goes.
    given: BTreeMap<String, (u64, u64)>,
    /// Whether this device has taken in all there is there.
    is_caught_up: bool,
    is_pulling: bool,
    pull_again: bool,
}

/// However often something changes while the other device is slow to read, it is told once.
#[derive(Clone, Copy, Default)]
struct Wants {
    everything: bool,
    vault: bool,
    peers: bool,
    stores: bool,
    /// Whether all is taken in changed.
    progress: bool,
}

/// Why a conversation ends.
#[derive(Debug, thiserror::Error)]
enum End {
    #[error(transparent)]
    Closed(#[from] Closed),
    #[error("nothing was heard for long")]
    Silent,
    #[error("the other device speaks version {0}")]
    AnotherVersion(u32),
    #[error("the other device does not keep to what was agreed: {0}")]
    Odd(&'static str),
}

/// What only the one that listens knows.
struct Listening {
    nonce: Nonce,
    /// What the other side bound itself to before it was told this side's nonce.
    commitment: Option<Commitment>,
    hello: v1::SyncHello,
    is_refused_here: bool,
    sent_vault: Vec<u8>,
    /// The heads the other device was last told of, by account id. Nothing is announced before it was told everything.
    announced: Option<BTreeMap<String, u64>>,
    said_caught_up: bool,
    spoke_at: Instant,
}

impl Session {
    /// It begins with [`run`](Self::run).
    pub fn new(link: &Link, host: Arc<dyn Host>) -> Self {
        Self {
            peer_key: link.peer_key,
            is_dialled: link.is_dialled,
            host,
            sender: link.sender.clone(),
            announce_every: ANNOUNCE,
            heartbeat: HEARTBEAT,
            standing: watch::Sender::default(),
            shared: Mutex::default(),
            wants: Mutex::default(),
            wanted: Notify::new(),
            pull: Notify::new(),
            is_over: AtomicBool::new(false),
            requests: AtomicU32::new(0),
            asked: Mutex::default(),
        }
    }

    pub fn standing(&self) -> watch::Receiver<Standing> {
        self.standing.subscribe()
    }

    /// Goes on until the connection ends. Returns whether the other device ended it without a word, after it had proved
    /// its key and been greeted. That is what a device does to a key that was removed for good, and all it lets that
    /// one know; a connection that breaks early looks the same, so once says little.
    pub async fn run(&self, frames: Frames) -> bool {
        let mut listening = Listening {
            nonce: random::bytes(),
            commitment: None,
            hello: v1::SyncHello::default(),
            is_refused_here: false,
            sent_vault: Vec::new(),
            announced: None,
            said_caught_up: false,
            spoke_at: Instant::now(),
        };
        let greeting = self.greeting(&listening.nonce);
        // Whether it goes out makes no difference: the other device may have hung up before.
        let greets = greeting.is_ok();
        let ended = match self.greet(greeting).await {
            Err(closed) => closed.into(),
            Ok(()) => tokio::select! {
                ended = self.listen(frames, &mut listening) => ended,
                ended = self.keep_pulling() => ended,
            },
        };
        let was_turned_away =
            greets && listening.commitment.is_none() && matches!(ended, End::Closed(_)) && !self.is_over();
        if !matches!(ended, End::Closed(_)) {
            log::info!("device sync: {ended}");
        }
        self.close();
        was_turned_away
    }

    /// Ends it. Nothing the other device said before is listened to any more.
    pub fn close(&self) {
        self.is_over.store(true, Relaxed);
        self.sender.close();
        self.asked.lock().clear();
    }

    fn is_over(&self) -> bool {
        self.is_over.load(Relaxed)
    }

    /// The person approved the other device while it was connected.
    pub fn approve(&self) {
        if self.admit() {
            self.want(|wants| wants.everything = true);
        }
    }

    /// This device's vault may have changed.
    pub fn share_vault(&self) {
        self.want(|wants| wants.vault = true);
    }

    /// The devices approved here changed.
    pub fn share_peers(&self) {
        self.want(|wants| wants.peers = true);
    }

    /// This device now has servers, or takes messages, it did not before.
    pub fn compare_again(&self) {
        self.want(|wants| wants.stores = true);
    }

    fn want(&self, what: impl FnOnce(&mut Wants)) {
        what(&mut self.wants.lock());
        self.wanted.notify_one();
    }

    /// Returns whether it was not admitted before.
    fn admit(&self) -> bool {
        self.standing
            .send_if_modified(|standing| !std::mem::replace(&mut standing.is_admitted, true))
    }

    fn is_admitted(&self) -> bool {
        self.standing.borrow().is_admitted
    }

    async fn send(&self, frame: Frame) -> Result<(), Closed> {
        if self.is_over() {
            return Err(Closed);
        }
        let frame = v1::DeviceSyncFrame { frame: Some(frame) };
        self.sender.send(&frame.encode_to_vec()).await
    }

    /// Changes what is shown, and works the stage out anew.
    fn show(&self, change: impl FnOnce(&mut Standing)) {
        let shared = self.shared.lock();
        self.standing.send_if_modified(|standing| {
            let before = standing.clone();
            change(standing);
            standing.stage = if !standing.is_admitted {
                match standing.peer {
                    None => Stage::Greeting,
                    Some(_) => Stage::WaitingHere,
                }
            } else if shared.refused_there {
                Stage::WaitingThere
            } else if !shared.is_caught_up || shared.is_pulling && standing.total > 0 {
                Stage::Copying
            } else {
                Stage::UpToDate
            };
            *standing != before
        });
    }

    fn greeting(&self, nonce: &Nonce) -> Result<v1::SyncHello, Closed> {
        let mut hello = self.host.hello(&self.peer_key)?;
        hello.version = VERSION;
        hello.check_commitment = number::commitment(&self.host.own_key(), &self.peer_key, nonce).to_vec();
        Ok(hello)
    }

    async fn greet(&self, greeting: Result<v1::SyncHello, Closed>) -> Result<(), Closed> {
        self.send(Frame::Hello(greeting?)).await
    }

    // What the other device says.

    async fn listen(&self, mut frames: Frames, listening: &mut Listening) -> End {
        let mut announcing = interval(self.announce_every);
        let mut refusing = interval_at(Instant::now() + self.heartbeat, self.heartbeat);
        announcing.set_missed_tick_behavior(MissedTickBehavior::Delay);
        refusing.set_missed_tick_behavior(MissedTickBehavior::Delay);
        let mut silence = std::pin::pin!(sleep(SILENCE));
        loop {
            let done = tokio::select! {
                frame = frames.next() => match frame {
                    None => return Closed.into(),
                    Some(frame) => {
                        silence.as_mut().reset(Instant::now() + SILENCE);
                        self.take(&frame, listening).await
                    }
                },
                () = &mut silence => return End::Silent,
                () = self.wanted.notified() => self.do_wanted(listening).await,
                _ = announcing.tick(), if listening.announced.is_some() => self.announce(listening, false).await,
                _ = refusing.tick(), if listening.is_refused_here && !self.is_admitted() => self.decide(listening).await,
            };
            if let Err(end) = done {
                return end;
            }
            if self.is_over() {
                return Closed.into();
            }
        }
    }

    async fn do_wanted(&self, listening: &mut Listening) -> Result<(), End> {
        // One that has not said who it is yet is told everything once it does.
        if !self.is_admitted() || listening.commitment.is_none() {
            return Ok(());
        }
        let wants = std::mem::take(&mut *self.wants.lock());
        if wants.everything {
            return self.tell_everything(listening).await;
        }
        if wants.peers {
            self.send(Frame::Peers(self.host.peers()?)).await?;
        }
        if wants.vault {
            self.tell_vault(listening).await?;
        }
        if (wants.stores || wants.progress) && listening.announced.is_some() {
            self.announce(listening, false).await?;
        }
        if wants.stores {
            self.start_pulling();
        }
        Ok(())
    }

    async fn take(&self, bytes: &[u8], listening: &mut Listening) -> Result<(), End> {
        let frame = v1::DeviceSyncFrame::decode(bytes).map_err(|_| End::Odd("a frame that is not one"))?;
        // From a newer version, when it has none.
        let Some(frame) = frame.frame else {
            return Ok(());
        };
        match frame {
            Frame::Hello(hello) => return self.greeted(hello, listening).await,
            Frame::Reveal(reveal) => return self.revealed(&reveal.nonce, listening),
            Frame::Refused(_) => {
                self.shared.lock().refused_there = true;
                self.show(|_| {});
            }
            _ if !self.is_admitted() => {}
            Frame::Peers(told) => {
                // It approved this device since: what it was told before went unheard.
                let again = std::mem::take(&mut self.shared.lock().refused_there);
                self.host.learn(&self.peer_key, told).await?;
                if again {
                    self.tell_everything(listening).await?;
                }
            }
            Frame::Vault(vault) => {
                if self.host.take_vault(vault.vault).await? {
                    self.tell_vault(listening).await?;
                }
            }
            Frame::Stores(stores) => {
                let theirs = stores.stores.into_iter().map(|store| (store.account_id.clone(), store));
                self.shared.lock().theirs = theirs.collect();
                self.show(|standing| standing.gave_everything = stores.caught_up);
                self.start_pulling();
            }
            Frame::Pull(pull) => self.answer_pull(pull).await?,
            Frame::Want(want) => self.answer_want(want).await?,
            Frame::Offer(offer) => self.answered(offer.request_id, offer.offer),
            Frame::Records(records) => self.answered(records.request_id, records.records),
        }
        Ok(())
    }

    async fn greeted(&self, hello: v1::SyncHello, listening: &mut Listening) -> Result<(), End> {
        // With another commitment it could choose again, knowing this side's part.
        if listening.commitment.is_some() {
            return Err(End::Odd("a second greeting"));
        }
        if hello.version != VERSION {
            return Err(End::AnotherVersion(hello.version));
        }
        let commitment = hello.check_commitment.as_slice().try_into();
        let commitment = commitment.map_err(|_| End::Odd("a greeting without a commitment"))?;
        // Before it is shown anything of this device, or this one anything of it.
        if !self.host.may_reveal(&self.peer_key)? {
            self.close();
            return Err(Closed.into());
        }
        listening.commitment = Some(commitment);
        self.show(|standing| standing.peer = Some((hello.install_id.clone(), hello.device_name.clone())));
        listening.hello = hello;
        // Not before: the other side is bound to its own part from here on.
        let nonce = listening.nonce.to_vec();
        self.send(Frame::Reveal(v1::SyncReveal { nonce })).await?;
        if self.is_admitted() {
            self.tell_everything(listening).await
        } else {
            self.decide(listening).await
        }
    }

    /// The other side's part in the number, which has to be the one it bound itself to.
    fn revealed(&self, nonce: &[u8], listening: &Listening) -> Result<(), End> {
        let own_key = self.host.own_key();
        let is_new = self.standing.borrow().check_number.is_none();
        let Some(commitment) = listening.commitment.filter(|_| is_new) else {
            return Err(End::Odd("a nonce out of turn"));
        };
        let nonce: Nonce = nonce.try_into().map_err(|_| End::Odd("a nonce that is none"))?;
        if commitment != number::commitment(&self.peer_key, &own_key, &nonce) {
            return Err(End::Odd("a nonce it did not commit to"));
        }
        let number = number::number((&own_key, &listening.nonce), (&self.peer_key, &nonce));
        self.show(|standing| standing.check_number = Some(number));
        Ok(())
    }

    /// Lets the other device in if it is approved here, and refuses it if not. That is looked up again for as long as
    /// it is refused, since one of the person's other devices may vouch for it meanwhile.
    async fn decide(&self, listening: &mut Listening) -> Result<(), End> {
        if self.host.admit(&self.peer_key, &listening.hello).await? {
            self.admit();
            return self.tell_everything(listening).await;
        }
        // By the person, meanwhile: it is told everything in a moment.
        if self.is_admitted() {
            return Ok(());
        }
        listening.is_refused_here = true;
        self.show(|_| {});
        Ok(self.send(Frame::Refused(v1::SyncRefused {})).await?)
    }

    async fn tell_everything(&self, listening: &mut Listening) -> Result<(), End> {
        *self.wants.lock() = Wants::default();
        self.send(Frame::Peers(self.host.peers()?)).await?;
        listening.sent_vault.clear();
        self.tell_vault(listening).await?;
        listening.announced = Some(BTreeMap::new());
        {
            let mut shared = self.shared.lock();
            shared.given.clear();
            shared.is_caught_up = false;
        }
        self.show(|standing| standing.gave_everything = false);
        self.announce(listening, true).await
    }

    async fn tell_vault(&self, listening: &mut Listening) -> Result<(), End> {
        let vault = self.host.vault().await?;
        if vault != listening.sent_vault {
            listening.sent_vault.clone_from(&vault);
            self.send(Frame::Vault(v1::SyncVault { vault })).await?;
        }
        Ok(())
    }

    /// Says what this device has, when there is something new.
    async fn announce(&self, listening: &mut Listening, always: bool) -> Result<(), End> {
        let caught_up = self.shared.lock().is_caught_up;
        let mut is_news = always || caught_up != listening.said_caught_up;
        let mut stores = Vec::new();
        for (account_id, store) in self.host.stores().await? {
            let read = async { Ok::<_, CryptoError>((store.id().await?, store.head().await?)) };
            match read.await {
                Ok((store_id, head)) => {
                    let announced = listening.announced.get_or_insert_default();
                    is_news |= announced.insert(account_id.clone(), head) != Some(head);
                    stores.push(v1::SyncStore {
                        account_id,
                        store_id,
                        head: head.try_into().unwrap_or(i64::MAX),
                    });
                }
                // Closed: its server is being removed.
                Err(error) => log::info!("device sync: {account_id}: {error}"),
            }
        }
        if is_news || listening.spoke_at.elapsed() >= self.heartbeat {
            listening.spoke_at = Instant::now();
            listening.said_caught_up = caught_up;
            self.send(Frame::Stores(v1::SyncStores { stores, caught_up })).await?;
        }
        Ok(())
    }

    // What it asks for. A store that is not there, or cannot answer, leaves the answer empty.

    async fn answer_pull(&self, pull: v1::SyncPull) -> Result<(), End> {
        let after = u64::try_from(pull.after).unwrap_or(0);
        let now_ms = self.host.limits()?.now_unix_ms;
        let mut answer = v1::SyncOffer {
            request_id: pull.request_id,
            offer: None,
        };
        if let Some(store) = self.host.stores().await?.remove(&pull.account_id) {
            let read = async { Ok::<_, CryptoError>((store.offer(after, now_ms).await?, store.head().await?)) };
            match read.await {
                Ok((offer, head)) => {
                    answer.offer = Some(offer.bytes);
                    // Asked for the last of it: taken as given.
                    let at = if offer.more { after } else { head };
                    let (given, to_give) = {
                        let given = &mut self.shared.lock().given;
                        given.insert(pull.account_id, (at, head));
                        let sum = |of: fn(&(u64, u64)) -> u64| given.values().map(of).fold(0, u64::saturating_add);
                        (sum(|store| store.0), sum(|store| store.1))
                    };
                    self.show(|standing| (standing.given, standing.to_give) = (given, to_give));
                }
                Err(error) => log::info!("device sync: {}: {error}", pull.account_id),
            }
        }
        Ok(self.send(Frame::Offer(answer)).await?)
    }

    async fn answer_want(&self, want: v1::SyncWant) -> Result<(), End> {
        let mut answer = v1::SyncRecords {
            request_id: want.request_id,
            records: None,
        };
        if let Some(store) = self.host.stores().await?.remove(&want.account_id) {
            match store.records(want.want).await {
                Ok(records) => answer.records = Some(records),
                Err(error) => log::info!("device sync: {}: {error}", want.account_id),
            }
        }
        Ok(self.send(Frame::Records(answer)).await?)
    }

    // What this device asks for.

    fn start_pulling(&self) {
        self.shared.lock().pull_again = true;
        self.pull.notify_one();
    }

    /// Takes in whatever the other device has that this one has not looked at, each time there may be something.
    async fn keep_pulling(&self) -> End {
        loop {
            self.pull.notified().await;
            while std::mem::take(&mut self.shared.lock().pull_again) {
                if let Err(closed) = self.pull_all().await {
                    return closed.into();
                }
            }
            {
                let mut shared = self.shared.lock();
                shared.is_pulling = false;
                shared.is_caught_up = true;
            }
            self.show(|standing| (standing.done, standing.total) = (0, 0));
            self.want(|wants| wants.progress = true);
        }
    }

    async fn pull_all(&self) -> Result<(), Closed> {
        let stores = self.host.stores().await?;
        let theirs = self.shared.lock().theirs.clone();
        let (mut total, mut from) = (0_u64, Vec::new());
        for (account, theirs) in &theirs {
            let Some(store) = stores.get(account) else {
                continue;
            };
            match store.received(self.peer_key, theirs.store_id.clone()).await {
                Ok(at) => {
                    let head = head_of(theirs);
                    // One below the position is a store that went back to an older copy: it is read in full.
                    total += if head < at { head } else { head - at };
                    from.push((account.clone(), store.clone(), at));
                }
                Err(error) => log::info!("device sync: {account}: {error}"),
            }
        }
        self.shared.lock().is_pulling = true;
        self.show(|standing| (standing.done, standing.total) = (0, total));
        for (account, store, at) in from {
            let theirs = self.shared.lock().theirs.get(&account).cloned();
            let Some(theirs) = theirs else {
                break;
            };
            // One that was closed under this (its server was removed), or that would not take what came, does not keep
            // the others from going on. The next announcement tries it again.
            match self.pull_store(&theirs, store.as_ref(), at).await {
                Ok(()) => {}
                Err(PullError::Closed(closed)) => return Err(closed),
                Err(PullError::Store(error)) => log::info!("device sync: {account}: {error}"),
            }
        }
        Ok(())
    }

    async fn pull_store(&self, theirs: &v1::SyncStore, store: &dyn SyncedStore, from: u64) -> Result<(), PullError> {
        let head = head_of(theirs);
        let account_id = &theirs.account_id;
        // A head below the position means that the other store went back to an older copy and gives positions out
        // again: it is read from the start. That step is taken even when the head is 0, so that the position settles
        // at the head and this is not done again at the next announcement.
        let mut is_fresh = head < from;
        let mut at = if is_fresh { 0 } else { from };
        let mut restarts = 0;
        while head > at || is_fresh {
            is_fresh = false;
            let pull = |request_id| {
                Frame::Pull(v1::SyncPull {
                    request_id,
                    account_id: account_id.clone(),
                    after: at.try_into().unwrap_or(i64::MAX),
                })
            };
            let Some(offer) = self.ask(pull).await? else {
                return Ok(());
            };
            let mut records = None;
            if let Some(want) = store.want(offer.clone(), self.host.limits()?).await? {
                let wanting = |request_id| {
                    Frame::Want(v1::SyncWant {
                        request_id,
                        account_id: account_id.clone(),
                        want,
                    })
                };
                records = self.ask(wanting).await?;
                if records.is_none() {
                    return Ok(());
                }
            }
            let limits = self.host.limits()?;
            let applied = store.apply(self.peer_key, offer, records, limits).await?;
            // Progress only goes forward, whatever the position did.
            let step = applied.received.saturating_sub(at);
            self.show(|standing| {
                standing.done += step;
                standing.total = standing.total.max(standing.done);
            });
            if applied.messages > 0 || applied.forgotten > 0 || applied.people > 0 {
                self.host.applied(&self.peer_key, account_id, &applied);
            }
            // A step that gets nowhere would be taken for ever.
            if applied.received == at || !applied.more {
                return Ok(());
            }
            if applied.received < at {
                // The positions were forgotten while the step was under way (it was applied all the same): go on from
                // what is kept, but only a few times, so that an odd device cannot keep this going.
                restarts += 1;
                if restarts > RESTARTS {
                    return Ok(());
                }
            }
            at = applied.received;
        }
        Ok(())
    }

    async fn ask(&self, request: impl FnOnce(u32) -> Frame) -> Result<Option<Vec<u8>>, Closed> {
        let id = self.requests.fetch_add(1, Relaxed) + 1;
        let (asked, answer) = oneshot::channel();
        self.asked.lock().insert(id, asked);
        self.send(request(id)).await?;
        match timeout(ANSWERING, answer).await {
            Ok(answer) => answer.map_err(|_| Closed),
            Err(_) => Err(Closed),
        }
    }

    fn answered(&self, id: u32, answer: Option<Vec<u8>>) {
        if let Some(asked) = self.asked.lock().remove(&id) {
            let _ = asked.send(answer);
        }
    }
}

#[derive(Debug, thiserror::Error)]
enum PullError {
    #[error(transparent)]
    Closed(#[from] Closed),
    #[error(transparent)]
    Store(#[from] CryptoError),
}

fn head_of(store: &v1::SyncStore) -> u64 {
    store.head.try_into().unwrap_or(0)
}

#[cfg(test)]
#[path = "session_tests.rs"]
pub(super) mod tests;
