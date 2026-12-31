//! Which of the person's devices this one syncs with. Holding the root is not enough to be let in, because a device
//! that was lost holds it too, and so does whoever got in with the recovery words. A device is approved by being paired
//! from here ([`SyncPeers::issue`]), by the person comparing numbers, or by a device already approved
//! ([`SyncPeers::learn`]).
//!
//! **There are two ways to be out.** The key of a device that the person removed here, or that an approved device says
//! was removed, is never let in again. The vault's word is not worth that: whoever holds the root writes it, and could
//! ban the person's own devices from each other. It takes a device off the list by its id and the time, until the
//! person approves it again: the later of the two counts.
//!
//! **A device goes with the one that introduced it**: one that was lost may have named any key it likes before. So each
//! approval says which devices it came through, and removing one of them takes away what it brought, in the same of the
//! two ways, until the person approves it here themselves.

use std::{
    collections::{BTreeMap, BTreeSet},
    ptr,
};

use aws_lc_rs::constant_time::verify_slices_are_equal;
use raindrop_crypto::{channel, error::CryptoError};
use serde::{Deserialize, Serialize};
use zeroize::Zeroizing;

use crate::identity::{
    Secret,
    vault::{time_after, time_from},
};

/// What a connection proves a device by.
pub type PeerKey = [u8; channel::KEY_LENGTH];

/// The most devices an approval may have come through, and the most earlier keys a device may have.
const MAX_CHAIN: usize = 8;
/// The most that other devices can add. What the person approves or removes here always fits.
pub(super) const MAX_PEERS: usize = 32;
pub(super) const MAX_REMOVED_KEYS: usize = 1000;
pub(super) const MAX_REMOVED_DEVICES: usize = 1000;
const MAX_DROPPED: usize = 100;
/// In characters, of a name or an id.
const MAX_NAME: usize = 64;

/// How long a device that was paired has to turn up on the same network.
const TICKET_LIFE_MS: i64 = 7 * 24 * 60 * 60 * 1000;

/// Another of the person's devices that they approved to sync with this one.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct SyncPeer {
    #[serde(rename = "id")]
    pub install_id: String,
    #[serde(with = "as_text")]
    pub key: PeerKey,
    #[serde(rename = "name")]
    pub device_name: String,
    /// When the person approved it, by the clock of the device they did that on. 0 for an approval from another device
    /// without a time that can be one.
    #[serde(rename = "at", default)]
    pub approved_at_ms: i64,
    /// The devices this approval came through, nearest first: it goes when one of them is removed. Empty when the
    /// person approved the device here.
    #[serde(rename = "via", default, skip_serializing_if = "Vec::is_empty", with = "as_texts")]
    pub introduced_by: Vec<PeerKey>,
    /// The keys it had before it was paired again, newest first. They are never let in again, but what they introduced
    /// stands for as long as this device.
    #[serde(rename = "was", default, skip_serializing_if = "Vec::is_empty", with = "as_texts")]
    pub earlier_keys: Vec<PeerKey>,
}

impl SyncPeer {
    fn has_or_had(&self, key: &PeerKey) -> bool {
        self.key == *key || self.earlier_keys.contains(key)
    }
}

/// `peers` without those whose key is among `gone`, and without all that came through one that goes, however many
/// devices away. Their keys join `gone`.
fn standing<'a>(peers: impl IntoIterator<Item = &'a SyncPeer>, gone: &mut BTreeSet<PeerKey>) -> Vec<&'a SyncPeer> {
    let mut left: Vec<_> = peers.into_iter().collect();
    loop {
        let before = left.len();
        left.retain(|peer| {
            let goes = gone.contains(&peer.key) || peer.introduced_by.iter().any(|key| gone.contains(key));
            if goes {
                gone.insert(peer.key);
                gone.extend(&peer.earlier_keys);
            }
            !goes
        });
        if left.len() == before {
            return left;
        }
    }
}

fn holds(peers: &[&SyncPeer], peer: &SyncPeer) -> bool {
    peers.iter().any(|one| ptr::eq(*one, peer))
}

