//! This device's place in the account on one server, once a session is open: that the server still counts it as the
//! person's, that the authenticator guards the account there too, and that the recovery words can replace the identity.

use std::time::SystemTime;

use raindrop_crypto::{
    CryptoError, DeviceIdentity,
    authority::{self, RecoveryRecipient, Rotation},
    recovery::RecoveryKey,
    root::{RecoverySeed, RootSecret},
};
use raindrop_proto::v1::{
    BindSessionRequest, CreateSessionChallengeRequest, EnrollAuthenticatorRequest, GetAuthenticatorStatusRequest,
    GetRecoveryAuthorityRequest, GetRecoveryAuthorityStatusRequest, PutRecoveryAuthorityRequest, RecoveryAuthority,
    RegisterDeviceRequest, RotateRecoveryAuthorityRequest,
};

use super::{
    capabilities,
    session::ServerSession,
    sign_in::{SignInError, with_authenticator_code},
};
use crate::{
    error::ApiError,
    identity::{ClientIdentity, authenticator, recovery_check::normalize_words},
    net::Api,
    storage::CryptoStore,
};

type Result<T> = std::result::Result<T, SignInError>;

#[derive(Clone, Debug)]
pub enum DeviceState {
    /// It has its keys, is registered, and the session is bound to it.
    Ready(DeviceIdentity),
    /// Its keys no longer belong to the account: it has to make new ones and sign in again.
    Replaced {
        /// It was removed from another of the person's devices. Otherwise the account has a new identity.
        revoked: bool,
    },
}

/// Makes sure the server agrees that this device is the person's. Registering it again changes nothing, and is what
/// catches one that was removed. One at a time per session: the server keeps a single challenge for each.
pub async fn confirm(session: &ServerSession) -> Result<DeviceState> {
    // A session without keys cannot come from signing in, which makes them: the store was lost underneath it.
    let Some(device) = keys(&session.store).await? else {
        return Ok(DeviceState::Replaced { revoked: true });
    };
    let certificate = device.certificate.clone();
    match session.api.register_device(RegisterDeviceRequest { certificate }).await {
        Err(error) if error.is("identity_mismatch") => return Ok(DeviceState::Replaced { revoked: false }),
        // The id is taken by a revoked device: this one.
        Err(error) if error.is("device_exists") => return Ok(DeviceState::Replaced { revoked: true }),
        registered => registered?,
    };
    let challenge = session.api.create_session_challenge(CreateSessionChallengeRequest {});
    let nonce = challenge.await?.nonce;
    let signature = session.store.run(move |store| store.sign_session_challenge(&nonce));
    let request = BindSessionRequest {
        device_id: device.device_id.clone(),
        signature: signature.await?,
    };
    session.api.bind_session(request).await?;
    Ok(DeviceState::Ready(device))
}

/// Gives a server joined after the person set up their authenticator that authenticator, which this device holds. The
/// server keeps `backup_codes` where there are any to give; without them, one that has it already is left alone.
pub async fn enrol_authenticator(
    session: &ServerSession,
    identity: &ClientIdentity,
    backup_codes: Vec<String>,
) -> Result<()> {
    let Some(secret) = &identity.authenticator else {
        return Ok(());
    };
    let status = GetAuthenticatorStatusRequest {};
    if backup_codes.is_empty() && session.api.get_authenticator_status(status).await?.enabled {
        return Ok(());
    }
    enrol(session, secret, backup_codes).await
}

/// Makes `secret` the account's authenticator on this server, in the place of any other.
pub(crate) async fn enrol(session: &ServerSession, secret: &[u8], backup_codes: Vec<String>) -> Result<()> {
    enrol_with(&session.api, secret, backup_codes).await
}

pub(super) async fn enrol_with(api: &Api, secret: &[u8], backup_codes: Vec<String>) -> Result<()> {
    let request = EnrollAuthenticatorRequest {
        code: authenticator::code(secret, SystemTime::now()),
        secret: secret.to_vec(),
        backup_codes,
    };
    api.enroll_authenticator(request).await?;
    Ok(())
}

/// Which recovery words can replace the person's identity on a server.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Authority {
    /// The current ones.
    Current,
    /// Other ones: words the person has replaced since, most likely.
    Other,
    /// This device could not tell, or has nothing to make an authority with.
    Unknown,
}

