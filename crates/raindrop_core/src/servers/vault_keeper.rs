//! Keeps the person's vault, their servers, devices and settings, the same on this device and on every server.
//!
//! Each server holds a copy sealed under the root. Whenever a session opens, this device reads that copy, merges it
//! with its own, takes on any server it had not heard of, and writes the merged vault back if the copy was behind. So
//! a server joined on the phone shows up on the laptop the next time the laptop reaches any server the two share.

use std::{
    collections::{BTreeMap, HashMap},
    sync::Arc,
};

use parking_lot::Mutex;
use raindrop_crypto::{
    DeviceIdentity,
    root::{RecoverySeed, RootSecret},
};
use raindrop_proto::v1::{GetIdentityVaultRequest, PutIdentityVaultRequest};
use serde_json::Value;
use tokio::sync::watch;

use super::{
    KnownServer, ServerList, ServerProfile, device,
    session::ServerSession,
    sign_in::{SignInError, account_id},
};
use crate::{
    identity::{
        ClientIdentity, IdentityKeeper, Secret, authenticator_id,
        vault::{UNKNOWN_TIME, Vault, VaultDevice, VaultServer, VaultSetting, time_after},
    },
    net::Fingerprint,
    storage::{Key, Preferences, ServerSecrets, StoreError, blocking},
    time::now_ms,
};

/// As this device last merged it. What it says of the recovery words is left out: the identity alone holds that.
const VAULT: Key<Value> = Key::new("identity.vault");
const DEVICE_NAME: Key<String> = Key::new("device.name");

/// What a pairing offer has room for, in bytes.
const LONGEST_NAME: usize = 64;

type Result<T> = std::result::Result<T, SignInError>;

/// What this device is, for the person to tell their devices apart by.
#[derive(Clone, Debug)]
pub struct ThisDevice {
    /// `ios`, `android`, `macos`, `windows` or `linux`.
    pub platform: String,
    /// What the machine calls itself.
    pub name: String,
}

pub struct VaultKeeper {
    preferences: Arc<Preferences>,
    secrets: ServerSecrets,
    identity: Arc<IdentityKeeper>,
    list: Arc<ServerList>,
    device: ThisDevice,
    vault: watch::Sender<Vault>,
    /// Which servers' copies are being brought up to date, by the server's id. One at a time each: of two at once the one
    /// that read the vault first may write it last, and what was changed in between would be gone from there.
    syncing: Mutex<HashMap<String, Arc<tokio::sync::Mutex<()>>>>,
}

/// Those of its calls that are not `async` wait for the disk and the keystore, so they are not for a thread that draws.
impl VaultKeeper {
    pub fn open(
        preferences: Arc<Preferences>,
        secrets: ServerSecrets,
        identity: Arc<IdentityKeeper>,
        list: Arc<ServerList>,
        device: ThisDevice,
    ) -> Self {
        let kept = preferences.get(&VAULT).map(|vault| vault.to_string());
        let vault = kept.and_then(|json| Vault::from_bytes(json.as_bytes(), now_ms()));
        Self {
            preferences,
            secrets,
            identity,
            list,
            device,
            vault: watch::Sender::new(vault.unwrap_or_default().with_recovery(None)),
            syncing: Mutex::default(),
        }
    }

    pub fn current(&self) -> Vault {
        self.vault.borrow().clone()
    }

    pub fn watch(&self) -> watch::Receiver<Vault> {
        self.vault.subscribe()
    }

    /// What this device calls itself to the person's others: the name they gave it, or the machine's own.
    pub fn device_name(&self) -> String {
        let mut name = self.preferences.get(&DEVICE_NAME).unwrap_or_else(|| {
            let machine = self.device.name.chars().take(40);
            machine.collect()
        });
        while name.len() > LONGEST_NAME {
            name.pop();
        }
        name
    }

    pub fn set_device_name(&self, name: &str) -> Result<()> {
        let kept = self.preferences.set(&DEVICE_NAME, &name.to_owned());
        kept.map_err(StoreError::from)?;
        self.refresh(None)
    }