fn distinct(keys: impl IntoIterator<Item = PeerKey>) -> Vec<PeerKey> {
    let mut seen = BTreeSet::new();
    keys.into_iter().filter(|key| seen.insert(*key)).collect()
}

/// This device's sync key: the secret it keeps, and what the person's other devices know it by.
#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SyncKey {
    #[serde(with = "as_secret")]
    pub secret: Secret,
    #[serde(with = "as_text")]
    pub public: PeerKey,
}

impl SyncKey {
    pub fn generate() -> Result<Self, CryptoError> {
        let secret = channel::new_key();
        Ok(Self {
            public: channel::public_key(secret.as_slice())?,
            secret,
        })
    }
}

/// A one-time secret handed out in a pairing approval: the device that shows it is the one that was paired.
#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Ticket {
    #[serde(with = "as_secret")]
    pub secret: TicketSecret,
    #[serde(rename = "until")]
    pub expires_at_ms: i64,
    /// When it was given out, so that a device removed since can be told apart from one paired after.
    #[serde(rename = "from")]
    pub issued_at_ms: i64,
}

pub type TicketSecret = Zeroizing<[u8; channel::TICKET_LENGTH]>;

impl Ticket {
    pub fn new(now_ms: i64) -> Self {
        Self {
            secret: channel::new_ticket(),
            expires_at_ms: now_ms + TICKET_LIFE_MS,
            issued_at_ms: now_ms,
        }
    }

    fn is(&self, secret: &[u8]) -> bool {
        // So that timing says nothing of how much matched.
        verify_slices_are_equal(self.secret.as_slice(), secret).is_ok()
    }
}

/// What another device says of the person's devices.
#[derive(Clone, Debug, Default)]
pub struct Told {
    pub peers: Vec<SyncPeer>,
    pub removed_keys: Vec<PeerKey>,
    /// When devices were removed, by install id.
    pub removed_devices: BTreeMap<String, i64>,
}

/// This device's sync key, and which devices it syncs with. All of it belongs to one root: with another (the identity
/// was replaced, or this device was paired again) it starts over with a new key and nobody approved.
#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SyncPeers {
    root_id: String,
    pub key: SyncKey,
    /// By install id.
    pub peers: BTreeMap<String, SyncPeer>,
    #[serde(with = "as_texts")]
    pub removed_keys: BTreeSet<PeerKey>,
    /// When each device was last taken off, by install id: what is known of one whose key was never seen here, and all
    /// that the vault says. It stays when the device is approved again, since that is later, so that a device that only
    /// knows it by the key it had hears that it was removed in between.
    pub removed_devices: BTreeMap<String, i64>,
    /// The devices taken off by that alone, as they were: one that went itself, and those that came through it. No key
    /// of theirs is banned, but none counts as a way for another to come in, until the device itself is let in again.
    /// Once one is removed for good, the others go with it as they would have from `peers`.
    pub dropped: Vec<SyncPeer>,
    /// Given to devices that this one paired, until they are used.
    issued: Vec<Ticket>,
    /// Those this device was given, each to be shown to one other.
    held: Vec<HeldTicket>,
}

#[derive(Clone, PartialEq, Eq, Serialize, Deserialize)]
struct HeldTicket {
    #[serde(with = "as_text")]
    for_key: PeerKey,
    #[serde(with = "as_secret")]
    secret: TicketSecret,
}

impl SyncPeers {
    pub fn new(root_id: String, key: SyncKey) -> Self {
        Self {
            root_id,
            key,
            peers: BTreeMap::new(),
            removed_keys: BTreeSet::new(),
            removed_devices: BTreeMap::new(),
            dropped: Vec::new(),
            issued: Vec::new(),
            held: Vec::new(),
        }
    }

    /// This device under a new `key`: nobody is approved, and no ticket given or held counts. What it knows of removed
    /// keys and devices stays, so that a device that was lost cannot get in through this. The old key is not banned:
    /// the devices it introduced stand for as long as the device does, and banning it would take them away. The
    /// person's other devices see an unknown key under the same install id, and approve it by comparing numbers.
    pub fn start_over(&self, key: SyncKey) -> Self {
        Self {
            peers: BTreeMap::new(),
            issued: Vec::new(),
            held: Vec::new(),
            key,
            ..self.clone()
        }
    }

