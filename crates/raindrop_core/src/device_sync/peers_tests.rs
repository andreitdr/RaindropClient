//! Holding the root is not enough, a ticket works once, and a device that was taken off never comes back by itself.

use super::*;
use crate::time::now_ms;

const HOUR: i64 = 60 * 60 * 1000;

fn key(n: u8) -> PeerKey {
    [n; 32]
}

fn sync_key(secret: u8, public: u8) -> SyncKey {
    SyncKey {
        secret: Zeroizing::new(key(secret)),
        public: key(public),
    }
}

fn fresh() -> SyncPeers {
    SyncPeers::new("root".into(), sync_key(100, 101))
}

fn peer(id: &str, n: u8) -> SyncPeer {
    SyncPeer {
        install_id: id.into(),
        key: key(n),
        device_name: format!("the {id}"),
        approved_at_ms: 1,
        introduced_by: Vec::new(),
        earlier_keys: Vec::new(),
    }
}

impl SyncPeer {
    fn at(self, approved_at_ms: i64) -> Self {
        Self { approved_at_ms, ..self }
    }

    fn via(self, keys: impl IntoIterator<Item = u8>) -> Self {
        let introduced_by = keys.into_iter().map(key).collect();
        Self { introduced_by, ..self }
    }

    fn was(self, keys: impl IntoIterator<Item = u8>) -> Self {
        let earlier_keys = keys.into_iter().map(key).collect();
        Self { earlier_keys, ..self }
    }
}

/// Each change gives another list, so that several can follow from one.
impl SyncPeers {
    fn with(&self, change: impl FnOnce(&mut Self)) -> Self {
        let mut next = self.clone();
        change(&mut next);
        next
    }

    fn approving(&self, peers: impl IntoIterator<Item = SyncPeer>) -> Self {
        self.with(|list| peers.into_iter().for_each(|peer| list.approve(peer)))
    }

    fn removing<'a>(&self, ids: impl IntoIterator<Item = &'a str>) -> Self {
        self.with(|list| list.remove(ids, now_ms()))
    }

    /// What is made of `peers`, said by the device with the key `from`, and of the keys it says were removed.
    fn told_by(&self, from: u8, peers: impl IntoIterator<Item = SyncPeer>, removed: &[u8]) -> Self {
        let told = Told {
            peers: peers.into_iter().collect(),
            removed_keys: removed.iter().map(|n| key(*n)).collect(),
            ..Told::default()
        };
        self.with(|list| list.learn(told, &key(from), "me", now_ms()))
    }

    /// What is made of all that the device with the list `other` and the key `from` tells.
    fn hearing(&self, other: &Self, from: u8) -> Self {
        let told = Told {
            peers: other.told(),
            removed_keys: other.removed_keys.iter().copied().collect(),
            removed_devices: other.removed_devices.clone(),
        };
        self.with(|list| list.learn(told, &key(from), "me", now_ms()))
    }

    /// The vault on its own calls `ids` removed.
    fn vault_says(&self, ids: &[&str], at: i64) -> Self {
        self.with(|list| list.take_off(ids.iter().map(|id| ((*id).to_owned(), at)), "me"))
    }

    fn ids(&self) -> Vec<&str> {
        self.peers.keys().map(String::as_str).collect()
    }

    fn has(&self, n: u8) -> bool {
        self.is_approved(&key(n))
    }

    fn bans(&self, n: u8) -> bool {
        self.is_removed(&key(n))
    }

    fn way_to(&self, id: &str) -> Vec<u8> {
        self.peers[id].introduced_by.iter().map(|key| key[0]).collect()
    }
}

#[test]
fn a_device_is_approved_by_its_key() {
    let list = fresh().approving([peer("laptop", 1)]);
    assert!(list.has(1) && !list.has(2));
    assert_eq!(list.with_key(&key(1)).unwrap().device_name, "the laptop");
    assert_eq!(fresh().approving([peer("me", 101)]).ids(), [""; 0], "not itself");
}

#[test]
fn a_removed_device_is_never_approved_again_by_anybody() {
    let removed = fresh().approving([peer("lost", 1)]).removing(["lost", "unknown"]);
    assert!(!removed.has(1));
    assert_eq!(removed.approving([peer("lost", 1)]).ids(), [""; 0]);
    let told = removed
        .approving([peer("laptop", 3)])
        .told_by(3, [peer("lost", 1)], &[]);
    assert_eq!(told.ids(), ["laptop"]);
    assert!(
        removed.approving([peer("lost", 2)]).has(2),
        "paired again it has a new key"
    );
}

