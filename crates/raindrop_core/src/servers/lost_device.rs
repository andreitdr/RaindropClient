//! Signing a lost device out of every server and keeping it out, from any device the person still has.
//!
//! Removing it ends its sessions, but it still holds the identity and the authenticator's secret, and with both it could
//! add itself straight back. So the authenticator is replaced as well, and each server's devices are looked at once
//! more afterwards for one that slipped in between. What it still has is the identity itself; taking that away is
//! replacing the identity.

use std::{collections::BTreeSet, io, sync::Arc};

use raindrop_proto::v1::{ListDevicesRequest, RevokeDeviceRequest};
use serde::{Deserialize, Serialize};
use tokio::sync::watch;
use zeroize::Zeroizing;

use super::{ServerSession, VaultKeeper, device, sign_in::SignInError};
use crate::{
    error::{ApiError, ApiResult},
    identity::{IdentityKeeper, authenticator_id, vault::Vault},
    storage::{Key, Preferences, StoreError},
};

const PENDING: Key<Pending> = Key::new("identity.lost_device");

type Result<T> = std::result::Result<T, SignInError>;

/// What is left of cutting off a lost device. Kept until it is done, so that a server which could not be reached is
/// seen to when it next opens, and a person who stopped half way is reminded.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Pending {
    /// The lost device in the vault, or `None` for every device but this one.
    pub install_id: Option<String>,
    /// The authenticator that it knows. Only a different one keeps it out.
    previous_authenticator: String,
    /// The servers, by account id, where it is not yet both removed and locked out by a new authenticator.
    pub servers: BTreeSet<String>,
    /// Whether the person has set up the new authenticator.
    pub has_new_authenticator: bool,
}

/// What became of the account's devices on one server.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Removed {
    pub devices: usize,
    /// Devices left on the account that no device in the vault says are its own. The lost one may be among them, when
    /// it last synced before device ids were kept.
    pub unidentified: usize,
}

pub struct LostDevice {
    preferences: Arc<Preferences>,
    identity: Arc<IdentityKeeper>,
    vault: Arc<VaultKeeper>,
    pending: watch::Sender<Option<Pending>>,
}

impl LostDevice {
    pub fn new(preferences: Arc<Preferences>, identity: Arc<IdentityKeeper>, vault: Arc<VaultKeeper>) -> Self {
        let pending = preferences.get(&PENDING);
        Self {
            preferences,
            identity,
            vault,
            pending: watch::Sender::new(pending),
        }
    }

    pub fn pending(&self) -> Option<Pending> {
        self.pending.borrow().clone()
    }

    pub fn watch(&self) -> watch::Receiver<Option<Pending>> {
        self.pending.subscribe()
    }

    /// The device with this install id, or every one but this, is to be cut off on `servers`.
    pub(crate) fn begin(&self, install_id: Option<String>, servers: BTreeSet<String>) -> io::Result<()> {
        self.save(Some(Pending {
            install_id,
            previous_authenticator: self.vault.current().authenticator_id,
            servers,
            has_new_authenticator: false,
        }))
    }

    pub(crate) fn note_new_authenticator(&self) -> io::Result<()> {
        self.change(|pending| pending.has_new_authenticator = true)
    }

    /// The person has the device with this install id and let it in again, so it is not lost. Finishing would sign it
    /// out once more. Nothing changes when every other device was to go: one of them being here says nothing of the
    /// rest.
    pub fn found(&self, install_id: &str) -> io::Result<()> {
        let is_it = self
            .pending()
            .is_some_and(|pending| pending.install_id.as_deref() == Some(install_id));
        if is_it { self.save(None) } else { Ok(()) }
    }

    /// `server` has the person's new identity, which nothing that the lost device holds gets into, or is off this
    /// device: there is nothing left to do there.
    pub(crate) fn shut_out(&self, server: &str) -> io::Result<()> {
        self.change(|pending| {
            pending.servers.remove(server);
        })
    }