    /// The person's other devices, by name.
    pub fn other_devices(&self) -> Result<Vec<VaultDevice>> {
        let own = self.identity.store().install_id()?;
        let vault = self.vault.borrow();
        let others = vault
            .active_devices()
            .into_iter()
            .filter(|device| device.install_id != own);
        Ok(others.cloned().collect())
    }

    /// Brings the vault up to date with what this device knows first-hand, to hand it to a device being paired.
    pub fn up_to_date(&self) -> Result<Vault> {
        self.refresh(None)?;
        Ok(self.current())
    }

    /// Records everything this device knows first-hand: the servers in its list, with the pins it holds for them, and
    /// itself. `confirmed` is a server's `host:port` and this device's id there, when a session has just shown that it
    /// is the account's.
    fn refresh(&self, confirmed: Option<(String, String)>) -> Result<()> {
        let vault = self.current();
        let mut news = Vec::new();
        for server in self.list.all() {
            news.extend(match vault.servers.get(&server.address()) {
                Some(known) => self.completed(known, &server)?,
                None => self.first_hand(&server)?,
            });
        }
        let install_id = self.identity.store().install_id()?;
        let name = self.device_name();
        self.change(|mut vault| {
            for server in news {
                vault = vault.with_server(server);
            }
            let me = vault.devices.get(&install_id);
            let recorded = |(address, id): &(String, String)| {
                // Marked as removed, yet signed in: it was paired again since.
                me.is_some_and(|me| !me.removed && me.device_ids.get(address) == Some(id))
            };
            if me.is_some_and(|me| me.name == name) && confirmed.as_ref().is_none_or(recorded) {
                return vault;
            }
            let mut device_ids = me.map(|me| me.device_ids.clone()).unwrap_or_default();
            let removed = confirmed.is_none() && me.is_some_and(|me| me.removed);
            let updated_at = time_after(me.map_or(0, |me| me.updated_at), now_ms());
            device_ids.extend(confirmed);
            vault.with_device(VaultDevice {
                install_id,
                name,
                platform: self.device.platform.clone(),
                updated_at,
                device_ids,
                removed,
            })
        })
    }

    /// The entry for a listed `server` that the vault has not heard of.
    fn first_hand(&self, server: &ServerProfile) -> Result<Option<VaultServer>> {
        let pins = (
            self.secrets.fingerprint(&server.id)?,
            self.secrets.identity_key(&server.id)?,
        );
        let (Some(fingerprint), Some(identity_key)) = pins else {
            return Ok(None);
        };
        Ok(Some(entry(server, &fingerprint, identity_key, now_ms())))
    }

    /// An older version's entry has no account id. It is given one when it is `server`'s.
    ///
    /// Any other entry stands, even when it names another account at the address, as after a reinstall: two devices
    /// that differ would otherwise send each other a new vault for ever. It keeps whichever the person added last
    /// ([`added_here`](Self::added_here)), and the other simply stays on this device.
    fn completed(&self, known: &VaultServer, server: &ServerProfile) -> Result<Option<VaultServer>> {
        if known.account_id.is_some() || known.removed || !self.is_of(known, &server.id)? {
            return Ok(None);
        }
        Ok(Some(VaultServer {
            updated_at: time_after(known.updated_at, now_ms()),
            account_id: Some(server.id.clone()),
            ..known.clone()
        }))
    }

    /// Whether `known` is for the account `id`. Without one written down, it is the one that follows from the root.
    pub fn is_of(&self, known: &VaultServer, id: &str) -> Result<bool> {
        if let Some(account) = &known.account_id {
            return Ok(account == id);
        }
        let Some(identity) = self.identity.current() else {
            return Ok(false);
        };
        Ok(account_id(&identity.root, &known.identity_key)? == id)
    }

    /// Records that the person added `server` on this device. The entry for that address is always written anew, for
    /// this account and newer than what is there: their word now beats a removal from before, also one that another
    /// device made and sends later, and a reinstalled server's new account replaces the old one.
    ///
    /// Nothing else says that a server was added. What came from another device, or was found here, is never the
    /// person's own act.
    pub fn added_here(&self, server: &ServerProfile, server_key: &[u8]) -> Result<()> {
        let Some(fingerprint) = self.secrets.fingerprint(&server.id)? else {
            return Ok(());
        };
        self.change(|vault| {
            let known = vault.servers.get(&server.address());
            let updated_at = time_after(known.map_or(0, |known| known.updated_at), now_ms());
            vault.with_server(entry(server, &fingerprint, server_key.to_vec(), updated_at))
        })
    }

