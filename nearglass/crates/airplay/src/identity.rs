//! This computer's long-term key and the phones that have paired with it.

use crate::crypto::random;
use ed25519_dalek::SigningKey;
use plist::{Dictionary, Value};
use std::collections::BTreeMap;
use std::io;
use std::path::PathBuf;
use std::sync::Mutex;

/// Bounds the file. The oldest entry is not tracked, so new pairings fail once it is reached.
const MAX_TRUSTED: usize = 64;

pub struct Identity {
    pub signing: SigningKey,
    /// Random, locally administered. Never the real network hardware address.
    pub device_id: String,
    pub pairing_id: String,
    path: Option<PathBuf>,
    trusted: Mutex<BTreeMap<String, [u8; 32]>>,
}

impl Identity {
    /// Loads the identity from `path`, creating it when the file does not exist.
    pub fn load(path: Option<PathBuf>) -> io::Result<Self> {
        if let Some(p) = path.as_ref().filter(|p| p.exists()) {
            let value = Value::from_file(p).map_err(invalid)?;
            return Self::from_plist(&value, path.clone())
                .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "identity file is damaged"));
        }
        let mut mac = random::<6>();
        mac[0] = (mac[0] & 0xfc) | 0x02;
        let u = random::<16>();
        let hex = |r: std::ops::Range<usize>| u[r].iter().map(|b| format!("{b:02x}")).collect::<String>();
        let id = Self {
            signing: SigningKey::from_bytes(&random()),
            device_id: mac.map(|b| format!("{b:02X}")).join(":"),
            pairing_id: format!("{}-{}-{}-{}-{}", hex(0..4), hex(4..6), hex(6..8), hex(8..10), hex(10..16)),
            path,
            trusted: Mutex::default(),
        };
        id.save(&id.trusted.lock().unwrap())?;
        Ok(id)
    }

    fn from_plist(value: &Value, path: Option<PathBuf>) -> Option<Self> {
        let d = value.as_dictionary()?;
        let mut trusted = BTreeMap::new();
        for (id, key) in d.get("trusted")?.as_dictionary()? {
            trusted.insert(id.clone(), key.as_data()?.try_into().ok()?);
        }
        Some(Self {
            signing: SigningKey::from_bytes(d.get("key")?.as_data()?.try_into().ok()?),
            device_id: d.get("deviceId")?.as_string()?.into(),
            pairing_id: d.get("pairingId")?.as_string()?.into(),
            path,
            trusted: Mutex::new(trusted),
        })
    }

    pub fn trusted_key(&self, id: &str) -> Option<[u8; 32]> {
        self.trusted.lock().unwrap().get(id).copied()
    }

    pub fn trust(&self, id: &str, key: [u8; 32]) -> io::Result<()> {
        let mut t = self.trusted.lock().unwrap();
        if t.len() >= MAX_TRUSTED && !t.contains_key(id) {
            return Err(io::Error::other("too many paired devices"));
        }
        t.insert(id.into(), key);
        self.save(&t)
    }

    pub fn forget_all(&self) -> io::Result<()> {
        let mut t = self.trusted.lock().unwrap();
        t.clear();
        self.save(&t)
    }

    pub fn trusted_count(&self) -> usize {
        self.trusted.lock().unwrap().len()
    }

    fn save(&self, trusted: &BTreeMap<String, [u8; 32]>) -> io::Result<()> {
        let Some(path) = &self.path else { return Ok(()) };
        let mut d = Dictionary::new();
        d.insert("key".into(), Value::Data(self.signing.to_bytes().to_vec()));
        d.insert("deviceId".into(), self.device_id.clone().into());
        d.insert("pairingId".into(), self.pairing_id.clone().into());
        let entries: Dictionary =
            trusted.iter().map(|(k, v)| (k.clone(), Value::Data(v.to_vec()))).collect();
        d.insert("trusted".into(), entries.into());
        if let Some(dir) = path.parent() {
            std::fs::create_dir_all(dir)?;
        }
        // Write then rename, so a crash cannot leave a half-written key file.
        let temp = path.with_extension("tmp");
        Value::Dictionary(d).to_file_binary(&temp).map_err(invalid)?;
        std::fs::rename(&temp, path)
    }
}

fn invalid(e: plist::Error) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, e)
}
