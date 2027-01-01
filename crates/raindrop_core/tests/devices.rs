//! A person's devices, each with storage of its own, against real servers: adding a server, pairing, and what follows
//! the person from one to the other.

use std::sync::Arc;

use raindrop_core::{
    identity::{
        ClientIdentity, IdentityKeeper, IdentityStore, authenticator,
        pairing::{PairingCode, PairingPayload},
        replacement::ReplacementKeeper,
    },
    net::{Api, ServerChannel},
    servers::{
        ClaimCode, Connecting, LostDevice, ServerList, ServerSession, Sessions, ThisDevice, VaultKeeper,
        device::{Authority, DeviceState, confirm, enrol_authenticator, ensure_authority, rotate_authority},
        pairing::{Approving, Asking, PairingError},
        sign_in::{Answers, SignInError},
    },
    storage::{CryptoStores, Key, Keystore, MemoryKeystore, Preferences, ServerSecrets},
};
use raindrop_crypto::recovery::RecoveryKey;
use raindrop_proto::v1::*;
use raindrop_testing::RaindropServer;
use serde_json::json;
use tempfile::TempDir;
use zeroize::Zeroizing;

struct Device {
    folder: TempDir,
    keystore: Arc<MemoryKeystore>,
    app: App,
}

/// What a running app holds.
struct App {
    identity: Arc<IdentityKeeper>,
    list: Arc<ServerList>,
    sessions: Sessions,
    vault: Arc<VaultKeeper>,
}

impl Device {
    fn new(name: &str) -> Self {
        let folder = tempfile::tempdir().unwrap();
        let keystore = Arc::new(MemoryKeystore::default());
        Self {
            app: App::start(&folder, &keystore, name),
            folder,
            keystore,
        }
    }

    /// The app is closed and started again.
    fn restart(&mut self, name: &str) {
        self.app = App::start(&self.folder, &self.keystore, name);
    }

    async fn reach(&self, server: &RaindropServer) -> Result<Connecting, SignInError> {
        let (address, identity) = (server.address(), self.app.identity.current().unwrap());
        let vault = self.app.vault.current();
        Connecting::reach(self.app.list.clone(), identity, &vault, "127.0.0.1", address.port()).await
    }

    /// Adds a server as the person does, with a username where the server does not know them.
    async fn add(&self, server: &RaindropServer, name: &str, username: Option<&str>) -> ServerSession {
        let connecting = self.reach(server).await.unwrap();
        let known = connecting.status().await.unwrap().state();
        assert_eq!(known == UserState::Unregistered, username.is_some(), "{known:?}");
        let answers = Answers {
            username,
            ..Default::default()
        };
        let session = connecting.sign_in(answers).await.unwrap();
        let session = connecting.finish(session, name).await.unwrap();
        self.app.vault.added_here(&session.server, &session.server_key).unwrap();
        self.settle(&session).await;
        session
    }

    /// Opens the session of a listed server, as every start does.
    async fn open(&self, name: &str) -> ServerSession {
        let server = self.app.list.all().into_iter().find(|server| server.name == name);
        let session = self.app.sessions.open(&server.expect(name).id).await.unwrap();
        self.settle(&session).await;
        session
    }

    async fn settle(&self, session: &ServerSession) {
        assert!(matches!(confirm(session).await.unwrap(), DeviceState::Ready(_)));
        assert!(self.app.vault.sync(session, true).await.unwrap());
    }

    fn servers(&self) -> Vec<String> {
        let mut names: Vec<_> = self.app.list.all().into_iter().map(|server| server.name).collect();
        names.sort();
        names
    }

    fn person(&self) -> Arc<ClientIdentity> {
        self.app.identity.current().unwrap()
    }
}

impl App {
    fn start(folder: &TempDir, keystore: &Arc<MemoryKeystore>, name: &str) -> Self {
        let keystore: Arc<dyn Keystore> = keystore.clone();
        let preferences = Arc::new(Preferences::open(folder.path().join("preferences.json")).unwrap());
        let secrets = ServerSecrets::new(keystore.clone());
        let stores = CryptoStores::new(folder.path().join("crypto"), secrets.clone());
        let list = Arc::new(ServerList::new(preferences.clone(), secrets.clone(), stores));
        let store = IdentityStore::new(keystore);
        let identity = Arc::new(IdentityKeeper::open(store.clone()).unwrap());
        let device = ThisDevice {
            platform: "linux".into(),
            name: name.into(),
        };
        let vault = Arc::new(VaultKeeper::open(
            preferences.clone(),
            secrets.clone(),
            identity.clone(),
            list.clone(),
            device,
        ));
        Self {
            sessions: Sessions::new(
                list.clone(),
                secrets,
                identity.clone(),
                Arc::new(ReplacementKeeper::open(store).unwrap()),
                Arc::new(LostDevice::new(preferences.clone(), identity.clone(), vault.clone())),
                preferences,
            ),
            vault,
            identity,
            list,
        }
    }
}

