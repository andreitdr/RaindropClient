//! The whole app without a screen, one for each of a person's devices, against real servers.

use std::{path::Path, sync::Arc, time::Duration};

use async_trait::async_trait;
use futures_util::future::BoxFuture;
use parking_lot::Mutex;
use raindrop_core::{
    app::{Host, Raindrop, Removal, Removed},
    device_sync::finding::NoDiscovery,
    files::{Still, Stills},
    identity::pairing::PairingPayload,
    net::{StreamStatus, Update},
    person::cloud::CloudStore,
    servers::{
        Connecting, Connection, OpenServer, Question, ThisDevice,
        device::DeviceState,
        sign_in::{Answers, SignInError},
    },
    settings::KeepDays,
    storage::{Keystore, MemoryKeystore},
    voice::CallHost,
};
use raindrop_proto::v1::{server_event::Event, *};
use raindrop_testing::{RaindropServer, SOON};
use tempfile::TempDir;
use tokio::{sync::watch, time::timeout};
use zeroize::Zeroizing;

mod bursts;
mod calls;
mod replacing;

struct Device {
    folder: TempDir,
    keystore: Arc<MemoryKeystore>,
    /// What their system keeps for the person, whichever phone they have.
    cloud: Arc<Cloud>,
    app: Raindrop,
}

#[derive(Default)]
struct Cloud(Mutex<Option<Zeroizing<Vec<u8>>>>);

#[async_trait]
impl CloudStore for Cloud {
    async fn is_encrypted(&self) -> Result<bool, String> {
        Ok(true)
    }

    async fn read(&self) -> Result<Option<Zeroizing<Vec<u8>>>, String> {
        Ok(self.0.lock().clone())
    }

    async fn write(&self, bytes: Zeroizing<Vec<u8>>) -> Result<(), String> {
        *self.0.lock() = Some(bytes);
        Ok(())
    }

    async fn delete(&self) -> Result<(), String> {
        *self.0.lock() = None;
        Ok(())
    }
}

/// What is left of a device while its app is not running.
struct Closed {
    folder: TempDir,
    keystore: Arc<MemoryKeystore>,
    cloud: Arc<Cloud>,
}

impl Closed {
    fn start(self) -> Device {
        let Self {
            folder,
            keystore,
            cloud,
        } = self;
        Device {
            app: start(&folder, &keystore, &cloud),
            folder,
            keystore,
            cloud,
        }
    }

    /// The same device at this moment, to go back to.
    fn copy(&self) -> Self {
        let folder = tempfile::tempdir().unwrap();
        copy_files(self.folder.path(), folder.path());
        let keystore = MemoryKeystore::default();
        for key in self.keystore.keys() {
            keystore
                .write(&key, &self.keystore.read(&key).unwrap().unwrap())
                .unwrap();
        }
        Self {
            folder,
            keystore: Arc::new(keystore),
            cloud: self.cloud.clone(),
        }
    }
}

fn copy_files(from: &Path, to: &Path) {
    for entry in std::fs::read_dir(from).unwrap() {
        let entry = entry.unwrap();
        let copy = to.join(entry.file_name());
        if entry.file_type().unwrap().is_dir() {
            std::fs::create_dir_all(&copy).unwrap();
            copy_files(&entry.path(), &copy);
        } else {
            std::fs::copy(entry.path(), &copy).unwrap();
        }
    }
}

impl Device {
    fn new() -> Self {
        Self::with(Arc::default())
    }

    fn with(cloud: Arc<Cloud>) -> Self {
        let folder = tempfile::tempdir().unwrap();
        let keystore = Arc::default();
        Self {
            app: start(&folder, &keystore, &cloud),
            folder,
            keystore,
            cloud,
        }
    }

    /// Somebody new.
    fn first() -> Self {
        let device = Self::new();
        device.app.shared.identity.create().unwrap();
        device
    }

    /// Another device of `other`'s person, as pairing makes it.
    async fn paired_with(other: &Self) -> Self {
        let device = Self::new();
        let shared = &other.app.shared;
        let payload = PairingPayload {
            identity: (*shared.identity.current().unwrap()).clone(),
            vault: shared.vault.up_to_date().unwrap(),
            sync: None,
        };
        device.app.shared.identity.adopt(payload.identity).unwrap();
        device.app.shared.vault.take(payload.vault).await.unwrap();
        device
    }