    fn change(&self, change: impl FnOnce(&mut Pending)) -> io::Result<()> {
        let Some(before) = self.pending() else {
            return Ok(());
        };
        let mut after = before.clone();
        change(&mut after);
        if after == before {
            return Ok(());
        }
        self.save(Some(after).filter(|pending| !pending.servers.is_empty()))
    }

    fn save(&self, pending: Option<Pending>) -> io::Result<()> {
        match &pending {
            Some(pending) => self.preferences.set(&PENDING, pending)?,
            None => self.preferences.remove(&PENDING)?,
        }
        self.pending.send_replace(pending);
        Ok(())
    }

    /// The new authenticator's secret. `None` while the person has not set one up, and once another device has replaced
    /// it since: the lost one, not yet cut off somewhere, may have set one of its own there, which the vault then says
    /// is the newer.
    pub fn new_authenticator(&self) -> Option<Zeroizing<Vec<u8>>> {
        let pending = self.pending().filter(|pending| pending.has_new_authenticator)?;
        let secret = self.identity.current()?.authenticator.clone()?;
        (authenticator_id(&secret) != pending.previous_authenticator).then_some(secret)
    }

    /// Signs the device with this install id, or every one but this, out of one server.
    pub(crate) async fn remove_on(&self, session: &ServerSession, install_id: Option<&str>) -> Result<Removed> {
        let (plan, _) = self.plan(session, install_id).await?;
        self.carry_out(session, &plan).await
    }

    /// Enrols the new authenticator on one server where the lost device is still to be locked out, and removes what it
    /// added meanwhile.
    pub(crate) async fn lock_out_on(
        &self,
        session: &ServerSession,
        secret: &[u8],
        backup_codes: Vec<String>,
    ) -> Result<Removed> {
        let install_id = self.pending().and_then(|pending| pending.install_id);
        // Removed first, so that it has no session left to put its own authenticator back with.
        let (plan, before) = self.plan(session, install_id.as_deref()).await?;
        let mut removed = self.carry_out(session, &plan).await?;
        device::enrol(session, secret, backup_codes).await?;
        // Whatever joined in between came in with the old authenticator.
        let own = own_device(session).await?;
        let slipped_in: BTreeSet<_> = listed(session).await?.difference(&before).cloned().collect();
        let slipped_in = slipped_in.into_iter().filter(|id| *id != own).collect();
        revoke(session, &slipped_in).await?;
        removed.devices += slipped_in.len();
        // The person's other devices learn from the vault that the secret they hold is no longer the one.
        self.vault.sync(session, false).await?;
        self.shut_out(&session.server.id).map_err(StoreError::from)?;
        Ok(removed)
    }

    /// Finishes on a server whose session has just opened. What fails stays to be done.
    pub(crate) async fn resume(&self, session: &ServerSession) {
        let is_waiting = |pending: Pending| pending.servers.contains(&session.server.id);
        if !self.pending().is_some_and(is_waiting) {
            return;
        }
        let Some(secret) = self.new_authenticator() else {
            return;
        };
        if let Err(error) = self.lock_out_on(session, &secret, Vec::new()).await {
            log::warn!("{}: the lost device is not cut off yet: {error}", session.server.host);
        }
    }

    async fn plan(&self, session: &ServerSession, install_id: Option<&str>) -> Result<(Plan, BTreeSet<String>)> {
        let own = own_device(session).await?;
        let listed = listed(session).await?;
        let vault = self.vault.current();
        let plan = Plan::new(&vault, install_id, &session.server.address(), &own, &listed);
        Ok((plan, listed))
    }

    async fn carry_out(&self, session: &ServerSession, plan: &Plan) -> Result<Removed> {
        revoke(session, &plan.remove).await?;
        Ok(Removed {
            devices: plan.remove.len(),
            unidentified: plan.unidentified,
        })
    }
}

/// Which of the account's devices on one server to remove, and how many of the rest nobody in the vault accounts for.
///
/// The vault is a guide, not proof: the lost device could write to it too. That is why what it cannot account for is
/// counted and shown rather than passed over, and why removing every other device is always on offer.
#[derive(Debug, PartialEq, Eq)]
struct Plan {
    remove: BTreeSet<String>,
    unidentified: usize,
}