/// Gives the account its recovery authority, if it has none: what later lets the person replace their identity with
/// the recovery words. Nothing happens on a device that does not hold the words' recipient yet, or whose account is
/// still under the identity this one replaced.
pub async fn ensure_authority(session: &ServerSession, identity: &ClientIdentity) -> Result<Authority> {
    let offered = session.offers(capabilities::IDENTITY_REPLACEMENT);
    let Some(recipient) = identity.recovery_recipient.filter(|_| offered) else {
        return Ok(Authority::Unknown);
    };
    let Some(user_id) = speaks_for(session, identity).await? else {
        return Ok(Authority::Unknown);
    };
    let seed = RecoverySeed::from_bytes(identity.recovery_seed.as_slice())?;
    if let Some(lookup_id) = authority_lookup_id(session).await? {
        let current = seed.authority_lookup_id(&session.server_key)?;
        return Ok(if lookup_id == current {
            Authority::Current
        } else {
            Authority::Other
        });
    }
    let next = RecoveryRecipient::from_bytes(&recipient)?.new_authority(&seed, &session.server_key, &user_id)?;
    let authority = Some(written(&next));
    let put = session
        .api
        .put_recovery_authority(PutRecoveryAuthorityRequest { authority });
    match put.await {
        Ok(_) => Ok(Authority::Current),
        // Another of the person's devices was first, and the next session finds out with which words.
        Err(error) if error.is("authority_exists") => Ok(Authority::Unknown),
        Err(error) => Err(error.into()),
    }
}

/// Puts an authority for the current recovery words in the place of the one `old_words` open, after which those can no
/// longer replace the identity on this server. A lost answer does no harm: the next try finds the current words' there.
///
/// Returns false, changing nothing, when the authority is neither's or this device cannot make one.
pub async fn rotate_authority(
    session: &ServerSession,
    identity: &ClientIdentity,
    old_words: &str,
    typed_code: Option<&str>,
) -> Result<bool> {
    let server_key = &session.server_key;
    let Some(recipient) = identity.recovery_recipient else {
        return Ok(false);
    };
    let Some(user_id) = speaks_for(session, identity).await? else {
        return Ok(false);
    };
    let seed = RecoverySeed::from_bytes(identity.recovery_seed.as_slice())?;
    let old = RecoveryKey::from_words(&normalize_words(old_words))?;
    let old_id = RecoverySeed::from_recovery_key(&old).authority_lookup_id(server_key)?;
    let lookup_id = match authority_lookup_id(session).await? {
        Some(id) if id == seed.authority_lookup_id(server_key)? => return Ok(true),
        Some(id) if id == old_id => id,
        _ => return Ok(false),
    };

    let found = session
        .api
        .get_recovery_authority(GetRecoveryAuthorityRequest { lookup_id });
    let missing = || {
        ApiError::new(
            "authority_not_found",
            "The server no longer has the recovery authority.",
        )
    };
    let current = found.await?.authority.ok_or_else(missing)?;
    let next = RecoveryRecipient::from_bytes(&recipient)?.new_authority(&seed, server_key, &user_id)?;
    let rotation = Rotation {
        server_key,
        user_id: &user_id,
        current_key: &current.public_key,
        next: &next,
    };
    let signature = match old.sign_rotation(&current.sealed_key, &rotation) {
        // Named for these words, but not sealed for them.
        Err(CryptoError::BackupLocked) => return Ok(false),
        signature => signature?,
    };
    with_authenticator_code(identity, typed_code, async |code| {
        let request = RotateRecoveryAuthorityRequest {
            next: Some(written(&next)),
            signature: signature.clone(),
            authenticator_code: code,
        };
        Ok(session.api.rotate_recovery_authority(request).await?)
    })
    .await?;
    Ok(true)
}

async fn authority_lookup_id(session: &ServerSession) -> Result<Option<String>> {
    let status = session
        .api
        .get_recovery_authority_status(GetRecoveryAuthorityStatusRequest {});
    Ok(status.await?.lookup_id)
}

/// The account's id, when this device is the account's under `identity` and not still under one that it replaced.
async fn speaks_for(session: &ServerSession, identity: &ClientIdentity) -> Result<Option<String>> {
    let account = RootSecret::from_bytes(identity.root.as_slice())?.account(&session.server_key)?;
    let device = keys(&session.store).await?;
    let ours = device.filter(|device| device.user_identity_key == account.identity.public_key().as_slice());
    Ok(ours.map(|device| device.user_id))
}

pub(super) async fn keys(store: &CryptoStore) -> std::result::Result<Option<DeviceIdentity>, CryptoError> {
    store.run(|store| Ok(store.device().cloned())).await
}

pub(super) fn written(authority: &authority::RecoveryAuthority) -> RecoveryAuthority {
    RecoveryAuthority {
        lookup_id: authority.lookup_id.clone(),
        public_key: authority.public_key.to_vec(),
        sealed_key: authority.sealed_key.clone(),
    }
}
