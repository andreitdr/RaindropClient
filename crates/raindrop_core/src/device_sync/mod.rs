//! Keeping the person's own devices the same: each gets the others' message history, servers and settings by talking to
//! them directly, over the network they share. No server or anybody else is involved, and no server sees any of it. How
//! is in `RaindropCrypto/docs/device-sync.md`.
//!
//! This device is on the network only while there is a reason to be: the app is unlocked, in front on a phone (which
//! stops an app that is not), and there is a device to sync with or one being looked for. So the system's question about
//! the local network comes when the person pairs a device, not when they first open the app.
//!
//! Two devices find and connect to each other at once, so there may be two connections for a moment. Both keep the one
//! made by the device whose key sorts first, if it is there; a firewall that lets nothing in on one side leaves the
//! other, which is as good.

pub mod address;
pub mod finding;
pub mod link;
mod meeting;
pub mod number;
pub mod peers;
pub mod session;

use std::{
    collections::{BTreeMap, BTreeSet},
    pin::pin,
    sync::{Arc, Weak},
    time::Duration,
};

use futures_util::FutureExt;
use parking_lot::Mutex;
use raindrop_crypto::root::RootSecret;
use serde::{Deserialize, Serialize};
use tokio::{
    sync::{Notify, broadcast, watch},
    time::{Instant, sleep, sleep_until},
};

use self::{
    address::Address,
    finding::{Announcement, Dialling, Discovery, Found, FoundPeer, Heard, INVITATION, Rate},
    link::{Link, LinkError, Listener},
    meeting::Meeting,
    peers::{PeerKey, SyncKey, SyncPeer, SyncPeers, Ticket, TicketSecret, Told},
    session::{Session, Stage, Standing},
};
use crate::{
    identity::{IdentityKeeper, Secret, root_id},
    servers::{ServerList, VaultKeeper, sign_in::SignInError},
    settings::Settings,
    storage::{Key, Preferences, StoreError, blocking},
    tasks::Tasks,
    time::now_ms,
};

/// How often what was found is looked at again.
const TICK: Duration = Duration::from_secs(5);
const DAY_MS: i64 = 24 * 60 * 60 * 1000;

/// How many devices that are not approved may be connected.
const MOST_STRANGERS: usize = 4;
/// How long the number of a connection that the other of the two would replace is held back, so that it does not change
/// under the person's eyes.
const OTHER_COMES_WITHIN: Duration = Duration::from_secs(2);
/// How many times in a row an approved device ends the connection without a word before this one says that it was
/// removed there.
const TURNED_AWAY_AFTER: u32 = 3;
/// How many numbers are shown to devices that are not approved, over all of them together, and in what time.
///
/// Somebody in the middle sees this side's part and can drop the connection to try again with another, thousands of
/// times a second, until the first digits agree by luck, which counts for a person who compares only those. It is in
/// total and not for each key or address, as both are free to change with every try.
const MOST_REVEALS: (usize, Duration) = (10, Duration::from_secs(60));
/// How soon the vault is passed on once it changed.
const SHARE_VAULT_AFTER: Duration = Duration::from_millis(500);
/// How soon what came from another device shows where it belongs. Not at every step: a long history comes in many.
const TELL_AFTER: Duration = Duration::from_secs(1);

/// When each device was last level with this one, by the install id it was approved under.
const LAST_SYNCED: Key<BTreeMap<String, i64>> = Key::new("device_sync.last");

type Result<T> = std::result::Result<T, SignInError>;

/// How a device being paired gets the person's message history, and stays in step afterwards: straight from the device
/// that paired it, over the network they share. It travels sealed, in the pairing payload.
#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Invitation {
    /// The device that paired it, for the new one to approve.
    pub from: SyncPeer,
    /// What the new device shows it, so that it is approved there in turn.
    #[serde(with = "peers::as_secret")]
    pub ticket: TicketSecret,
    /// Where it was listening just now. Later the two find each other.
    pub addresses: Vec<String>,
    pub port: u16,
    /// The person's other devices that are approved already.
    pub peers: Vec<SyncPeer>,
}

/// Another device of the person's while it is connected.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Connected {
    /// What the connection proved it by.
    pub key: PeerKey,
    /// What it says that it is.
    pub install_id: String,
    pub device_name: String,
    pub stage: Stage,
    /// What the person compares before they approve it: of this connection only, and `None` until it can be relied on.
    pub check_number: Option<String>,
    /// How much of what it has was looked at, and how much there is.
    pub done: u64,
    pub total: u64,
    /// Messages taken from it since the app started.
    pub messages: usize,
    /// The same from its side.
    pub given: u64,
    pub to_give: u64,
    pub gave_everything: bool,
}