fn api(server: &RaindropServer) -> Api {
    let address = server.address();
    Api::anonymous(ServerChannel::new(address.ip().to_string(), address.port(), None))
}

fn code_of<T>(result: Result<T, SignInError>) -> String {
    match result {
        Err(SignInError::Api(error)) => error.code,
        Err(other) => panic!("{other}"),
        Ok(_) => "none".into(),
    }
}

/// Pairs `new` with `old` through a server they can both reach, as the two screens do.
async fn pair(old: &Device, new: &Device, relay: &RaindropServer, signed_in: &ServerSession) {
    let asking = Asking::start(api(relay), "New one", "linux").await.unwrap();
    let typed = asking.code().to_string().to_lowercase();
    let approve = async {
        let code = PairingCode::parse(&typed).unwrap();
        let approving = Approving::find(code, [signed_in.api.clone()]).await.unwrap();
        assert_eq!(approving.device_name, "New one");
        let payload = PairingPayload {
            identity: (*old.person()).clone(),
            vault: old.app.vault.up_to_date().unwrap(),
            sync: None,
        };
        approving.approve(&payload).await.unwrap();
    };
    let (approval, ()) = tokio::join!(asking.approval(), approve);
    let payload = approval.unwrap();
    new.app.identity.adopt(payload.identity).unwrap();
    new.app.vault.take(payload.vault).await.unwrap();
}

#[tokio::test]
async fn a_paired_device_has_the_account_and_every_server() {
    let (Some(home), Some(garden), Some(attic)) = (
        RaindropServer::start(&[]),
        RaindropServer::start(&[]),
        RaindropServer::start(&[]),
    ) else {
        return;
    };
    let laptop = Device::new("Laptop");
    laptop.app.identity.create().unwrap();
    let at_home = laptop.add(&home, "Home", Some("alice")).await;
    laptop.add(&garden, " ", Some("alice")).await;
    assert_eq!(laptop.servers(), ["127.0.0.1", "Home"], "named after its host");
    assert_eq!(code_of(laptop.reach(&home).await), "already_added");

    let phone = Device::new("Phone");
    pair(&laptop, &phone, &home, &at_home).await;
    assert_eq!(phone.servers(), laptop.servers());
    let on_phone = phone.open("Home").await;
    assert_eq!(on_phone.user.user_id, at_home.user.user_id);

    // A server joined on one is there on the other once both have spoken to one they share.
    phone.add(&attic, "Attic", Some("alice")).await;
    phone
        .app
        .vault
        .record_settings([("theme.active".into(), json!("dark"))])
        .unwrap();
    assert!(phone.app.vault.sync(&on_phone, false).await.unwrap());
    assert!(laptop.app.vault.sync(&at_home, false).await.unwrap());
    assert_eq!(laptop.servers(), ["127.0.0.1", "Attic", "Home"]);
    let vault = laptop.app.vault.current();
    let devices: Vec<_> = vault
        .active_devices()
        .into_iter()
        .map(|device| device.name.clone())
        .collect();
    assert_eq!(devices, ["Laptop", "Phone"]);
    assert_eq!(vault.settings()["theme.active"].value, json!("dark"));
    laptop.open("Attic").await;

    // Taken off the laptop alone, it stays off there and stays on the phone.
    let attic_here = laptop
        .app
        .list
        .all()
        .into_iter()
        .find(|server| server.name == "Attic")
        .unwrap();
    laptop.app.list.remove(&attic_here.id, true).await.unwrap();
    laptop.settle(&at_home).await;
    phone.settle(&on_phone).await;
    assert_eq!(laptop.servers(), ["127.0.0.1", "Home"]);
    assert_eq!(phone.servers(), ["127.0.0.1", "Attic", "Home"]);

    // Added back by hand it is asked nothing, as the account is there; and then it is removed everywhere.
    laptop.add(&attic, "Attic", None).await;
    assert!(laptop.app.vault.mark_server_removed(&attic_here).unwrap());
    laptop.app.list.remove(&attic_here.id, false).await.unwrap();
    laptop.settle(&at_home).await;
    phone.settle(&on_phone).await;
    assert_eq!(laptop.servers(), ["127.0.0.1", "Home"]);
    assert!(phone.app.vault.current().servers[&attic_here.address()].removed);
    assert!(
        phone.servers().contains(&"Attic".into()),
        "which only the person takes off the phone"
    );

    // Nothing is left to say: another round changes nothing.
    let (before, there) = (laptop.app.vault.current(), phone.app.vault.current());
    laptop.settle(&at_home).await;
    phone.settle(&on_phone).await;
    assert!(before == laptop.app.vault.current() && there == phone.app.vault.current());
}

