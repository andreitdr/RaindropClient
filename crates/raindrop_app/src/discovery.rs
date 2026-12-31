//! Looking for the person's other devices without the system, for the UIs of systems that have no one way to do it: what
//! Android has is another thing on most of its versions, Linux has it only with a service that may not run, and Windows
//! tells of nothing that is found later.

use std::sync::Arc;

use raindrop_discovery::{Discovery, Heard, Service};

use crate::{HeardServices, NetworkService, PlatformError};

/// This device is there for others to find, and is told of them, until this is let go.
#[cfg_attr(target_os = "android", derive(uniffi::Object))]
pub struct LanDiscovery {
    _running: Discovery,
}

#[cfg_attr(target_os = "android", uniffi::export)]
impl LanDiscovery {
    /// For [`Platform::start_discovery`](crate::Platform::start_discovery), with what that was given.
    #[cfg_attr(target_os = "android", uniffi::constructor)]
    pub fn start(kind: &str, own: NetworkService, heard: Arc<HeardServices>) -> Result<Arc<Self>, PlatformError> {
        let NetworkService {
            name,
            records,
            addresses,
            port,
        } = own;
        let own = Service {
            name,
            records,
            addresses,
            port,
        };
        let tell = move |event| match event {
            Heard::Found(found) => heard.found(NetworkService {
                name: found.name,
                records: found.records,
                addresses: found.addresses,
                port: found.port,
            }),
            Heard::Lost(name) => heard.lost(&name),
        };
        let running = Discovery::start(kind, own, tell).map_err(|reason| PlatformError::Failed { reason })?;
        Ok(Arc::new(Self { _running: running }))
    }
}