/// How things stand with the person's other devices.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct SyncStatus {
    /// Whether this device is on the network for the others to find.
    pub is_looking: bool,
    /// Whether the system would not let it look: it has nothing to look with, or the person said no.
    pub is_unavailable: bool,
    /// The devices it syncs with, by install id.
    pub approved: BTreeMap<String, SyncPeer>,
    /// The install ids that were removed, here, by an approved device or in the vault. They stay when the device is
    /// approved again.
    pub removed: BTreeSet<String>,
    /// The devices connected right now, approved or not, by the key each proved and never by the install id it says it
    /// has: any device that holds the root can say it is the person's laptop.
    pub connected: BTreeMap<PeerKey, Connected>,
    /// Approved devices that keep ending the connection without a word.
    pub turned_away_by: BTreeSet<PeerKey>,
    /// When each was last level with this one, by the install id it was approved under.
    pub last_synced: BTreeMap<String, i64>,
    /// The device this one was just paired by and is getting its history from, until it has it or the person looked
    /// away.
    pub arriving: Option<String>,
}

impl SyncStatus {
    /// The connection of the approved device with this id, by the key it was approved with, whatever else says that it
    /// is that device.
    pub fn connection_of(&self, install_id: &str) -> Option<&Connected> {
        self.connected.get(&self.approved.get(install_id)?.key)
    }

    /// The connections that are not approved and say that they are this device: what a person approving it has to
    /// choose from, and watch.
    pub fn connected_as<'a>(&'a self, install_id: &'a str) -> impl Iterator<Item = &'a Connected> {
        let is_approved = |key: &PeerKey| self.approved.values().any(|peer| peer.key == *key);
        let connected = self.connected.values();
        connected.filter(move |device| device.install_id == install_id && !is_approved(&device.key))
    }

    /// Whether the approved device with this id no longer lets this one in: this one was removed there, or on another
    /// device that it heard it from. Nobody tells a removed device so.
    pub fn is_turned_away_by(&self, install_id: &str) -> bool {
        let peer = self.approved.get(install_id);
        peer.is_some_and(|peer| self.turned_away_by.contains(&peer.key))
    }
}

/// What came from another device.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Arrival {
    /// By server id, the channels whose messages changed.
    pub channels: BTreeMap<String, BTreeSet<String>>,
    /// The servers where the keys to somebody's profile came.
    pub people: BTreeSet<String>,
}

/// Looks for the person's other devices and talks to each one found.
pub struct DeviceSync {
    me: Weak<Self>,
    identity: Arc<IdentityKeeper>,
    vault: Arc<VaultKeeper>,
    list: Arc<ServerList>,
    settings: Settings,
    preferences: Arc<Preferences>,
    discovery: Arc<dyn Discovery>,
    state: Mutex<State>,
    status: watch::Sender<SyncStatus>,
    arrivals: broadcast::Sender<Arrival>,
    /// Going on the network and off it take turns.
    turn: tokio::sync::Mutex<()>,
    /// What is written last is what there is.
    saving: tokio::sync::Mutex<()>,
    /// Whether to be on the network may have another answer now.
    reconsider: Notify,
    tasks: Tasks,
}

#[derive(Default)]
struct State {
    /// The person this list is of, and the list. There is never one without the other.
    who: Option<(Secret, SyncPeers)>,
    is_unlocked: bool,
    /// A phone's app that is not in front.
    is_away: bool,
    /// How much is running that this device stays off the network for, and how many screens are looking for a device.
    off: usize,
    searching: usize,
    network: Option<Network>,
    is_unavailable: bool,
    talks: BTreeMap<PeerKey, Talk>,
    dialling: Dialling,
    reveals: Rate,
    /// Messages taken from each device since the app started: it may have been over more than one connection.
    messages: BTreeMap<PeerKey, usize>,
    /// How many times in a row each approved device ended the connection without a word.
    turned_away: BTreeMap<PeerKey, u32>,
    /// Where the device that paired this one was listening.
    invitation: Option<Invitation>,
    arriving: Option<String>,
    /// The latest removal of each device in the vault that tickets were cancelled for, by install id.
    heard_removals: BTreeMap<String, i64>,
    last_synced: BTreeMap<String, i64>,
    arrival: Arrival,
}

/// While this device is on the network.
struct Network {
    port: u16,
    day: i64,
    heard: Heard,
    found: Arc<Mutex<Found>>,
    tasks: Tasks,
}

struct Talk {
    session: Arc<Session>,
    /// Another is likely to take its place, so its number is not shown.
    is_passing: bool,
    is_level: bool,
}

/// A screen is looking for a device for as long as this is held.
pub struct Searching(Weak<DeviceSync>);

/// This device is off the network for as long as this is held: nobody connected to it is told or heard from, and nobody
/// gets in, not even who was about to.
pub struct Off(Weak<DeviceSync>);

impl Drop for Searching {
    fn drop(&mut self) {
        if let Some(sync) = self.0.upgrade() {
            sync.state.lock().searching -= 1;
            sync.reconsider.notify_one();
        }
    }
}

impl Drop for Off {
    fn drop(&mut self) {
        if let Some(sync) = self.0.upgrade() {
            sync.state.lock().off -= 1;
            sync.reconsider.notify_one();
        }
    }
}

impl State {
    fn peers(&self) -> Option<&SyncPeers> {
        self.who.as_ref().map(|(_, peers)| peers)
    }

    fn is_wanted(&self) -> bool {
        let Some(peers) = self.peers() else {
            return false;
        };
        let has_reason = self.searching > 0 || !peers.peers.is_empty() || peers.awaits_a_ticket(now_ms());
        self.is_unlocked && !self.is_away && self.off == 0 && has_reason
    }