#[test]
fn a_device_paired_again_is_known_by_its_new_key_everywhere() {
    let others = fresh().approving([peer("tablet", 1), peer("x", 5), peer("phone", 7)]);
    // The phone pairs the tablet again, and tells the others.
    let phone = fresh().approving([peer("tablet", 1), peer("tablet", 2)]);
    assert!(phone.bans(1));
    let told = others.hearing(&phone, 7);
    assert!(told.has(2) && !told.has(1) && told.has(5) && told.bans(1));
    assert!(!told.approving([peer("tablet", 1)]).has(1));
}

#[test]
fn it_learns_from_an_approved_device_who_else_is_and_who_no_longer() {
    let list = fresh().approving([peer("laptop", 1), peer("old", 2)]);
    let learned = list.told_by(1, [peer("tablet", 3), peer("laptop", 9), peer("me", 4)], &[2]);
    assert_eq!(learned.ids(), ["laptop", "tablet"]);
    assert!(learned.has(1) && !learned.has(9), "the key the person approved stays");
    assert!(learned.bans(2));

    let list = fresh().approving([peer("friend", 2)]);
    assert!(list.told_by(9, [peer("a", 10)], &[2]) == list, "not from a stranger");
    let gone = list.approving([peer("lost", 1)]).removing(["lost"]);
    assert!(gone.told_by(1, [peer("a", 10)], &[2]) == gone);
}

mod what_goes_with_a_device {
    use super::*;

    fn lost() -> SyncPeer {
        peer("lost", 1)
    }

    fn friend() -> SyncPeer {
        peer("friend", 2)
    }

    #[test]
    fn the_key_the_connection_proved_is_in_front() {
        let both = fresh().approving([lost(), friend()]);
        assert_eq!(both.way_to("lost"), [0; 0]);
        let told = [peer("a", 10), peer("b", 11).via([12, 13]), peer("c", 14).via([2])];
        let list = both.told_by(1, told, &[]);
        assert_eq!(list.way_to("a"), [1]);
        assert_eq!(list.way_to("b"), [1, 12, 13]);
        assert_eq!(list.way_to("c"), [1, 2], "it cannot blame another alone");
    }

    #[test]
    fn all_it_introduced_also_through_others_goes_for_good() {
        let list = fresh().approving([lost(), friend()]);
        let list = list.told_by(1, [peer("planted", 10)], &[]);
        // That one names another, and leaves out where it came from itself.
        let list = list.told_by(10, [peer("deeper", 11)], &[]);
        let list = list.told_by(11, [peer("deepest", 12)], &[]);
        assert_eq!(list.peers.len(), 5);
        let through = |id| {
            let gone = list.introduced_through(id).into_iter();
            gone.map(|peer| peer.install_id.as_str()).collect::<Vec<_>>()
        };
        assert_eq!(through("lost"), ["deeper", "deepest", "planted"]);
        assert_eq!(through("friend"), [""; 0]);
        assert_eq!(through("nobody"), [""; 0]);

        let after = list.removing(["lost"]);
        assert_eq!(after.ids(), ["friend"]);
        for n in [1, 10, 11, 12] {
            assert!(after.bans(n));
            assert_eq!(after.told_by(2, [peer("again", n)], &[]).ids(), ["friend"]);
        }
    }

    #[test]
    fn also_when_it_was_planted_on_another_device() {
        let others = fresh().approving([lost()]).told_by(1, [peer("planted", 10)], &[]);
        let here = fresh().approving([friend()]).hearing(&others, 2);
        assert_eq!(here.way_to("planted"), [2, 1]);
        assert_eq!(here.removing(["lost"]).ids(), ["friend"]);

        // Told only afterwards, by a friend that has not heard of the removal.
        let late = fresh().approving([friend(), lost()]).removing(["lost"]);
        let told = late.hearing(&others, 2);
        assert_eq!(told.ids(), ["friend"]);
        assert!(!told.bans(10), "the person may approve it there yet");
        let approved = others.approving([peer("planted", 10)]);
        assert_eq!(told.hearing(&approved, 2).way_to("planted"), [2]);
    }

    #[test]
    fn also_on_a_device_that_learned_it_from_this_one() {
        let here = fresh().approving([lost()]).told_by(1, [peer("planted", 10)], &[]);
        let third = fresh().approving([peer("here", 5)]).hearing(&here, 5);
        assert_eq!(third.ids(), ["here", "lost", "planted"]);
        assert_eq!(third.hearing(&here.removing(["lost"]), 5).ids(), ["here"]);
        // Hearing of the lost one alone is enough.
        let after = third.told_by(5, [], &[1]);
        assert_eq!(after.ids(), ["here"]);
        assert!(after.bans(10));
    }

