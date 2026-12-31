//! What a person changes about themselves, which every server of theirs has to hear of: their recovery words, their
//! authenticator, and the name of this device. A server that cannot be reached is told when it next is, or named, so
//! that they know.

pub mod cloud;
mod lost;
mod replacing;

use std::{
    collections::{BTreeMap, BTreeSet},
    io,
    sync::Arc,
    time::Duration,
};

use futures_util::future::join_all;
use raindrop_crypto::recovery::RecoveryKey;
use raindrop_proto::v1::{DisableAuthenticatorRequest, PendingRecovery};
use tokio::time::timeout;
use zeroize::Zeroizing;

pub use lost::LostResult;
pub use replacing::{Beginning, NoServer, ReplaceError};

use crate::{
    app::Raindrop,
    identity::{authenticator, recovery_check},
    servers::{
        OpenServer, ServerProfile,
        device::{self, Authority, DeviceState},
        sign_in::SignInError,
    },
    storage::{Key, StoreError, blocking},
};

/// How long a server gets to open its session before it counts as out of reach.
const PATIENCE: Duration = Duration::from_secs(8);

/// The waits the person said were theirs, as `server/device`.
const ACKNOWLEDGED: Key<BTreeSet<String>> = Key::new("identity.acknowledged_recoveries");

type Result<T> = std::result::Result<T, SignInError>;

/// A device that waits to be added to the account on `server` without an authenticator code.
#[derive(Clone, Debug, PartialEq)]
pub struct Waiting {
    pub server: ServerProfile,
    pub recovery: PendingRecovery,
}

impl Waiting {
    fn key(&self) -> String {
        format!("{}/{}", self.server.id, self.recovery.device_id)
    }
}

/// What became of new recovery words.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Changed {
    /// Another of the person's devices made newer ones meanwhile, so these are not the ones that work.
    pub overtaken: bool,
    /// The servers whose copy of the root is still sealed under the words before, by id.
    pub unsealed: BTreeSet<String>,
}

impl Raindrop {
    /// Every server with a session, once each had a moment to open one.
    pub async fn reach_all(&self) -> Vec<Arc<OpenServer>> {
        let listed = self.shared.list.all();
        let servers = listed.iter().filter_map(|server| self.server(&server.id));
        let reached = servers.map(|server| async move {
            let mut standing = server.standing();
            let settled = timeout(PATIENCE, standing.wait_for(|standing| !standing.trying));
            drop(settled.await);
            server.open()
        });
        join_all(reached).await.into_iter().flatten().collect()
    }

    /// Those of them where this device is set up too, which is what speaking for the account takes.
    pub async fn reach_ready(&self) -> Vec<Arc<OpenServer>> {
        let ready = self.reach_all().await.into_iter().map(|open| async move {
            let mut device = open.device();
            let known = timeout(PATIENCE, device.wait_for(Option::is_some)).await;
            let is_ready = matches!(known, Ok(Ok(state)) if matches!(*state, Some(DeviceState::Ready(_))));
            is_ready.then_some(open)
        });
        join_all(ready).await.into_iter().flatten().collect()
    }

    /// Brings every server's copy of the vault up to date. Returns those that could be reached and yet do not say what
    /// this device does now, by id.
    pub async fn sync_all(&self) -> BTreeSet<String> {
        let syncing = self.reach_all().await.into_iter().map(|open| async move {
            let synced = self.shared.vault.sync(&open.session, false).await;
            let id = open.session.server.id.clone();
            (!matches!(synced, Ok(true))).then_some(id)
        });
        join_all(syncing).await.into_iter().flatten().collect()
    }

    /// What this device is called on the person's others.
    pub async fn rename_device(&self, name: String) -> Result<()> {
        let vault = self.shared.vault.clone();
        blocking(move || vault.set_device_name(&name)).await?;
        self.push_vault();
        Ok(())
    }

    /// Makes `secret` the person's authenticator everywhere, with `backup_codes`. Fails when no server took it, and
    /// with none to ask it is kept here for the first that comes.
    pub async fn set_authenticator(&self, secret: Zeroizing<Vec<u8>>, backup_codes: &[String]) -> Result<()> {
        self.enrol(&secret, backup_codes).await?;
        let (identity, vault) = (self.shared.identity.clone(), self.shared.vault.clone());
        blocking(move || {
            identity.set_authenticator(Some(secret.clone()), None, None)?;
            vault.mark_authenticator(Some(&secret))
        })
        .await?;
        self.push_vault();
        Ok(())
    }

    /// Puts `backup_codes` in the place of the ones before, on every server that can be reached. Returns how many
    /// those were.
    pub async fn renew_backup_codes(&self, backup_codes: &[String]) -> Result<usize> {
        let identity = self.shared.identity.current();
        match identity.and_then(|identity| identity.authenticator.clone()) {
            Some(secret) => self.enrol(&secret, backup_codes).await,
            None => Ok(0),
        }
    }

    async fn enrol(&self, secret: &[u8], backup_codes: &[String]) -> Result<usize> {
        let servers = self.reach_all().await;
        let enrolling = servers
            .iter()
            .map(|open| device::enrol(&open.session, secret, backup_codes.to_vec()));
        let (mut enrolled, mut refused) = (0, None);
        for done in join_all(enrolling).await {
            match done {
                Ok(()) => enrolled += 1,
                Err(error) => refused = Some(error),
            }
        }
        match refused {
            Some(error) if enrolled == 0 => Err(error),
            _ => Ok(enrolled),
        }
    }

