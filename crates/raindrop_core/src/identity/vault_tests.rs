use serde_json::json;

use super::*;

const DAY: i64 = 24 * 60 * 60 * 1000;
/// 1 June 2026.
const NOW: i64 = 1_780_315_200_000;

fn server(host: &str, updated_at: i64) -> VaultServer {
    VaultServer {
        host: host.into(),
        port: 5001,
        name: "Home".into(),
        fingerprint: "AA:BB".into(),
        identity_key: vec![4; 65],
        updated_at,
        account_id: Some("me".into()),
        removed: false,
    }
}

fn device(id: &str, updated_at: i64) -> VaultDevice {
    VaultDevice {
        install_id: id.into(),
        name: "Phone".into(),
        platform: "ios".into(),
        updated_at,
        device_ids: BTreeMap::from([("one.example:5001".into(), "id".into())]),
        removed: false,
    }
}

fn setting(value: Value, updated_at: i64) -> VaultSetting {
    VaultSetting { value, updated_at }
}

fn seed(value: u8) -> Secret {
    Zeroizing::new([value; 32])
}

/// A vault with one server and one device, both as said.
fn both(updated_at: i64, removed: bool, name: &str) -> Vault {
    Vault::default()
        .with_server(VaultServer {
            removed,
            name: name.into(),
            ..server("one.example", updated_at)
        })
        .with_device(VaultDevice {
            removed,
            name: name.into(),
            ..device("phone", updated_at)
        })
}

/// The times of the one server and the one device, and whether each is removed.
fn state(vault: &Vault) -> [(i64, bool); 2] {
    let server = vault.servers.values().next().unwrap();
    let device = vault.devices.values().next().unwrap();
    [(server.updated_at, server.removed), (device.updated_at, device.removed)]
}

/// As a device whose clock says `now` reads it.
fn read_at(vault: &Vault, now: i64) -> Vault {
    Vault::from_bytes(&vault.to_bytes(), now).unwrap()
}

/// Whichever way round, the same vault.
fn merged(one: &Vault, other: &Vault) -> Vault {
    let merged = one.clone().merge(other.clone());
    assert_eq!(merged.to_bytes(), other.clone().merge(one.clone()).to_bytes());
    assert_eq!(
        merged.clone().merge(one.clone()).to_bytes(),
        merged.to_bytes(),
        "it stays so"
    );
    merged
}

#[test]
fn it_writes_what_the_first_version_of_the_app_wrote() {
    let samples: Vec<_> = include_str!("../../tests/samples/vaults.jsonl").lines().collect();
    let read = |sample: &str| Vault::from_bytes(sample.as_bytes(), NOW).unwrap();
    for sample in &samples {
        assert_eq!(std::str::from_utf8(&read(sample).to_bytes()).unwrap(), *sample);
    }
    let full = read(samples[0]);
    assert_eq!(full.recovery(), Some(&(seed(9), 1_700_000_000_009)));
    assert_eq!(full.active_servers().count(), 1);
    assert_eq!(full.active_devices()[0].name, "Ana's iPhone");
    // It settles ties as that version does.
    let settled = merged(&read(samples[1]), &read(samples[2]));
    assert_eq!(std::str::from_utf8(&settled.to_bytes()).unwrap(), samples[3]);
}

#[test]
fn merging_keeps_what_either_side_added_and_the_newer_of_each() {
    let renamed = VaultServer {
        name: "Renamed".into(),
        ..server("b.example", 5)
    };
    let phone = Vault::default()
        .with_server(server("a.example", 1))
        .with_server(renamed)
        .with_device(device("phone", 1));
    let laptop = Vault::default()
        .with_server(server("b.example", 2))
        .with_server(server("c.example", 1))
        .with_device(device("laptop", 1));
    let merged = merged(&phone, &laptop);
    assert!(
        merged
            .servers
            .keys()
            .eq(["a.example:5001", "b.example:5001", "c.example:5001"])
    );
    assert_eq!(merged.servers["b.example:5001"].name, "Renamed");
    assert!(merged.devices.keys().eq(["laptop", "phone"]));
}

