//! Finding the person's other devices on the network, and how often each address is worth a try.
//!
//! What is found is only that: the tag is the same for all the person's devices that day, so anybody on the network can
//! announce any number of services with it, each with any addresses. Who a device is, the connection proves. So all that
//! is kept has a limit, and is given up in a way that makes flooding it worth nothing.

use std::{
    collections::{BTreeSet, HashMap, HashSet},
    net::IpAddr,
    sync::Arc,
    time::Duration,
};

use async_trait::async_trait;
use parking_lot::Mutex;
use tokio::{sync::Notify, time::Instant};

use super::{
    address::{self, Address},
    peers::PeerKey,
};
use crate::random;

/// What devices are announced as. It is also in the Apple app's `Info.plist`: those systems answer only for the types
/// that an app lists there.
pub const SERVICE: &str = "_raindrop-sync._tcp";

/// How many devices are kept at once.
const MOST_FOUND: usize = 16;
/// How many announced addresses of one are looked at.
pub(super) const MOST_ANNOUNCED: usize = 64;
/// How many times a device may have been dialled for nothing before a new one may take its place.
const DEAD_AFTER: u32 = 3;

/// How many dials are made at once, over all names.
const MOST_DIALS: usize = 4;
/// An address that did not answer waits this long at first, and then twice as long each time, up to a minute.
const UNANSWERED: (Duration, Duration) = (Duration::from_secs(5), Duration::from_secs(60));
/// The same for one where somebody answered who is not let in.
const REFUSED: (Duration, Duration) = (Duration::from_secs(60), Duration::from_secs(600));
/// One not dialled for this long is forgotten, and no more than so many are kept.
const FORGET_AFTER: Duration = Duration::from_secs(15 * 60);
const MOST_REMEMBERED: usize = 128;

/// This device, for the person's others to find. Its name is random and new each time, and the tag follows from the
/// root and the day, so neither can be followed to the next. The device's own name and addresses, which the system adds
/// to it, can be read by anybody on the network.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Announcement {
    pub name: String,
    pub port: u16,
    /// In its TXT record as `t`, beside `v=1`.
    pub tag: String,
}

/// A service on the network, once its addresses are known.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Service {
    pub name: String,
    pub tag: String,
    /// A link-local IPv6 one has the network interface it is good on after a `%`.
    pub addresses: Vec<String>,
    pub port: u16,
}

/// The system's own DNS-SD: Bonjour, `NsdManager`, multicast DNS.
#[async_trait]
pub trait Discovery: Send + Sync {
    /// Announces this device, and tells `heard` of every [`SERVICE`] until [`stop`](Self::stop), this device's own
    /// included or not. Fails when the system has nothing of the kind, or does not let the app look.
    async fn start(&self, own: Announcement, heard: Heard) -> Result<(), String>;
    async fn stop(&self);
}

/// For a system without it. Devices then find each other only where a pairing told them.
pub struct NoDiscovery;

#[async_trait]
impl Discovery for NoDiscovery {
    async fn start(&self, _: Announcement, _: Heard) -> Result<(), String> {
        Err("there is nothing to look with".into())
    }

    async fn stop(&self) {}
}

/// What a [`Discovery`] tells of the services it finds.
#[derive(Clone)]
pub struct Heard {
    found: Arc<Mutex<Found>>,
    changed: Arc<Notify>,
}

impl Heard {
    pub fn found(&self, service: Service) {
        if self.found.lock().keep(service) {
            self.changed.notify_one();
        }
    }

    pub fn lost(&self, name: &str) {
        self.found.lock().peers.retain(|peer| peer.name != name);
    }

    /// The system does not let the app look, which some only say once the person has been asked.
    pub fn refused(&self) {
        self.found.lock().is_refused = true;
        self.changed.notify_one();
    }
}

/// Another of the person's devices, as far as its announcement says.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(super) struct FoundPeer {
    pub name: String,
    pub addresses: Vec<Address>,
    pub port: u16,
    /// How many times in a row it was dialled for nothing.
    failures: u32,
}

/// The devices found since this one was announced, in that order: the first stay, so that a flood of new names cannot
/// push a real one out.
pub(super) struct Found {
    own_name: String,
    /// Those of today and of the days beside it, as the other device's clock may be on the other side of midnight.
    tags: BTreeSet<String>,
    peers: Vec<FoundPeer>,
    pub is_refused: bool,
}

impl FoundPeer {
    pub fn new(name: &str, addresses: Vec<Address>, port: u16) -> Self {
        Self {
            name: name.to_owned(),
            addresses,
            port,
            failures: 0,
        }
    }
}

