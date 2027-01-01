//! *Replace my identity*, for a device that was stolen while it was unlocked: whoever has it holds the identity for good,
//! and signing it out does not take that back. The old recovery words, which a thief never had, give each account a new
//! one.
//!
//! [`begin_replacing`](Raindrop::begin_replacing) makes the new identity this device's. Each server is then seen to when
//! its session next opens, so one that cannot be reached now is done the moment it can.

use futures_util::future::join_all;
use raindrop_crypto::root::RecoverySeed;
use raindrop_proto::v1::GetRecoveryAuthorityRequest;
use zeroize::Zeroizing;

use super::Result;
use crate::{
    app::Raindrop,
    identity::{
        ClientIdentity, Secret,
        replacement::{Replacement, Status},
        vault::Vault,
    },
    servers::sign_in::SignInError,
    storage::{Key, StoreError, blocking},
    time::now_ms,
};

/// When this device's identity was last replaced.
const REPLACED_AT: Key<i64> = Key::new("identity.replaced_at");

/// There is no server on this device to replace the identity on, so nothing was begun: it would have left the old one
/// good everywhere while saying that it was replaced.
#[derive(Clone, Copy, Debug, PartialEq, Eq, thiserror::Error)]
#[error(
    "There is no server on this device, so there is nowhere to replace your identity. Add your servers back first."
)]
pub struct NoServer;

#[derive(Debug, thiserror::Error)]
pub enum ReplaceError {
    #[error(transparent)]
    NoServer(#[from] NoServer),
    #[error(transparent)]
    Other(#[from] SignInError),
}

/// What it takes to replace the identity.
pub struct Beginning {
    /// The old recovery words.
    pub words: Zeroizing<String>,
    /// Whose words the person has confirmed: nothing can be taken back.
    pub next: ClientIdentity,
    pub backup_codes: Vec<String>,
    /// `None` when it is not known, as after recovering from a theft.
    pub old_root: Option<Secret>,
    pub old_authenticator: Option<Zeroizing<Vec<u8>>>,
    /// For accounts with an authenticator whose secret this device does not hold.
    pub code: Option<String>,
    /// Servers of the person's that this device may not have yet.
    pub vault: Vault,
}

impl Raindrop {
    /// All of it happens with this device off the network: the stolen one may be connected to it, as a device of the
    /// person's.
    pub async fn begin_replacing(&self, beginning: Beginning) -> std::result::Result<(), ReplaceError> {
        let Beginning {
            words,
            next,
            backup_codes,
            old_root,
            old_authenticator,
            code,
            vault,
        } = beginning;
        let shared = &self.shared;
        let _off = shared.sync.stay_off();
        // Before anything is written: a thief may have had every server taken off this device.
        if !shared.vault.has_servers_with(&vault) {
            return Err(NoServer.into());
        }
        shared.vault.take_for_next(vault, old_root.as_ref()).await?;
        let servers: Vec<_> = shared.list.all().into_iter().map(|server| server.id).collect();
        // The last one may have been on its way off this device.
        if servers.is_empty() {
            return Err(NoServer.into());
        }
        // A copy of the old identity is no use to the person any more. The new one is not put there by itself: the
        // stolen device may be signed in to the same account of Apple's or Google's, and would be handed it.
        if let Some(old_root) = &old_root {
            shared.cloud.delete_copy_of(old_root).await;
        }
        let replacement = Replacement {
            next: next.clone(),
            servers: servers.iter().map(|id| (id.clone(), Status::Pending)).collect(),
            words: vec![words],
            old_root,
            old_authenticator,
            backup_codes,
            unenrolled: Default::default(),
        };
        if let Some(code) = code.filter(|code| !code.is_empty()) {
            shared.replacing.keep_code(servers.iter().map(String::as_str), &code);
        }
        let changing = shared.clone();
        blocking(move || {
            let shared = changing;
            shared.replacing.begin(replacement)?;
            shared.identity.adopt(next.clone())?;
            shared
                .preferences
                .set(&REPLACED_AT, &now_ms())
                .map_err(StoreError::from)?;
            // The person's other devices hold the old identity: each is paired again.
            shared.vault.mark_devices_removed(None, &Default::default())?;
            shared
                .vault
                .mark_authenticator(next.authenticator.as_ref().map(|secret| secret.as_slice()))?;
            shared.vault.add_listed_again()?;
            shared.follower.start_anew()
        })
        .await?;
        self.retry_replacing();
        Ok(())
    }

    /// Whether some server's recovery authority belongs to these words, though they are not the current ones: they are
    /// an earlier set.
    pub async fn is_guarded_by(&self, seed: &RecoverySeed) -> bool {
        let asking = self.reach_all().await.into_iter().map(|open| async move {
            let lookup_id = seed.authority_lookup_id(&open.session.server_key).ok()?;
            let request = GetRecoveryAuthorityRequest { lookup_id };
            open.session.api.get_recovery_authority(request).await.ok()
        });
        join_all(asking).await.iter().any(Option::is_some)
    }

    /// Whether this device's identity took the place of another.
    pub fn was_replaced(&self) -> bool {
        self.shared.preferences.get(&REPLACED_AT).is_some()
    }

    /// Tries `server` again with an earlier set of the person's words, for one whose authority belongs to those.
    pub async fn replace_with_words(&self, server: &str, words: Zeroizing<String>) -> Result<()> {
        let (replacing, id) = (self.shared.replacing.clone(), server.to_owned());
        blocking(move || replacing.use_words(&id, words)).await?;
        if let Some(server) = self.server(server) {
            server.reopen();
        }
        Ok(())
    }

    /// Tries every server that is still to come again now.
    pub fn retry_replacing(&self) {
        for (id, server) in &*self.servers().borrow() {
            if self.shared.replacing.pending_on(id).is_some() {
                server.reopen();
            }
        }
    }
}
