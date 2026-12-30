//! Adding a server. There is nothing to type but the address, and a username the first time: the account follows from
//! the person's root and the server's own key, so the same person adding the same server from any of their devices, or
//! adding it back, arrives at the same account.

use std::sync::Arc;

use raindrop_proto::v1::{
    GetServerInfoRequest, GetServerInfoResponse, GetUserStatusRequest, GetUserStatusResponse, Session,
};

use super::{
    ClaimCode, KnownServer, ServerList, ServerProfile,
    session::ServerSession,
    sign_in::{Account, Answers, SignInError, account_id},
    trust,
};
use crate::{
    error::ApiError,
    identity::{ClientIdentity, vault::Vault},
    net::{Api, ServerChannel},
};

type Result<T> = std::result::Result<T, SignInError>;

/// A server that was reached and is not in the list yet. Ends with [`finish`](Self::finish) or
/// [`abandon`](Self::abandon).
pub struct Connecting {
    list: Arc<ServerList>,
    identity: Arc<ClientIdentity>,
    api: Api,
    server_key: Vec<u8>,
    info: Arc<GetServerInfoResponse>,
    /// The account's id, and so the server's in the list.
    id: String,
    claim: Option<ClaimCode>,
}

impl Connecting {
    /// Asks the server at `host:port` who it is. `vault` knows the account where it does not follow from the root:
    /// after a claim code, or once the identity was replaced.
    pub async fn reach(
        list: Arc<ServerList>,
        identity: Arc<ClientIdentity>,
        vault: &Vault,
        host: &str,
        port: u16,
    ) -> Result<Self> {
        let api = Api::anonymous(ServerChannel::new(host, port, None));
        let info = api.get_server_info(GetServerInfoRequest {}).await?;
        trust::check_first_contact(&info, api.channel().pinner())?;
        let server_key = info.identity_key.clone().ok_or_else(|| {
            ApiError::new(
                "auth_unavailable",
                "This server has no identity key, so this app cannot sign in to it. Ask whoever runs it to update the \
                 server.",
            )
        })?;
        let known = vault.servers.get(&format!("{host}:{port}"));
        let recorded = known
            .filter(|known| known.identity_key == server_key)
            .and_then(|known| known.account_id.clone());
        let id = match recorded {
            Some(id) => id,
            None => account_id(&identity.root, &server_key)?,
        };
        if list.get(&id).is_some() {
            let message = "This server is already in your list. Pick it from the server rail.";
            return Err(ApiError::new("already_added", message).into());
        }
        Ok(Self {
            list,
            identity,
            api,
            server_key,
            info: info.into(),
            id,
            claim: None,
        })
    }

    /// Whether the person has an account there: another of their devices joined, or they are adding the server back.
    pub async fn status(&self) -> Result<GetUserStatusResponse> {
        let user_id = self.id.clone();
        Ok(self.api.get_user_status(GetUserStatusRequest { user_id }).await?)
    }

    /// Whether the server lets a new account in only with an invite code. One that does not say so may still refuse
    /// with `invite_required`.
    pub fn invite_only(&self) -> bool {
        self.info.registration.as_deref() == Some("invite")
    }

    /// Takes over the account that a claim code names, instead of joining with the one the identity derives. Keys
    /// already made for that one go.
    pub async fn use_claim(&mut self, claim: ClaimCode) {
        if self.id != claim.account_id {
            self.forget_keys().await;
        }
        self.id.clone_from(&claim.account_id);
        self.claim = Some(claim);
    }

    /// The person's account there, by which the server is known here.
    pub fn id(&self) -> &str {
        &self.id
    }

    pub async fn sign_in(&self, answers: Answers<'_>) -> Result<Session> {
        let store = self.list.open_store(&self.id).await?;
        let account = Account {
            api: &self.api,
            store: &store,
            identity: &self.identity,
            server_key: &self.server_key,
            id: Some(&self.id),
        };
        let claim = self.claim.as_ref().map(|claim| claim.text.as_str());
        let answers = Answers {
            // An account that is taken over has a name, and needs no invite.
            username: answers.username.filter(|_| claim.is_none()),
            invite_code: answers.invite_code.filter(|_| claim.is_none()),
            claim_code: claim,
            ..answers
        };
        account.sign_in(answers).await
    }

    /// Pins the server, keeps the `session` and lists it under `name`, which is the host when it is empty.
    pub async fn finish(self, session: Session, name: &str) -> Result<ServerSession> {
        let channel = self.api.channel();
        let name = Some(name.trim()).filter(|name| !name.is_empty());
        let server = ServerProfile {
            id: self.id,
            host: channel.host().to_owned(),
            port: channel.port(),
            name: name.unwrap_or(channel.host()).to_owned(),
        };
        let fingerprint = channel
            .pinner()
            .presented()
            .ok_or_else(ApiError::certificate_mismatch)?;
        // The connection goes on as the session's, so from here it is held to what it was shown.
        channel.pinner().pin(fingerprint.clone());
        let known = KnownServer {
            fingerprint,
            identity_key: self.server_key.clone(),
            token: Some(session.token.clone()),
        };
        let store = self.list.open_store(&server.id).await?;
        self.list.add(server.clone(), known).await?;
        Ok(ServerSession {
            server,
            api: self.api.signed_in(&session.token),
            user: session.user.unwrap_or_default(),
            store,
            server_key: self.server_key.into(),
            info: self.info,
        })
    }

    /// Given up. Keys made for a server that nothing lists would never be used or deleted, so they go too.
    pub async fn abandon(self) {
        self.forget_keys().await;
    }

    async fn forget_keys(&self) {
        if self.list.get(&self.id).is_none() {
            self.list.discard_store(&self.id).await;
        }
    }
}
