//! Getting an identity back when every device is gone, from its 24 words and one server the person was on. The server
//! holds the root sealed under those words, which it could never open.

use raindrop_crypto::{CryptoError, recovery::RecoveryKey, root::RecoverySeed};
use raindrop_proto::v1::{GetSealedRootRequest, GetServerInfoRequest};

use super::{
    KnownServer, ServerProfile,
    sign_in::{SignInError, account_id},
    trust,
};
use crate::{
    error::ApiError,
    identity::{ClientIdentity, IdentityError, recovery_check::normalize_words, vault::Vault},
    net::{Api, ServerChannel},
    time::now_ms,
};

/// Its messages are for the person.
#[derive(Debug, thiserror::Error)]
pub enum RecoverError {
    #[error("Those are not 24 valid recovery words. Check for a typo.")]
    NotWords,
    #[error(
        "Nothing is stored for those words on this server. Check the words, and that this is a server you were on."
    )]
    NothingThere,
    #[error("Those words do not open what this server holds.")]
    Locked,
    #[error(transparent)]
    Api(ApiError),
    #[error(transparent)]
    Other(#[from] SignInError),
}

impl From<ApiError> for RecoverError {
    fn from(error: ApiError) -> Self {
        if error.is("vault_not_found") {
            Self::NothingThere
        } else {
            Self::Api(error)
        }
    }
}

impl From<CryptoError> for RecoverError {
    fn from(error: CryptoError) -> Self {
        match error {
            CryptoError::BackupLocked => Self::Locked,
            error => Self::Other(error.into()),
        }
    }
}

impl From<IdentityError> for RecoverError {
    fn from(error: IdentityError) -> Self {
        Self::Other(error.into())
    }
}

/// What the words opened. Nothing is taken on yet.
pub struct Recovered {
    pub identity: ClientIdentity,
    /// The server it came from. The account is the one its vault names, which follows from the root unless a claim code
    /// took over another.
    pub server: ServerProfile,
    pub known: KnownServer,
    /// The person's other servers and their settings. `None` when it was sealed under an older root.
    pub vault: Option<Vault>,
}

pub async fn recover(host: &str, port: u16, words: &str) -> Result<Recovered, RecoverError> {
    let api = Api::anonymous(ServerChannel::new(host, port, None));
    let info = api.get_server_info(GetServerInfoRequest {}).await?;
    trust::check_first_contact(&info, api.channel().pinner())?;
    let fingerprint = api.channel().pinner().presented();
    let (Some(fingerprint), Some(server_key)) = (fingerprint, info.identity_key) else {
        return Err(ApiError::certificate_mismatch().into());
    };

    let key = RecoveryKey::from_words(&normalize_words(words)).map_err(|_| RecoverError::NotWords)?;
    let seed = RecoverySeed::from_recovery_key(&key);
    let lookup_id = seed.lookup_id(&server_key)?;
    let sealed = api.get_sealed_root(GetSealedRootRequest { lookup_id }).await?;
    let root = seed.open_root(&server_key, &sealed.sealed_root)?;
    let vault = root.open_vault(&server_key, &sealed.vault).ok();
    let vault = vault.and_then(|bytes| Vault::from_bytes(&bytes, now_ms()));

    let identity = ClientIdentity::with_key(&root, &key);
    let named = vault
        .as_ref()
        .and_then(|vault| vault.servers.get(&format!("{host}:{port}")));
    // What the person called it, which adding it back now would otherwise change on all their devices.
    let name = named.map(|server| server.name.clone()).filter(|name| !name.is_empty());
    let id = match named.and_then(|server| server.account_id.clone()) {
        Some(id) => id,
        None => account_id(&identity.root, &server_key)?,
    };
    Ok(Recovered {
        identity,
        server: ServerProfile {
            id,
            host: host.to_owned(),
            port,
            name: name.unwrap_or_else(|| host.to_owned()),
        },
        known: KnownServer {
            fingerprint,
            identity_key: server_key,
            token: None,
        },
        vault,
    })
}
