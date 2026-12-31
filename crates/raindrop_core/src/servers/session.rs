//! A live connection to one server with the person signed in, and how one is opened, kept and ended.

use std::{collections::BTreeMap, sync::Arc, time::Duration, time::SystemTime};

use futures_util::future::FutureExt;
use raindrop_crypto::DeviceIdentity;
use raindrop_proto::v1::{
    GetMeRequest, GetServerInfoRequest, GetServerInfoResponse, LeaveServerRequest, LeaveServerResponse, LogoutRequest,
    RevokeDeviceRequest, Session, UserProfile,
};

use super::{
    LostDevice, ServerList, ServerProfile, device,
    replacer::Replacer,
    sign_in::{Account, Answers, SignInError},
    trust,
};
use crate::{
    error::ApiError,
    identity::{
        ClientIdentity, IdentityKeeper,
        replacement::{ReplacementKeeper, Status},
    },
    net::{Api, ServerChannel},
    storage::{CryptoStore, Key, Preferences, ServerSecrets, StoreError, blocking},
    time::{from_ms, to_ms},
};

/// When this device may be let in without an authenticator code, by server.
const RECOVERY_WAITS: Key<BTreeMap<String, i64>> = Key::new("servers.recovery_waits");

/// How long a server gets to hear that this device is going.
const FAREWELL: Duration = Duration::from_secs(5);

type Result<T> = std::result::Result<T, SignInError>;

#[derive(Clone)]
pub struct ServerSession {
    pub server: ServerProfile,
    /// Every call made with it is the person's.
    pub api: Api,
    pub user: UserProfile,
    pub store: CryptoStore,
    /// The server's pinned identity key.
    pub server_key: Arc<[u8]>,
    /// What the server says about itself, as the session opened.
    pub info: Arc<GetServerInfoResponse>,
}

impl ServerSession {
    /// Whether the server has the optional feature `capability`, one of those in [`capabilities`](super::capabilities).
    pub fn offers(&self, capability: &str) -> bool {
        self.info.capabilities.iter().any(|offered| offered == capability)
    }
}

/// Opens sessions on the servers in the list.
pub struct Sessions {
    list: Arc<ServerList>,
    secrets: ServerSecrets,
    identity: Arc<IdentityKeeper>,
    replacing: Arc<ReplacementKeeper>,
    lost: Arc<LostDevice>,
    preferences: Arc<Preferences>,
}

impl Sessions {
    pub fn new(
        list: Arc<ServerList>,
        secrets: ServerSecrets,
        identity: Arc<IdentityKeeper>,
        replacing: Arc<ReplacementKeeper>,
        lost: Arc<LostDevice>,
        preferences: Arc<Preferences>,
    ) -> Self {
        Self {
            list,
            secrets,
            identity,
            replacing,
            lost,
            preferences,
        }
    }

    /// The stored session if the server still knows it, else a new one made with this device's key: sessions lapse,
    /// and a restarted server forgets them all, and nobody is asked anything.
    ///
    /// A network error says nothing about the session, only that it is to be tried again. Any other needs the person:
    /// an authenticator code this device cannot compute, an account the server no longer has, or a device or member
    /// that was removed.
    pub async fn open(&self, id: &str) -> Result<ServerSession> {
        let server = self.listed(id)?;
        match self.open_pinned(&server).await {
            Err(SignInError::Api(error)) if error.is_certificate_mismatch() => {
                self.follow_certificate_change(id).await?;
                self.open_pinned(&server).await
            }
            done => done,
        }
    }

    /// Pins the certificate the server shows now, if the server's own key signed it. Fails otherwise.
    pub(super) async fn follow_certificate_change(&self, id: &str) -> Result<()> {
        let server = self.listed(id)?;
        trust::follow_certificate_change(id, &server.host, server.port, &self.secrets).await?;
        Ok(())
    }