    /// Records that the person took a server off all their devices. Returns whether it marked anything: not when the
    /// vault names another account at the address, as after a reinstall, since that one is the live server.
    ///
    /// One marked already, and kept on this device until now, is marked anew, which has the devices that kept it ask
    /// again.
    pub fn mark_server_removed(&self, server: &ServerProfile) -> Result<bool> {
        let address = server.address();
        let known = self.vault.borrow().servers.get(&address).cloned();
        let Some(known) = known else {
            return Ok(false);
        };
        if !self.is_of(&known, &server.id)? {
            return Ok(false);
        }
        self.change(|mut vault| {
            if let Some(known) = vault.servers.get_mut(&address) {
                known.updated_at = time_after(known.updated_at, now_ms());
                known.removed = true;
            }
            vault
        })?;
        Ok(true)
    }

    /// Records settings the person just changed, by name.
    pub fn record_settings(&self, values: impl IntoIterator<Item = (String, Value)>) -> Result<()> {
        self.change(|mut vault| {
            for (name, value) in values {
                let earlier = vault.settings().get(&name).map_or(0, |setting| setting.updated_at);
                let updated_at = time_after(earlier, now_ms());
                vault = vault.with_setting(name, VaultSetting { value, updated_at });
            }
            vault
        })
    }

    /// Records settings from before they were carried, which give way to any choice made since.
    pub(super) fn record_unknown(&self, values: Vec<(String, Value)>) -> Result<()> {
        self.change(|vault| {
            let updated_at = UNKNOWN_TIME;
            values.into_iter().fold(vault, |vault, (name, value)| {
                vault.with_setting(name, VaultSetting { value, updated_at })
            })
        })
    }

    /// Records which authenticator the person has now, so that their other devices let go of the one before.
    pub fn mark_authenticator(&self, secret: Option<&[u8]>) -> Result<()> {
        let id = secret.map(authenticator_id).unwrap_or_default();
        self.change(|vault| {
            let updated_at = time_after(vault.authenticator_updated_at, now_ms());
            vault.with_authenticator(id, updated_at)
        })
    }

    /// Every server the person is on as far as this device knows: those of the vault, and those in its list even where
    /// another device removed them, with the pins held here.
    pub fn active_and_listed(&self) -> Result<Vec<VaultServer>> {
        let vault = self.current();
        let mut servers: BTreeMap<_, _> = vault
            .active_servers()
            .map(|server| (server.key(), server.clone()))
            .collect();
        for listed in self.list.all() {
            if let Some(server) = self.first_hand(&listed)? {
                let address = listed.address();
                // As it is there, so that whatever is written with it does not change by itself.
                let updated_at = vault.servers.get(&address).map_or(0, |known| known.updated_at);
                servers.insert(address, VaultServer { updated_at, ..server });
            }
        }
        Ok(servers.into_values().collect())
    }

    /// Whether this device lists a server, or would once it has taken on those in `vault`.
    pub fn has_servers_with(&self, vault: &Vault) -> bool {
        let merged = self.current().merge(vault.clone());
        let is_wanted = |server: &VaultServer| !self.list.is_hidden(&server.key());
        !self.list.all().is_empty() || merged.active_servers().any(is_wanted)
    }

    /// Records that the person took the device with this install id off their accounts, or every device but this one.
    /// `approved_at` says when each was approved to sync, as far as this device knows: the removal is later than that
    /// too, whichever clock it was told by.
    pub fn mark_devices_removed(&self, install_id: Option<&str>, approved_at: &BTreeMap<String, i64>) -> Result<()> {
        let own = self.identity.store().install_id()?;
        self.change(|mut vault| {
            for device in vault.devices.values_mut() {
                let is_meant = install_id.is_none_or(|id| device.install_id == id);
                if !device.removed && device.install_id != own && is_meant {
                    let approved_at = approved_at.get(&device.install_id).copied().unwrap_or(0);
                    device.updated_at = time_after(device.updated_at.max(approved_at), now_ms());
                    device.removed = true;
                }
            }
            vault
        })
    }

