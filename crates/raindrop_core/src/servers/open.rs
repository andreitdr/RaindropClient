//! A server with a session open: the person's place in it, and everything that follows what it pushes.

use std::sync::{Arc, OnceLock};

use raindrop_proto::v1::{
    CancelRecoveryRequest, DeviceRef, GetRecoveryStatusRequest, PendingRecovery, server_event::Event,
};
use tokio::sync::watch;

use super::{
    ServerSession, VaultKeeper, capabilities,
    device::{self, Authority, DeviceState},
    own_devices::OwnDevices,
    shared::Shared,
    username,
};
use crate::{
    error::ApiResult,
    messages::{groups::ChannelGroups, janitor},
    net::{EventStream, Update, Updates},
    tasks::Tasks,
};

/// Lasts as long as its session. A new session makes a new one of these, and what a screen shows is read again.
pub struct OpenServer {
    pub session: Arc<ServerSession>,
    pub events: EventStream,
    device: watch::Sender<Option<DeviceState>>,
    groups: Arc<watch::Sender<Option<Arc<ChannelGroups>>>>,
    recoveries: Arc<watch::Sender<Vec<PendingRecovery>>>,
    pub(super) username: Arc<watch::Sender<String>>,
    pub(super) devices: OnceLock<Arc<watch::Sender<OwnDevices>>>,
    pub(super) vault: Arc<VaultKeeper>,
    pub(super) tasks: Tasks,
}

impl OpenServer {
    pub(super) fn start(shared: Arc<Shared>, session: ServerSession, visible: bool) -> Arc<Self> {
        let session = Arc::new(session);
        let can_hide = session.offers(capabilities::NOTIFICATIONS);
        let open = Self {
            events: EventStream::start(session.api.clone(), visible, can_hide),
            session: session.clone(),
            device: watch::Sender::new(None),
            groups: Arc::default(),
            recoveries: Arc::default(),
            username: Arc::new(watch::Sender::new(session.user.username.clone())),
            devices: OnceLock::new(),
            vault: shared.vault.clone(),
            tasks: Tasks::default(),
        };
        let updates = || open.events.updates(None);
        let setting_up = SettingUp {
            shared,
            session: session.clone(),
            device: open.device.clone(),
            groups: open.groups.clone(),
        };
        open.tasks.spawn(setting_up.run(updates(), updates()));
        open.tasks
            .spawn(follow_recoveries(session.clone(), open.recoveries.clone(), updates()));
        open.tasks
            .spawn(username::follow(session, open.username.clone(), updates()));
        Arc::new(open)
    }

    /// Ends everything that goes on here by itself, for when a new session takes its place while a screen still holds
    /// this one.
    pub(crate) fn stop(&self) {
        self.tasks.stop();
        if let Some(groups) = &*self.groups.borrow() {
            groups.stop();
        }
    }

    /// The channels' encryption groups. `None` until this device is set up, and on a server without encryption.
    pub fn groups(&self) -> watch::Receiver<Option<Arc<ChannelGroups>>> {
        self.groups.subscribe()
    }

    /// Where this device stands with the account's encryption. `None` until the server has said.
    pub fn device(&self) -> watch::Receiver<Option<DeviceState>> {
        self.device.subscribe()
    }

    /// The devices waiting to be added to the account without an authenticator code: somebody who has the recovery
    /// words said that the authenticator is lost.
    pub fn recoveries(&self) -> watch::Receiver<Vec<PendingRecovery>> {
        self.recoveries.subscribe()
    }

    /// Stops all of them, for good.
    pub async fn cancel_recoveries(&self) -> ApiResult<()> {
        self.session.api.cancel_recovery(CancelRecoveryRequest {}).await?;
        self.recoveries.send_replace(Vec::new());
        Ok(())
    }
}

/// What happens by itself as a session opens.
struct SettingUp {
    shared: Arc<Shared>,
    session: Arc<ServerSession>,
    device: watch::Sender<Option<DeviceState>>,
    groups: Arc<watch::Sender<Option<Arc<ChannelGroups>>>>,
}

impl SettingUp {
    /// Agrees with the server that this device is the person's, starts the channels' groups with it, and then does the
    /// housekeeping that nobody waits for.
    async fn run(self, mut updates: Updates, for_groups: Updates) {
        if !self.session.offers(capabilities::DEVICES) {
            return;
        }
        let state = loop {
            match device::confirm(&self.session).await {
                Ok(state) => break state,
                Err(error) => log::warn!("{}: could not confirm this device: {error}", self.session.server.host),
            }
            // Once the server answers again.
            while !matches!(updates.next().await, Some(Update::Resync)) {}
        };
        self.device.send_replace(Some(state.clone()));
        let DeviceState::Ready(device) = state else {
            return;
        };
        let (shared, session) = (&self.shared, &self.session);
        let forgetting = janitor::forget_on_time(
            session.store.clone(),
            shared.settings.clone(),
            shared.preferences.watch(),
        );
        if session.offers(capabilities::DELIVERY) {
            let me = DeviceRef {
                user_id: device.user_id,
                device_id: device.device_id,
            };
            let groups = ChannelGroups::start(session, me, for_groups);
            self.groups.send_replace(Some(groups));
        }
        tokio::join!(forgetting, keep_house(shared, session));
    }
}

async fn keep_house(shared: &Shared, session: &ServerSession) {
    let host = &session.server.host;
    // The vault first: it may say that the authenticator held here was replaced, and enrolling would put it back.
    match shared.vault.sync(session, true).await {
        Ok(_) => {
            if let Some(identity) = shared.identity.current()
                && let Err(error) = device::enrol_authenticator(session, &identity, Vec::new()).await
            {
                log::warn!("{host}: could not enrol the authenticator: {error}");
            }
        }
        Err(error) => log::warn!("{host}: could not sync the vault: {error}"),
    }
    let Some(identity) = shared.identity.current() else {
        return;
    };
    match device::ensure_authority(session, &identity).await {
        Ok(Authority::Unknown) => {}
        Ok(authority) => shared.record_words(&session.server.id, authority == Authority::Other),
        Err(error) => log::warn!("{host}: could not set up the recovery authority: {error}"),
    }
}

async fn follow_recoveries(
    session: Arc<ServerSession>,
    recoveries: Arc<watch::Sender<Vec<PendingRecovery>>>,
    mut updates: Updates,
) {
    loop {
        match updates.next().await {
            Some(Update::Event(event)) => {
                if let Event::RecoveryChanged(changed) = &*event {
                    recoveries.send_replace(changed.recoveries.clone());
                }
            }
            Some(Update::Resync) => match session.api.get_recovery_status(GetRecoveryStatusRequest {}).await {
                Ok(status) => drop(recoveries.send_replace(status.recoveries)),
                Err(error) => log::warn!("{}: could not read the recovery waits: {error}", session.server.host),
            },
            None => return,
        }
    }
}