    async fn open_pinned(&self, server: &ServerProfile) -> Result<ServerSession> {
        let (secrets, id) = (self.secrets.clone(), server.id.clone());
        let token = blocking(move || secrets.session_token(&id)).await?;
        // While the account is still to be given the person's new identity, a stored session is the old one's.
        let is_replaced = self.replacing.pending_on(&server.id).is_some();
        if let Some(token) = token.filter(|_| !is_replaced) {
            let (api, server_key) = self.reach(server).await?;
            let api = api.signed_in(&token);
            let info = api.get_server_info(GetServerInfoRequest {});
            let (me, info) = tokio::join!(api.get_me(GetMeRequest {}), info);
            match me {
                Ok(me) => {
                    let user = me.user.unwrap_or_default();
                    return self.session(server, api, user, &server_key, info?).await;
                }
                Err(error) if error.is("invalid_session") => self.keep_token(&server.id, None).await?,
                Err(error) => return Err(error.into()),
            }
        }
        self.sign_in(server, Answers::default()).await
    }

    /// Signs in with what only the person can supply: a code for a device that is new to an account with an
    /// authenticator, or a username to register again where the account is gone.
    pub async fn sign_in_with(&self, id: &str, answers: Answers<'_>) -> Result<ServerSession> {
        self.sign_in(&self.listed(id)?, answers).await
    }

    async fn sign_in(&self, server: &ServerProfile, answers: Answers<'_>) -> Result<ServerSession> {
        let (api, server_key) = self.reach(server).await?;
        let mut identity = self.person()?;
        let store = self.list.open_store(&server.id).await?;
        let mut session = None;
        // Not when the account is gone and the person is joining again: there is nothing left to replace then.
        if let Some(replacement) = self
            .replacing
            .pending_on(&server.id)
            .filter(|_| answers.username.is_none())
        {
            let known_code = self.replacing.take_code(&server.id);
            let replacer = Replacer {
                api: &api,
                store: &store,
                server_key: &server_key,
                id: &server.id,
                replacement: &replacement,
                typed_code: answers.authenticator_code.or(known_code.as_deref()),
            };
            // Boxed, as what is waited for in there is nested deeper than the compiler goes.
            let outcome = replacer.run().boxed().await?;
            self.record_replaced(&server.id, outcome.status, outcome.is_enrolled)
                .await?;
            session = outcome.session;
            // A server that stays with the old identity is signed in to with it.
            identity = replacement.previous().into();
        }
        let session = match session {
            Some(session) => session,
            None => {
                let account = account(&api, &store, &identity, &server_key, &server.id);
                account.sign_in(answers).await?
            }
        };
        if answers.username.is_some() {
            self.record_replaced(&server.id, Status::Done, true).await?;
        }
        self.keep_token(&server.id, Some(&session.token)).await?;
        // In: any wait to get in without a code is over.
        self.set_recovery_wait(&server.id, None)?;
        let Session { token, user, .. } = session;
        let info = api.get_server_info(GetServerInfoRequest {}).await?;
        self.session(
            server,
            api.signed_in(&token),
            user.unwrap_or_default(),
            &server_key,
            info,
        )
        .await
    }

    async fn record_replaced(&self, id: &str, status: Status, is_enrolled: bool) -> Result<()> {
        let (replacing, lost, id) = (self.replacing.clone(), self.lost.clone(), id.to_owned());
        blocking(move || {
            replacing.record(&id, status, is_enrolled)?;
            if status == Status::Done {
                lost.shut_out(&id).map_err(StoreError::from)?;
            }
            Ok::<_, SignInError>(())
        })
        .await
    }

    /// Starts this device's wait to be let in without an authenticator code, for a person who has lost the
    /// authenticator and its backup codes. Returns when it ends, and [`recovery_wait`](Self::recovery_wait) knows it
    /// from then on.
    pub async fn request_recovery(&self, id: &str) -> Result<SystemTime> {
        let server = self.listed(id)?;
        let (api, server_key) = self.reach(&server).await?;
        let identity = self.person()?;
        let store = self.list.open_store(id).await?;
        let ends = account(&api, &store, &identity, &server_key, id)
            .request_recovery()
            .await?;
        self.set_recovery_wait(id, Some(ends))?;
        Ok(ends)
    }

    pub fn recovery_wait(&self, id: &str) -> Option<SystemTime> {
        let waits = self.preferences.get(&RECOVERY_WAITS)?;
        waits.get(id).copied().map(from_ms)
    }

    fn set_recovery_wait(&self, id: &str, ends: Option<SystemTime>) -> Result<()> {
        let changed = self.preferences.update(&RECOVERY_WAITS, |waits| {
            match ends {
                Some(ends) => waits.insert(id.to_owned(), to_ms(ends)),
                None => waits.remove(id),
            };
        });
        Ok(changed.map_err(StoreError::from)?)
    }

