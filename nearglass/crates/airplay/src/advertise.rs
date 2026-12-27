//! Announces the receiver on the local network.

use crate::identity::Identity;
use crate::profile::Profile;
use mdns_sd::{ServiceDaemon, ServiceInfo};
use std::time::Duration;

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