    fn is_turned_away_by(&self, key: &PeerKey) -> bool {
        self.turned_away
            .get(key)
            .is_some_and(|times| *times >= TURNED_AWAY_AFTER)
    }

    /// Of two connections with one device, both sides keep the same.
    fn is_keeper(&self, peer: &PeerKey, is_dialled: bool) -> bool {
        let own = self.peers().map(|peers| peers.key.public).unwrap_or_default();
        if is_dialled { own < *peer } else { *peer < own }
    }

    /// Ends the conversations that `which` picks.
    fn cut(&mut self, which: impl Fn(&PeerKey, &Session) -> bool) {
        for (_, talk) in self.talks.extract_if(.., |key, talk| which(key, &talk.session)) {
            talk.session.close();
        }
    }

    /// Ends all that belongs to the person there was.
    fn leave(&mut self) {
        self.who = None;
        self.invitation = None;
        self.cut(|_, _| true);
    }
}

impl DeviceSync {
    /// It begins with [`run`](Self::run).
    pub(crate) fn new(
        identity: Arc<IdentityKeeper>,
        vault: Arc<VaultKeeper>,
        list: Arc<ServerList>,
        preferences: Arc<Preferences>,
        discovery: Arc<dyn Discovery>,
    ) -> Arc<Self> {
        let state = State {
            last_synced: preferences.get(&LAST_SYNCED).unwrap_or_default(),
            ..State::default()
        };
        let sync = Arc::new_cyclic(|me| Self {
            me: me.clone(),
            identity,
            vault,
            list,
            settings: Settings::new(preferences.clone()),
            preferences,
            discovery,
            state: Mutex::new(state),
            status: watch::Sender::default(),
            arrivals: broadcast::Sender::new(64),
            turn: tokio::sync::Mutex::default(),
            saving: tokio::sync::Mutex::default(),
            reconsider: Notify::new(),
            tasks: Tasks::default(),
        });
        sync.publish(&sync.state.lock());
        sync
    }

    pub fn status(&self) -> watch::Receiver<SyncStatus> {
        self.status.subscribe()
    }

    /// What comes from the person's other devices, a moment after it did.
    pub fn arrivals(&self) -> broadcast::Receiver<Arrival> {
        self.arrivals.subscribe()
    }

    /// Follows whatever decides about being on the network, and passes on what changes here.
    pub(crate) async fn run(self: Arc<Self>, mut unlocked: watch::Receiver<bool>) {
        let (mut identity, mut vault) = (self.identity.watch(), self.vault.watch());
        let (mut list, mut preferences) = (self.list.watch(), self.preferences.watch());
        let mut kept = self.settings.keep_days();
        let mut share_at: Option<Instant> = None;
        loop {
            self.state.lock().is_unlocked = *unlocked.borrow_and_update();
            if let Err(error) = self.settle().await {
                log::error!("device sync: {error}");
            }
            loop {
                let sharing = async {
                    match share_at {
                        Some(at) => sleep_until(at).await,
                        None => std::future::pending().await,
                    }
                };
                tokio::select! {
                    changed = identity.changed() => match changed {
                        Ok(()) => break,
                        Err(_) => return,
                    },
                    Ok(()) = unlocked.changed() => break,
                    () = self.reconsider.notified() => break,
                    Ok(()) = vault.changed() => {
                        share_at = Some(Instant::now() + SHARE_VAULT_AFTER);
                        if let Err(error) = self.follow_vault().await {
                            log::error!("device sync: {error}");
                        }
                    }
                    () = sharing => {
                        share_at = None;
                        self.each_talk(Session::share_vault);
                    }
                    Ok(()) = list.changed() => self.compare_again(),
                    Ok(()) = preferences.changed() => {
                        let before = std::mem::replace(&mut kept, self.settings.keep_days());
                        // Keeping messages for longer lets in what was refused before.
                        if before.is_some_and(|before| kept.is_none_or(|kept| kept > before)) {
                            self.start_over_with_stores().await;
                            self.compare_again();
                        }
                    }
                }
            }
        }
    }

    /// Whether a phone's app is where the person can see it.
    pub fn set_in_front(&self, in_front: bool) {
        self.state.lock().is_away = !in_front;
        self.reconsider.notify_one();
    }

    /// Keeps this device off the network until what this returns is dropped. Afterwards it is as it was, with whatever
    /// identity there is then.
    pub fn stay_off(&self) -> Off {
        let mut state = self.state.lock();
        state.off += 1;
        state.cut(|_, _| true);
        self.publish(&state);
        drop(state);
        self.reconsider.notify_one();
        Off(self.me.clone())
    }

    /// Looks for the person's devices, also when none is approved yet, until what this returns is dropped.
    pub fn search(&self) -> Searching {
        let mut state = self.state.lock();
        state.searching += 1;
        state.dialling.start_afresh();
        drop(state);
        self.reconsider.notify_one();
        Searching(self.me.clone())
    }