    #[test]
    fn also_when_the_device_in_between_is_not_known_here() {
        // There, it was planted by one the lost device had planted.
        let there = fresh().approving([lost()]).told_by(1, [peer("between", 10)], &[]);
        let there = there.told_by(10, [peer("planted", 11)], &[]);
        assert_eq!(there.way_to("planted"), [10]);
        // Here, the one in between has the id of another device.
        let here = fresh().approving([friend(), lost(), peer("between", 20)]);
        let here = here.hearing(&there, 2);
        assert!(here.has(11));
        assert_eq!(here.removing(["lost"]).ids(), ["between", "friend"]);
    }

    #[test]
    fn but_not_one_the_person_approved_here_whoever_else_named_it() {
        let real = || peer("real", 10);
        let before = fresh().approving([lost()]).told_by(1, [real()], &[]);
        let before = before.approving([real()]);
        let after = fresh().approving([lost(), real()]).told_by(1, [real()], &[]);
        for list in [before, after] {
            assert_eq!(list.way_to("real"), [0; 0]);
            assert_eq!(list.removing(["lost"]).ids(), ["real"]);
        }
        // Nor when the lost one gave it another id: that would ban its key.
        let alias = fresh().approving([lost()]).told_by(1, [peer("alias", 10)], &[]);
        let alias = alias.approving([real()]);
        let late = fresh().approving([real(), lost()]).told_by(1, [peer("alias", 10)], &[]);
        for list in [alias, late] {
            assert_eq!(list.ids(), ["lost", "real"]);
            assert!(list.removing(["lost"]).has(10));
        }
    }

    #[test]
    fn nor_one_the_person_approved_on_a_device_that_stays() {
        let real = || peer("real", 10);
        let both = fresh().approving([lost(), friend()]);
        let long = both.told_by(1, [real().via([2])], &[]);
        assert_eq!(long.told_by(2, [real()], &[]).way_to("real"), [2]);
        // At the latest together with the removal.
        let named = both.told_by(1, [real()], &[]);
        assert_eq!(named.told_by(2, [real()], &[]).way_to("real"), [1]);
        let after = named.told_by(2, [real()], &[1]);
        assert_eq!(after.ids(), ["friend", "real"]);
        assert_eq!(after.way_to("real"), [2]);
    }

    #[test]
    fn two_that_name_each_other_do_not_get_rid_of_who_named_them() {
        let planted = [lost(), peer("a", 10).via([1]), peer("b", 11).via([1])];
        let list = fresh().approving([friend()]).told_by(2, planted, &[]);
        let list = list.told_by(10, [peer("b", 11), peer("a", 10)], &[]);
        let list = list.told_by(11, [peer("a", 10), peer("b", 11)], &[]);
        assert_eq!((list.way_to("a"), list.way_to("b")), (vec![2, 1], vec![2, 1]));
        assert_eq!(list.removing(["lost"]).ids(), ["friend"]);
    }

    /// The tablet introduced the laptop here.
    fn tablet() -> SyncPeers {
        fresh()
            .approving([peer("tablet", 3)])
            .told_by(3, [peer("laptop", 10)], &[])
    }

    #[test]
    fn a_device_paired_again_keeps_what_it_introduced() {
        let again = tablet().approving([peer("tablet", 4)]);
        assert_eq!(again.ids(), ["laptop", "tablet"]);
        assert!(again.bans(3) && again.has(4));
        // And again, until it is lost.
        let twice = again.approving([peer("tablet", 5)]);
        assert!(twice.has(10));
        let gone = twice.removing(["tablet"]);
        assert_eq!(gone.ids(), [""; 0]);
        assert!([3, 4, 5, 10].into_iter().all(|n| gone.bans(n)));

        // On a device that hears of it.
        let here = tablet().approving([friend()]).hearing(&again, 2);
        assert!(here.has(4) && here.has(10) && here.bans(3));
        assert_eq!(here.removing(["tablet"]).ids(), ["friend"]);

        // And on the one it introduced, which knows the others by it.
        let laptop = fresh().approving([peer("tablet", 3)]);
        let laptop = laptop.told_by(3, [peer("phone", 6)], &[]);
        let phone = fresh().approving([peer("tablet", 3), peer("tablet", 4)]);
        let told = laptop.hearing(&phone, 6);
        assert!(told.has(6) && told.has(4) && !told.has(3));
    }