    /// Closes the app and starts it again.
    async fn restart(self) -> Self {
        self.close().await.start()
    }

    async fn close(self) -> Closed {
        let Self {
            folder,
            keystore,
            cloud,
            app,
        } = self;
        // What the one before was writing is written, as when a program ends. The test may still hold a server of it, so
        // there is a limit to waiting.
        let before = Arc::downgrade(&app.shared.preferences);
        app.quit();
        drop(app);
        let gone = async {
            while before.strong_count() > 0 {
                tokio::time::sleep(Duration::from_millis(5)).await;
            }
        };
        let _ = timeout(Duration::from_millis(300), gone).await;
        Closed {
            folder,
            keystore,
            cloud,
        }
    }

    async fn add(&self, server: &RaindropServer, name: &str, username: &str) -> String {
        let (shared, address) = (&self.app.shared, server.address());
        let identity = shared.identity.current().unwrap();
        let vault = shared.vault.current();
        let connecting = Connecting::reach(shared.list.clone(), identity, &vault, "127.0.0.1", address.port());
        let connecting = connecting.await.unwrap();
        let answers = Answers {
            username: Some(username),
            ..Default::default()
        };
        let session = connecting.sign_in(answers).await.unwrap();
        self.app.add(connecting, session, name).await.unwrap()
    }

    /// The server, once its session is open and the vault there is up to date.
    async fn ready(&self, id: &str) -> Arc<OpenServer> {
        let server = until(self.app.servers(), |servers| servers.get(id).cloned()).await;
        let open = until(server.standing(), |standing| match &standing.connection {
            Connection::Open(open) if !standing.trying => Some(open.clone()),
            _ => None,
        });
        let open = open.await;
        until(open.device(), |device| {
            matches!(device, Some(DeviceState::Ready(_))).then_some(())
        })
        .await;
        assert!(self.app.shared.vault.sync(&open.session, false).await.unwrap());
        open
    }

    async fn asks(&self) -> Vec<Question> {
        self.app.shared.follower.questions().await.unwrap()
    }
}

fn start(folder: &TempDir, keystore: &Arc<MemoryKeystore>, cloud: &Arc<Cloud>) -> Raindrop {
    let device = ThisDevice {
        platform: "linux".into(),
        name: "Laptop".into(),
    };
    let host = Host {
        folder: folder.path().to_owned(),
        cache: folder.path().join("cache"),
        keystore: keystore.clone(),
        device,
        stills: Arc::new(NoStills),
        discovery: Arc::new(NoDiscovery),
        cloud: Some(cloud.clone()),
        calls: CallHost {
            capture: Some(Arc::<calls::Painted>::default()),
            ..CallHost::silent()
        },
    };
    Raindrop::start(host).unwrap()
}

struct NoStills;

impl Stills for NoStills {
    fn take<'a>(&'a self, _: &'a Path) -> BoxFuture<'a, Option<Still>> {
        Box::pin(async { None })
    }
}

/// The first answer that `found` has, now or after a change.
async fn until<T: Clone, F>(mut watched: watch::Receiver<T>, mut found: impl FnMut(&T) -> Option<F>) -> F {
    let search = async {
        loop {
            let now = watched.borrow_and_update().clone();
            if let Some(answer) = found(&now) {
                return answer;
            }
            watched.changed().await.expect("it goes on");
        }
    };
    let in_time = timeout(SOON, search).await;
    in_time.unwrap_or_else(|_| panic!("waited in vain for {}", std::any::type_name::<T>()))
}

#[tokio::test(flavor = "multi_thread")]
async fn the_stream_brings_changes_and_makes_the_person_online() {
    // One that takes the change on an open stream, and one that has to be asked with a new one.
    tokio::join!(
        follow_a_server(&[("notifications.enabled", "true")]),
        follow_a_server(&[])
    );
}

