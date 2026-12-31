//! Getting an identity back when every device is gone, from its 24 words and one server the person was on. The server
//! holds the root sealed under those words, which it could never open.

use std::{collections::BTreeSet, time::Duration};

use futures_util::future::join_all;
use raindrop_crypto::{
    CryptoError,
    recovery::RecoveryKey,
    root::{RecoverySeed, RootSecret},
};
use raindrop_proto::v1::{GetRecoveryAuthorityRequest, GetSealedRootRequest, GetServerInfoRequest};
use tokio::time::timeout;
use zeroize::Zeroizing;

use super::{
    KnownServer, ServerProfile,
    sign_in::{SignInError, account_id},
    trust,
};
use crate::{
    error::ApiError,
    identity::{
        ClientIdentity, IdentityError, Secret,
        recovery_check::normalize_words,
        vault::{Vault, VaultServer, time_after},
    },
    net::{Api, Fingerprint, ServerChannel},
    time::now_ms,
};

/// How long another server of the person's has to say which account is theirs.
const PATIENCE: Duration = Duration::from_secs(8);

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

/// A server that nothing is pinned for yet.
struct FirstContact {
    api: Api,
    fingerprint: Fingerprint,
    server_key: Vec<u8>,
}

impl FirstContact {
    async fn with(host: &str, port: u16) -> Result<Self, ApiError> {
        let api = Api::anonymous(ServerChannel::new(host, port, None));
        let info = api.get_server_info(GetServerInfoRequest {}).await?;
        trust::check_first_contact(&info, api.channel().pinner())?;
        let fingerprint = api.channel().pinner().presented();
        let (Some(fingerprint), Some(server_key)) = (fingerprint, info.identity_key) else {
            return Err(ApiError::certificate_mismatch());
        };
        Ok(Self {
            api,
            fingerprint,
            server_key,
        })
    }

    /// The root under these words, and the vault beside it, as far as each can be opened.
    async fn sealed(&self, seed: &RecoverySeed) -> Result<(RootSecret, Option<Vault>), RecoverError> {
        let lookup_id = seed.lookup_id(&self.server_key)?;
        let sealed = self.api.get_sealed_root(GetSealedRootRequest { lookup_id }).await?;
        let root = seed.open_root(&self.server_key, &sealed.sealed_root)?;
        let vault = root.open_vault(&self.server_key, &sealed.vault).ok();
        Ok((root, vault.and_then(|bytes| Vault::from_bytes(&bytes, now_ms()))))
    }
}

fn key_of(words: &str) -> Result<RecoveryKey, RecoverError> {
    RecoveryKey::from_words(&normalize_words(words)).map_err(|_| RecoverError::NotWords)
}