    /// Ends every conversation, for when the program ends.
    pub(crate) fn quit(&self) {
        let mut state = self.state.lock();
        state.leave();
        state.network = None;
    }

    // Being on the network.

    /// Takes on what belongs to the identity there is now, and goes on the network or off it.
    async fn settle(&self) -> Result<()> {
        let _turn = self.turn.lock().await;
        self.settle_in_turn().await
    }

    async fn settle_in_turn(&self) -> Result<()> {
        let Some(identity) = self.identity.current() else {
            self.leave();
            self.stop().await;
            return Ok(());
        };
        let is_same = |state: &State| state.who.as_ref().is_some_and(|(root, _)| *root == identity.root);
        if !is_same(&self.state.lock()) {
            self.leave();
            self.stop().await;
            let (store, id) = (self.identity.store().clone(), root_id(&identity.root));
            let read = blocking(move || {
                let kept = store.sync_peers()?;
                let kept = kept.and_then(|kept| SyncPeers::from_json(&kept, &id));
                let is_new = kept.is_none();
                let peers = kept.map_or_else(|| Ok(SyncPeers::new(id, SyncKey::generate()?)), Ok::<_, SignInError>);
                Ok::<_, SignInError>((peers?, is_new))
            });
            let (kept, is_new) = read.await?;
            let mut peers = kept.clone();
            // It may have changed while nobody was there to hear it.
            self.take_vaults_word(&mut peers)?;
            let is_as_kept = !is_new && peers == kept;
            if !self.take_on(&identity.root, peers) {
                return Ok(());
            }
            if !is_as_kept {
                self.save().await?;
            }
        }
        if self.state.lock().is_wanted() {
            self.start().await
        } else {
            self.stop().await;
            Ok(())
        }
    }

    fn leave(&self) {
        let mut state = self.state.lock();
        state.leave();
        self.publish(&state);
    }

    /// Makes `peers` the list this device goes by, for `root`. Returns false when the identity was replaced meanwhile.
    fn take_on(&self, root: &Secret, peers: SyncPeers) -> bool {
        let mut state = self.state.lock();
        let is_current = self.is_of(root);
        if is_current {
            state.who = Some((root.clone(), peers));
            self.publish(&state);
        }
        is_current
    }

    fn is_of(&self, root: &Secret) -> bool {
        self.identity.current().is_some_and(|identity| identity.root == *root)
    }

    async fn start(&self) -> Result<()> {
        let meeting = {
            let state = self.state.lock();
            match &state.who {
                Some((root, peers)) if state.network.is_none() => {
                    Arc::new(Meeting::new(self.me.clone(), root.clone(), peers.key.clone()))
                }
                _ => return Ok(()),
            }
        };
        let listener = Listener::start(meeting.root_secret()?, meeting.key.clone());
        let mut listener = listener.map_err(StoreError::from)?;
        let (heard, found, changed) = finding::heard(Found::new(BTreeSet::new()));
        let tasks = Tasks::default();
        let (me, port, accepting) = (self.me.clone(), listener.port, meeting.clone());
        tasks.spawn(async move {
            while let Some(link) = listener.next().await {
                let Some(sync) = me.upgrade() else {
                    return;
                };
                sync.connected(link, &accepting);
            }
        });
        let (me, look) = (self.me.clone(), changed.clone());
        tasks.spawn(async move {
            loop {
                tokio::select! {
                    () = changed.notified() => {}
                    () = sleep(TICK) => {}
                }
                let Some(sync) = me.upgrade() else {
                    return;
                };
                sync.announce_each_day().await;
                sync.heed_refusal();
                sync.dial(&meeting);
            }
        });
        self.state.lock().network = Some(Network {
            port,
            day: 0,
            heard,
            found,
            tasks,
        });
        self.announce().await;
        // The device that paired this one is worth a try before any is found.
        look.notify_one();
        Ok(())
    }

    /// The other device's clock may be on the other side of midnight, so its tag of the day before and after counts too.
    async fn announce(&self) {
        let day = now_ms() / DAY_MS;
        let (own, heard) = {
            let mut state = self.state.lock();
            let Some((root, _)) = &state.who else {
                return;
            };
            let Ok(root) = RootSecret::from_bytes(root.as_slice()) else {
                return;
            };
            let tag = |day: i64| peers::as_text::write(&root.sync_tag(u32::try_from(day).unwrap_or_default()));
            let (tag, tags) = (tag(day), (day - 1..=day + 1).map(tag).collect());
            let Some(network) = &mut state.network else {
                return;
            };
            network.day = day;
            let mut found = network.found.lock();
            *found = Found::new(tags);
            let own = Announcement {
                name: found.own_name().to_owned(),
                port: network.port,
                tag,
            };
            (own, network.heard.clone())
        };
        let started = self.discovery.start(own, heard).await;
        let mut state = self.state.lock();
        state.is_unavailable = started.is_err();
        self.publish(&state);
        if let Err(error) = started {
            // A device that was told an address can still connect.
            log::warn!("device sync: cannot look for other devices: {error}");
        }
    }