    /// Ends the session here at once, and tells the server without waiting for it: it may be down, or gone. With
    /// `forget_device` this device leaves the account too, for when its keys are about to be deleted and would
    /// otherwise stay listed for good.
    pub async fn log_out(&self, session: &ServerSession, forget_device: bool) -> Result<()> {
        self.keep_token(&session.server.id, None).await?;
        let device = if forget_device {
            device::keys(&session.store).await.ok().flatten()
        } else {
            None
        };
        let api = session.api.clone();
        tokio::spawn(tokio::time::timeout(FAREWELL, async move {
            // Everything here is being discarded whatever the server says. Revoking a device ends its sessions too.
            let _ = match device {
                Some(DeviceIdentity { device_id, .. }) => {
                    api.revoke_device(RevokeDeviceRequest { device_id }).await.map(|_| ())
                }
                None => api.logout(LogoutRequest {}).await.map(|_| ()),
            };
        }));
        Ok(())
    }

    /// Leaves the server for good. With `preserve_data` the account is kept, reserved but inactive, until the
    /// server's retention runs out; otherwise it is erased at once. Taking the server off this device is the next
    /// step.
    pub async fn leave(&self, session: &ServerSession, preserve_data: bool) -> Result<LeaveServerResponse> {
        let left = session.api.leave_server(LeaveServerRequest { preserve_data }).await?;
        self.keep_token(&session.server.id, None).await?;
        Ok(left)
    }

    /// A connection held to the server's pinned certificate, with nobody signed in, and the server's key.
    async fn reach(&self, server: &ServerProfile) -> Result<(Api, Vec<u8>)> {
        let (secrets, id) = (self.secrets.clone(), server.id.clone());
        let pins = blocking(move || Ok::<_, StoreError>((secrets.fingerprint(&id)?, secrets.identity_key(&id)?)));
        // Every server is pinned as it is added. Going on without would mean trusting whoever answers.
        let (Some(fingerprint), Some(identity_key)) = pins.await? else {
            return Err(cannot_sign_in("This device no longer knows this server. Remove it and add it again.").into());
        };
        let channel = ServerChannel::new(server.host.as_str(), server.port, Some(fingerprint));
        Ok((Api::anonymous(channel), identity_key))
    }

    async fn session(
        &self,
        server: &ServerProfile,
        api: Api,
        user: UserProfile,
        server_key: &[u8],
        info: GetServerInfoResponse,
    ) -> Result<ServerSession> {
        let (secrets, id, key) = (self.secrets.clone(), server.id.clone(), server_key.to_vec());
        let (pinner, said) = (api.channel().pinner().clone(), info.clone());
        let followed =
            blocking(move || trust::follow_renewal(&id, &key, &said, &pinner, &secrets).map_err(StoreError::from));
        if let Err(error) = followed.await {
            // The certificate is a trusted one all the same, and the next session tries again.
            log::warn!("a renewed certificate is not pinned: {error}");
        }
        Ok(ServerSession {
            server: server.clone(),
            store: self.list.open_store(&server.id).await?,
            api,
            user,
            server_key: server_key.into(),
            info: info.into(),
        })
    }

    async fn keep_token(&self, id: &str, token: Option<&str>) -> Result<()> {
        let (secrets, id, token) = (self.secrets.clone(), id.to_owned(), token.map(str::to_owned));
        Ok(blocking(move || secrets.save_session_token(&id, token.as_deref())).await?)
    }

    fn listed(&self, id: &str) -> Result<ServerProfile> {
        let gone = || cannot_sign_in("This server is no longer on this device.");
        Ok(self.list.get(id).ok_or_else(gone)?)
    }

    fn person(&self) -> Result<Arc<ClientIdentity>> {
        let nobody = || cannot_sign_in("This device has no identity to sign in with.");
        Ok(self.identity.current().ok_or_else(nobody)?)
    }
}

fn account<'a>(
    api: &'a Api,
    store: &'a CryptoStore,
    identity: &'a ClientIdentity,
    server_key: &'a [u8],
    id: &'a str,
) -> Account<'a> {
    Account {
        api,
        store,
        identity,
        server_key,
        id: Some(id),
    }
}

fn cannot_sign_in(message: &str) -> ApiError {
    ApiError::new("no_identity", message)
}
