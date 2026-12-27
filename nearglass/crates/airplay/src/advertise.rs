//! Announces the receiver on the local network.

use crate::identity::Identity;
use crate::profile::Profile;
use mdns_sd::{ServiceDaemon, ServiceInfo};
use socket2::{Domain, Protocol, Socket, Type};
use std::net::{IpAddr, Ipv4Addr, SocketAddr, UdpSocket};
use std::time::Duration;

const MDNS_PORT: u16 = 5353;
const MDNS_GROUP: Ipv4Addr = Ipv4Addr::new(224, 0, 0, 251);
const SERVICE: &str = "_airplay._tcp.local.";
pub const SOURCE_VERSION: &str = "366.0";
pub const MODEL: &str = "Nearglass1,1";

pub fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

pub fn txt(id: &Identity, profile: &Profile) -> Vec<(&'static str, String)> {
    let f = profile.features;
    vec![
        ("deviceid", id.device_id.clone()),
        ("features", format!("0x{:X},0x{:X}", f & 0xffff_ffff, f >> 32)),
        ("flags", format!("0x{:x}", profile.status_flags())),
        ("manufacturer", "Nearglass".into()),
        ("model", MODEL.into()),
        ("pi", id.pairing_id.clone()),
        ("pk", hex(id.signing.verifying_key().as_bytes())),
        ("protovers", "1.1".into()),
        ("srcvers", SOURCE_VERSION.into()),
        ("acl", "0".into()),
    ]
}

/// Announced while this value is alive.
pub struct Advertisement {
    daemon: ServiceDaemon,
    full_name: String,
}

impl Advertisement {
    pub fn start(name: &str, port: u16, id: &Identity, profile: &Profile) -> Result<Self, mdns_sd::Error> {
        let daemon = ServiceDaemon::new()?;
        // Not the computer's own host name, which Windows already answers for.
        let host = format!("nearglass-{}.local.", id.device_id.replace(':', "").to_lowercase());
        let properties = txt(id, profile);
        // The address list follows network changes by itself.
        let info = ServiceInfo::new(SERVICE, name, &host, "", port, &properties[..])?.enable_addr_auto();
        let full_name = info.get_fullname().to_string();
        daemon.register(info)?;
        Ok(Self { daemon, full_name })
    }
}

impl Drop for Advertisement {
    fn drop(&mut self) {
        // Say goodbye, so the computer leaves the iPhone's list at once.
        if let Ok(done) = self.daemon.unregister(&self.full_name) {
            let _ = done.recv_timeout(Duration::from_millis(500));
        }
        let _ = self.daemon.shutdown();
    }
}

/// Hears other devices look for AirPlay receivers. When an iPhone does not list this computer,
/// that tells a blocked network apart from an iPhone that chose to leave it out.
pub struct Searches {
    socket: UdpSocket,
    own: Vec<IpAddr>,
    pub adapters: usize,
}

impl Searches {
    pub fn listen() -> std::io::Result<Self> {
        let socket = Socket::new(Domain::IPV4, Type::DGRAM, Some(Protocol::UDP))?;
        // Windows and other programs listen on this port too.
        socket.set_reuse_address(true)?;
        #[cfg(unix)]
        socket.set_reuse_port(true)?;
        socket.bind(&SocketAddr::from((Ipv4Addr::UNSPECIFIED, MDNS_PORT)).into())?;
        let socket: UdpSocket = socket.into();
        socket.set_read_timeout(Some(Duration::from_millis(250)))?;
        let own = own_addresses()?;
        let joined = own.iter().filter(|ip| match ip {
            IpAddr::V4(a) if !a.is_loopback() => socket.join_multicast_v4(&MDNS_GROUP, a).is_ok(),
            _ => false,
        });
        let adapters = joined.count();
        Ok(Self { socket, own, adapters })
    }

    pub fn outdated(&self) -> bool {
        own_addresses().is_ok_and(|now| now != self.own)
    }

    /// True when a search from another device arrived. Waits a quarter of a second at most.
    pub fn heard(&self) -> bool {
        let mut buf = [0; 9000];
        match self.socket.recv_from(&mut buf) {
            Ok((n, from)) => !self.own.contains(&from.ip()) && is_airplay_search(&buf[..n]),
            Err(_) => false,
        }
    }
}

fn own_addresses() -> std::io::Result<Vec<IpAddr>> {
    let mut all: Vec<_> = if_addrs::get_if_addrs()?.iter().map(|i| i.ip()).collect();
    all.sort();
    Ok(all)
}

fn is_airplay_search(packet: &[u8]) -> bool {
    // The top bit of the flags is clear in a question. The rest of the name may be compressed.
    packet.len() > 12 && packet[2] & 0x80 == 0 && packet[12..].windows(9).any(|w| w == b"\x08_airplay")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_questions_about_airplay_count() {
        let mut p = vec![0; 12];
        p.extend_from_slice(b"\x08_airplay\x04_tcp\x05local\0\0\x0c\0\x01");
        assert!(is_airplay_search(&p));
        p[2] = 0x84;
        assert!(!is_airplay_search(&p), "an answer is not a search");
        assert!(!is_airplay_search(b"\x08_airplay"), "too short");
        let mut other = vec![0; 12];
        other.extend_from_slice(b"\x04_ipp\x04_tcp\x05local\0\0\x0c\0\x01");
        assert!(!is_airplay_search(&other));
    }
}
