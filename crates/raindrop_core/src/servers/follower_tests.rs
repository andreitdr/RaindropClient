use raindrop_crypto::store::{CachedMessage, HeldMessage};
use serde_json::json;
use tempfile::TempDir;

use super::*;
use crate::{
    identity::{
        IdentityStore,
        vault::{Vault, VaultSetting},
    },
    net::Fingerprint,
    servers::{KnownServer, ThisDevice},
    storage::{CryptoStores, Keystore, MemoryKeystore, ServerSecrets},
    time::now_ms,
};

/// The person's account on the one server they are on, "Home".
const ME: &str = "0f8fad5b-d9cb-469f-a165-70867728950e";

/// A device of theirs.
struct Device {
    folder: TempDir,
    keystore: Arc<dyn Keystore>,
    follower: Arc<Follower>,
}

/// How members sound, as far as following goes.
struct Members(Arc<Preferences>);

const MEMBERS: Key<BTreeMap<String, Value>> = Key::new("test.members");

impl Followed for Members {
    fn here(&self) -> BTreeMap<String, Value> {
        self.0.get(&MEMBERS).unwrap_or_default()
    }

    fn take(&self, name: &str, value: &Value) -> Result<bool> {
        if !name.starts_with("member.") {
            return Ok(false);
        }
        let taken = self.0.update(&MEMBERS, |members| {
            if value.is_null() {
                members.remove(name);
            } else {
                members.insert(name.to_owned(), value.clone());
            }
        });
        taken.map_err(StoreError::from)?;
        Ok(true)
    }
}

impl Device {
    async fn new() -> Self {
        let folder = tempfile::tempdir().unwrap();
        let keystore: Arc<dyn Keystore> = Arc::new(MemoryKeystore::default());
        let follower = start(&folder, &keystore);
        follower.identity.create().unwrap();
        let device = Self {
            folder,
            keystore,
            follower,
        };
        let known = KnownServer {
            fingerprint: Fingerprint::parse("AA"),
            identity_key: vec![4; 65],
            token: None,
        };
        device.follower.list.add(home(), known).await.unwrap();
        device
    }

    /// The app is closed and started again.
    fn restart(&mut self) {
        self.follower = start(&self.folder, &self.keystore);
    }

    /// The vault comes with what another device said.
    async fn hears(&self, vault: Vault) {
        self.follower.vault.take(vault).await.unwrap();
        self.follower.follow().await.unwrap();
    }

    async fn hears_keep(&self, days: impl Into<Value>, at: i64) {
        self.hears(setting(Vault::default(), KEEP_DAYS, days, at)).await;
    }

    /// Gives it a message, so that it has something to lose.
    async fn in_use(&self) {
        let store = self.follower.list.open_store(ME).await.unwrap();
        let message = CachedMessage {
            message_id: "1".into(),
            group_id: vec![1],
            sender_user_id: "bob".into(),
            sender_device_id: "phone".into(),
            epoch: 1,
            sent_at_unix_ms: now_ms(),
            payload: vec![2],
        };
        let held = HeldMessage {
            message,
            sender_identity_key: vec![3],
        };
        let kept = store.run(move |store| store.store().hold_message(&held)).await;
        kept.unwrap();
    }

    fn keeps(&self) -> Option<i64> {
        self.follower.settings.keep_days().map(KeepDays::get)
    }

    /// What the vault says of a setting, and when it was said.
    fn vault_says(&self, name: &str) -> Option<(Value, i64)> {
        let vault = self.follower.vault.current();
        let setting = vault.settings().get(name)?;
        Some((setting.value.clone(), setting.updated_at))
    }

    async fn asks(&self) -> Vec<Question> {
        self.follower.questions().await.unwrap()
    }

    fn choose(&self, days: Option<i64>) {
        let days = days.map(|days| KeepDays::new(days).unwrap());
        self.follower.choose_keep_days(days).unwrap();
    }

    /// Keeps messages for `days` since before the vault carried it.
    fn kept(&self, days: i64) {
        self.follower.settings.set_keep_days(KeepDays::new(days)).unwrap();
    }
}

fn start(folder: &TempDir, keystore: &Arc<dyn Keystore>) -> Arc<Follower> {
    let preferences = Arc::new(Preferences::open(folder.path().join("preferences.json")).unwrap());
    let secrets = ServerSecrets::new(keystore.clone());
    let stores = CryptoStores::new(folder.path().join("crypto"), secrets.clone());
    let list = Arc::new(ServerList::new(preferences.clone(), secrets.clone(), stores));
    let identity = Arc::new(IdentityKeeper::open(IdentityStore::new(keystore.clone())).unwrap());
    let device = ThisDevice {
        platform: "linux".into(),
        name: "Laptop".into(),
    };
    let vault = Arc::new(VaultKeeper::open(
        preferences.clone(),
        secrets,
        identity.clone(),
        list.clone(),
        device,
    ));
    let themes = Arc::new(Themes::new(preferences.clone()));
    let members: Arc<dyn Followed> = Arc::new(Members(preferences.clone()));
    Arc::new(Follower::new(vault, identity, list, preferences, themes, vec![members]))
}