    /// Takes on `vault`'s servers for an identity that is not this device's yet, with each account written down: none
    /// follows from the root any more once the identity is replaced. `old_root` is what an account that an older
    /// version did not write down follows from.
    pub(crate) async fn take_for_next(self: &Arc<Self>, vault: Vault, old_root: Option<&Secret>) -> Result<()> {
        let (keeper, old_root) = (self.clone(), old_root.cloned());
        let merged = blocking(move || {
            let mut known = keeper.up_to_date()?.merge(vault).with_recovery(None);
            for server in known.servers.values_mut().filter(|server| server.account_id.is_none()) {
                if let Some(old_root) = &old_root {
                    server.account_id = Some(account_id(old_root, &server.identity_key)?);
                    server.updated_at = time_after(server.updated_at, now_ms());
                }
            }
            keeper.change(|vault| vault.merge(known))?;
            Ok::<_, SignInError>(keeper.current())
        });
        let mut merged = merged.await?;
        // Nothing says which account any other has.
        merged.servers.retain(|_, server| server.account_id.is_some());
        let account = |server: &VaultServer| Ok(server.account_id.clone().unwrap_or_default());
        self.adopt_all(&merged, account, || true).await
    }

    /// Records every server listed here as added here, whatever the vault says of it: once the identity is replaced, a
    /// removal in there may be the thief's, and would keep the server from each device that is paired afterwards.
    pub(crate) fn add_listed_again(&self) -> Result<()> {
        for server in self.list.all() {
            if let Some(identity_key) = self.secrets.identity_key(&server.id)? {
                self.added_here(&server, &identity_key)?;
            }
        }
        Ok(())
    }

    /// Takes on the vault that came with an identity from another device, or was opened with the recovery words.
    pub async fn take(self: &Arc<Self>, vault: Vault) -> Result<()> {
        let Some(identity) = self.identity.current() else {
            return Ok(());
        };
        if let Some(merged) = self.merge(vault, &identity.root, None).await? {
            self.adopt_servers(&merged, &identity.root).await?;
        }
        Ok(())
    }

    /// This device's vault for another of the person's devices that it talks to directly, with the seed of their
    /// recovery words. `None` when the identity is no longer the one with `root`, under which the two met: the seed of
    /// another is not for a device that may be what the identity was replaced because of.
    pub async fn for_device(self: &Arc<Self>, root: &Secret) -> Result<Option<Vec<u8>>> {
        let Some(vault) = self.merge(Vault::default(), root, None).await? else {
            return Ok(None);
        };
        let written = self.person_with(root).map(|person| {
            let time = person.recovery_updated_at_ms;
            let recovery = (time > 0).then(|| (person.recovery_seed.clone(), time));
            vault.with_recovery(recovery).to_bytes().to_vec()
        });
        Ok(written)
    }

    /// Merges the vault that another of the person's devices sent into this one's. Returns whether this device's now
    /// says something that one does not. Nothing more is taken once the identity is not the one with `root` any more,
    /// or `still` says that the two are to stop.
    pub async fn take_from_device(
        self: &Arc<Self>,
        sent: &[u8],
        root: &Secret,
        still: impl Fn() -> bool,
    ) -> Result<bool> {
        let Some(theirs) = Vault::from_bytes(sent, now_ms()).filter(|_| still()) else {
            return Ok(false);
        };
        let Some(merged) = self.merge(theirs, root, None).await?.filter(|_| still()) else {
            return Ok(false);
        };
        self.adopt_servers(&merged, root).await?;
        self.drop_replaced_authenticator(&merged, root).await?;
        Ok(self.for_device(root).await?.is_some_and(|ours| ours != sent))
    }