#[test]
fn what_is_no_vault_is_not_read() {
    for bytes in [
        &[1, 2, 3][..],
        b"{}",
        br#"{"v":2}"#,
        br#"{"v":1,"servers":[{"host":"a"}]}"#,
    ] {
        assert!(Vault::from_bytes(bytes, NOW).is_none());
    }
    let old = Vault::from_bytes(br#"{"v":1,"servers":[],"devices":[]}"#, NOW).unwrap();
    assert!(old == Vault::default());
    assert!(
        !old.to_json().contains("settings"),
        "nothing new is written for nothing"
    );
}

#[test]
fn the_newer_word_on_the_authenticator_wins_removal_included() {
    let enabled = Vault::default().with_authenticator("aaaa", 5);
    let removed = Vault::default().with_authenticator("", 9);
    assert_eq!(merged(&enabled, &removed).authenticator_id, "");
}

#[test]
fn the_recovery_seed_travels_sealed_and_never_in_the_plain_copy() {
    let vault = Vault::default().with_recovery(Some((seed(7), 5)));
    assert_eq!(read_at(&vault, NOW).recovery(), Some(&(seed(7), 5)));
    assert!(!vault.to_json().contains(&BASE64_STANDARD.encode(seed(7))));
    // A copy that is behind on the words is not the same.
    assert_ne!(vault.to_json(), Vault::default().to_json());
    assert_ne!(
        vault.to_json(),
        Vault::default().with_recovery(Some((seed(7), 6))).to_json()
    );

    let newer = Vault::default().with_recovery(Some((seed(2), 9)));
    assert_eq!(merged(&vault, &newer).recovery(), Some(&(seed(2), 9)));
    // One that says nothing of them, from an older version, changes nothing.
    assert_eq!(merged(&vault, &Vault::default()).recovery(), vault.recovery());
}

#[test]
fn a_vault_naming_a_seed_it_does_not_bring_says_nothing() {
    let id = recovery_id(&seed(1));
    let written = |recovery: Value| serde_json::to_vec(&json!({"v": 1, "recovery": recovery})).unwrap();
    for recovery in [
        json!({"id": id, "updatedAt": 5}),
        json!({"id": id, "updatedAt": 5, "seed": BASE64_STANDARD.encode(seed(2))}),
        json!({"id": id, "updatedAt": 5, "seed": "?"}),
        json!({"id": id, "updatedAt": 9_007_199_254_740_991_i64, "seed": BASE64_STANDARD.encode(seed(1))}),
    ] {
        let read = Vault::from_bytes(&written(recovery), NOW).unwrap();
        assert_eq!(read.recovery(), None);
    }
}

#[test]
fn what_is_timed_beyond_the_clock_counts_as_the_oldest_and_not_removed() {
    for time in [i64::MAX, NOW + DAY + 1, 0, -1] {
        let poisoned = read_at(&both(time, true, "n"), NOW);
        assert_eq!(state(&poisoned), [(0, false); 2], "{time}");
        assert_eq!(state(&merged(&poisoned, &both(5, true, "n"))), [(5, true); 2]);

        let words = Vault::default()
            .with_authenticator("a", time)
            .with_recovery(Some((seed(7), time)));
        let read = read_at(&words, NOW);
        assert_eq!((read.authenticator_updated_at, read.recovery()), (0, None));
    }
    let mut json = serde_json::to_value(serde_json::from_str::<Value>(&both(5, true, "n").to_json()).unwrap()).unwrap();
    for list in ["servers", "devices"] {
        json[list][0]["updatedAt"] = "soon".into();
    }
    let read = Vault::from_bytes(json.to_string().as_bytes(), NOW).unwrap();
    assert_eq!(state(&read), [(0, false); 2]);

    let hour_ahead = NOW + DAY / 24;
    let words = Vault::default()
        .with_authenticator("a", hour_ahead)
        .with_recovery(Some((seed(7), hour_ahead)));
    assert!(read_at(&words, NOW) == words);
}

#[test]
fn what_the_person_writes_over_the_latest_time_there_can_be_is_taken_too() {
    let thiefs = read_at(&both(NOW + DAY, true, "n"), NOW);
    assert_eq!(state(&thiefs), [(NOW + DAY, true); 2]);
    let at = time_after(NOW + DAY, NOW);
    assert_eq!(at, NOW + DAY + 1);
    let persons = both(at, false, "n");
    assert_eq!(state(&read_at(&persons, NOW + 1)), [(at, false); 2]);
    assert_eq!(state(&merged(&thiefs, &read_at(&persons, NOW + 1))), [(at, false); 2]);
    // A clock an hour behind lets in neither.
    for vault in [&thiefs, &persons] {
        assert_eq!(state(&read_at(vault, NOW - DAY / 24))[0].0, 0);
    }
}

#[test]
fn two_devices_whose_clocks_differ_settle() {
    // Timed so that only the one with the clock ahead lets it through.
    let hour = DAY / 24;
    let odd = both(NOW + DAY + hour, true, "n");
    let ahead = NOW + 2 * hour;
    let mut one = both(5, false, "a").merge(read_at(&odd, NOW));
    let mut other = both(5, false, "b").merge(read_at(&odd, ahead));
    let mut meet = |after: i64| {
        one = one.clone().merge(read_at(&other, NOW + after));
        other = other.clone().merge(read_at(&one, ahead + after));
        (one.clone(), other.clone())
    };
    let first = meet(0);
    let second = meet(0);
    assert!(first == second, "nothing goes back and forth");
    assert_eq!(state(&second.0), [(5, false); 2]);
    let (one, other) = meet(hour);
    assert!(one == other);
    assert!(state(&one)[0].1);
}

#[test]
fn a_removal_stands_over_what_is_as_new() {
    let settled = merged(&both(7, true, "n"), &both(7, false, "longer"));
    assert_eq!(settled.active_servers().count(), 0);
    assert!(settled.active_devices().is_empty());
    // What an older version leaves out is not lost for it.
    let full = both(7, false, "n");
    let mut less = full.clone();
    less.servers.values_mut().next().unwrap().account_id = None;
    less.devices.values_mut().next().unwrap().device_ids.clear();
    assert!(merged(&full, &less) == full);
    // Adding it again is newer.
    let again = merged(&settled, &both(8, false, "n"));
    assert_eq!(again.active_servers().count(), 1);
}

#[test]
fn the_newer_of_two_settings_stands() {
    let one = Vault::default()
        .with_setting("chat.typing", setting(json!(false), 5))
        .with_setting("layout", setting(json!({"panes": []}), 1))
        .with_setting("theme.active", setting(json!("dark"), UNKNOWN_TIME));
    let other = Vault::default()
        .with_setting("chat.typing", setting(json!(true), 4))
        .with_setting("layout", setting(Value::Null, 9))
        .with_setting("theme.active", setting(json!("light"), 2))
        .with_setting("of a newer version", setting(json!([1, 2]), 3));
    let settled = merged(&one, &other);
    let value = |name: &str| &settled.settings()[name].value;
    assert_eq!(value("chat.typing"), &json!(false));
    assert_eq!(value("layout"), &Value::Null);
    assert_eq!(value("theme.active"), &json!("light"));
    assert_eq!(value("of a newer version"), &json!([1, 2]));
    assert!(read_at(&settled, NOW) == settled);

    let far = Vault::default().with_setting("chat.typing", setting(json!(false), NOW + 30 * DAY));
    assert!(read_at(&far, NOW).settings().is_empty());
}

#[test]
fn too_many_settings_leave_out_the_oldest_everywhere() {
    let some = |range: std::ops::Range<i64>| {
        range.fold(Vault::default(), |vault, number| {
            vault.with_setting(
                format!("member.s/{number}"),
                setting("x".repeat(1000).into(), 100 + number),
            )
        })
    };
    let settled = merged(&some(0..50), &some(40..100));
    assert!(
        (55..=64).contains(&settled.settings().len()),
        "{}",
        settled.settings().len()
    );
    assert!(settled.settings().contains_key("member.s/99"));
    assert!(!settled.settings().contains_key("member.s/0"));
}
