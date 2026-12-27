//! This computer's long-term key and the phones that have paired with it.

use crate::crypto::random;
use ed25519_dalek::SigningKey;
use plist::{Dictionary, Value};
use std::collections::BTreeMap;
use std::io;
use std::path::PathBuf;
use std::sync::Mutex;
use std::time::SystemTime;

/// Bounds the file. New pairings fail once it is reached.
const MAX_TRUSTED: usize = 64;

#[derive(Debug, Clone, PartialEq)]
pub struct Phone {
    key: [u8; 32],
    /// What the phone called itself when it last mirrored.
    pub name: String,
    pub last_used: Option<SystemTime>,
}

impl Phone {
    fn from_plist(value: &Value) -> Option<Self> {
        // The first test builds stored only the key.
        if let Some(key) = value.as_data() {
            return Some(Self { key: key.try_into().ok()?, name: String::new(), last_used: None });
        }
        let d = value.as_dictionary()?;
        Some(Self {
            key: d.get("key")?.as_data()?.try_into().ok()?,
            name: d.get("name")?.as_string()?.into(),
            last_used: d.get("lastUsed").and_then(Value::as_date).map(Into::into),
        })
    }

    fn to_plist(&self) -> Value {
        let mut d = Dictionary::new();
        d.insert("key".into(), Value::Data(self.key.to_vec()));
        d.insert("name".into(), self.name.clone().into());
        if let Some(t) = self.last_used {
            d.insert("lastUsed".into(), Value::Date(t.into()));
        }
        d.into()
    }
}

pub struct Identity {
    pub signing: SigningKey,
    /// Random, locally administered. Never the real network hardware address.
    pub device_id: String,
    pub pairing_id: String,
    path: Option<PathBuf>,
    trusted: Mutex<BTreeMap<String, Phone>>,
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
            trusted.insert(id.clone(), Phone::from_plist(key)?);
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
        self.trusted.lock().unwrap().get(id).map(|p| p.key)
    }

    pub fn trust(&self, id: &str, key: [u8; 32]) -> io::Result<()> {
        let mut t = self.trusted.lock().unwrap();
        if t.len() >= MAX_TRUSTED && !t.contains_key(id) {
            return Err(io::Error::other("too many paired devices"));
        }
        t.insert(id.into(), Phone { key, name: String::new(), last_used: None });
        self.save(&t)
    }

    /// Notes the name and time for the list of remembered phones.
    pub fn used(&self, id: &str, name: &str) -> io::Result<()> {
        let mut t = self.trusted.lock().unwrap();
        if let Some(p) = t.get_mut(id) {
            p.name = name.into();
            p.last_used = Some(SystemTime::now());
            self.save(&t)?;
        }
        Ok(())
    }

    /// Remembered phones by identifier, the most recently used first.
    pub fn phones(&self) -> Vec<(String, Phone)> {
        let mut all: Vec<_> = self.trusted.lock().unwrap().iter().map(|(i, p)| (i.clone(), p.clone())).collect();
        all.sort_by_key(|(_, p)| std::cmp::Reverse(p.last_used));
        all
    }

    pub fn forget(&self, id: &str) -> io::Result<()> {
        let mut t = self.trusted.lock().unwrap();
        t.remove(id);
        self.save(&t)
    }

    pub fn forget_all(&self) -> io::Result<()> {
        let mut t = self.trusted.lock().unwrap();
        t.clear();
        self.save(&t)
    }

    fn save(&self, trusted: &BTreeMap<String, Phone>) -> io::Result<()> {
        let Some(path) = &self.path else { return Ok(()) };
        let mut d = Dictionary::new();
        d.insert("key".into(), Value::Data(self.signing.to_bytes().to_vec()));
        d.insert("deviceId".into(), self.device_id.clone().into());
        d.insert("pairingId".into(), self.pairing_id.clone().into());
        let entries: Dictionary = trusted.iter().map(|(k, v)| (k.clone(), v.to_plist())).collect();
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn remembered_phones_survive_a_restart_until_forgotten() {
        let dir = std::env::temp_dir().join(format!("nearglass-{}", u64::from_le_bytes(random())));
        let path = Some(dir.join("identity.plist"));
        let id = Identity::load(path.clone()).unwrap();
        id.trust("old", [1; 32]).unwrap();
        id.trust("new", [2; 32]).unwrap();
        id.used("new", "Phone").unwrap();

        let id = Identity::load(path.clone()).unwrap();
        let phones = id.phones();
        assert_eq!((phones[0].0.as_str(), phones[0].1.name.as_str()), ("new", "Phone"));
        assert!(phones[0].1.last_used.is_some());
        id.forget("new").unwrap();

        let id = Identity::load(path).unwrap();
        assert_eq!((id.trusted_key("new"), id.trusted_key("old")), (None, Some([1; 32])));
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn reads_the_file_of_the_first_test_builds() {
        assert_eq!(Phone::from_plist(&Value::Data(vec![7; 32])).unwrap().key, [7; 32]);
        assert!(Phone::from_plist(&Value::Data(vec![7; 31])).is_none());
    }
}