    pub fn is_approved(&self, key: &PeerKey) -> bool {
        self.with_key(key).is_some()
    }

    pub fn with_key(&self, key: &PeerKey) -> Option<&SyncPeer> {
        self.peers.values().find(|peer| peer.key == *key)
    }

    /// Whether `key` is never let in (again): its device was removed, or was paired again and has another.
    pub fn is_removed(&self, key: &PeerKey) -> bool {
        self.removed_keys.contains(key) || self.known().any(|peer| peer.earlier_keys.contains(key))
    }

    /// Whether `peer` was approved since its device was last removed.
    fn outlives(&self, peer: &SyncPeer) -> bool {
        let removed_at = self.removed_devices.get(&peer.install_id);
        removed_at.is_none_or(|removed_at| peer.approved_at_ms > *removed_at)
    }

    fn known(&self) -> impl Iterator<Item = &SyncPeer> {
        self.peers.values().chain(&self.dropped)
    }

    /// The devices that go with the one with `install_id` when the person removes it: those it introduced, directly or
    /// through others.
    pub fn introduced_through(&self, install_id: &str) -> Vec<&SyncPeer> {
        let Some(device) = self.peers.get(install_id) else {
            return Vec::new();
        };
        let left = standing(self.peers.values(), &mut BTreeSet::from([device.key]));
        let gone = |peer: &&SyncPeer| peer.install_id != install_id && !holds(&left, peer);
        self.peers.values().filter(gone).collect()
    }

    /// The person approved `peer` on this device. Nothing happens when its key was removed for good, or is this
    /// device's own. Whoever else named it no longer matters, nor that the device was removed before now, whatever
    /// clock that was told by. A device approved before under another key (it was paired again) is only known by the new
    /// one from now on, here and on the person's other devices.
    pub fn approve(&mut self, peer: SyncPeer) {
        if self.is_removed(&peer.key) || peer.key == self.key.public {
            return;
        }
        let removed_at = self.removed_devices.get(&peer.install_id).copied().unwrap_or(-1);
        self.put(SyncPeer {
            approved_at_ms: peer.approved_at_ms.max(removed_at + 1),
            introduced_by: Vec::new(),
            earlier_keys: Vec::new(),
            ..peer
        });
    }

    /// Puts `peer` in the place of what was known under its install id or under its key. A key its device had until now
    /// becomes an earlier one. It is no longer dropped under any key it has or is said to have had.
    fn put(&mut self, mut peer: SyncPeer) {
        let before = self.peers.remove(&peer.install_id);
        let same_id = self.with_key(&peer.key).map(|same| same.install_id.clone());
        let same = same_id.and_then(|id| self.peers.remove(&id));
        let (back, dropped) = std::mem::take(&mut self.dropped)
            .into_iter()
            .partition(|other| peer.has_or_had(&other.key));
        let back: Vec<SyncPeer> = back;
        self.dropped = dropped;

        let had = before
            .iter()
            .flat_map(|before| [before.key].into_iter().chain(before.earlier_keys.clone()));
        let others = same.iter().chain(&back).flat_map(|other| other.earlier_keys.clone());
        let earlier = distinct(peer.earlier_keys.iter().copied().chain(had).chain(others));
        let mut earlier: Vec<_> = earlier
            .into_iter()
            .filter(|key| *key != peer.key && !self.removed_keys.contains(key))
            .collect();
        let mut gone: BTreeSet<_> = earlier.split_off(earlier.len().min(MAX_CHAIN)).into_iter().collect();
        peer.earlier_keys = earlier;

        // What the key before introduced was worth no more than that key: it also goes with whoever that came through,
        // even if the person approves the new one. The entry may have been planted under this device's id.
        if let Some(before) = before.filter(|before| before.key != peer.key && !before.introduced_by.is_empty()) {
            for other in self.peers.values_mut() {
                if other.introduced_by.contains(&before.key) {
                    let through = other.introduced_by.iter().chain(&before.introduced_by).copied();
                    other.introduced_by = distinct(through);
                }
            }
        }
        self.peers.insert(peer.install_id.clone(), peer);
        // Never cut short: what is left out may be the one that is lost.
        let too_long = self
            .peers
            .values()
            .filter(|other| other.introduced_by.len() > MAX_CHAIN);
        gone.extend(too_long.map(|other| other.key));
        self.ban(gone);
    }