    #[test]
    fn but_not_when_it_was_removed_in_between() {
        // What it had planted here while it was gone is something the others never heard of.
        let there = fresh().approving([peer("tablet", 3)]).removing(["tablet"]);
        let there = there.approving([peer("tablet", 4)]);
        let here = tablet().approving([friend()]).hearing(&there, 2);
        assert!(here.has(4) && !here.has(10) && here.bans(10));
    }

    #[test]
    fn one_it_planted_cannot_save_itself_by_saying_so() {
        let planted = fresh().approving([lost(), friend()]);
        let planted = planted.told_by(1, [peer("planted", 10)], &[]);
        // It says that the lost device has another key now, which it names.
        let claimed = planted.told_by(10, [peer("lost", 11).was([1])], &[]);
        assert!(claimed.has(11));
        for list in [&planted, &claimed] {
            assert_eq!(list.removing(["lost"]).ids(), ["friend"]);
            assert_eq!(list.told_by(2, [], &[1]).ids(), ["friend"]);
        }
        let own = planted.told_by(1, [peer("lost", 11).was([1])], &[]);
        assert!(!own.has(11), "it cannot say so of itself at all");
    }

    #[test]
    fn nor_lose_the_device_that_had_planted_the_key_before() {
        // Planted as the tablet, before the person ever paired the tablet.
        let list = fresh().approving([lost()]).told_by(1, [peer("tablet", 10)], &[]);
        let list = list.told_by(10, [peer("planted", 11)], &[]);
        let list = list.approving([peer("tablet", 4)]);
        assert_eq!(list.way_to("planted"), [10, 1]);
        let through: Vec<_> = list.introduced_through("lost");
        assert_eq!((through.len(), through[0].key), (1, key(11)));
        assert_eq!(list.removing(["lost"]).ids(), ["tablet"]);
        // The same where it is only heard of.
        let there = fresh().approving([lost(), friend()]);
        let there = there.told_by(1, [peer("tablet", 10)], &[]);
        let there = there.told_by(10, [peer("planted", 11)], &[]);
        let there = there.told_by(2, [peer("tablet", 4).was([10])], &[]);
        assert_eq!(there.removing(["lost"]).ids(), ["friend", "tablet"]);
    }

    #[test]
    fn nor_lean_on_a_device_that_is_approved_anyway() {
        let list = fresh().approving([lost(), friend(), peer("real", 5)]);
        let list = list.told_by(1, [peer("planted", 10)], &[]);
        // As if the approved one were what the lost one became.
        let claimed = list.told_by(2, [peer("lost", 5).was([1])], &[]);
        assert_eq!(claimed.peers["lost"].key, key(1));
        assert_eq!(claimed.removing(["lost"]).ids(), ["friend", "real"]);
        // Nor may it call the key of an approved one an earlier one of its own.
        let taking = list.told_by(1, [peer("other", 12).was([5])], &[]);
        assert!(!taking.peers.contains_key("other") && taking.has(5));
    }

    #[test]
    fn a_list_over_a_limit_is_taken_as_far_as_it_goes() {
        let one = fresh().approving([friend()]);
        let odd = |id: &str| SyncPeer {
            device_name: "\u{1F4BB}".repeat(100),
            ..peer(id, 10)
        };
        for refused in [odd(&"x".repeat(65)), odd("odd").via(20..28), odd("odd").was(20..29)] {
            assert_eq!(one.told_by(2, [refused], &[]).ids(), ["friend"]);
        }
        let long = "x".repeat(64);
        let taken = one.told_by(2, [odd(&long).via(20..27)], &[]);
        assert_eq!(taken.peers[&long].introduced_by.len(), 8);
        assert_eq!(taken.peers[&long].device_name, "\u{1F4BB}".repeat(64));

        // Devices: the person's own approvals fit all the same.
        let many = (0..50).map(|n| peer(&format!("d{n}"), 110 + n));
        let full = one.told_by(2, many, &[]);
        assert_eq!(full.peers.len(), MAX_PEERS);
        assert_eq!(full.approving([peer("mine", 3)]).peers.len(), MAX_PEERS + 1);

        // Removed keys: the person's own fit, and so do those of a device here.
        let junk = (0..2000_u16).map(|n| {
            let mut made_up = key(1);
            made_up[..2].copy_from_slice(&n.to_be_bytes());
            made_up
        });
        let told = Told {
            removed_keys: junk.collect(),
            ..Told::default()
        };
        let junk = one.approving([lost()]);
        let junk = junk.with(|list| list.learn(told, &key(1), "me", now_ms()));
        assert_eq!(junk.removed_keys.len(), MAX_REMOVED_KEYS);
        assert!(junk.removing(["lost"]).bans(1));
        assert_eq!(junk.told_by(2, [], &[1]).ids(), ["friend"]);
    }