    /// From here on the recovery words alone are enough to add a device.
    pub async fn remove_authenticator(&self) -> Result<()> {
        for open in self.reach_all().await {
            // One that does not hear of it now does from the vault.
            if let Err(error) = open
                .session
                .api
                .disable_authenticator(DisableAuthenticatorRequest {})
                .await
            {
                log::warn!(
                    "{}: could not turn the authenticator off: {error}",
                    open.session.server.host
                );
            }
        }
        let (identity, vault) = (self.shared.identity.clone(), self.shared.vault.clone());
        blocking(move || {
            identity.set_authenticator(None, None, None)?;
            vault.mark_authenticator(None)
        })
        .await?;
        self.push_vault();
        Ok(())
    }

    /// Makes `recovery` the way back in, now that the person has saved its words. The words before still replace the
    /// identity wherever [`hand_over`](Self::hand_over) has not been.
    pub async fn change_recovery_key(&self, recovery: RecoveryKey) -> Result<Changed> {
        let identity = self.shared.identity.clone();
        let words = Zeroizing::new(recovery.to_words());
        blocking(move || identity.change_recovery_key(&recovery)).await?;
        let unsealed = self.sync_all().await;
        let identity = self.shared.identity.clone();
        // Bringing the vault up to date also brings in what the other devices did.
        let current = blocking(move || identity.words_match(&words)).await?;
        Ok(Changed {
            overtaken: !current,
            unsealed,
        })
    }

    /// Has one server take the current recovery words for the ones that can replace the identity, in the place of
    /// `old_words` where it has others. Returns whose they are now.
    ///
    /// Fails only when the server wants a `code` from the person's authenticator, which this device does not hold, or
    /// refused the one it was given.
    pub async fn hand_over(&self, open: &OpenServer, old_words: Option<&str>, code: Option<&str>) -> Result<Authority> {
        let Some(identity) = self.shared.identity.current() else {
            return Ok(Authority::Unknown);
        };
        let host = &open.session.server.host;
        let mut authority = device::ensure_authority(&open.session, &identity)
            .await
            .unwrap_or_else(|error| {
                log::warn!("{host}: could not read the recovery authority: {error}");
                Authority::Unknown
            });
        let shared = &self.shared;
        let record = |authority| shared.record_words(&open.session.server.id, authority == Authority::Other);
        if let Some(old_words) = old_words
            && authority != Authority::Current
        {
            authority = match device::rotate_authority(&open.session, &identity, old_words, code).await {
                Ok(true) => Authority::Current,
                Ok(false) => Authority::Other,
                Err(SignInError::Api(error)) if authenticator::is_wanted_by(&error.code) => {
                    record(Authority::Other);
                    return Err(error.into());
                }
                Err(error) => {
                    log::warn!("{host}: could not hand the recovery authority over: {error}");
                    Authority::Other
                }
            };
        }
        if authority != Authority::Unknown {
            record(authority);
        }
        Ok(authority)
    }

    /// The person typed their current recovery `words`, and they are right. A device that did not have what makes a
    /// recovery authority has it from now on, and gives one to every server without.
    pub async fn words_checked(&self, words: Zeroizing<String>) -> Result<()> {
        let identity = self.shared.identity.current();
        if identity.is_some_and(|identity| identity.recovery_recipient.is_none()) {
            let keeper = self.shared.identity.clone();
            blocking(move || keeper.keep_recipient(&words)).await?;
            for open in self.reach_ready().await {
                self.hand_over(&open, None, None).await?;
            }
        }
        let preferences = self.shared.preferences.clone();
        blocking(move || recovery_check::record_checked(&preferences).map_err(StoreError::from)).await?;
        Ok(())
    }

    /// The devices that wait to be added without an authenticator code, on every server with a session, the next one
    /// to get in first.
    pub fn waiting_recoveries(&self) -> Vec<Waiting> {
        let mut waiting: Vec<_> = self
            .shared
            .list
            .all()
            .into_iter()
            .filter_map(|server| Some((self.server(&server.id)?.open()?, server)))
            .flat_map(|(open, server)| {
                let recoveries = open.recoveries().borrow().clone();
                recoveries.into_iter().map(move |recovery| Waiting {
                    server: server.clone(),
                    recovery,
                })
            })
            .collect();
        waiting.sort_by_key(|waiting| waiting.recovery.eligible_at.map(|at| (at.seconds, at.nanos)));
        waiting
    }

    /// Those of them that the person has not said are theirs.
    pub fn unknown_recoveries(&self) -> Vec<Waiting> {
        let known = self.shared.preferences.get(&ACKNOWLEDGED).unwrap_or_default();
        let mut waiting = self.waiting_recoveries();
        waiting.retain(|waiting| !known.contains(&waiting.key()));
        waiting
    }

    /// The person said that these are theirs, so they are not asked again.
    pub fn acknowledge(&self, waiting: &[Waiting]) -> io::Result<()> {
        let preferences = &self.shared.preferences;
        let mut known = preferences.get(&ACKNOWLEDGED).unwrap_or_default();
        known.extend(waiting.iter().map(Waiting::key));
        preferences.set(&ACKNOWLEDGED, &known)
    }

    /// The servers by id, for saying which of them something is about.
    pub fn server_names(&self) -> BTreeMap<String, String> {
        let listed = self.shared.list.all().into_iter();
        listed.map(|server| (server.id, server.name)).collect()
    }
}
