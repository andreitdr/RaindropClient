//! Finds the person's other devices on the network by speaking multicast DNS itself, so that it does not matter what else
//! a system has for that.

use std::{collections::HashMap, thread};

use mdns_sd::{ServiceDaemon, ServiceEvent, ServiceInfo, instance_name_unescaped};

/// A service on the local network.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Service {
    pub name: String,
    /// Its TXT record.
    pub records: HashMap<String, String>,
    /// Not looked at when it is this computer's own.
    pub addresses: Vec<String>,
    pub port: u16,
}

pub enum Heard {
    Found(Service),
    /// The one with this name.
    Lost(String),
}

/// This computer is there for others to find, and is told of them, until this is dropped.
pub struct Discovery(ServiceDaemon);

impl Discovery {
    /// Announces `own` as a service of the type `kind`, such as `_name._tcp`, and tells `heard` of all there are of that
    /// type, this one included.
    pub fn start(kind: &str, own: Service, heard: impl Fn(Heard) + Send + 'static) -> Result<Self, String> {
        Self::look(kind, own, heard).map_err(|error| error.to_string())
    }

    fn look(kind: &str, own: Service, heard: impl Fn(Heard) + Send + 'static) -> mdns_sd::Result<Self> {
        let kind = format!("{kind}.local.");
        // Not the computer's own name, which says whose it is.
        let host = format!("{}.local.", own.name);
        let own = ServiceInfo::new(&kind, &own.name, &host, "", own.port, own.records)?.enable_addr_auto();
        let this = Self(ServiceDaemon::new()?);
        let events = this.0.browse(&kind)?;
        this.0.register(own)?;
        // It ends with the daemon.
        thread::Builder::new()
            .name("discovery".into())
            .spawn(move || {
                for event in events {
                    match event {
                        ServiceEvent::ServiceResolved(found) => heard(Heard::Found(Service {
                            name: instance_name_unescaped(&found.fullname),
                            addresses: found.addresses.iter().map(ToString::to_string).collect(),
                            port: found.port,
                            records: found.txt_properties.into_property_map_str(),
                        })),
                        ServiceEvent::ServiceRemoved(_, name) => heard(Heard::Lost(instance_name_unescaped(&name))),
                        _ => {}
                    }
                }
            })
            .map_err(|error| mdns_sd::Error::Msg(error.to_string()))?;
        Ok(this)
    }
}

impl Drop for Discovery {
    fn drop(&mut self) {
        // It tells those who found this computer that it goes.
        let _ = self.0.shutdown();
    }
}

#[cfg(test)]
mod tests {
    use std::{
        sync::mpsc,
        time::{Duration, Instant},
    };

    use super::*;

    /// Needs a network that carries multicast, which not every machine that builds this has.
    #[test]
    #[ignore = "it needs a network"]
    fn two_find_each_other_and_hear_when_one_goes() {
        let kind = "_raindrop-test._tcp";
        let service = |name: &str, port| Service {
            name: name.into(),
            records: [("t".to_owned(), format!("tag of {name}"))].into(),
            addresses: Vec::new(),
            port,
        };
        let start = |name: &str, port| {
            let (tell, told) = mpsc::channel();
            let started = Discovery::start(kind, service(name, port), move |heard| drop(tell.send(heard)));
            (started.unwrap(), told)
        };
        let until = |told: &mpsc::Receiver<Heard>, is_it: &dyn Fn(&Heard) -> bool| {
            let deadline = Instant::now() + Duration::from_secs(20);
            while !is_it(&told.recv_timeout(deadline - Instant::now()).unwrap()) {}
        };
        let (_one, hears) = start("one", 5001);
        let (two, also) = start("two", 5002);
        let is = |name: &'static str, port| {
            move |heard: &Heard| {
                matches!(heard, Heard::Found(found) if found.name == name && found.port == port
                    && found.records["t"] == format!("tag of {name}") && !found.addresses.is_empty())
            }
        };
        until(&hears, &is("two", 5002));
        until(&also, &is("one", 5001));
        drop(two);
        until(&hears, &|heard| matches!(heard, Heard::Lost(name) if name == "two"));
    }
}