    #[test]
    fn a_device_paired_again_many_times_keeps_its_last_few_keys() {
        let list = fresh().approving((20..32).map(|n| peer("tablet", n)));
        let earlier: Vec<_> = list.peers["tablet"].earlier_keys.iter().map(|key| key[0]).collect();
        assert_eq!(earlier, [30, 29, 28, 27, 26, 25, 24, 23]);
        assert!((20..31).all(|n| list.bans(n)), "none of them comes back");
    }
}

mod removed_and_when {
    use super::*;

    /// Approved yesterday, the lost one naming another it planted.
    fn at_yesterday(id: &str, n: u8, now: i64) -> SyncPeer {
        peer(id, n).at(now - 24 * HOUR)
    }

    struct Scene {
        now: i64,
        /// Had the lost one, the tablet, the phone and what was planted.
        laptop_had: SyncPeers,
        /// Has since heard it from the vault alone.
        laptop: SyncPeers,
        /// Has heard nothing yet.
        tablet: SyncPeers,
    }

    impl Scene {
        fn new() -> Self {
            let now = now_ms();
            let yesterday = |id, n| at_yesterday(id, n, now);
            let had = fresh().approving([yesterday("lost", 1), yesterday("tablet", 2), yesterday("phone", 3)]);
            let laptop_had = Self::planting(&had, now);
            Self {
                now,
                laptop: laptop_had.vault_says(&["lost"], now),
                laptop_had,
                tablet: Self::planting(&fresh().approving([yesterday("lost", 1), yesterday("phone", 3)]), now),
            }
        }

        fn planting(list: &SyncPeers, now: i64) -> SyncPeers {
            list.told_by(1, [peer("planted", 10).at(now + 23 * HOUR)], &[])
        }

        fn yesterday(&self, id: &str, n: u8) -> SyncPeer {
            at_yesterday(id, n, self.now)
        }
    }

    #[test]
    fn it_goes_by_the_vault_alone_with_what_came_through_it_and_nothing_is_banned() {
        let scene = Scene::new();
        let (laptop_had, laptop) = (&scene.laptop_had, &scene.laptop);
        assert!(laptop_had.peers.contains_key("planted"));
        assert_eq!(laptop.ids(), ["phone", "tablet"]);
        assert!(laptop.removed_keys.is_empty() && !laptop.bans(1));
        assert!(laptop.vault_says(&["lost"], scene.now) == *laptop, "heard once");
        let before = laptop_had.vault_says(&["lost"], scene.now - 24 * HOUR - 1);
        assert_eq!(before.peers.len(), 4, "approved since");
    }

    #[test]
    fn it_does_not_come_back_by_a_device_that_has_not_heard_which_hears_of_it_instead() {
        let scene = Scene::new();
        let met = scene.laptop.hearing(&scene.tablet, 2);
        assert_eq!(met.ids(), ["phone", "tablet"]);
        let heard = scene.tablet.approving([peer("laptop", 4)]).hearing(&met, 4);
        assert_eq!(heard.ids(), ["laptop", "phone", "tablet"]);
        assert!(heard.removed_keys.is_empty(), "it does not travel as a ban");
    }

    #[test]
    fn it_is_banned_with_all_it_brought_once_the_device_it_was_removed_on_says_so() {
        let scene = Scene::new();
        let removed = fresh().approving([scene.yesterday("lost", 1), peer("laptop", 4)]);
        let removed = removed.removing(["lost"]);
        let met = scene.laptop.hearing(&removed, 3);
        assert_eq!(met.ids(), ["laptop", "phone", "tablet"]);
        assert!(met.bans(1) && met.bans(10) && met.dropped.is_empty());
        // The same as when the vault had said nothing before.
        let once = scene.laptop_had.hearing(&removed, 3);
        assert_eq!((met.ids(), &met.removed_keys), (once.ids(), &once.removed_keys));
        // Nor is there a difference when the person removes it here.
        assert_eq!(scene.laptop.removing(["lost"]).removed_keys, once.removed_keys);
    }