    /// Lets no device in again that has one of `keys`, nor one that came through them. It makes no difference whether
    /// they were dropped before.
    fn ban(&mut self, keys: impl IntoIterator<Item = PeerKey>) {
        let mut gone = std::mem::take(&mut self.removed_keys);
        gone.extend(keys);
        let left = standing(self.known(), &mut gone);
        let staying = |peer: &&SyncPeer| holds(&left, peer);
        let known = |peer: &SyncPeer| {
            let mut peer = peer.clone();
            peer.earlier_keys.retain(|key| !gone.contains(key));
            peer
        };
        let peers = self.peers.values().filter(staying).map(known);
        let peers = peers.map(|peer| (peer.install_id.clone(), peer)).collect();
        let dropped = self.dropped.iter().filter(staying).map(known).collect();
        (self.peers, self.dropped, self.removed_keys) = (peers, dropped, gone);
    }

    /// Takes off the devices that `removed` names, by install id with the time of each, unless they were approved
    /// since, and those that came through them. No key is banned: this is the vault's word, or that of a device that
    /// may have it from there. `own_id` is this device.
    pub fn take_off(&mut self, removed: impl IntoIterator<Item = (String, i64)>, own_id: &str) {
        let here: BTreeSet<_> = self
            .known()
            .map(|peer| &peer.install_id)
            .chain(self.removed_devices.keys())
            .cloned()
            .collect();
        let mut heard = false;
        for (id, at) in removed {
            if id == own_id || at <= self.removed_devices.get(&id).copied().unwrap_or(0) {
                continue;
            }
            // As with keys, what says something of a device here always fits.
            let is_over = id.chars().count() > MAX_NAME || self.removed_devices.len() >= MAX_REMOVED_DEVICES;
            if !here.contains(&id) && is_over {
                continue;
            }
            self.removed_devices.insert(id, at);
            heard = true;
        }
        if heard {
            self.settle();
        }
    }

    /// Drops every device that was removed since it was approved, or that came through one that is.
    fn settle(&mut self) {
        let outlived = self
            .peers
            .values()
            .filter(|peer| !self.outlives(peer))
            .map(|peer| peer.key);
        let dropped = self
            .dropped
            .iter()
            .flat_map(|peer| [peer.key].into_iter().chain(peer.earlier_keys.clone()));
        let mut gone: BTreeSet<_> = outlived.chain(dropped).collect();
        let left: BTreeSet<_> = standing(self.peers.values(), &mut gone)
            .into_iter()
            .map(|peer| peer.install_id.clone())
            .collect();
        let dropped = self.peers.extract_if(.., |id, _| !left.contains(id));
        self.dropped.extend(dropped.map(|(_, peer)| peer));
    }