pub async fn recover(host: &str, port: u16, words: &str) -> Result<Recovered, RecoverError> {
    let there = FirstContact::with(host, port).await?;
    let key = key_of(words)?;
    let (root, vault) = there.sealed(&RecoverySeed::from_recovery_key(&key)).await?;
    let FirstContact {
        fingerprint,
        server_key,
        ..
    } = there;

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

/// What the words, and nothing else, say about an account, for somebody with no device left whose device was stolen. It
/// is not taken on: what can be had of the old identity goes straight to being replaced.
pub struct Stolen {
    pub words: Zeroizing<String>,
    /// `None` when the server no longer has it: a stolen device can overwrite the copy there. The words are enough.
    pub root: Option<Secret>,
    /// The server that was asked, with the account it names for these words, and what the copy says of others.
    pub vault: Vault,
    here: String,
}

/// Finds the account of these words on one server.
///
/// Whoever holds the words and the root can overwrite both blobs that the server keeps for them, so the sealed root and
/// the vault are hints, never proof: junk, or a vault naming another account, must not decide anything. The recovery
/// authority cannot be replaced, so it is asked first, and its account wins. Only a server with none for these words
/// falls back to the account that the vault names, and then to the one that follows from the root.
pub async fn find_stolen(host: &str, port: u16, words: &str) -> Result<Stolen, RecoverError> {
    let there = FirstContact::with(host, port).await?;
    let seed = RecoverySeed::from_recovery_key(&key_of(words)?);
    let named = authority_account(&there.api, &seed, &there.server_key).await?;
    let (root, vault) = match there.sealed(&seed).await {
        Ok((root, vault)) => (Some(Zeroizing::new(*root.as_bytes())), vault),
        // Overwritten, sealed under something else, or gone.
        Err(RecoverError::Locked | RecoverError::NothingThere) => (None, None),
        Err(RecoverError::Other(SignInError::Crypto(_))) => (None, None),
        Err(error) => return Err(error),
    };
    let vault = vault.unwrap_or_default();
    let here = format!("{host}:{port}");
    let known = vault.servers.get(&here);
    let account = match named.or_else(|| known?.account_id.clone()) {
        Some(account) => account,
        None => match &root {
            Some(root) => account_id(root, &there.server_key)?,
            None => return Err(RecoverError::NothingThere),
        },
    };
    let entry = VaultServer {
        host: host.to_owned(),
        port,
        name: known.map_or_else(|| host.to_owned(), |known| known.name.clone()),
        fingerprint: there.fingerprint.as_str().to_owned(),
        updated_at: time_after(known.map_or(0, |known| known.updated_at), now_ms()),
        identity_key: there.server_key,
        account_id: Some(account),
        removed: false,
    };
    Ok(Stolen {
        words: Zeroizing::new(normalize_words(words)),
        root,
        vault: vault.with_recovery(None).with_server(entry),
        here,
    })
}

/// Whose recovery authority these words open there. `None` when nobody's.
async fn authority_account(api: &Api, seed: &RecoverySeed, server_key: &[u8]) -> Result<Option<String>, RecoverError> {
    let lookup_id = seed.authority_lookup_id(server_key)?;
    match api
        .get_recovery_authority(GetRecoveryAuthorityRequest { lookup_id })
        .await
    {
        Ok(found) => Ok(Some(found.user_id)),
        Err(error) if error.is("authority_not_found") => Ok(None),
        Err(error) => Err(error.into()),
    }
}

impl Stolen {
    /// The other servers in the copy, those it calls removed too: the mark may be the thief's, and the account is still
    /// there. The person says which are theirs.
    pub fn others(&self) -> Vec<VaultServer> {
        let others = self.vault.servers.values().filter(|server| server.key() != self.here);
        others.cloned().collect()
    }

    /// Goes on with those of the others that the person knows, by `host:port`. Each is asked which account these words
    /// have there, which counts for more than what the copy says.
    pub async fn keep(mut self, chosen: &BTreeSet<String>) -> Result<Self, RecoverError> {
        let is_kept = |key: &String| *key == self.here || chosen.contains(key);
        self.vault.servers.retain(|key, _| is_kept(key));
        let seed = RecoverySeed::from_recovery_key(&key_of(&self.words)?);
        for server in self.vault.servers.values_mut().filter(|server| server.removed) {
            // So that replacing reaches it.
            server.removed = false;
            server.updated_at = time_after(server.updated_at, now_ms());
        }
        let asking = self.others().into_iter().map(|server| {
            let seed = &seed;
            async move {
                let account = timeout(PATIENCE, own_account_on(&server, seed)).await.ok()??;
                Some((server.key(), account))
            }
        });
        for (key, account) in join_all(asking).await.into_iter().flatten() {
            if let Some(server) = self.vault.servers.get_mut(&key)
                && server.account_id.as_ref() != Some(&account)
            {
                server.account_id = Some(account);
                server.updated_at = time_after(server.updated_at, now_ms());
            }
        }
        Ok(self)
    }
}

/// The account that `server` itself names for these words. `None` when it has none, or does not answer as the server
/// that the copy says it is.
async fn own_account_on(server: &VaultServer, seed: &RecoverySeed) -> Option<String> {
    let pinned = Some(Fingerprint::parse(&server.fingerprint));
    let api = Api::anonymous(ServerChannel::new(server.host.as_str(), server.port, pinned));
    let info = api.get_server_info(GetServerInfoRequest {}).await.ok()?;
    trust::check_first_contact(&info, api.channel().pinner()).ok()?;
    if info.identity_key.as_ref() != Some(&server.identity_key) {
        return None;
    }
    authority_account(&api, seed, &server.identity_key).await.ok()?
}