    #[test]
    fn it_is_kept_out_by_its_id_where_its_key_was_never_seen() {
        let scene = Scene::new();
        // Removed on the phone, which only ever saw it in the vault.
        let phone = fresh().approving([scene.yesterday("tablet", 2)]).removing(["lost"]);
        let met = phone.hearing(&scene.tablet, 2);
        assert_eq!(met.ids(), ["phone", "tablet"]);
        // From then on its key is no way in, whoever names what it planted.
        let other = fresh().approving([peer("tablet", 2), scene.yesterday("phone", 3)]);
        let told = other.told_by(3, [peer("planted", 10).via([1]).at(scene.now + 23 * HOUR)], &[]);
        assert!(told.has(10));
        let met = met.approving([scene.yesterday("phone", 3)]);
        assert!(!met.hearing(&told, 3).has(10));
    }

    #[test]
    fn it_is_not_let_in_by_an_old_approval_that_is_heard_of_late() {
        let Scene { now, .. } = Scene::new();
        let tablet = || fresh().approving([at_yesterday("tablet", 2, now)]);
        let telling = |list: &SyncPeers, at| {
            let told = Told {
                peers: vec![peer("lost", 1).at(at)],
                ..Told::default()
            };
            list.with(|list| list.learn(told, &key(2), "me", now))
        };
        let here = tablet().vault_says(&["lost"], now);
        // None said, or one that nobody's clock has, is the oldest there is.
        for at in [now - 24 * HOUR, now, 0, -5, now + 25 * HOUR, i64::MAX] {
            assert_eq!(telling(&here, at).ids(), ["tablet"], "{at}");
        }
        assert_eq!(telling(&here, now + 1).ids(), ["lost", "tablet"]);
        // Without a removal, any of them is let in, and the next one counts.
        let known = telling(&tablet(), now + 25 * HOUR);
        assert_eq!(known.peers["lost"].approved_at_ms, 0);
        assert_eq!(known.vault_says(&["lost"], 1).ids(), ["tablet"]);
    }

    #[test]
    fn it_keeps_the_time_it_was_approved_whatever_later_one_is_named() {
        let scene = Scene::new();
        let (at, ahead) = (scene.now - 5 * HOUR, scene.now + 23 * HOUR);
        let here = fresh().approving([scene.yesterday("tablet", 2), scene.yesterday("phone", 3)]);
        let here = here.told_by(2, [peer("watch", 7).at(at)], &[]);
        let again = here.told_by(3, [peer("watch", 7).at(ahead), peer("tablet", 2).at(ahead)], &[]);
        assert_eq!(again.peers["watch"].approved_at_ms, at);
        assert_eq!(again.peers["tablet"].approved_at_ms, scene.now - 24 * HOUR);
        assert_eq!(again.vault_says(&["watch", "tablet"], scene.now).ids(), ["phone"]);
        // The approval that takes the place of a longer way brings its own.
        let planted = fresh().approving([scene.yesterday("lost", 1), scene.yesterday("tablet", 2)]);
        let told = Told {
            peers: vec![peer("planted", 10).at(at)],
            removed_devices: [("lost".to_owned(), scene.now)].into(),
            ..Told::default()
        };
        let own = Scene::planting(&planted, scene.now).with(|list| list.learn(told, &key(2), "me", now_ms()));
        assert_eq!(own.ids(), ["planted", "tablet"]);
        assert_eq!(own.peers["planted"].approved_at_ms, at);
    }

    #[test]
    fn when_it_is_every_device_each_can_be_approved_again_and_that_sticks() {
        let scene = Scene::new();
        let ahead = scene.now + 23 * HOUR;
        let all = ["lost", "tablet", "phone", "planted", "me"];
        let none = scene.laptop_had.vault_says(&all, ahead);
        assert!(none.peers.is_empty() && none.removed_keys.is_empty());
        assert!(!none.removed_devices.contains_key("me"));

        let again = none.approving([peer("phone", 3).at(scene.now)]);
        assert!(again.has(3));
        assert_eq!(again.peers["phone"].approved_at_ms, ahead + 1);
        // The entry is still in the vault, or comes back with an older copy.
        assert!(again.vault_says(&all, ahead) == again);
        // And it is let in by the others, which had dropped it as well.
        let tablet = fresh().approving([peer("laptop", 4), scene.yesterday("phone", 3)]);
        let tablet = tablet.vault_says(&["phone"], ahead);
        assert!(!tablet.has(3) && tablet.hearing(&again, 4).has(3));
    }