    async fn announce_each_day(&self) {
        let day = self.state.lock().network.as_ref().map(|network| network.day);
        if day.is_some_and(|day| day != now_ms() / DAY_MS) {
            self.discovery.stop().await;
            self.announce().await;
        }
    }

    fn heed_refusal(&self) {
        let mut state = self.state.lock();
        let is_refused = state
            .network
            .as_ref()
            .is_some_and(|network| network.found.lock().is_refused);
        if is_refused && !state.is_unavailable {
            state.is_unavailable = true;
            self.publish(&state);
        }
    }

    async fn stop(&self) {
        let network = {
            let mut state = self.state.lock();
            state.cut(|_, _| true);
            state.dialling = Dialling::default();
            let network = state.network.take();
            self.publish(&state);
            network
        };
        if let Some(network) = network {
            network.tasks.stop();
            drop(network);
            self.discovery.stop().await;
        }
    }

    // Connecting.

    /// Tries the devices found, and the one that paired this device where it said it would be, as long as there is no
    /// connection with it.
    fn dial(&self, meeting: &Arc<Meeting>) {
        let (own, now) = (address::own(), Instant::now());
        let mut state = self.state.lock();
        let State {
            network: Some(network),
            dialling,
            talks,
            invitation,
            off: 0,
            ..
        } = &mut *state
        else {
            return;
        };
        let found = network.found.lock().peers();
        dialling.forget(&found, now);
        let invited = invitation
            .iter()
            .filter(|invitation| !talks.contains_key(&invitation.from.key));
        let invited = invited.map(|invitation| {
            let addresses = invitation.addresses.iter().take(finding::MOST_ANNOUNCED);
            let addresses = address::best(addresses.filter_map(|text| text.parse().ok()));
            FoundPeer::new(INVITATION, addresses, invitation.port)
        });
        // First, as it is where the device that paired this one said it was.
        let targets: Vec<_> = invited.chain(dialling.in_order(found)).collect();
        for peer in targets {
            let is_connected = dialling.keys.get(&peer.name).is_some_and(|key| talks.contains_key(key));
            if peer.name != INVITATION && is_connected {
                continue;
            }
            let addresses = dialling.begin(&peer.name, &peer.addresses, peer.port, &own, now);
            if !addresses.is_empty() {
                let (me, meeting) = (self.me.clone(), meeting.clone());
                network.tasks.spawn(async move {
                    Self::try_each(me, peer.name, addresses, peer.port, meeting).await;
                });
            }
        }
    }

    async fn try_each(me: Weak<Self>, name: String, addresses: Vec<Address>, port: u16, meeting: Arc<Meeting>) {
        let Ok(root) = meeting.root_secret() else {
            return;
        };
        let mut was_reached = false;
        for address in &addresses {
            let dialled = Link::dial(address.at(port), &root, &meeting.key).await;
            let Some(sync) = me.upgrade() else {
                return;
            };
            let link = match dialled {
                Ok(link) => link,
                Err(error) => {
                    log::debug!("device sync: {name}: {error}");
                    let was_answered = matches!(error, LinkError::Stranger);
                    let dialling = &mut sync.state.lock().dialling;
                    dialling.led_nowhere(*address, port, was_answered, Instant::now());
                    continue;
                }
            };
            let key = link.peer_key;
            sync.state.lock().dialling.keys.insert(name.clone(), key);
            let is_taken = sync.connected(link, &meeting);
            let mut state = sync.state.lock();
            // A removed device, or this one, answers but is never taken, and nor is this one by a device it was removed
            // on: waiting as for one without the root stops it being dialled at every look.
            let is_refused = !is_taken
                && state.network.is_some()
                && state
                    .peers()
                    .is_some_and(|peers| peers.is_removed(&key) || key == peers.key.public);
            if is_refused || state.is_turned_away_by(&key) {
                state.dialling.led_nowhere(*address, port, true, Instant::now());
            } else {
                state.dialling.led_somewhere(*address, port);
                was_reached = true;
            }
            break;
        }
        if let Some(sync) = me.upgrade() {
            let mut state = sync.state.lock();
            state.dialling.end(&name, &addresses, port);
            if let Some(network) = &state.network {
                network.found.lock().dialled(&name, was_reached);
            }
        }
    }

    /// Whether `meeting` is of what this device goes by, and it is not kept off the network. Each root has a key of its
    /// own here, and so has each pairing, so this says that they are still the same as well.
    fn is_current(&self, state: &State, meeting: &Meeting) -> bool {
        let is_same = state
            .peers()
            .is_some_and(|peers| peers.key.public == meeting.key.public);
        is_same && state.off == 0 && self.is_of(&meeting.root)
    }