impl Plan {
    fn new(vault: &Vault, lost: Option<&str>, address: &str, own: &str, listed: &BTreeSet<String>) -> Self {
        let others: BTreeSet<_> = listed.iter().filter(|id| *id != own).cloned().collect();
        let Some(lost) = lost else {
            return Self {
                remove: others,
                unidentified: 0,
            };
        };
        let id_of = |install_id: &str| vault.devices.get(install_id)?.device_ids.get(address);
        let remove: BTreeSet<_> = id_of(lost)
            .filter(|id| others.contains(*id))
            .into_iter()
            .cloned()
            .collect();
        let kept = vault
            .active_devices()
            .into_iter()
            .filter(|device| device.install_id != lost);
        let kept: BTreeSet<_> = kept.filter_map(|device| device.device_ids.get(address)).collect();
        let unknown = others.iter().filter(|id| !remove.contains(*id) && !kept.contains(id));
        Self {
            unidentified: unknown.count(),
            remove,
        }
    }
}

async fn own_device(session: &ServerSession) -> Result<String> {
    let device = device::keys(&session.store).await?;
    let missing = || ApiError::new("no_device", "This device is not signed in there.");
    Ok(device.ok_or_else(missing)?.device_id)
}

async fn listed(session: &ServerSession) -> ApiResult<BTreeSet<String>> {
    let user_ids = vec![session.user.user_id.clone()];
    let users = session.api.list_devices(ListDevicesRequest { user_ids }).await?.users;
    let devices = users.into_iter().flat_map(|user| user.devices);
    Ok(devices.map(|device| device.device_id).collect())
}

async fn revoke(session: &ServerSession, ids: &BTreeSet<String>) -> ApiResult<()> {
    for id in ids {
        let request = RevokeDeviceRequest { device_id: id.clone() };
        match session.api.revoke_device(request).await {
            // Gone already, which is what was wanted.
            Err(error) if error.is("device_not_found") => {}
            revoked => drop(revoked?),
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use std::collections::BTreeMap;

    use super::*;
    use crate::identity::vault::VaultDevice;

    const HOME: &str = "home:5001";

    fn device(install_id: &str, id: Option<&str>) -> VaultDevice {
        let ids = id.map(|id| (HOME.to_owned(), id.to_owned()));
        VaultDevice {
            install_id: install_id.into(),
            name: install_id.into(),
            platform: "ios".into(),
            updated_at: 1,
            device_ids: BTreeMap::from_iter(ids),
            removed: false,
        }
    }

    fn ids(ids: &[&str]) -> BTreeSet<String> {
        ids.iter().map(|id| (*id).to_owned()).collect()
    }

    #[test]
    fn the_lost_one_goes_and_what_nobody_accounts_for_is_counted() {
        let vault = Vault::default()
            .with_device(device("this", Some("1")))
            .with_device(device("phone", Some("2")))
            .with_device(device("old", None));
        let plan = |lost, listed: &[&str]| Plan::new(&vault, lost, HOME, "1", &ids(listed));
        let expected = |remove: &[&str], unidentified| Plan {
            remove: ids(remove),
            unidentified,
        };
        assert_eq!(plan(Some("phone"), &["1", "2"]), expected(&["2"], 0));
        assert_eq!(plan(Some("phone"), &["1", "2", "3"]), expected(&["2"], 1));
        assert_eq!(
            plan(Some("phone"), &["1", "3"]),
            expected(&[], 1),
            "it was not signed in there"
        );
        assert_eq!(
            plan(Some("old"), &["1", "2", "3"]),
            expected(&[], 1),
            "it never said which it is"
        );
        assert_eq!(plan(None, &["1", "2", "3"]), expected(&["2", "3"], 0));
        assert_eq!(
            Plan::new(&vault, Some("phone"), "elsewhere:1", "1", &ids(&["1", "2"])),
            expected(&[], 1)
        );
    }
}