fn home() -> ServerProfile {
    ServerProfile {
        id: ME.into(),
        host: "one.example".into(),
        port: 5001,
        name: "Home".into(),
    }
}

fn setting(vault: Vault, name: &str, value: impl Into<Value>, updated_at: i64) -> Vault {
    let value = value.into();
    vault.with_setting(name, VaultSetting { value, updated_at })
}

fn less(days: i64) -> Question {
    Question::KeepLessHereToo(KeepDays::new(days).unwrap())
}

fn ocean(id: &str) -> Value {
    json!({
        "id": id, "name": "Ocean", "brightness": "dark", "seedColor": "#2A6F97",
        "surfaces": {
            "rail": "#15222C", "sidebar": "#1C2E3A", "chat": "#0F1A22", "raised": "#243B4A",
            "onlineIndicator": "#5BD68A", "attention": "#FFB347",
        },
    })
}

#[tokio::test]
async fn what_was_set_before_it_was_carried_gives_way_to_any_choice() {
    let device = Device::new().await;
    device.in_use().await;
    device.follower.themes.select("dark").unwrap();
    device.kept(365);
    device.follower.follow().await.unwrap();
    assert_eq!(device.vault_says(ACTIVE_THEME), Some(("dark".into(), UNKNOWN_TIME)));
    assert_eq!(
        device.vault_says(KEEP_DAYS),
        None,
        "it erases, so only a choice travels"
    );

    // Nor is one followed that nobody chose.
    device.hears_keep(90, UNKNOWN_TIME).await;
    assert_eq!((device.keeps(), device.asks().await), (Some(365), vec![]));

    device
        .hears(setting(Vault::default(), ACTIVE_THEME, "light", now_ms()))
        .await;
    assert_eq!(device.follower.themes.active_id(), "light");
}

#[tokio::test]
async fn a_device_becomes_as_another_one_is_and_leaves_it_at_that() {
    let device = Device::new().await;
    device.in_use().await;
    device.follower.follow().await.unwrap();
    let at = now_ms();
    let other = setting(Vault::default(), ACTIVE_THEME, "dark", at);
    let other = setting(other, TYPING, false, at);
    let other = setting(other, KEEP_DAYS, 30, at);
    let other = setting(other, "member.me/bob", json!({"muted": true}), at);
    let other = setting(other, "theme.custom.abc", ocean("abc"), at);
    let other = setting(other, "from.the.future", json!(["x"]), at);
    device.hears(other).await;

    let follower = &device.follower;
    assert_eq!(follower.themes.active_id(), "dark");
    assert!(!follower.settings.sends_typing());
    assert_eq!(follower.here()["member.me/bob"], json!({"muted": true}));
    assert_eq!(follower.themes.custom()[0].name, "Ocean");
    assert_eq!(device.keeps(), None, "keeping less erases, so that alone is asked");
    assert_eq!(device.asks().await, [less(30)]);

    // Following is no change of the person's.
    follower.record().unwrap();
    for name in [ACTIVE_THEME, TYPING, KEEP_DAYS, "member.me/bob", "theme.custom.abc"] {
        assert_eq!(device.vault_says(name).unwrap().1, at, "{name}");
    }
    assert_eq!(device.vault_says("from.the.future"), Some((json!(["x"]), at)));

    // What was changed earlier than this does not stand, and what is deleted there goes here.
    let other = setting(Vault::default(), ACTIVE_THEME, "light", at - 5);
    let other = setting(other, "theme.custom.abc", Value::Null, at + 1);
    let other = setting(other, "member.me/bob", Value::Null, at + 1);
    device.hears(setting(other, TYPING, Value::Null, at + 1)).await;
    assert_eq!(follower.themes.active_id(), "dark");
    assert!(follower.themes.custom().is_empty() && follower.settings.sends_typing());
    assert!(!follower.here().contains_key("member.me/bob"));
}