impl Found {
    pub fn new(tags: BTreeSet<String>) -> Self {
        Self {
            own_name: random::bytes::<8>().iter().map(|byte| format!("{byte:02x}")).collect(),
            tags,
            peers: Vec::new(),
            is_refused: false,
        }
    }

    pub fn own_name(&self) -> &str {
        &self.own_name
    }

    pub fn peers(&self) -> Vec<FoundPeer> {
        self.peers.clone()
    }

    /// Returns whether it is one of the person's devices, as far as it says.
    fn keep(&mut self, service: Service) -> bool {
        if service.name == self.own_name || !self.tags.contains(&service.tag) || service.port == 0 {
            return false;
        }
        let announced = service.addresses.iter().take(MOST_ANNOUNCED);
        let addresses = address::best(announced.filter_map(|text| text.parse().ok()));
        if addresses.is_empty() {
            return false;
        }
        if let Some(known) = self.peers.iter_mut().find(|peer| peer.name == service.name) {
            (known.addresses, known.port) = (addresses, service.port);
            return true;
        }
        if self.peers.len() >= MOST_FOUND {
            // Whoever came first cannot keep a real device out for ever either.
            let Some(dead) = self.peers.iter().position(|peer| peer.failures >= DEAD_AFTER) else {
                return false;
            };
            self.peers.remove(dead);
        }
        self.peers.push(FoundPeer::new(&service.name, addresses, service.port));
        true
    }

    /// What dialling the device with this name came to.
    pub fn dialled(&mut self, name: &str, was_reached: bool) {
        if let Some(peer) = self.peers.iter_mut().find(|peer| peer.name == name) {
            peer.failures = if was_reached { 0 } else { peer.failures + 1 };
        }
    }
}

pub(super) fn heard(found: Found) -> (Heard, Arc<Mutex<Found>>, Arc<Notify>) {
    let (found, changed) = (Arc::new(Mutex::new(found)), Arc::new(Notify::new()));
    let heard = Heard {
        found: found.clone(),
        changed: changed.clone(),
    };
    (heard, found, changed)
}

type Place = (Address, u16);

/// What the device that paired this one is dialled as, where it said that it would be.
pub(super) const INVITATION: &str = "invitation";

/// What is known of an address that led nowhere.
struct Tried {
    at: Instant,
    /// Not before this long after.
    wait: Duration,
}

/// Where this device has dialled, and is dialling. The back-off goes by address and port, not by name, which whoever
/// announces it changes at will.
#[derive(Default)]
pub(super) struct Dialling {
    /// The device behind each name, once a connection told.
    pub keys: HashMap<String, PeerKey>,
    tried: HashMap<Place, Tried>,
    names: BTreeSet<String>,
    places: HashSet<Place>,
}

impl Dialling {
    /// Forgets what belongs to names that are no longer announced, and the addresses not dialled for a while.
    pub fn forget(&mut self, announced: &[FoundPeer], now: Instant) {
        self.tried.retain(|_, tried| now - tried.at <= FORGET_AFTER);
        while self.tried.len() > MOST_REMEMBERED {
            let oldest = self
                .tried
                .iter()
                .min_by_key(|(_, tried)| tried.at)
                .map(|(place, _)| *place);
            oldest.map(|place| self.tried.remove(&place));
        }
        let is_there = |name: &str| name == INVITATION || announced.iter().any(|peer| peer.name == name);
        self.keys.retain(|name, _| is_there(name));
    }

    /// Lets every address be tried at once.
    pub fn start_afresh(&mut self) {
        self.tried.clear();
    }

    /// `found` in the order they are to be tried: those never tried, then those tried longest ago, so that dead ones
    /// do not keep the others waiting for a place.
    pub fn in_order(&self, mut found: Vec<FoundPeer>) -> Vec<FoundPeer> {
        found.sort_by_cached_key(|peer| {
            let tried = peer.addresses.iter().map(|address| {
                let tried = self.tried.get(&(*address, peer.port));
                tried.map(|tried| tried.at)
            });
            tried.min().flatten()
        });
        found
    }