    #[test]
    fn it_is_let_in_everywhere_once_it_is_paired_again() {
        let scene = Scene::new();
        // On the phone, which had it removed by the vault alone, or for good.
        let had = fresh().approving([scene.yesterday("lost", 1), peer("laptop", 4)]);
        for phone in [had.vault_says(&["lost"], scene.now), had.removing(["lost"])] {
            let paired = phone.approving([peer("lost", 5).at(scene.now)]);
            assert!(paired.has(5));
            // One that heard by the vault, and one that heard nothing.
            for there in [&scene.laptop, &scene.laptop_had] {
                let met = there.hearing(&paired, 3);
                assert!(met.has(5) && !met.has(1));
                assert!(!met.has(10), "planted before");
                assert!(met.vault_says(&["lost"], scene.now).has(5));
            }
        }
    }

    #[test]
    fn it_takes_no_real_device_with_it_that_was_approved_on_one_that_stays() {
        let scene = Scene::new();
        let real = || scene.yesterday("real", 20);
        let here = scene.laptop_had.told_by(1, [real()], &[]);
        let here = here.vault_says(&["lost"], scene.now);
        assert!(!here.has(20));
        let phone = fresh().approving([real(), scene.yesterday("lost", 1)]);
        assert!(here.hearing(&phone, 3).peers.contains_key("real"));
        // Also when the phone says in one breath that the lost one is removed.
        let met = here.hearing(&phone.removing(["lost"]), 3);
        assert_eq!(met.way_to("real"), [3]);
        assert!(met.bans(1));
    }

    #[test]
    fn it_brings_back_what_it_had_introduced_once_it_is_approved_again() {
        let scene = Scene::new();
        let again = scene.laptop.approving([peer("lost", 1).at(scene.now)]);
        assert!(again.has(1) && Scene::planting(&again, scene.now).has(10));
        // Also where both are only heard of, whichever is named first, and from a device that is itself only known
        // through another.
        let watch = scene.laptop.told_by(2, [scene.yesterday("watch", 7)], &[]);
        for (list, from) in [(&scene.laptop, 3), (&watch, 7)] {
            let named = [
                scene.yesterday("planted", 10).via([1]),
                peer("lost", 1).at(scene.now + 1),
            ];
            let told = list.told_by(from, named, &[]);
            assert!(told.has(1) && told.has(10) && told.dropped.is_empty());
        }
    }

    #[test]
    fn it_is_let_in_again_under_a_new_key_and_the_others_learn_it() {
        let scene = Scene::new();
        // The laptop (key 101) had the device "lost" (key 1) and the tablet (key 3); the tablet knows nothing of the
        // removal.
        let had = fresh().approving([scene.yesterday("lost", 1), peer("tablet", 3)]);
        let tablet = SyncPeers::new("root".into(), sync_key(53, 3));
        let tablet = tablet.approving([peer("laptop", 101), peer("lost", 1)]);
        let banned = had.removing(["lost"]);
        let old = banned.approving([peer("lost", 1).at(scene.now)]);
        assert_eq!(old.ids(), ["tablet"], "the old key is out for good");

        for laptop in [had.vault_says(&["lost"], scene.now), banned] {
            // It shows up with a key nobody knows, and the person compares the numbers on the laptop.
            let again = laptop.approving([peer("lost", 5).at(scene.now)]);
            assert!(again.has(5) && !again.bans(5));
            // The tablet is told by the laptop, whether it heard of the removal first or not.
            for there in [&tablet, &tablet.hearing(&laptop, 101)] {
                let met = there.hearing(&again, 101);
                assert!(met.has(5) && !met.has(1));
                assert_eq!(met.peers["lost"].key, key(5));
            }
            assert!(again.vault_says(&["lost"], scene.now).has(5));
        }
    }

    #[test]
    fn starting_over_keeps_what_is_known_of_the_removed_and_approves_nobody() {
        let scene = Scene::new();
        let before = scene
            .laptop
            .removing(["tablet"])
            .approving([peer("watch", 7).at(scene.now)]);
        let before = before.with(|list| {
            list.issue(Ticket::new(scene.now), scene.now);
            list.hold(key(7), Some(Zeroizing::new([8; 16])));
        });
        assert!(!before.dropped.is_empty() && !before.removed_keys.is_empty());
        let after = before.start_over(sync_key(60, 6));
        assert!(after.key == sync_key(60, 6) && after.peers.is_empty());
        assert!(!after.awaits_a_ticket(scene.now) && after.ticket_for(&key(7)).is_none());
        assert_eq!(after.removed_keys, before.removed_keys);
        assert_eq!(after.removed_devices, before.removed_devices);
        assert_eq!(after.dropped, before.dropped);
        let banned = before.removing(["lost"]).start_over(sync_key(60, 6));
        assert!(banned.bans(1));
        assert!(banned.approving([peer("lost", 1).at(scene.now + 1)]).peers.is_empty());
    }