#[tokio::test]
async fn what_the_person_changes_here_is_told() {
    let device = Device::new().await;
    let follower = &device.follower;
    follower.record().unwrap();
    assert_eq!(
        device.vault_says(TYPING),
        None,
        "before the first time there is nothing to compare with"
    );
    follower.follow().await.unwrap();

    follower.settings.set_sends_typing(false).unwrap();
    // A change here that is not told yet is not undone by the vault either.
    device
        .hears(setting(Vault::default(), TYPING, Value::Null, now_ms()))
        .await;
    assert!(!follower.settings.sends_typing());
    follower.record().unwrap();
    assert_eq!(device.vault_says(TYPING).unwrap().0, false);

    // Back to how it was is a change too.
    follower.settings.set_sends_typing(true).unwrap();
    follower.record().unwrap();
    assert_eq!(device.vault_says(TYPING).unwrap().0, Value::Null);
}

#[tokio::test]
async fn a_shipped_theme_is_never_taken_from_the_vault() {
    let device = Device::new().await;
    let at = now_ms();
    let other = setting(Vault::default(), "theme.custom.light", ocean("light"), at);
    let other = setting(other, "theme.custom.dark", Value::Null, at);
    let other = setting(other, "theme.custom.abc", ocean("xyz"), at);
    device.hears(setting(other, "theme.custom.def", "nonsense", at)).await;
    let themes = device.follower.themes.all();
    let names: Vec<_> = themes.iter().map(|theme| (&*theme.name, theme.built_in)).collect();
    assert_eq!(names, [("Light", true), ("Dark", true)]);
}

#[tokio::test]
async fn a_time_that_cannot_be_leaves_this_device_as_it_is() {
    let device = Device::new().await;
    device.in_use().await;
    device.kept(365);
    for days in [
        json!(1),
        json!(29),
        json!(36_501),
        json!(i64::MAX),
        json!("1"),
        json!(30.5),
    ] {
        device.hears_keep(days.clone(), now_ms()).await;
        device.follower.record().unwrap();
        assert_eq!((device.keeps(), device.asks().await), (Some(365), vec![]), "{days}");
        assert_eq!(
            device.vault_says(KEEP_DAYS).unwrap().0,
            days,
            "nor does this device's go over it"
        );
    }
}

#[tokio::test]
async fn keeping_messages_for_longer_is_taken_without_asking() {
    for days in [json!(366), json!(36_500), Value::Null] {
        let device = Device::new().await;
        device.in_use().await;
        device.kept(365);
        device.hears_keep(days.clone(), now_ms()).await;
        assert_eq!((device.keeps(), device.asks().await), (days.as_i64(), vec![]));
    }
}

#[tokio::test]
async fn keeping_messages_for_less_long_waits_for_a_yes() {
    let mut device = Device::new().await;
    device.in_use().await;
    device.follower.follow().await.unwrap();
    let at = now_ms();
    device.hears_keep(60, at).await;
    device.restart();
    device.follower.follow().await.unwrap();
    assert_eq!((device.keeps(), device.asks().await), (None, vec![less(60)]));

    // The answer to another question than the one that waits does nothing.
    device.follower.keep_less(KeepDays::new(30).unwrap()).unwrap();
    device.follower.decline(&less(30)).unwrap();
    assert_eq!((device.keeps(), device.asks().await), (None, vec![less(60)]));

    device.follower.keep_less(KeepDays::new(60).unwrap()).unwrap();
    device.follower.record().unwrap();
    assert_eq!((device.keeps(), device.asks().await), (Some(60), vec![]));
    // With a newer time, the devices that said no would ask again.
    assert_eq!(device.vault_says(KEEP_DAYS), Some((60.into(), at)));
}

#[tokio::test]
async fn a_no_holds_until_something_else_is_said() {
    let mut device = Device::new().await;
    device.in_use().await;
    device.kept(365);
    let at = now_ms();
    device.hears_keep(30, at).await;
    device.follower.decline(&less(30)).unwrap();
    device.restart();
    device.follower.follow().await.unwrap();
    device.follower.record().unwrap();
    assert_eq!((device.keeps(), device.asks().await), (Some(365), vec![]));
    assert_eq!(device.vault_says(KEEP_DAYS), Some((30.into(), at)));

    device.hears_keep(90, at + 1).await;
    assert_eq!((device.keeps(), device.asks().await), (Some(365), vec![less(90)]));

    // What is chosen here travels, and is never a question.
    for days in [None, Some(90)] {
        device.choose(days);
        device.follower.follow().await.unwrap();
        assert_eq!((device.keeps(), device.asks().await), (days, vec![]));
        let (said, when) = device.vault_says(KEEP_DAYS).unwrap();
        assert!(said.as_i64() == days && when > at + 1);
    }
}