    /// Those of `addresses` that the device with this `name` is to be dialled at now, one after the other, until
    /// [`end`](Self::end). Only the local network counts, given this device's `own`.
    pub fn begin(
        &mut self,
        name: &str,
        addresses: &[Address],
        port: u16,
        own: &[IpAddr],
        now: Instant,
    ) -> Vec<Address> {
        if self.names.len() >= MOST_DIALS || self.names.contains(name) {
            return Vec::new();
        }
        let is_due = |address: &&Address| {
            let place = (**address, port);
            let tried = self.tried.get(&place);
            address::is_local(address.ip, own)
                && !self.places.contains(&place)
                && tried.is_none_or(|tried| now - tried.at >= tried.wait)
        };
        let due: Vec<_> = addresses.iter().filter(is_due).copied().collect();
        if !due.is_empty() {
            self.names.insert(name.to_owned());
            self.places.extend(due.iter().map(|address| (*address, port)));
        }
        due
    }

    pub fn end(&mut self, name: &str, addresses: &[Address], port: u16) {
        self.names.remove(name);
        for address in addresses {
            self.places.remove(&(*address, port));
        }
    }

    pub fn led_somewhere(&mut self, address: Address, port: u16) {
        self.tried.remove(&(address, port));
    }

    /// Waits before it is dialled again: each time by what happened now, as whoever announces an address could
    /// otherwise refuse the first try to be asked again soon for ever.
    pub fn led_nowhere(&mut self, address: Address, port: u16, was_answered: bool, now: Instant) {
        let (first, most) = if was_answered { REFUSED } else { UNANSWERED };
        let place = (address, port);
        let before = self.tried.get(&place).map_or(Duration::ZERO, |tried| tried.wait);
        let wait = (before * 2).clamp(first, most);
        self.tried.insert(place, Tried { at: now, wait });
    }
}

/// The last moments that something was done, of which only so many are allowed in a while.
#[derive(Default)]
pub(super) struct Rate(Vec<Instant>);