    /// Merges this device's vault with the copy the session's server holds, and brings both up to date. With
    /// `confirmed` the server has just agreed that this device is the account's.
    ///
    /// Returns whether the server's copy now says what this device's does. It does not where the account still
    /// belongs to the identity this one replaced: its vault stays sealed under that one.
    pub async fn sync(self: &Arc<Self>, session: &ServerSession, confirmed: bool) -> Result<bool> {
        let Some(identity) = self.identity.current() else {
            return Ok(false);
        };
        let root = RootSecret::from_bytes(identity.root.as_slice())?;
        let account = root.account(&session.server_key)?;
        let ours = |device: &DeviceIdentity| device.user_identity_key == account.identity.public_key().as_slice();
        let Some(device) = device::keys(&session.store).await?.filter(ours) else {
            return Ok(false);
        };

        let syncing = self
            .syncing
            .lock()
            .entry(session.server.id.clone())
            .or_default()
            .clone();
        let _turn = syncing.lock().await;
        let stored = session.api.get_identity_vault(GetIdentityVaultRequest {}).await?;
        // One sealed under a root this device does not hold is replaced.
        let opened = |sealed: &Vec<u8>| root.open_vault(&session.server_key, sealed).ok();
        let remote = stored.vault.as_ref().and_then(opened);
        let remote = remote.and_then(|bytes| Vault::from_bytes(&bytes, now_ms()));

        let confirmed = confirmed.then(|| (session.server.address(), device.device_id));
        let merging = self.merge(remote.clone().unwrap_or_default(), &identity.root, confirmed);
        let Some(merged) = merging.await? else {
            return Ok(false);
        };
        self.adopt_servers(&merged, &identity.root).await?;
        self.drop_replaced_authenticator(&merged, &identity.root).await?;

        // Sealed with the words as they are now.
        let Some(latest) = self.person_with(&identity.root) else {
            return Ok(false);
        };
        let seed = RecoverySeed::from_bytes(latest.recovery_seed.as_slice())?;
        let merged = merged.with_recovery(Some((latest.recovery_seed.clone(), latest.recovery_updated_at_ms)));
        let lookup_id = seed.lookup_id(&session.server_key)?;
        let level = remote.is_some_and(|remote| remote.to_json() == merged.to_json());
        if level && stored.lookup_id.as_ref() == Some(&lookup_id) {
            return Ok(true);
        }
        let request = PutIdentityVaultRequest {
            lookup_id,
            sealed_root: seed.seal_root(&session.server_key, &root)?,
            vault: root.seal_vault(&session.server_key, &merged.to_bytes())?,
        };
        session.api.put_identity_vault(request).await?;
        Ok(true)
    }

    /// Merges `theirs` into this device's vault, and the recovery seed it brings into the identity. `None`, with
    /// nothing taken, once the identity is no longer the one with `root` that `theirs` is of.
    async fn merge(
        self: &Arc<Self>,
        theirs: Vault,
        root: &Secret,
        confirmed: Option<(String, String)>,
    ) -> Result<Option<Vault>> {
        let (keeper, root) = (self.clone(), root.clone());
        blocking(move || {
            if let Some((seed, updated_at)) = theirs.recovery() {
                keeper.identity.take_recovery_seed(seed, *updated_at, &root)?;
            }
            if keeper.person_with(&root).is_none() {
                return Ok(None);
            }
            keeper.refresh(confirmed)?;
            keeper.change(|vault| vault.merge(theirs))?;
            Ok(Some(keeper.current()))
        })
        .await
    }

    /// Lists every server in `vault` that this device does not have yet, unless it was taken off this device on
    /// purpose. Each arrives with the pins the person's first device made.
    async fn adopt_servers(&self, vault: &Vault, root: &Secret) -> Result<()> {
        let account = |server: &VaultServer| match &server.account_id {
            Some(id) => Ok(id.clone()),
            None => Ok(account_id(root, &server.identity_key)?),
        };
        self.adopt_all(vault, account, || self.person_with(root).is_some())
            .await
    }

