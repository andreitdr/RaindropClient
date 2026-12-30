//! People on a throwaway server, for the tests of what goes on once they are signed in.

use std::sync::Arc;

use raindrop_proto::v1::{CreateChannelRequest, DeviceRef};
use raindrop_testing::RaindropServer;
use tempfile::TempDir;

use crate::{
    identity::{IdentityKeeper, IdentityStore, vault::Vault},
    servers::{ClaimCode, Connecting, ServerList, ServerSession, device, sign_in::Answers},
    storage::{CryptoStores, Keystore, MemoryKeystore, Preferences, ServerSecrets},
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