impl Rate {
    pub fn allows(&mut self, most: usize, within: Duration, now: Instant) -> bool {
        self.0.retain(|at| now - *at < within);
        let is_allowed = self.0.len() < most;
        if is_allowed {
            self.0.push(now);
        }
        is_allowed
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tags() -> BTreeSet<String> {
        ["today".into(), "yesterday".into()].into()
    }

    fn service(name: &str, address: &str) -> Service {
        Service {
            name: name.into(),
            tag: "today".into(),
            addresses: vec![address.into()],
            port: 5000,
        }
    }

    fn names(found: &Found) -> Vec<&str> {
        found.peers.iter().map(|peer| peer.name.as_str()).collect()
    }

    #[test]
    fn only_what_may_be_one_of_the_persons_devices_is_kept() {
        let mut found = Found::new(tags());
        assert!(!found.keep(service(&found.own_name.clone(), "10.0.0.1")), "this device");
        let mut strange = service("strange", "10.0.0.1");
        strange.tag = "another".into();
        assert!(!found.keep(strange));
        assert!(!found.keep(service("nowhere", "not an address")));
        assert!(
            !found.keep(service("vague", "fe80::1")),
            "on which interface is not said"
        );
        assert!(!found.keep(Service {
            port: 0,
            ..service("closed", "10.0.0.1")
        }));
        assert!(found.keep(service("a", "fe80::1%3")));
        let mut old = service("b", "10.0.0.2");
        old.tag = "yesterday".into();
        assert!(found.keep(old));
        // It moves.
        assert!(found.keep(service("a", "10.0.0.9")));
        assert_eq!(found.peers[0].addresses, ["10.0.0.9".parse().unwrap()]);
        assert_eq!(names(&found), ["a", "b"]);
    }

    #[test]
    fn a_flood_pushes_nobody_out_and_the_dead_make_room() {
        let mut found = Found::new(tags());
        for n in 0..1000 {
            found.keep(service(&format!("x{n}"), "10.0.0.1"));
        }
        assert_eq!((found.peers.len(), names(&found)[0]), (MOST_FOUND, "x0"));
        for _ in 0..DEAD_AFTER - 1 {
            found.dialled("x3", false);
        }
        found.dialled("x3", true);
        found.dialled("x3", false);
        assert!(!found.keep(service("real", "10.0.0.2")), "it answered once");
        for _ in 0..DEAD_AFTER {
            found.dialled("x3", false);
        }
        assert!(found.keep(service("real", "10.0.0.2")));
        assert!(!names(&found).contains(&"x3") && found.peers.len() == MOST_FOUND);
    }

    struct Scene {
        dialling: Dialling,
        start: Instant,
    }

    impl Scene {
        fn new() -> Self {
            Self {
                dialling: Dialling::default(),
                start: Instant::now(),
            }
        }

        fn at(&self, seconds: u64) -> Instant {
            self.start + Duration::from_secs(seconds)
        }

        /// Whether it is dialled then.
        fn begins(&mut self, name: &str, address: &str, seconds: u64) -> bool {
            let now = self.at(seconds);
            !self
                .dialling
                .begin(name, &[address.parse().unwrap()], 5000, &[], now)
                .is_empty()
        }

        fn ends(&mut self, name: &str, address: &str, was_answered: bool, seconds: u64) {
            let (address, now) = (address.parse().unwrap(), self.at(seconds));
            self.dialling.led_nowhere(address, 5000, was_answered, now);
            self.dialling.end(name, &[address], 5000);
        }

        /// When an address is dialled that always leads nowhere, tried every five seconds.
        fn times(&mut self, was_answered: impl Fn(usize) -> bool) -> Vec<u64> {
            let mut times = Vec::new();
            for seconds in (0..2000).step_by(5) {
                if self.begins("a", "10.1.1.1", seconds) {
                    times.push(seconds);
                    self.ends("a", "10.1.1.1", was_answered(times.len()), seconds);
                }
            }
            times
        }
    }

    #[test]
    fn an_address_that_leads_nowhere_is_tried_less_and_less_often() {
        let unanswered = Scene::new().times(|_| false);
        assert_eq!(unanswered[..7], [0, 5, 15, 35, 75, 135, 195]);
        let refused = Scene::new().times(|_| true);
        assert_eq!(refused[..6], [0, 60, 180, 420, 900, 1500]);
        // Not to answer once does not make one that answers asked sooner.
        let mixed = Scene::new().times(|dial| dial > 1);
        assert_eq!(mixed[..4], [0, 5, 65, 185]);
    }

    #[test]
    fn an_address_keeps_its_wait_under_another_name() {
        let mut scene = Scene::new();
        assert!(scene.begins("a", "10.1.1.1", 0));
        assert!(!scene.begins("b", "10.1.1.1", 0), "it is being dialled");
        scene.ends("a", "10.1.1.1", false, 0);
        assert!(!scene.begins("b", "10.1.1.1", 4));
        assert!(scene.begins("b", "10.1.1.1", 6));
        assert!(!scene.begins("c", "10.1.1.1", 6), "once, and not once for each name");
    }

    #[test]
    fn only_the_local_network_is_dialled_and_not_too_much_at_once() {
        let mut scene = Scene::new();
        for elsewhere in ["8.8.8.8", "2001:db8::1", "100.64.1.1"] {
            assert!(!scene.begins("web", elsewhere, 0), "{elsewhere}");
        }
        for n in 1..=MOST_DIALS {
            assert!(scene.begins(&format!("x{n}"), &format!("10.0.0.{n}"), 0));
        }
        assert!(!scene.begins("one too many", "10.0.0.9", 0));
        scene.ends("x1", "10.0.0.1", false, 0);
        assert!(scene.begins("the next", "10.0.0.9", 0));
    }

    #[test]
    fn what_was_tried_longest_ago_is_first_and_old_addresses_are_forgotten() {
        let mut scene = Scene::new();
        let mut found = Found::new(tags());
        for (name, address) in [("a", "10.0.0.1"), ("b", "10.0.0.2"), ("c", "10.0.0.3")] {
            found.keep(service(name, address));
        }
        scene.ends("a", "10.0.0.1", false, 20);
        scene.ends("c", "10.0.0.3", false, 10);
        let order = scene.dialling.in_order(found.peers());
        assert_eq!(
            order.iter().map(|peer| peer.name.as_str()).collect::<Vec<_>>(),
            ["b", "c", "a"]
        );

        scene.dialling.keys.insert("a".into(), [1; 32]);
        scene.dialling.keys.insert("gone".into(), [2; 32]);
        for n in 0..200 {
            scene.ends("x", &format!("10.1.0.{n}"), false, 30);
        }
        let now = scene.at(40);
        scene.dialling.forget(&found.peers(), now);
        assert_eq!(scene.dialling.keys.len(), 1);
        assert_eq!(scene.dialling.tried.len(), MOST_REMEMBERED);
        let later = scene.at(40) + FORGET_AFTER;
        scene.dialling.forget(&found.peers(), later);
        assert!(scene.dialling.tried.is_empty());
    }

    #[test]
    fn only_so_many_are_allowed_in_a_while() {
        let (mut rate, start) = (Rate::default(), Instant::now());
        let minute = Duration::from_secs(60);
        assert!((0..10).all(|_| rate.allows(10, minute, start)));
        assert!(!rate.allows(10, minute, start + minute / 2));
        assert!(rate.allows(10, minute, start + minute));
    }
}