    /// The person took the devices with these `ids` off. Neither their keys nor those of the devices they introduced
    /// are ever let in again, also when they are dropped by now. One whose key was never seen here is known by its id.
    ///
    /// Every ticket is cancelled too, also when no device matches: a ticket does not say whom it went to, and one for a
    /// device that has not connected yet is not among the peers. Pairing again is the cost.
    pub fn remove<'a>(&mut self, ids: impl IntoIterator<Item = &'a str>, now_ms: i64) {
        let ids: BTreeSet<_> = ids.into_iter().collect();
        self.issued.clear();
        for id in &ids {
            let approved_at = self.peers.get(*id).map_or(0, |peer| peer.approved_at_ms);
            let removed_at = self.removed_devices.entry((*id).to_owned()).or_default();
            *removed_at = time_after(approved_at.max(*removed_at), now_ms);
        }
        let keys = self.known().filter(|peer| ids.contains(peer.install_id.as_str()));
        let keys: Vec<_> = keys.map(|peer| peer.key).collect();
        self.ban(keys);
    }

    /// The peers as another device is told of them, each with every device it came through that is known here. That one
    /// may not know one in between, and then could not tell that the two go together.
    pub fn told(&self) -> Vec<SyncPeer> {
        let peers = self.peers.values();
        peers
            .map(|peer| SyncPeer {
                introduced_by: self.came_through(peer),
                ..peer.clone()
            })
            .collect()
    }

    fn came_through(&self, peer: &SyncPeer) -> Vec<PeerKey> {
        let mut through = Vec::new();
        let mut next = peer.introduced_by.clone();
        let mut at = 0;
        while let Some(key) = next.get(at).copied() {
            at += 1;
            if key == peer.key || through.contains(&key) {
                continue;
            }
            through.push(key);
            for other in self.peers.values().filter(|other| other.has_or_had(&key)) {
                next.extend(&other.introduced_by);
            }
        }
        through
    }

    /// Takes in what the approved device with the key `from` says of the person's other devices; nothing of it counts
    /// when there is no such device (any more). `from` is the key its connection proved, never its word, and `own_id`
    /// is this device.
    ///
    /// A device already approved here keeps the key it was approved with, unless that is one it had before, and the
    /// time: a later one that another device gives would let it outlive a removal.
    pub fn learn(&mut self, told: Told, from: &PeerKey, own_id: &str, now_ms: i64) {
        let Some(speaker) = self.with_key(from) else {
            return;
        };
        let was_approved_here = speaker.introduced_by.is_empty();
        let heard = told.peers.into_iter().filter_map(|peer| as_told_by(from, peer, now_ms));
        let mut heard: Vec<_> = heard.collect();
        // Whoever another came through has the shorter way: when it was dropped, it has to be let in again before what
        // it introduced.
        heard.sort_by_key(|peer| peer.introduced_by.len());
        let gone = self.heard_removed(&told.removed_keys);
        // Before anything goes, because what the person approved on the other device does not go with one that had named
        // it here.
        if was_approved_here && !gone.contains(from) {
            for peer in &heard {
                self.take_first_hand(peer, &gone, from, own_id);
            }
        }
        self.ban(gone);
        let removed = told.removed_devices.into_iter();
        self.take_off(removed.map(|(id, at)| (id, time_from(at, now_ms))), own_id);
        for peer in heard {
            self.take(peer, from, own_id);
        }
    }

    /// Which of the keys another device calls `removed` are taken: always those that say something of a device here, so
    /// that a list filled up beforehand cannot keep a lost device in; others while there is room.
    fn heard_removed(&self, removed: &[PeerKey]) -> BTreeSet<PeerKey> {
        let here: BTreeSet<_> = self
            .known()
            .flat_map(|peer| {
                [&peer.key]
                    .into_iter()
                    .chain(&peer.earlier_keys)
                    .chain(&peer.introduced_by)
            })
            .collect();
        let mut taken = BTreeSet::new();
        for key in removed {
            let has_room = self.removed_keys.len() + taken.len() < MAX_REMOVED_KEYS;
            if here.contains(key) || has_room && !self.removed_keys.contains(key) {
                taken.insert(*key);
            }
        }
        taken
    }

    /// Knows `peer` through the device that speaks alone, when the person approved both that device here and `peer`
    /// there, and `peer` was known a longer way or through one of `gone`, or was dropped with one. That approval is the
    /// one that counts from then on, with its time.
    fn take_first_hand(&mut self, peer: &SyncPeer, gone: &BTreeSet<PeerKey>, from: &PeerKey, own_id: &str) {
        if peer.introduced_by.len() > 1 || !self.outlives(peer) {
            return;
        }
        if self.dropped.iter().any(|other| other.key == peer.key) {
            return self.take(peer.clone(), from, own_id);
        }
        let Some(known) = self.peers.get(&peer.install_id) else {
            return;
        };
        if known.introduced_by.is_empty() || known.key != peer.key {
            return;
        }
        if let [by] = known.introduced_by[..] {
            let stands = |by: &SyncPeer| by.introduced_by.is_empty() && !gone.contains(&by.key);
            if self.with_key(&by).is_some_and(stands) {
                return;
            }
        }
        if let Some(known) = self.peers.get_mut(&peer.install_id) {
            known.approved_at_ms = peer.approved_at_ms;
            known.introduced_by.clone_from(&peer.introduced_by);
        }
    }

    /// Takes `peer`, which the device with the key `from` named, if it may be taken: not one that was removed since it
    /// was approved, nor one that came through one that is dropped. One that is here already is replaced only when
    /// `peer` says that its key is one it had before.
    fn take(&mut self, peer: SyncPeer, from: &PeerKey, own_id: &str) {
        let is_full = self.removed_keys.len() >= MAX_REMOVED_KEYS
            || self.removed_devices.len() >= MAX_REMOVED_DEVICES
            || self.dropped.len() >= MAX_DROPPED;
        if is_full
            || peer.install_id == own_id
            || peer.key == self.key.public
            || self.is_removed(&peer.key)
            // One key is one device, or removing the one would ban the other.
            || self.is_approved(&peer.key)
            || peer.introduced_by.iter().any(|key| self.removed_keys.contains(key))
        {
            return;
        }
        if !self.outlives(&peer) {
            return self.drop_peer(peer);
        }
        let was_dropped = |key: &PeerKey| self.dropped.iter().any(|other| other.has_or_had(key));
        if peer.introduced_by.iter().any(was_dropped) {
            return;
        }
        let known = self.peers.get(&peer.install_id);
        let has_place = match known {
            None => self.peers.len() < MAX_PEERS,
            // A device does not say of itself that it has another key.
            Some(known) => known.key != *from && peer.earlier_keys.contains(&known.key),
        };
        let mut others = self.peers.values().filter(|other| other.install_id != peer.install_id);
        let is_anothers = others.any(|other| peer.earlier_keys.iter().any(|key| other.has_or_had(key)));
        if has_place && !is_anothers && !peer.earlier_keys.contains(&self.key.public) {
            self.put(peer);
        }
    }

    /// Puts `peer`, which another device still has, among the dropped: now that its keys are known, nothing comes in
    /// through it either. Not a key of a device that is here: a hostile device could name one.
    fn drop_peer(&mut self, mut peer: SyncPeer) {
        if self.dropped.iter().any(|other| other.has_or_had(&peer.key)) {
            return;
        }
        let is_free =
            |key: &PeerKey| *key != self.key.public && !self.peers.values().any(|other| other.has_or_had(key));
        peer.earlier_keys.retain(is_free);
        self.dropped.push(peer);
        self.settle();
    }

    // The tickets.

    /// Whether a device that was paired from here may still turn up.
    pub fn awaits_a_ticket(&self, now_ms: i64) -> bool {
        self.issued.iter().any(|ticket| ticket.expires_at_ms > now_ms)
    }

    pub fn issue(&mut self, ticket: Ticket, now_ms: i64) {
        self.issued.retain(|kept| kept.expires_at_ms > now_ms);
        self.issued.push(ticket);
    }

    /// Uses the ticket with this `secret` up. False when this device issued no such ticket, or too long ago.
    pub fn redeem(&mut self, secret: &[u8], now_ms: i64) -> bool {
        let is_it = |ticket: &Ticket| ticket.expires_at_ms > now_ms && ticket.is(secret);
        let used = self.issued.iter().position(is_it);
        used.map(|at| self.issued.remove(at)).is_some()
    }

    /// Takes the ticket with this `secret` back, which was not handed on after all.
    pub fn withdraw(&mut self, secret: &[u8]) {
        self.issued.retain(|ticket| !ticket.is(secret));
    }

    /// Cancels the tickets given out at or before `ms`: a device was removed then, and one of them may have gone to it.
    pub fn cancel_tickets_up_to(&mut self, ms: i64) {
        self.issued.retain(|ticket| ticket.issued_at_ms > ms);
    }

    /// Keeps the ticket that the device with this `key` will take, or none for it.
    pub fn hold(&mut self, key: PeerKey, secret: Option<TicketSecret>) {
        self.held.retain(|held| held.for_key != key);
        self.held
            .extend(secret.map(|secret| HeldTicket { for_key: key, secret }));
    }

    pub fn ticket_for(&self, key: &PeerKey) -> Option<&TicketSecret> {
        let held = self.held.iter().find(|held| held.for_key == *key);
        held.map(|held| &held.secret)
    }

    // As it is stored.

    pub fn to_json(&self) -> Zeroizing<String> {
        Zeroizing::new(serde_json::to_string(self).unwrap_or_default())
    }

    /// `None` for anything but what was written for this root.
    pub fn from_json(text: &str, root_id: &str) -> Option<Self> {
        let read: Self = serde_json::from_str(text).ok()?;
        (read.root_id == root_id).then_some(read)
    }
}