    /// The same, with the `account` each server is for, for as long as `still` says so.
    async fn adopt_all(
        &self,
        vault: &Vault,
        account: impl Fn(&VaultServer) -> Result<String>,
        still: impl Fn() -> bool,
    ) -> Result<()> {
        for server in vault.active_servers() {
            let id = account(server)?;
            // As it is when the server is listed: another device's word, or the person's here, may have come since.
            let wanted = || {
                let now = self.vault.borrow();
                let same = |now: &VaultServer| match &now.account_id {
                    Some(account) => *account == id,
                    None => now.identity_key == server.identity_key,
                };
                still()
                    && now
                        .servers
                        .get(&server.key())
                        .is_some_and(|now| !now.removed && same(now))
            };
            let profile = ServerProfile {
                id: id.clone(),
                host: server.host.clone(),
                port: server.port,
                name: server.name.clone(),
            };
            let known = KnownServer {
                fingerprint: Fingerprint::parse(&server.fingerprint),
                identity_key: server.identity_key.clone(),
                token: None,
            };
            self.list.adopt(profile, known, wanted).await?;
        }
        Ok(())
    }

    /// The authenticator was replaced or removed on another device: the secret held here is no longer the account's,
    /// and using it would only put the old one back.
    async fn drop_replaced_authenticator(&self, merged: &Vault, root: &Secret) -> Result<()> {
        let held = self.person_with(root).and_then(|person| person.authenticator.clone());
        let Some(held) = held else {
            return Ok(());
        };
        if merged.authenticator_updated_at <= 0 || merged.authenticator_id == authenticator_id(&held) {
            return Ok(());
        }
        let (identity, root) = (self.identity.clone(), root.clone());
        Ok(blocking(move || identity.set_authenticator(None, Some(&root), Some(&held))).await?)
    }

    /// The identity as it is now, if it is still the one with `root`.
    fn person_with(&self, root: &Secret) -> Option<Arc<ClientIdentity>> {
        self.identity.current().filter(|person| person.root == *root)
    }

    fn change(&self, change: impl FnOnce(Vault) -> Vault) -> Result<()> {
        let mut saved = Ok(());
        self.vault.send_if_modified(|vault| {
            let changed = change(vault.clone()).with_recovery(None);
            if changed == *vault {
                return false;
            }
            saved = serde_json::from_str(&changed.to_json())
                .map_err(std::io::Error::from)
                .and_then(|json: Value| self.preferences.set(&VAULT, &json));
            *vault = changed;
            true
        });
        Ok(saved.map_err(StoreError::from)?)
    }
}

fn entry(server: &ServerProfile, fingerprint: &Fingerprint, identity_key: Vec<u8>, updated_at: i64) -> VaultServer {
    VaultServer {
        host: server.host.clone(),
        port: server.port,
        name: server.name.clone(),
        fingerprint: fingerprint.as_str().to_owned(),
        identity_key,
        updated_at,
        account_id: Some(server.id.clone()),
        removed: false,
    }
}

#[cfg(test)]
mod tests {
    use std::time::Duration;

    use raindrop_testing::RaindropServer;

    use super::*;
    use crate::{net::Lost, testing::Resident};

    #[tokio::test(flavor = "multi_thread")]
    async fn what_is_changed_while_the_vault_is_on_its_way_gets_there() {
        let Some(server) = RaindropServer::start(&[]) else {
            return;
        };
        let alice = Resident::join(&server, "alice").await;
        let (session, vault) = (&alice.open.session, &alice.app.shared.vault);
        vault.sync(session, true).await.unwrap();

        // As when the app has only just started, and the person is quicker than its housekeeping.
        vault.set_device_name("Before").unwrap();
        session.api.faults.lose("put_identity_vault", Lost::Time);
        let renaming = async {
            tokio::time::sleep(Duration::from_millis(100)).await;
            vault.set_device_name("After").unwrap();
            vault.sync(session, false).await.unwrap();
        };
        let (housekeeping, ()) = tokio::join!(vault.sync(session, true), renaming);
        housekeeping.unwrap();
        assert_eq!(session.api.faults.left(), 0);

        let stored = session
            .api
            .get_identity_vault(GetIdentityVaultRequest {})
            .await
            .unwrap();
        let person = alice.app.shared.identity.current().unwrap();
        let root = RootSecret::from_bytes(person.root.as_slice()).unwrap();
        let there = root.open_vault(&session.server_key, &stored.vault.unwrap()).unwrap();
        let there = Vault::from_bytes(&there, now_ms()).unwrap();
        let names: Vec<_> = there.devices.values().map(|device| device.name.as_str()).collect();
        assert_eq!(names, ["After"]);
    }
}
