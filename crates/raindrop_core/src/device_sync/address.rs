//! Addresses on the network this device is on. Sync is only meant between devices in one place, so a connection from
//! anywhere else, such as the internet when this device has a public address, is not one of the person's.

use std::{
    net::{IpAddr, Ipv6Addr, SocketAddr, SocketAddrV6},
    str::FromStr,
    time::{Duration, Instant},
};

use parking_lot::Mutex;

/// How many addresses of one device are kept.
const MOST: usize = 4;
/// How long this device's own are kept: networks change, but not with every connection.
const OWN_FOR: Duration = Duration::from_secs(30);

/// Where a device can be reached. One that is good on a single network interface says which.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct Address {
    pub ip: IpAddr,
    pub interface: u32,
}

impl Address {
    pub fn at(self, port: u16) -> SocketAddr {
        match self.ip {
            IpAddr::V4(_) => (self.ip, port).into(),
            IpAddr::V6(ip) => SocketAddrV6::new(ip, port, 0, self.interface).into(),
        }
    }

    /// Whether it can be dialled: a link-local one only when it is known on which interface.
    fn is_whole(self) -> bool {
        !matches!(self.ip, IpAddr::V6(ip) if ip.is_unicast_link_local()) || self.interface != 0
    }

    /// Those most likely to be on the same network come first: private IPv4 and link-local, as on a home network, then
    /// loopback and unique-local, then anything else.
    fn rank(self) -> u8 {
        match self.ip {
            IpAddr::V4(ip) if ip.is_private() || ip.is_link_local() => 0,
            IpAddr::V6(ip) if ip.is_unicast_link_local() => 0,
            IpAddr::V6(ip) if ip.is_unique_local() => 1,
            ip if ip.is_loopback() => 1,
            _ => 2,
        }
    }
}

/// As systems write it, with `%` and the interface's name or number after a link-local one.
impl FromStr for Address {
    type Err = ();

    fn from_str(text: &str) -> Result<Self, ()> {
        let (ip, interface) = text.split_once('%').unwrap_or((text, ""));
        let number = || {
            let interfaces = if_addrs::get_if_addrs().unwrap_or_default();
            let named = interfaces.into_iter().find(|one| one.name == interface);
            named.and_then(|one| one.index)
        };
        Ok(Self {
            ip: ip.parse().map_err(|_| ())?,
            interface: match interface {
                "" => 0,
                interface => interface.parse().ok().or_else(number).unwrap_or(0),
            },
        })
    }
}

/// Those of `addresses` worth trying, the likeliest first.
pub fn best(addresses: impl IntoIterator<Item = Address>) -> Vec<Address> {
    let mut best: Vec<_> = addresses.into_iter().filter(|address| address.is_whole()).collect();
    best.sort_by_key(|address| address.rank());
    best.truncate(MOST);
    best
}

/// Whether `ip` is on the local network, given this device's `own` addresses. The fixed ranges are: loopback, the
/// private ones and those that are only good on one link. Carrier-grade NAT (100.64.0.0/10) is not: it is shared with
/// strangers. Any other counts only when it shares a network with one of `own`, taken to be of the usual size.
pub fn is_local(ip: IpAddr, own: &[IpAddr]) -> bool {
    // An IPv4 address written as IPv6 is the IPv4 one.
    let ip = ip.to_canonical();
    let is_fixed = match ip {
        IpAddr::V4(ip) => ip.is_loopback() || ip.is_private() || ip.is_link_local(),
        IpAddr::V6(ip) => ip == Ipv6Addr::LOCALHOST || ip.is_unicast_link_local() || ip.is_unique_local(),
    };
    let is_shared = matches!(ip, IpAddr::V4(ip) if ip.octets()[0] == 100 && (64..128).contains(&ip.octets()[1]));
    is_fixed || !is_shared && own.iter().any(|own| is_beside(ip, own.to_canonical()))
}

fn is_beside(ip: IpAddr, own: IpAddr) -> bool {
    match (ip, own) {
        (IpAddr::V4(ip), IpAddr::V4(own)) => ip.octets()[..3] == own.octets()[..3],
        (IpAddr::V6(ip), IpAddr::V6(own)) => ip.segments()[..4] == own.segments()[..4],
        _ => false,
    }
}

/// This device's own, but for those that are only good on one link. None when they cannot be read, and then callers
/// have the fixed ranges alone.
pub fn own() -> Vec<IpAddr> {
    static KEPT: Mutex<Option<(Instant, Vec<IpAddr>)>> = Mutex::new(None);
    let mut kept = KEPT.lock();
    if let Some((read_at, own)) = &*kept
        && read_at.elapsed() < OWN_FOR
    {
        return own.clone();
    }
    match if_addrs::get_if_addrs() {
        Ok(interfaces) => {
            let own = interfaces
                .iter()
                .filter(|one| !one.is_loopback() && !one.is_link_local());
            let own: Vec<_> = own.map(if_addrs::Interface::ip).collect();
            *kept = Some((Instant::now(), own.clone()));
            own
        }
        Err(error) => {
            log::warn!("device sync: could not read this device's addresses: {error}");
            Vec::new()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ip(text: &str) -> IpAddr {
        text.parse().unwrap()
    }

    #[test]
    fn only_the_network_this_device_is_on_is_local() {
        let own = [ip("203.0.113.7"), ip("2001:db8:1:2::7"), ip("100.64.0.7")];
        for local in [
            "127.0.0.1",
            "10.1.2.3",
            "172.16.0.1",
            "172.31.255.1",
            "192.168.0.9",
            "169.254.3.4",
            "::1",
            "fe80::1",
            "fd00::5",
            "::ffff:192.168.0.9",
            "203.0.113.200",
            "2001:db8:1:2:ffff::1",
        ] {
            assert!(is_local(ip(local), &own), "{local}");
        }
        for elsewhere in [
            "172.32.0.1",
            "192.169.0.1",
            "8.8.8.8",
            "203.0.114.7",
            "2001:db8:1:3::7",
            "100.64.0.8",
            "100.127.1.1",
            "::ffff:8.8.8.8",
            "0.0.0.0",
            "fec0::1",
        ] {
            assert!(!is_local(ip(elsewhere), &own), "{elsewhere}");
        }
        assert!(
            !is_local(ip("203.0.113.200"), &[]),
            "without its own, only the fixed ranges are"
        );
    }

    #[test]
    fn the_likeliest_addresses_are_tried_first_and_no_more_than_a_few() {
        let written = [
            "8.8.8.8",
            "fd00::1",
            "fe80::1",
            "fe80::2%7",
            "127.0.0.1",
            "192.168.1.5",
            "10.0.0.5",
            "2001:db8::1",
        ];
        let best = best(written.iter().map(|text| text.parse().unwrap()));
        let shown: Vec<_> = best.iter().map(|address| address.at(80).to_string()).collect();
        assert_eq!(
            shown,
            ["[fe80::2%7]:80", "192.168.1.5:80", "10.0.0.5:80", "[fd00::1]:80"]
        );
        assert!("not one".parse::<Address>().is_err());
    }

    #[test]
    fn an_interface_goes_by_its_name_too() {
        let interfaces = if_addrs::get_if_addrs().unwrap();
        let loopback = interfaces.iter().find(|one| one.is_loopback()).unwrap();
        let written: Address = format!("fe80::1%{}", loopback.name).parse().unwrap();
        assert_eq!(Some(written.interface), loopback.index);
        assert!(own().iter().all(|ip| !ip.is_loopback()));
    }
}