/// `peer` as the device with the key `from` names it, with that key in front of what it says the approval came through.
/// `None` when it is over a limit.
fn as_told_by(from: &PeerKey, peer: SyncPeer, now_ms: i64) -> Option<SyncPeer> {
    let introduced_by = distinct([*from].into_iter().chain(peer.introduced_by.iter().copied()));
    let is_over = peer.install_id.chars().count() > MAX_NAME
        || peer.introduced_by.len() > MAX_CHAIN
        || peer.earlier_keys.len() > MAX_CHAIN
        || introduced_by.len() > MAX_CHAIN;
    (!is_over).then(|| SyncPeer {
        device_name: peer.device_name.chars().take(MAX_NAME).collect(),
        approved_at_ms: time_from(peer.approved_at_ms, now_ms),
        introduced_by,
        ..peer
    })
}

/// Bytes of a certain length, in base64.
pub(super) mod as_text {
    use base64::{Engine, prelude::BASE64_STANDARD};
    use serde::{Deserialize, Deserializer, Serializer, de::Error};

    pub fn serialize<S: Serializer>(bytes: &[u8], serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_str(&write(bytes))
    }

    pub fn write(bytes: &[u8]) -> String {
        BASE64_STANDARD.encode(bytes)
    }

    pub fn deserialize<'de, D: Deserializer<'de>, const N: usize>(deserializer: D) -> Result<[u8; N], D::Error> {
        read(&String::deserialize(deserializer)?).ok_or_else(|| D::Error::custom("not a key"))
    }