    /// Takes a connection that was made as `meeting`: one begun before the identity was replaced proves nothing to this
    /// one. Returns whether it was taken.
    fn connected(&self, link: Link, meeting: &Arc<Meeting>) -> bool {
        let key = link.peer_key;
        let mut state = self.state.lock();
        let is_current = state.network.is_some() && self.is_current(&state, meeting);
        let Some(peers) = state.peers().filter(|_| is_current) else {
            return false;
        };
        // This device may have been found by itself.
        if peers.is_removed(&key) || key == peers.key.public {
            return false;
        }
        let is_approved = peers.is_approved(&key);
        let is_keeper = state.is_keeper(&key, link.is_dialled);
        if let Some(there) = state.talks.get(&key) {
            if !is_keeper || state.is_keeper(&key, there.session.is_dialled) {
                return false;
            }
            there.session.close();
        } else {
            let is_stranger = |talk: &&Talk| !talk.session.standing().borrow().is_admitted;
            if !is_approved && state.talks.values().filter(is_stranger).count() >= MOST_STRANGERS {
                return false;
            }
        }
        let session = Arc::new(Session::new(&link, meeting.clone()));
        let talk = Talk {
            session: session.clone(),
            is_passing: !is_keeper,
            is_level: false,
        };
        state.talks.insert(key, talk);
        self.publish(&state);
        let me = self.me.clone();
        self.tasks.spawn(async move {
            let mut standing = session.standing();
            let mut running = pin!(session.run(link.frames).fuse());
            let mut other_comes = pin!(sleep(OTHER_COMES_WITHIN));
            let mut is_alone = is_keeper;
            let was_turned_away = loop {
                tokio::select! {
                    biased;
                    Ok(()) = standing.changed() => {
                        let standing = standing.borrow_and_update().clone();
                        if let Some(sync) = me.upgrade() {
                            sync.show(&session, &standing);
                        }
                    }
                    () = &mut other_comes, if !is_alone => {
                        is_alone = true;
                        if let Some(sync) = me.upgrade() {
                            sync.stays(&session);
                        }
                    }
                    was_turned_away = &mut running => break was_turned_away,
                }
            };
            if let Some(sync) = me.upgrade() {
                sync.ended(&session, was_turned_away);
            }
        });
        true
    }

    fn stays(&self, session: &Arc<Session>) {
        let mut state = self.state.lock();
        if let Some(talk) = own_talk(&mut state, session) {
            talk.is_passing = false;
            self.publish(&state);
        }
    }

    fn show(&self, session: &Arc<Session>, standing: &Standing) {
        let mut state = self.state.lock();
        let key = session.peer_key;
        let Some(talk) = own_talk(&mut state, session) else {
            return;
        };
        let is_level = standing.stage == Stage::UpToDate;
        let became_level = is_level && !std::mem::replace(&mut talk.is_level, is_level);
        if standing.peer.is_none() {
            return;
        }
        // It spoke, so it does not turn this device away.
        if state.is_turned_away_by(&key) {
            state.dialling.start_afresh();
        }
        state.turned_away.remove(&key);
        // Once they are admitted to each other, the invitation has done its work: the device is found like any other
        // from now on.
        state
            .invitation
            .take_if(|invitation| standing.is_admitted && invitation.from.key == key);
        // Under the id it was approved with, not the one it says now.
        let approved = state.peers().and_then(|peers| peers.with_key(&key));
        if became_level && let Some(id) = approved.map(|peer| peer.install_id.clone()) {
            state.last_synced.insert(id, now_ms());
            if let Err(error) = self.preferences.set(&LAST_SYNCED, &state.last_synced) {
                log::warn!("device sync: {error}");
            }
        }
        self.publish(&state);
    }

    fn ended(&self, session: &Arc<Session>, was_turned_away: bool) {
        let mut state = self.state.lock();
        if own_talk(&mut state, session).is_none() {
            return;
        }
        let key = session.peer_key;
        state.talks.remove(&key);
        // Only an approved device: one that is not has nothing to take back.
        if was_turned_away && state.peers().is_some_and(|peers| peers.is_approved(&key)) {
            *state.turned_away.entry(key).or_default() += 1;
        }
        self.publish(&state);
    }

    fn publish(&self, state: &State) {
        let peers = state.peers();
        let connected = state.talks.iter().filter_map(|(key, talk)| {
            let standing = talk.session.standing().borrow().clone();
            let (install_id, device_name) = standing.peer?;
            let device = Connected {
                key: *key,
                install_id,
                device_name,
                stage: standing.stage,
                check_number: standing.check_number.filter(|_| !talk.is_passing),
                done: standing.done,
                total: standing.total,
                messages: state.messages.get(key).copied().unwrap_or(0),
                given: standing.given,
                to_give: standing.to_give,
                gave_everything: standing.gave_everything,
            };
            Some((*key, device))
        });
        let turned_away = state.turned_away.keys().filter(|key| state.is_turned_away_by(key));
        let status = SyncStatus {
            is_looking: state.network.is_some(),
            is_unavailable: state.is_unavailable,
            approved: peers.map(|peers| peers.peers.clone()).unwrap_or_default(),
            removed: peers
                .map(|peers| peers.removed_devices.keys().cloned().collect())
                .unwrap_or_default(),
            connected: connected.collect(),
            turned_away_by: turned_away.copied().collect(),
            last_synced: state.last_synced.clone(),
            arriving: state.arriving.clone(),
        };
        self.status.send_if_modified(|shown| {
            let is_new = *shown != status;
            *shown = status;
            is_new
        });
    }

    fn each_talk(&self, act: impl Fn(&Session)) {
        self.state.lock().talks.values().for_each(|talk| act(&talk.session));
    }

