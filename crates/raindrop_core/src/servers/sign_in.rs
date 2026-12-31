//! Signing this device in to a server with its key. There is no password anywhere: the credential is a key that the
//! account's identity has certified, and the identity is derived from the person's root.

use std::{
    future::Future,
    time::{Duration, SystemTime},
};

use raindrop_crypto::{CryptoError, DeviceIdentity, Session as Store, root::RootSecret};
use raindrop_proto::v1::{BeginAuthRequest, CompleteAuthRequest, IdentityReplacement, RequestRecoveryRequest, Session};

use crate::{
    error::ApiError,
    identity::{ClientIdentity, IdentityError, Secret, authenticator},
    net::Api,
    storage::{CryptoStore, KeystoreError, StoreError},
};

#[derive(Debug, thiserror::Error)]
pub enum SignInError {
    #[error(transparent)]
    Api(#[from] ApiError),
    #[error(transparent)]
    Crypto(#[from] CryptoError),
    /// This device could not read or keep what signing in needs.
    #[error(transparent)]
    Store(#[from] StoreError),
    #[error(transparent)]
    Identity(#[from] IdentityError),
}

impl From<KeystoreError> for SignInError {
    fn from(error: KeystoreError) -> Self {
        StoreError::from(error).into()
    }
}

type Result<T> = std::result::Result<T, SignInError>;

/// The account to sign in to, and what this device has to do it with.
pub struct Account<'a> {
    /// Without a session, as there is none yet.
    pub api: &'a Api,
    pub store: &'a CryptoStore,
    pub identity: &'a ClientIdentity,
    /// The server's pinned identity key. It is part of what is signed, so a challenge relayed from elsewhere is
    /// useless, and of every derivation, so this account is unrelated to the person's others.
    pub server_key: &'a [u8],
    /// The account's id where it is not the one the root derives: one taken over with a claim code keeps its own.
    pub id: Option<&'a str>,
}

/// What the person typed, where anything was asked for.
#[derive(Clone, Copy, Default)]
pub struct Answers<'a> {
    /// Registers the account when the server has none for this person.
    pub username: Option<&'a str>,
    /// From the person's authenticator, for a device that is new to the account and does not hold its secret.
    pub authenticator_code: Option<&'a str>,
    /// From the server's owner, the first time an account is taken over.
    pub claim_code: Option<&'a str>,
    /// For a new account on a server that asks for one.
    pub invite_code: Option<&'a str>,
}

impl Account<'_> {
    /// Signs in. The first time, the store is empty: the device makes its key and certifies itself, which registers
    /// it, and the account too when a username is given and the server has none.
    pub async fn sign_in(&self, answers: Answers<'_>) -> Result<Session> {
        let device = self.device().await?;
        let refused = match self.attempt(&device, answers).await {
            Err(SignInError::Api(error)) if error.is("identity_mismatch") && answers.claim_code.is_none() => error,
            done => return done,
        };
        let root = root_secret(&self.identity.root)?;
        if root.account(self.server_key)?.identity.public_key()[..] == device.user_identity_key {
            return Err(refused.into());
        }

        // The account belongs to another identity than this device's keys, and this device has another root than they
        // were made from: the person replaced their identity and paired this device again. It takes new keys and keeps
        // its messages.
        let server_key = self.server_key.to_vec();
        let user_id = device.user_id;
        let staged = self
            .store
            .run(move |store| store.stage_identity_from_root_for(&root, &server_key, &user_id, &new_id()))
            .await?;
        let session = with_authenticator_code(self.identity, answers.authenticator_code, async |code| {
            self.sign_in_staged(&staged, code, |_| Ok(None)).await
        })
        .await?;
        self.store.run(Store::commit_staged_identity).await?;
        Ok(session)
    }

    async fn attempt(&self, device: &DeviceIdentity, answers: Answers<'_>) -> Result<Session> {
        with_authenticator_code(self.identity, answers.authenticator_code, async |code| {
            self.sign_in_as(device, code, answers).await
        })
        .await
    }

    /// One sign-in as `device`, the one in the store, with this `code`.
    pub(super) async fn sign_in_as(
        &self,
        device: &DeviceIdentity,
        code: Option<String>,
        answers: Answers<'_>,
    ) -> Result<Session> {
        let nonce = self.nonce(&device.user_id).await?;
        let text = |answer: Option<&str>| answer.map(str::to_owned);
        let request = CompleteAuthRequest {
            user_id: device.user_id.clone(),
            device_id: device.device_id.clone(),
            signature: self.sign(&nonce).await?,
            nonce,
            certificate: Some(device.certificate.clone()),
            username: text(answers.username),
            authenticator_code: code,
            claim_code: text(answers.claim_code),
            invite_code: text(answers.invite_code),
            identity_replacement: None,
        };
        self.complete(request).await
    }

    /// One sign-in as `device`, the identity staged in the store, which the caller commits once this returns.
    /// `approve` makes the proof that replaces the account's identity with it, over the nonce it is given.
    pub async fn sign_in_staged(
        &self,
        device: &DeviceIdentity,
        code: Option<String>,
        approve: impl FnOnce(&[u8]) -> Result<Option<IdentityReplacement>>,
    ) -> Result<Session> {
        let nonce = self.nonce(&device.user_id).await?;
        let (server_key, signed) = (self.server_key.to_vec(), nonce.clone());
        let signature = self
            .store
            .run(move |store| store.sign_auth_challenge_staged(&server_key, &signed))
            .await?;
        let request = CompleteAuthRequest {
            user_id: device.user_id.clone(),
            device_id: device.device_id.clone(),
            signature,
            certificate: Some(device.certificate.clone()),
            authenticator_code: code,
            identity_replacement: approve(&nonce)?,
            nonce,
            ..Default::default()
        };
        self.complete(request).await
    }

    /// Asks the server to let this device in without an authenticator code once a wait is over: for a person who has
    /// their recovery words but lost the authenticator and its backup codes. The person's other devices are told, and
    /// can cancel it. Returns when it ends.
    pub async fn request_recovery(&self) -> Result<SystemTime> {
        let device = self.device().await?;
        let nonce = self.nonce(&device.user_id).await?;
        let request = RequestRecoveryRequest {
            signature: self.sign(&nonce).await?,
            user_id: device.user_id,
            device_id: device.device_id,
            nonce,
            certificate: device.certificate,
        };
        let wait = self.api.request_recovery(request).await?;
        let ends = wait.eligible_at.and_then(|time| SystemTime::try_from(time).ok());
        ends.ok_or_else(|| ApiError::new("unknown_error", "The server did not say when the wait ends.").into())
    }

    /// This device's keys for the account, made now if it has none.
    async fn device(&self) -> Result<DeviceIdentity> {
        let root = root_secret(&self.identity.root)?;
        let (server_key, id) = (self.server_key.to_vec(), self.id.map(str::to_owned));
        let device = self.store.run(move |store| match (store.device(), id) {
            (Some(device), _) => Ok(device.clone()),
            (None, Some(id)) => store.create_identity_from_root_for(&root, &server_key, &id, &new_id()),
            (None, None) => store.create_identity_from_root(&root, &server_key, &new_id()),
        });
        Ok(device.await?)
    }

    /// The first half of signing in: a nonce for a device of the account to sign, good once.
    async fn nonce(&self, user_id: &str) -> Result<Vec<u8>> {
        let request = BeginAuthRequest {
            user_id: user_id.into(),
        };
        Ok(self.api.begin_auth(request).await?.nonce)
    }

    /// The second half. The session is bound to the device from the start.
    async fn complete(&self, request: CompleteAuthRequest) -> Result<Session> {
        Ok(self.api.complete_auth(request).await?.session.unwrap_or_default())
    }

    async fn sign(&self, nonce: &[u8]) -> Result<Vec<u8>> {
        let (server_key, nonce) = (self.server_key.to_vec(), nonce.to_vec());
        let signature = self
            .store
            .run(move |store| store.sign_auth_challenge(&server_key, &nonce));
        Ok(signature.await?)
    }
}

/// The id of the account the root stands for on the server with `server_key`: the same from every device of theirs.
pub fn account_id(root: &Secret, server_key: &[u8]) -> std::result::Result<String, CryptoError> {
    Ok(root_secret(root)?.account(server_key)?.user_id)
}

fn root_secret(root: &Secret) -> std::result::Result<RootSecret, CryptoError> {
    RootSecret::from_bytes(root.as_slice())
}

pub(super) fn new_id() -> String {
    uuid::Uuid::new_v4().to_string()
}

/// Runs `attempt` with the code the person typed, or one computed from the secret this device holds, or none.
///
/// A code is good once per 30 seconds. One this device computed can have been spent a moment ago, by enrolling the
/// authenticator or by an earlier attempt, and the next one is right: that is waited for, rather than asking the
/// person something they cannot answer any better.
pub async fn with_authenticator_code<T, F: Future<Output = Result<T>>>(
    identity: &ClientIdentity,
    typed: Option<&str>,
    attempt: impl Fn(Option<String>) -> F,
) -> Result<T> {
    let secret = identity.authenticator.as_ref().filter(|_| typed.is_none());
    let code = || {
        let computed = secret.map(|secret| authenticator::code(secret, SystemTime::now()));
        typed.map(str::to_owned).or(computed)
    };
    match attempt(code()).await {
        Err(SignInError::Api(error)) if error.is("invalid_authenticator_code") && secret.is_some() => {
            tokio::time::sleep(authenticator::until_next_step(SystemTime::now()) + Duration::from_secs(1)).await;
            attempt(code()).await
        }
        done => done,
    }
}