    pub fn read<const N: usize>(text: &str) -> Option<[u8; N]> {
        BASE64_STANDARD.decode(text).ok()?.try_into().ok()
    }
}

mod as_texts {
    use base64::{Engine, prelude::BASE64_STANDARD};
    use serde::{Deserialize, Deserializer, Serializer, de::Error};

    use super::{PeerKey, as_text};

    pub fn serialize<'a, S: Serializer>(
        keys: impl IntoIterator<Item = &'a PeerKey>,
        serializer: S,
    ) -> Result<S::Ok, S::Error> {
        serializer.collect_seq(keys.into_iter().map(|key| BASE64_STANDARD.encode(key)))
    }

    pub fn deserialize<'de, D: Deserializer<'de>, T: FromIterator<PeerKey>>(deserializer: D) -> Result<T, D::Error> {
        let texts = Vec::<String>::deserialize(deserializer)?;
        let keys = texts.iter().map(|text| as_text::read(text));
        keys.collect::<Option<T>>().ok_or_else(|| D::Error::custom("not a key"))
    }
}

pub(super) mod as_secret {
    use serde::{Deserializer, Serializer};
    use zeroize::Zeroizing;

    use super::as_text;

    pub fn serialize<S: Serializer, const N: usize>(
        secret: &Zeroizing<[u8; N]>,
        serializer: S,
    ) -> Result<S::Ok, S::Error> {
        as_text::serialize(secret.as_slice(), serializer)
    }

    pub fn deserialize<'de, D: Deserializer<'de>, const N: usize>(
        deserializer: D,
    ) -> Result<Zeroizing<[u8; N]>, D::Error> {
        as_text::deserialize(deserializer).map(Zeroizing::new)
    }
}

#[cfg(test)]
#[path = "peers_tests.rs"]
mod tests;