    // Whom it syncs with.

    /// Changes the list this device goes by. Who is not on it any more is cut off before it is saved. Returns what
    /// `change` said, and whether anything is another now. `None` when there is no list.
    fn change<T>(&self, state: &mut State, change: impl FnOnce(&mut SyncPeers) -> T) -> Option<(T, bool)> {
        let (_, peers) = state.who.as_mut()?;
        let before = peers.clone();
        let done = change(peers);
        if *peers == before {
            return Some((done, false));
        }
        let peers = peers.clone();
        // A device that was removed is not to be found through its invitation.
        state
            .invitation
            .take_if(|invitation| peers.is_removed(&invitation.from.key));
        state.turned_away.retain(|key, _| peers.is_approved(key));
        state.cut(|key, session| {
            let was_admitted = session.standing().borrow().is_admitted;
            peers.is_removed(key) || was_admitted && !peers.is_approved(key)
        });
        self.publish(state);
        Some((done, true))
    }

    async fn save(&self) -> Result<()> {
        let _in_turn = self.saving.lock().await;
        let peers = self.state.lock().peers().map(SyncPeers::to_json);
        let Some(peers) = peers else {
            return Ok(());
        };
        let store = self.identity.store().clone();
        Ok(blocking(move || store.save_sync_peers(&peers)).await?)
    }

    /// The person compared the number of `device` and says that it is theirs. That number was made with its key, so it
    /// is the key that is approved, over whichever connection it proves that now. Returns whether it is approved: the
    /// key of one that was removed for good is not let in again, only the device under a new one.
    pub async fn approve(&self, device: &Connected) -> Result<bool> {
        // There was nothing to compare.
        if device.check_number.is_none() {
            return Ok(false);
        }
        let is_approved = {
            let mut state = self.state.lock();
            let peer = approved_now(device.install_id.clone(), device.key, device.device_name.clone());
            let approved = self.change(&mut state, |peers| {
                peers.approve(peer);
                peers.is_approved(&device.key)
            });
            let is_approved = approved.is_some_and(|(is_approved, _)| is_approved);
            if is_approved && let Some(talk) = state.talks.get(&device.key) {
                talk.session.approve();
            }
            is_approved
        };
        self.save().await?;
        self.each_talk(Session::share_peers);
        Ok(is_approved)
    }

    /// The person took a device off their accounts, or every other one: it is never let in again, nor is a device it
    /// introduced. Their connections end at once.
    pub async fn forget(&self, install_id: Option<&str>) -> Result<()> {
        let others = self.vault.other_devices()?;
        {
            let mut state = self.state.lock();
            self.change(&mut state, |peers| match install_id {
                Some(id) => peers.remove([id], now_ms()),
                None => {
                    let known = peers.peers.keys().cloned();
                    let dropped = peers.dropped.iter().map(|peer| peer.install_id.clone());
                    // Also one that was never met, only heard of.
                    let heard = others.into_iter().map(|device| device.install_id);
                    let ids: BTreeSet<_> = known.chain(dropped).chain(heard).collect();
                    peers.remove(ids.iter().map(String::as_str), now_ms());
                }
            });
        }
        self.save().await?;
        self.each_talk(Session::share_peers);
        Ok(())
    }

    /// The devices that go with this one when it is removed: those that came through it.
    pub fn introduced_through(&self, install_id: &str) -> Vec<SyncPeer> {
        let state = self.state.lock();
        let gone = state.peers().map(|peers| peers.introduced_through(install_id));
        gone.unwrap_or_default().into_iter().cloned().collect()
    }

    /// Gives this device a new sync key, for when the others no longer let it in (its key was banned, for good) and the
    /// only way back is to be a new device to them. Nobody is approved any more, its tickets and invitation go, and
    /// what it knows of removed keys and devices stays. The root, the messages, the servers and the identity are
    /// untouched. Every connection ends, and the device is back on the network under the new key afterwards.
    pub async fn start_over(&self) -> Result<()> {
        let _turn = self.turn.lock().await;
        self.stop().await;
        let key = SyncKey::generate()?;
        {
            let mut state = self.state.lock();
            let Some((_, peers)) = &mut state.who else {
                return Ok(());
            };
            *peers = peers.start_over(key);
            state.invitation = None;
            state.turned_away.clear();
            self.publish(&state);
        }
        self.save().await?;
        self.settle_in_turn().await
    }

    // Pairing.

    /// What lets a device being paired from here get the person's history. `None` without an identity.
    pub async fn invite(&self) -> Result<Option<Invitation>> {
        let _turn = self.turn.lock().await;
        self.settle_in_turn().await?;
        let ticket = Ticket::new(now_ms());
        let secret = ticket.secret.clone();
        self.change(&mut self.state.lock(), |peers| peers.issue(ticket, now_ms()));
        self.save().await?;
        self.settle_in_turn().await?;
        let (install_id, device_name) = (self.identity.store().install_id()?, self.vault.device_name());
        let state = self.state.lock();
        let invitation = state.peers().map(|peers| Invitation {
            from: approved_now(install_id, peers.key.public, device_name),
            ticket: secret,
            addresses: address::own().iter().map(ToString::to_string).collect(),
            port: state.network.as_ref().map_or(0, |network| network.port),
            peers: peers.told(),
        });
        Ok(invitation)
    }

