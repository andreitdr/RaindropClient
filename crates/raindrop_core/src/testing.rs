//! People on a throwaway server, for the tests of what goes on once they are signed in.

use std::{path::Path, sync::Arc, time::Duration};

use futures_util::future::BoxFuture;
use raindrop_proto::v1::{CreateChannelRequest, DeviceRef, GetKeyPackageCountRequest};
use raindrop_testing::{RaindropServer, SOON};
use tempfile::TempDir;
use tokio::{sync::watch, time::timeout};

use crate::{
    app::{Host, Raindrop},
    device_sync::finding::NoDiscovery,
    files::{Still, Stills},
    identity::{IdentityKeeper, IdentityStore, vault::Vault},
    net::StreamStatus,
    servers::{
        ClaimCode, Connecting, Connection, OpenServer, ServerList, ServerSession, Standing, ThisDevice, device,
        sign_in::Answers,
    },
    storage::{CryptoStores, Keystore, MemoryKeystore, Preferences, ServerSecrets},
    voice::CallHost,
};

/// Somebody with a session on one server, and nothing that goes on by itself.
pub struct Member {
    pub session: ServerSession,
    pub me: DeviceRef,
    _folder: TempDir,
}

impl Member {
    /// The first to join a server owns it.
    pub async fn join(server: &RaindropServer, username: &str) -> Self {
        let answers = Answers {
            username: Some(username),
            ..Default::default()
        };
        Self::enter(server, None, answers).await
    }

    /// Takes an account over with a claim code, as somebody whose identity nobody there knows.
    pub async fn claim(server: &RaindropServer, claim: ClaimCode) -> Self {
        Self::enter(server, Some(claim), Answers::default()).await
    }

    async fn enter(server: &RaindropServer, claim: Option<ClaimCode>, answers: Answers<'_>) -> Self {
        let folder = tempfile::tempdir().unwrap();
        let keystore: Arc<dyn Keystore> = Arc::new(MemoryKeystore::default());
        let preferences = Arc::new(Preferences::open(folder.path().join("preferences.json")).unwrap());
        let secrets = ServerSecrets::new(keystore.clone());
        let stores = CryptoStores::new(folder.path().join("crypto"), secrets.clone());
        let list = Arc::new(ServerList::new(preferences, secrets, stores));
        let identity = IdentityKeeper::open(IdentityStore::new(keystore)).unwrap();
        identity.create().unwrap();
        let person = identity.current().unwrap();
        let (vault, port) = (Vault::default(), server.address().port());
        let connecting = Connecting::reach(list, person, &vault, "127.0.0.1", port).await;
        let mut connecting = connecting.unwrap();
        if let Some(claim) = claim {
            connecting.use_claim(claim).await;
        }
        let session = connecting.sign_in(answers).await.unwrap();
        let session = connecting.finish(session, "").await.unwrap();
        let device::DeviceState::Ready(keys) = device::confirm(&session).await.unwrap() else {
            panic!("a device that has just signed in is not its person's");
        };
        Self {
            session,
            me: DeviceRef {
                user_id: keys.user_id,
                device_id: keys.device_id,
            },
            _folder: folder,
        }
    }

    /// Makes a channel and returns its id.
    pub async fn make_channel(&self, name: &str, channel_type: &str) -> String {
        let request = CreateChannelRequest {
            name: name.into(),
            r#type: channel_type.into(),
        };
        let made = self.session.api.create_channel(request).await.unwrap();
        made.channel.unwrap().channel_id
    }
}

/// Somebody with the whole app running, on one server.
pub struct Resident {
    pub app: Raindrop,
    pub open: Arc<OpenServer>,
    pub folder: TempDir,
}

impl Resident {
    pub async fn join(server: &RaindropServer, username: &str) -> Self {
        let folder = tempfile::tempdir().unwrap();
        let host = Host {
            folder: folder.path().join("data"),
            cache: folder.path().join("cache"),
            keystore: Arc::new(MemoryKeystore::default()),
            device: ThisDevice {
                platform: "linux".into(),
                name: "Laptop".into(),
            },
            stills: Arc::new(NoStills),
            discovery: Arc::new(NoDiscovery),
            cloud: None,
            calls: CallHost::silent(),
        };
        let app = Raindrop::start(host).unwrap();
        let shared = &app.shared;
        shared.identity.create().unwrap();
        let (person, vault) = (shared.identity.current().unwrap(), Vault::default());
        let port = server.address().port();
        let connecting = Connecting::reach(shared.list.clone(), person, &vault, "127.0.0.1", port);
        let connecting = connecting.await.unwrap();
        let answers = Answers {
            username: Some(username),
            ..Default::default()
        };
        let session = connecting.sign_in(answers).await.unwrap();
        let id = app.add(connecting, session, "Home").await.unwrap();
        let server = app.server(&id).unwrap();
        let open = until(server.standing(), |standing| match &standing.connection {
            Connection::Open(open) if !standing.trying => Some(open.clone()),
            _ => None,
        });
        let open = open.await;
        until(open.groups(), |groups| groups.clone()).await;
        until(open.events.status(), |status| {
            (*status == StreamStatus::Live).then_some(())
        })
        .await;
        // Before that nobody can bring this device into a channel's encryption.
        let api = &open.session.api;
        let count = async || {
            api.get_key_package_count(GetKeyPackageCountRequest {})
                .await
                .unwrap()
                .one_time
        };
        while count().await == 0 {
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        Self { app, open, folder }
    }

    pub fn id(&self) -> &str {
        &self.open.session.user.user_id
    }

    pub fn standing(&self) -> watch::Receiver<Standing> {
        let server = self.app.server(&self.open.session.server.id);
        server.expect("the server").standing()
    }
}

/// The first answer that `found` has, now or after a change.
pub async fn until<T, F>(mut watched: watch::Receiver<T>, mut found: impl FnMut(&T) -> Option<F>) -> F {
    let search = async {
        loop {
            if let Some(answer) = found(&watched.borrow_and_update()) {
                return answer;
            }
            watched.changed().await.expect("it goes on");
        }
    };
    // Long enough for a busy computer. Nothing waits for it unless something is wrong.
    let in_time = timeout(SOON, search).await;
    in_time.unwrap_or_else(|_| panic!("waited in vain for {}", std::any::type_name::<T>()))
}

/// A system that cannot take a picture from a video.
pub struct NoStills;

impl Stills for NoStills {
    fn take<'a>(&'a self, _: &'a Path) -> BoxFuture<'a, Option<Still>> {
        Box::pin(async { None })
    }
}
