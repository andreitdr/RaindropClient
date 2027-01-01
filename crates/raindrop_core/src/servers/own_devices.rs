//! The person's devices, as one server knows them.

use std::{collections::BTreeSet, sync::Arc, time::Duration};

use raindrop_proto::v1::{Device, ListDevicesRequest, RevokeDeviceRequest, server_event::Event};
use tokio::{sync::watch, time::sleep};

use super::{OpenServer, ServerSession, VaultKeeper};
use crate::{
    error::ApiResult,
    net::{Update, Updates},
};

/// How often, and how many times, to look for the name of a device that has just been added. It writes that in the
/// vault itself, a moment after the server announces it.
const LOOK_EVERY: Duration = Duration::from_secs(3);
const LOOKS: usize = 10;

/// `None` until the server has answered.
pub type OwnDevices = Option<ApiResult<Vec<Device>>>;

impl OpenServer {
    /// Read from the first time somebody asks, and kept up to date from then on.
    pub fn devices(&self) -> watch::Receiver<OwnDevices> {
        let devices = self.devices.get_or_init(|| {
            let known = Arc::new(watch::Sender::new(None));
            let updates = self.events.updates(None);
            let following = follow(self.session.clone(), self.vault.clone(), known.clone(), updates);
            self.tasks.spawn(following);
            known
        });
        devices.subscribe()
    }

    /// Signs one of the person's devices out and takes its access to encrypted messages away.
    pub async fn revoke_device(&self, id: &str) -> ApiResult<()> {
        let device_id = id.to_owned();
        self.session
            .api
            .revoke_device(RevokeDeviceRequest { device_id })
            .await?;
        // The event says so too, but only while the stream is up.
        if let Some(known) = self.devices.get() {
            known.send_modify(|known| {
                if let Some(Ok(devices)) = known {
                    devices.retain(|device| device.device_id != id);
                }
            });
        }
        Ok(())
    }
}

async fn follow(
    session: Arc<ServerSession>,
    vault: Arc<VaultKeeper>,
    known: Arc<watch::Sender<OwnDevices>>,
    mut updates: Updates,
) {
    let own = &session.user.user_id;
    loop {
        let user_ids = vec![own.clone()];
        let listed = session.api.list_devices(ListDevicesRequest { user_ids }).await;
        let listed = listed.map(|listed| listed.users.into_iter().flat_map(|user| user.devices).collect());
        known.send_replace(Some(listed));

        let changed = async {
            loop {
                match updates.next().await {
                    Some(Update::Event(event)) => match &*event {
                        Event::DeviceAdded(device) | Event::DeviceRevoked(device) if device.user_id == *own => {
                            return true;
                        }
                        _ => {}
                    },
                    Some(Update::Resync) => return true,
                    None => return false,
                }
            }
        };
        let learning = async {
            learn_names(&session, &vault, &known).await;
            std::future::pending().await
        };
        let goes_on = tokio::select! {
            changed = changed => changed,
            never = learning => never,
        };
        if !goes_on {
            return;
        }
    }
}

/// Reads the vault again while the server lists a device that this one has not heard of.
async fn learn_names(session: &ServerSession, vault: &Arc<VaultKeeper>, known: &watch::Sender<OwnDevices>) {
    let address = session.server.address();
    for _ in 0..LOOKS {
        let named: BTreeSet<_> = {
            let vault = vault.current();
            let devices = vault.active_devices().into_iter();
            devices
                .filter_map(|device| device.device_ids.get(&address).cloned())
                .collect()
        };
        let unknown = match &*known.borrow() {
            Some(Ok(devices)) => devices.iter().any(|device| !named.contains(&device.device_id)),
            _ => false,
        };
        if !unknown {
            return;
        }
        if let Err(error) = vault.sync(session, false).await {
            log::warn!("{}: could not sync the vault: {error}", session.server.host);
        }
        sleep(LOOK_EVERY).await;
    }
}