    #[test]
    fn it_is_no_way_to_get_rid_of_another_device_by_its_key() {
        let scene = Scene::new();
        // As if the lost one had the keys of the phone, now and before.
        let named = [scene.yesterday("lost", 3), scene.yesterday("lost", 30).was([3])];
        let met = scene.laptop.told_by(2, named, &[]);
        assert!(met.has(3) && !met.bans(3));
    }

    #[test]
    fn it_is_remembered_up_to_a_limit_over_which_nobody_new_is_learned() {
        let scene = Scene::new();
        let made_up = (0..2000).map(|n| (format!("made up {n}"), scene.now));
        let made_up = [("x".repeat(65), scene.now)].into_iter().chain(made_up);
        let full = scene.laptop.with(|list| list.take_off(made_up, "me"));
        assert_eq!(full.removed_devices.len(), MAX_REMOVED_DEVICES);
        assert!(!full.removed_devices.contains_key(&"x".repeat(65)));
        let watch = || peer("watch", 7).at(scene.now);
        assert!(!full.told_by(2, [watch()], &[]).has(7));
        // What the person does here fits, and so does one that is here.
        let full = full.approving([watch()]).removing(["never met"]);
        assert!(full.has(7) && full.removed_devices.contains_key("never met"));
        assert_eq!(full.vault_says(&["watch"], scene.now + 1).ids(), ["phone", "tablet"]);
    }
}

#[test]
fn a_ticket_works_once_and_not_for_ever() {
    let now = now_ms();
    let (long, short) = (
        Ticket::new(now),
        Ticket {
            expires_at_ms: now + HOUR,
            ..Ticket::new(now)
        },
    );
    let list = fresh().with(|list| {
        list.issue(long.clone(), now);
        list.issue(short.clone(), now);
    });
    let redeem = |list: &SyncPeers, secret: &[u8], at| {
        let mut used = list.clone();
        used.redeem(secret, at).then_some(used)
    };
    assert!(redeem(&list, &[3; 16], now).is_none());
    assert!(redeem(&list, &long.secret[..15], now).is_none());
    let used = redeem(&list, long.secret.as_slice(), now).unwrap();
    assert!(redeem(&used, long.secret.as_slice(), now).is_none());
    assert!(redeem(&used, short.secret.as_slice(), now + 2 * HOUR).is_none());
    assert!(redeem(&list, long.secret.as_slice(), now + 2 * HOUR).is_some());
}

#[test]
fn a_removal_cancels_the_tickets_as_nobody_knows_whom_they_went_to() {
    let now = now_ms();
    let ticket = |issued_at_ms| Ticket {
        issued_at_ms,
        ..Ticket::new(now)
    };
    let tickets = [ticket(10), ticket(20), ticket(30)];
    let given = fresh().with(|list| tickets.iter().for_each(|ticket| list.issue(ticket.clone(), now)));
    let works = |list: &SyncPeers| {
        let works = tickets
            .iter()
            .map(|ticket| list.clone().redeem(ticket.secret.as_slice(), now));
        works.collect::<Vec<_>>()
    };
    assert_eq!(works(&given.removing([])), [false; 3]);
    assert_eq!(works(&given.removing(["not a peer"])), [false; 3]);
    assert_eq!(
        works(&given.with(|list| list.cancel_tickets_up_to(20))),
        [false, false, true]
    );
    assert_eq!(works(&given.with(|list| list.cancel_tickets_up_to(5))), [true; 3]);
    let back = given.with(|list| list.withdraw(tickets[0].secret.as_slice()));
    assert_eq!(works(&back), [false, true, true]);
}

#[test]
fn it_comes_back_as_it_was_stored_for_the_same_root_only() {
    let now = now_ms();
    let list = fresh().approving([peer("lost", 1), peer("friend", 2)]);
    let list = list.told_by(1, [peer("planted", 10).via([3])], &[]);
    let list = list.approving([peer("friend", 4)]).vault_says(&["gone"], now);
    let list = list.with(|list| {
        list.issue(Ticket::new(now), now);
        list.hold(key(1), Some(Zeroizing::new([6; 16])));
    });
    let back = SyncPeers::from_json(&list.to_json(), "root").unwrap();
    assert!(back == list);
    assert_eq!(back.way_to("planted"), [1, 3]);
    assert_eq!(back.ticket_for(&key(1)).unwrap().as_slice(), [6; 16]);
    assert!(SyncPeers::from_json(&list.to_json(), "another").is_none());
    assert!(SyncPeers::from_json("{}", "root").is_none());
}