#[tokio::test]
async fn a_pairing_code_is_good_for_one_device_only() {
    let Some(home) = RaindropServer::start(&[]) else { return };
    let laptop = Device::new("Laptop");
    laptop.app.identity.create().unwrap();
    let session = laptop.add(&home, "Home", Some("bob")).await;
    let asking = Asking::start(api(&home), "Tablet", "android").await.unwrap();
    let find = async |code: PairingCode| Approving::find(code, [session.api.clone()]).await.err();

    let mut swapped = asking.code().clone();
    swapped.commitment[0] ^= 1;
    assert!(matches!(find(swapped).await, Some(PairingError::WrongDevice)));
    let mut unknown = asking.code().clone();
    unknown.pairing_id = "ABCDEFGHJK".into();
    assert!(matches!(find(unknown).await, Some(PairingError::UnknownCode)));

    // A relay that approves in the person's place does not know the code's secret.
    let mut forged = asking.code().clone();
    forged.code_secret = Zeroizing::new([7; 16]);
    let approving = Approving::find(forged, [session.api.clone()]).await.unwrap();
    let payload = PairingPayload {
        identity: (*laptop.person()).clone(),
        vault: laptop.app.vault.current(),
        sync: None,
    };
    approving.approve(&payload).await.unwrap();
    assert!(matches!(asking.approval().await, Err(PairingError::Unopened(_))));
}

#[tokio::test]
async fn new_words_and_a_new_authenticator_reach_the_other_device() {
    let Some(home) = RaindropServer::start(&[]) else { return };
    let laptop = Device::new("Laptop");
    let old_words = laptop.app.identity.create().unwrap();
    let on_laptop = laptop.add(&home, "Home", Some("carol")).await;
    let secret = authenticator::new_secret();
    laptop
        .app
        .identity
        .set_authenticator(Some(secret.clone()), None, None)
        .unwrap();
    laptop.app.vault.mark_authenticator(Some(&secret)).unwrap();
    enrol_authenticator(&on_laptop, &laptop.person(), vec![]).await.unwrap();
    let authority = async |device: &Device, session| ensure_authority(session, &device.person()).await.unwrap();
    assert_eq!(authority(&laptop, &on_laptop).await, Authority::Current);

    let phone = Device::new("Phone");
    pair(&laptop, &phone, &home, &on_laptop).await;
    let on_phone = phone.open("Home").await;
    assert_eq!(phone.person(), laptop.person());
    assert_eq!(authority(&phone, &on_phone).await, Authority::Current);

    // New words: the old ones no longer find the account, nor can they replace the identity.
    let words = RecoveryKey::generate();
    laptop.app.identity.change_recovery_key(&words).unwrap();
    assert_eq!(authority(&laptop, &on_laptop).await, Authority::Other);
    let rotate = async |old: &str| rotate_authority(&on_laptop, &laptop.person(), old, None).await.unwrap();
    assert!(
        !rotate(&RecoveryKey::generate().to_words()).await,
        "words that never were the person's"
    );
    assert!(rotate(&old_words).await);
    assert!(rotate(&old_words).await, "a second time finds it done");
    assert_eq!(authority(&laptop, &on_laptop).await, Authority::Current);

    // And a new authenticator, whose secret only pairing carries.
    let newer = authenticator::new_secret();
    laptop
        .app
        .identity
        .set_authenticator(Some(newer.clone()), None, None)
        .unwrap();
    laptop.app.vault.mark_authenticator(Some(&newer)).unwrap();
    laptop.settle(&on_laptop).await;
    phone.settle(&on_phone).await;
    let person = phone.person();
    assert_eq!(person.recovery_seed, laptop.person().recovery_seed);
    assert!(
        person.authenticator.is_none(),
        "the old secret is no longer the account's"
    );
    assert!(
        person.recovery_recipient.is_none(),
        "until the words are typed here once"
    );
    assert_eq!(authority(&phone, &on_phone).await, Authority::Unknown);
    phone.app.identity.keep_recipient(&words.to_words()).unwrap();
    assert_eq!(authority(&phone, &on_phone).await, Authority::Current);
}