async fn follow_a_server(settings: &[(&str, &str)]) {
    let Some(server) = RaindropServer::start(settings) else {
        return;
    };
    let device = Device::first();
    let open = device.ready(&device.add(&server, "Home", "alice").await).await;
    let api = &open.session.api;
    let presence = async || {
        let members = api.list_members(ListMembersRequest {}).await.unwrap().members;
        members[0].presence()
    };
    // Followed for its notifications alone, until the person opens it.
    until(open.events.status(), |status| {
        (*status == StreamStatus::Live).then_some(())
    })
    .await;
    assert_eq!(presence().await, Presence::Offline);

    let mut updates = open.events.updates(None);
    device.app.show(&open.session.server.id).unwrap();
    let mut next = async |wanted: fn(&Update) -> bool| {
        let search = async {
            loop {
                let update = updates.next().await.expect("it goes on");
                if wanted(&update) {
                    return update;
                }
            }
        };
        timeout(SOON, search).await.expect("it comes soon")
    };
    next(|update| matches!(update, Update::Event(event) if matches!(**event, Event::MemberPresence(_)))).await;
    assert_eq!(presence().await, Presence::Online);

    let request = CreateChannelRequest {
        name: "garden".into(),
        r#type: "text".into(),
    };
    api.create_channel(request).await.unwrap();
    let created = next(|update| matches!(update, Update::Event(event) if matches!(**event, Event::ChannelCreated(_))));
    let Update::Event(event) = created.await else { panic!() };
    let Event::ChannelCreated(channel) = &*event else {
        panic!()
    };
    assert_eq!(channel.name, "garden");

    // Back in front: everything is to be read again.
    device.app.catch_up();
    next(|update| matches!(update, Update::Resync)).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_server_that_is_added_is_not_opened_before_its_session_is_here() {
    let Some(server) = RaindropServer::start(&[]) else {
        return;
    };
    let device = Device::first();
    let vault = &device.app.shared.vault;
    // The vault hears of it last. Whatever opens it from the list alone is quicker, and signs in a second time.
    let is_whole = async {
        until(device.app.servers(), |servers| servers.values().next().map(|_| ())).await;
        !vault.current().servers.is_empty()
    };
    let (id, is_whole) = tokio::join!(device.add(&server, "Home", "alice"), is_whole);
    assert!(is_whole, "something else has opened it");
    device.ready(&id).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_session_that_ends_is_followed_by_a_new_one() {
    let Some(mut server) = RaindropServer::start(&[]) else {
        return;
    };
    let device = Device::first();
    let id = device.add(&server, "Home", "alice").await;
    let first = device.ready(&id).await;
    // Ended elsewhere, and then forgotten by a server that restarted with a new certificate.
    first.session.api.logout(LogoutRequest {}).await.unwrap();
    let standing = |device: &Device| device.app.server(&id).unwrap().standing();
    let newer = |than: &Arc<OpenServer>| {
        let than = than.clone();
        move |standing: &raindrop_core::servers::Standing| match &standing.connection {
            Connection::Open(open) if !Arc::ptr_eq(open, &than) => Some(open.clone()),
            _ => None,
        }
    };
    let second = until(standing(&device), newer(&first)).await;
    server.renew_certificate();
    let third = until(standing(&device), newer(&second)).await;
    assert_ne!(second.session.api.token(), third.session.api.token());

    // A start while the server is away offers to try again, and says nothing about the account.
    let port = server.address().port();
    drop(server);
    let device = device.restart().await;
    let failed = until(standing(&device), |standing| match &standing.connection {
        Connection::Failed(error) => Some(error.clone()),
        _ => None,
    });
    assert!(
        matches!(&*failed.await, SignInError::Api(error) if error.is_network()),
        "nothing answers at {port}"
    );
    // Nothing answers, so it may be over before anybody looks.
    let mut tried = standing(&device);
    tried.mark_unchanged();
    device.app.server(&id).unwrap().try_again();
    let trying = timeout(SOON, tried.changed()).await;
    trying.expect("it tries again").expect("it goes on");
    until(tried, |standing| (!standing.trying).then_some(())).await;
}

#[tokio::test(flavor = "multi_thread")]
async fn servers_and_settings_follow_the_person_and_nothing_is_erased_unasked() {
    let (Some(home), Some(club)) = (RaindropServer::start(&[]), RaindropServer::start(&[])) else {
        return;
    };
    let laptop = Device::first();
    let home_id = laptop.add(&home, "Home", "alice").await;
    laptop.ready(&home_id).await;
    let phone = Device::paired_with(&laptop).await;
    phone.ready(&home_id).await;

    // A server that joins on one device arrives on the other through the one they share.
    let club_id = laptop.add(&club, "Club", "alice").await;
    laptop.ready(&club_id).await;
    let laptop_home = laptop.ready(&home_id).await;
    let phone_home = phone.ready(&home_id).await;
    phone.ready(&club_id).await;

    laptop.app.shared.themes.select("dark").unwrap();
    laptop.app.shared.follower.choose_keep_days(KeepDays::new(90)).unwrap();
    until(laptop.app.shared.vault.watch(), |vault| {
        vault.settings().contains_key("theme.active").then_some(())
    })
    .await;
    laptop.app.shared.vault.sync(&laptop_home.session, false).await.unwrap();
    phone.app.shared.vault.sync(&phone_home.session, false).await.unwrap();
    until(phone.app.shared.preferences.watch(), |()| {
        // There are no messages on the phone yet, so it has nothing to ask about.
        let days = phone.app.shared.settings.keep_days().map(KeepDays::get);
        (phone.app.shared.themes.active_id() == "dark" && days == Some(90)).then_some(())
    })
    .await;

    // Removed from all devices here, asked about there.
    assert_eq!(
        laptop.app.remove(&club_id, Removal::Everywhere).await.unwrap(),
        Removed::Done
    );
    assert!(laptop.app.server(&club_id).is_none());
    laptop.app.shared.vault.sync(&laptop_home.session, false).await.unwrap();
    phone.app.shared.vault.sync(&phone_home.session, false).await.unwrap();
    let [question] = &phone.asks().await[..] else {
        panic!("one question")
    };
    phone.app.answer(question.clone(), false).await.unwrap();
    assert_eq!(phone.asks().await, []);
    assert!(
        phone.app.server(&club_id).is_some(),
        "kept, and neither device puts it back or takes it off"
    );
    phone.app.shared.vault.sync(&phone_home.session, false).await.unwrap();
    laptop.app.shared.vault.sync(&laptop_home.session, false).await.unwrap();
    assert!(laptop.app.server(&club_id).is_none());

    // Off this device only: the other keeps it, and it does not come back by itself.
    assert_eq!(phone.app.remove(&home_id, Removal::Here).await.unwrap(), Removed::Done);
    let phone = phone.restart().await;
    assert!(phone.app.server(&home_id).is_none());
    assert_eq!(laptop.asks().await, []);
    laptop.ready(&home_id).await;
    // With nothing else open there is nobody to write it to but the server itself, which is told.
    assert_eq!(
        laptop.app.remove(&home_id, Removal::Everywhere).await.unwrap(),
        Removed::Done
    );
}

#[tokio::test(flavor = "multi_thread")]
async fn a_device_that_was_removed_starts_over_when_the_person_says_so() {
    let Some(server) = RaindropServer::start(&[]) else {
        return;
    };
    let laptop = Device::first();
    let id = laptop.add(&server, "Home", "alice").await;
    let open = laptop.ready(&id).await;
    let phone = Device::paired_with(&laptop).await;
    let phones = phone.ready(&id).await;
    let Some(DeviceState::Ready(device)) = phones.device().borrow().clone() else {
        panic!()
    };
    let request = RevokeDeviceRequest {
        device_id: device.device_id,
    };
    open.session.api.revoke_device(request).await.unwrap();

    let server = phone.app.server(&id).unwrap();
    let refused = until(server.standing(), |standing| match &standing.connection {
        Connection::SignedOut(error) => Some(error.code.clone()),
        _ => None,
    });
    assert!(["invalid_credentials", "device_exists"].contains(&refused.await.as_str()));
    server.start_over().await.unwrap();
    phone.ready(&id).await;
}