#[tokio::test]
async fn a_device_without_messages_keeps_less_without_asking() {
    let device = Device::new().await;
    let at = now_ms();
    device.hears_keep(90, at).await;
    device.follower.record().unwrap();
    assert_eq!((device.keeps(), device.asks().await), (Some(90), vec![]));
    assert_eq!(
        device.vault_says(KEEP_DAYS),
        Some((90.into(), at)),
        "not its own choice"
    );

    // What was found harmless is that time only, not one that comes while it is looked at.
    device
        .follower
        .vault
        .take(setting(Vault::default(), KEEP_DAYS, 60, at + 1))
        .await
        .unwrap();
    device.follower.follow_vault(KeepDays::new(80)).unwrap();
    assert_eq!(device.keeps(), Some(90));

    device.in_use().await;
    device.follower.follow().await.unwrap();
    assert_eq!((device.keeps(), device.asks().await), (Some(90), vec![less(60)]));
}

#[tokio::test]
async fn a_store_that_cannot_be_opened_counts_as_holding_messages() {
    let device = Device::new().await;
    std::fs::write(device.folder.path().join("crypto"), "not a folder").unwrap();
    assert!(device.follower.holds_messages().await);
    std::fs::remove_file(device.folder.path().join("crypto")).unwrap();
    assert!(!device.follower.holds_messages().await);
}

#[tokio::test]
async fn a_server_removed_elsewhere_is_asked_about() {
    let device = Device::new().await;
    let follower = &device.follower;
    let mut vault = follower.vault.up_to_date().unwrap();
    let remove = |vault: &mut Vault, later: i64| {
        let server = vault.servers.get_mut("one.example:5001").unwrap();
        server.updated_at += later;
        (server.removed, server.name) = (true, "Elsewhere".into());
    };
    remove(&mut vault, 10);
    device.hears(vault.clone()).await;
    let question = Question::RemoveHereToo(home());
    assert_eq!(
        device.asks().await,
        std::slice::from_ref(&question),
        "and its new name is not followed"
    );

    follower.decline(&question).unwrap();
    assert_eq!(device.asks().await, []);
    remove(&mut vault, 10);
    device.hears(vault.clone()).await;
    assert_eq!(
        device.asks().await,
        std::slice::from_ref(&question),
        "removed again since"
    );

    follower.decline(&question).unwrap();
    follower.forget_answer(ME).unwrap();
    assert_eq!(device.asks().await, [question]);

    // The address is another account by now, as after a reinstall.
    let server = vault.servers.get_mut("one.example:5001").unwrap();
    (server.account_id, server.updated_at) = (Some("another".into()), server.updated_at + 10);
    device.hears(vault).await;
    assert_eq!(device.asks().await, []);
}

#[tokio::test]
async fn a_servers_new_name_is_followed() {
    let device = Device::new().await;
    let mut vault = device.follower.vault.up_to_date().unwrap();
    let server = vault.servers.get_mut("one.example:5001").unwrap();
    (server.name, server.updated_at) = ("Our house".into(), server.updated_at + 1);
    device.hears(vault).await;
    assert_eq!(device.follower.list.get(ME).unwrap().name, "Our house");
}

#[tokio::test(start_paused = true)]
async fn it_runs_by_itself_and_gathers_what_changes() {
    let device = Device::new().await;
    let pushes = Arc::new(Mutex::new(0));
    let running = tokio::spawn({
        let (follower, pushes) = (device.follower.clone(), pushes.clone());
        follower.run(move || *pushes.lock() += 1)
    });
    let told = Duration::from_millis(1100);
    tokio::time::sleep(told).await;
    for volume in [0.9, 0.7, 0.5] {
        let members = BTreeMap::from([("member.me/bob".to_owned(), json!({"volume": volume}))]);
        device.follower.preferences.set(&MEMBERS, &members).unwrap();
        tokio::time::sleep(Duration::from_millis(500)).await;
        assert_eq!(device.vault_says("member.me/bob"), None, "still being dragged");
    }
    tokio::time::sleep(told).await;
    assert_eq!(device.vault_says("member.me/bob").unwrap().0, json!({"volume": 0.5}));
    assert_eq!(*pushes.lock(), 0);
    tokio::time::sleep(PUSH_AFTER).await;
    assert_eq!(*pushes.lock(), 1);

    device
        .follower
        .vault
        .take(setting(Vault::default(), ACTIVE_THEME, "dark", now_ms()))
        .await
        .unwrap();
    tokio::time::sleep(told).await;
    assert_eq!(device.follower.themes.active_id(), "dark");
    tokio::time::sleep(PUSH_AFTER).await;
    assert_eq!(*pushes.lock(), 1, "following is nothing to tell");
    running.abort();
}