    /// The pairing that `invitation` was made for did not come about: its ticket goes, so that it cannot be used by
    /// whoever got hold of it.
    pub async fn take_back(&self, invitation: &Invitation) -> Result<()> {
        let ticket = &invitation.ticket;
        self.change(&mut self.state.lock(), |peers| peers.withdraw(ticket.as_slice()));
        self.save().await
    }

    /// On the device that was paired, once it has taken the identity on.
    pub async fn accept(&self, invitation: Invitation) -> Result<()> {
        let _turn = self.turn.lock().await;
        let Some(identity) = self.identity.current() else {
            return Ok(());
        };
        // A new key and nobody approved, also when the identity is the same as before: the old key may be one the
        // person's devices no longer let in.
        self.leave();
        self.stop().await;
        let own_id = self.identity.store().install_id()?;
        let from = invitation.from.clone();
        let mut peers = SyncPeers::new(root_id(&identity.root), SyncKey::generate()?);
        self.take_vaults_word(&mut peers)?;
        peers.approve(approved_now(from.install_id.clone(), from.key, from.device_name));
        let told = Told {
            peers: invitation.peers.clone(),
            ..Told::default()
        };
        peers.learn(told, &from.key, &own_id, now_ms());
        peers.hold(from.key, Some(invitation.ticket.clone()));
        if !self.take_on(&identity.root, peers) {
            return Ok(());
        }
        {
            let mut state = self.state.lock();
            state.invitation = Some(invitation);
            state.arriving = Some(from.install_id);
            self.publish(&state);
        }
        self.save().await?;
        self.settle_in_turn().await
    }

    /// The person no longer wants to watch the history arrive. It goes on.
    pub fn stop_watching(&self) {
        let mut state = self.state.lock();
        state.arriving = None;
        self.publish(&state);
    }

    // What changed here.

    /// Takes the devices off `peers` that the vault calls removed, unless the person approved them since. On another of
    /// their devices they took each off their accounts, or whoever else holds the root wrote that: the vault cannot
    /// tell the two apart, so nothing is banned for it.
    fn take_vaults_word(&self, peers: &mut SyncPeers) -> Result<()> {
        let own_id = self.identity.store().install_id()?;
        let vault = self.vault.current();
        let removed = vault.devices.into_values().filter(|device| device.removed);
        peers.take_off(removed.map(|device| (device.install_id, device.updated_at)), &own_id);
        Ok(())
    }

    async fn follow_vault(&self) -> Result<()> {
        let vault = self.vault.current();
        let removed = vault.devices.values().filter(|device| device.removed);
        let has_changed = {
            let mut state = self.state.lock();
            // A device marked removed that was not heard of before cancels the tickets given out up to then, also when
            // it is no peer here: it may be the one a ticket went to. Each removal does it once, so that a ticket given
            // out since lives.
            let mut latest = None;
            for device in removed {
                let heard = state
                    .heard_removals
                    .insert(device.install_id.clone(), device.updated_at);
                if heard.is_none_or(|heard| device.updated_at > heard) {
                    latest = latest.max(Some(device.updated_at));
                }
            }
            let mut taken = Ok(());
            let changed = self.change(&mut state, |peers| {
                if let Some(latest) = latest {
                    // Another device's time may be far ahead: it must not reach tickets given out after this moment.
                    // Cancelling too many only means pairing again.
                    peers.cancel_tickets_up_to(latest.min(now_ms()));
                }
                taken = self.take_vaults_word(peers);
            });
            taken?;
            changed.is_some_and(|((), has_changed)| has_changed)
        };
        if has_changed {
            self.save().await?;
            self.each_talk(Session::share_peers);
        }
        Ok(())
    }

    /// Something here now takes in what it passed over, or has a server it did not: every connected device is compared
    /// with again.
    pub fn compare_again(&self) {
        self.each_talk(Session::compare_again);
    }

    async fn start_over_with_stores(&self) {
        for server in self.list.all() {
            let restarted = match self.list.open_store(&server.id).await {
                Ok(store) => store
                    .run(|session| session.store().sync_restart())
                    .await
                    .map_err(StoreError::from),
                Err(error) => Err(error),
            };
            if let Err(error) = restarted {
                log::warn!("device sync: {}: {error}", server.host);
            }
        }
    }
}

/// The talk that `session` is of, unless another has its place or it was cut.
fn own_talk<'a>(state: &'a mut State, session: &Arc<Session>) -> Option<&'a mut Talk> {
    let talk = state.talks.get_mut(&session.peer_key);
    talk.filter(|talk| Arc::ptr_eq(&talk.session, session))
}

fn approved_now(install_id: String, key: PeerKey, device_name: String) -> SyncPeer {
    SyncPeer {
        install_id,
        key,
        device_name,
        approved_at_ms: now_ms(),
        introduced_by: Vec::new(),
        earlier_keys: Vec::new(),
    }
}

#[cfg(test)]
mod tests;