#[tokio::test]
async fn sessions_come_back_by_themselves() {
    let Some(mut home) = RaindropServer::start(&[]) else {
        return;
    };
    let mut laptop = Device::new("Laptop");
    laptop.app.identity.create().unwrap();
    let first = laptop.add(&home, "Home", Some("dan")).await;
    laptop.restart("Laptop");
    let again = laptop.open("Home").await;
    assert_eq!(again.user.user_id, first.user.user_id);
    assert_eq!(again.api.token(), first.api.token(), "nothing was signed in again");

    // The owner renews the certificate, and the restart forgets every session.
    home.renew_certificate();
    laptop.restart("Laptop");
    let renewed = laptop.open("Home").await;
    assert_eq!(renewed.user.user_id, first.user.user_id);
    assert_ne!(renewed.api.token(), again.api.token());

    // Another device takes this one off the account.
    let device = match confirm(&renewed).await.unwrap() {
        DeviceState::Ready(device) => device,
        DeviceState::Replaced { .. } => panic!("it is the account's"),
    };
    let phone = Device::new("Phone");
    pair(&laptop, &phone, &home, &renewed).await;
    let on_phone = phone.open("Home").await;
    let device_id = device.device_id;
    on_phone
        .api
        .revoke_device(RevokeDeviceRequest { device_id })
        .await
        .unwrap();
    laptop.restart("Laptop");
    let refused = laptop.app.sessions.open(&renewed.server.id).await;
    assert_ne!(code_of(refused), "network_error");
}

#[tokio::test]
async fn leaving_and_giving_up_leave_nothing_behind() {
    let Some(mut home) = RaindropServer::start(&[]) else {
        return;
    };
    let laptop = Device::new("Laptop");
    laptop.app.identity.create().unwrap();
    let stores = || std::fs::read_dir(laptop.folder.path().join("crypto")).map_or(0, |files| files.count());

    // A name that is refused, and then the person goes back.
    let connecting = laptop.reach(&home).await.unwrap();
    let answers = Answers {
        username: Some("!"),
        ..Default::default()
    };
    assert_eq!(code_of(connecting.sign_in(answers).await), "invalid_username");
    assert!(stores() > 0);
    connecting.abandon().await;
    assert_eq!((stores(), laptop.servers().len()), (0, 0));

    let session = laptop.add(&home, "Home", Some("erin")).await;
    let left = laptop.app.sessions.leave(&session, true).await.unwrap();
    assert_eq!(left.state(), UserState::LeftPreserved);
    laptop.app.list.remove(&session.server.id, true).await.unwrap();
    assert_eq!(stores(), 0);
    let back = laptop.add(&home, "Home", None).await;
    assert_eq!(back.user.username, "erin");

    // Signed out with the device forgotten, the server lists it no more.
    let phone = Device::new("Phone");
    pair(&laptop, &phone, &home, &back).await;
    let on_phone = phone.open("Home").await;
    let listed = async || {
        let user_ids = vec![back.user.user_id.clone()];
        let users = back
            .api
            .list_devices(ListDevicesRequest { user_ids })
            .await
            .unwrap()
            .users;
        users[0].devices.len()
    };
    let before = listed().await;
    phone.app.sessions.log_out(&on_phone, true).await.unwrap();
    for _ in 0..50 {
        if listed().await < before {
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(100)).await;
    }
    assert_eq!(listed().await, before - 1);

    // Somebody who lost everything takes the account over, and the keys made for the derived one go.
    home.type_line("reclaim erin", "Type 'yes'");
    let claim = home
        .type_line("yes", "RDC1-")
        .and_then(|line| ClaimCode::parse(&line))
        .unwrap();
    let new = Device::new("New");
    new.app.identity.create().unwrap();
    let mut connecting = new.reach(&home).await.unwrap();
    assert_eq!(
        code_of(connecting.sign_in(Answers::default()).await),
        "invalid_username"
    );
    connecting.use_claim(claim).await;
    let taken = connecting.sign_in(Answers::default()).await.unwrap();
    let taken = connecting.finish(taken, "Home").await.unwrap();
    assert_eq!(taken.user.user_id, back.user.user_id);
    let files = std::fs::read_dir(new.folder.path().join("crypto")).unwrap();
    let name = |file: std::io::Result<std::fs::DirEntry>| file.unwrap().file_name().into_string().unwrap();
    assert!(files.map(name).all(|file| file.contains(&taken.server.id)));

    // The account no longer follows from the root, so the vault is what knows it.
    new.app.vault.added_here(&taken.server, &taken.server_key).unwrap();
    new.app.list.remove(&taken.server.id, true).await.unwrap();
    assert_eq!(new.add(&home, "Home", None).await.user.user_id, back.user.user_id);
}

#[test]
fn a_long_name_still_fits_a_pairing_offer() {
    let device = Device::new(&"Компьютер ".repeat(9));
    assert!(raindrop_crypto::pairing::begin(&device.app.vault.device_name(), "linux").is_ok());
    device.app.vault.set_device_name("Ana's laptop").unwrap();
    assert_eq!(device.app.vault.device_name(), "Ana's laptop");
    let preferences = Preferences::open(device.folder.path().join("preferences.json")).unwrap();
    assert_eq!(
        preferences.get(&Key::<String>::new("device.name")).as_deref(),
        Some("Ana's laptop")
    );
}
