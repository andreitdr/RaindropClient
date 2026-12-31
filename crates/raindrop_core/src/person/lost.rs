//! *I lost a device*, on every server at once.

use std::{sync::Arc, time::Duration};

use futures_util::future::join_all;
use tokio::time::timeout;
use zeroize::Zeroizing;

use super::Result;
use crate::{
    app::Raindrop,
    servers::{Connection, LostRemoved, OpenServer, ServerProfile, sign_in::SignInError},
    storage::{StoreError, blocking},
};

/// How long a server gets to open its session before it counts as out of reach.
const PATIENCE: Duration = Duration::from_secs(8);

/// What happened on one server, or why nothing could be done there for now, for the person.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LostResult {
    pub server: ServerProfile,
    pub done: std::result::Result<LostRemoved, String>,
}

impl Raindrop {
    /// Removes the device with this install id, or every one but this, from every server that answers.
    /// [`lock_out`](Self::lock_out) has to follow: until then the device can add itself back.
    pub async fn remove_lost(&self, install_id: Option<String>) -> Result<Vec<LostResult>> {
        let shared = &self.shared;
        let servers = shared.list.all();
        let (lost, id) = (shared.lost.clone(), install_id.clone());
        let ids = servers.iter().map(|server| server.id.clone()).collect();
        blocking(move || lost.begin(id, ids).map_err(StoreError::from)).await?;
        let approved = shared.sync.status().borrow().approved.clone();
        // First, before any server is asked: until then the device goes on receiving over the local network. The
        // connections are cut at once.
        let cut = shared.sync.forget(install_id.as_deref()).await;
        let removing = servers.into_iter().map(|server| {
            self.on(server, async |open| {
                shared.lost.remove_on(&open.session, install_id.as_deref()).await
            })
        });
        let results = join_all(removing).await;
        // Only now: which device is which is read from the entry in the vault.
        let vault = shared.vault.clone();
        let approved_at = approved
            .into_values()
            .map(|peer| (peer.install_id, peer.approved_at_ms))
            .collect();
        blocking(move || vault.mark_devices_removed(install_id.as_deref(), &approved_at)).await?;
        self.push_vault();
        cut?;
        Ok(results)
    }

    /// Makes `secret` the person's authenticator wherever the lost device is still to be locked out, then removes
    /// anything it added meanwhile. Servers that do not answer stay to be done, and are when they next open.
    pub async fn lock_out(&self, secret: Zeroizing<Vec<u8>>, backup_codes: &[String]) -> Result<Vec<LostResult>> {
        if self.shared.lost.pending().is_none() {
            return Ok(Vec::new());
        }
        let shared = self.shared.clone();
        let kept = secret.clone();
        // Kept first: once a server takes the new secret, this device has to have it too.
        blocking(move || {
            shared.identity.set_authenticator(Some(kept.clone()), None, None)?;
            shared.vault.mark_authenticator(Some(&kept))?;
            shared.lost.note_new_authenticator().map_err(StoreError::from)?;
            Ok::<_, SignInError>(())
        })
        .await?;
        Ok(self.finish_lock_out(&secret, backup_codes).await)
    }

    /// Tries the servers that are left again, now that the authenticator has been replaced.
    pub async fn retry_lock_out(&self) -> Vec<LostResult> {
        match self.shared.lost.new_authenticator() {
            Some(secret) => self.finish_lock_out(&secret, &[]).await,
            None => Vec::new(),
        }
    }

    async fn finish_lock_out(&self, secret: &[u8], backup_codes: &[String]) -> Vec<LostResult> {
        let left = self
            .shared
            .lost
            .pending()
            .map(|pending| pending.servers)
            .unwrap_or_default();
        let servers = self
            .shared
            .list
            .all()
            .into_iter()
            .filter(|server| left.contains(&server.id));
        let locking = servers.map(|server| {
            self.on(server, async |open| {
                let codes = backup_codes.to_vec();
                self.shared.lost.lock_out_on(&open.session, secret, codes).await
            })
        });
        join_all(locking).await
    }

    /// Does something on a server once it had a moment to open.
    async fn on(
        &self,
        server: ServerProfile,
        act: impl AsyncFnOnce(Arc<OpenServer>) -> Result<LostRemoved>,
    ) -> LostResult {
        let done = match self.open_or_why(&server.id).await {
            Ok(open) => act(open).await.map_err(|error| error.to_string()),
            Err(why) => Err(why),
        };
        if let Err(why) = &done {
            log::warn!("{}: the lost device is not cut off: {why}", server.host);
        }
        LostResult { server, done }
    }

    async fn open_or_why(&self, id: &str) -> std::result::Result<Arc<OpenServer>, String> {
        const SILENT: &str = "It did not answer.";
        let server = self.server(id).ok_or(SILENT)?;
        let mut standing = server.standing();
        let settled = timeout(PATIENCE, standing.wait_for(|standing| !standing.trying)).await;
        let Ok(Ok(settled)) = settled else {
            return Err(SILENT.into());
        };
        match &settled.connection {
            Connection::Open(open) => Ok(open.clone()),
            Connection::Failed(why) => Err(why.to_string()),
            Connection::SignedOut(_) => Err("This device is not signed in there.".into()),
            Connection::New => Err(SILENT.into()),
        }
    }
}
