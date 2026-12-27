//! TLV8, the container used by HomeKit pairing. Values over 255 bytes are split into
//! consecutive fragments with the same type.

pub const METHOD: u8 = 0x00;
pub const IDENTIFIER: u8 = 0x01;
pub const SALT: u8 = 0x02;
pub const PUBLIC_KEY: u8 = 0x03;
pub const PROOF: u8 = 0x04;
pub const ENCRYPTED: u8 = 0x05;
pub const STATE: u8 = 0x06;
pub const ERROR: u8 = 0x07;
pub const SIGNATURE: u8 = 0x0a;
pub const FLAGS: u8 = 0x13;

pub const ERR_AUTHENTICATION: u8 = 0x02;
pub const ERR_BACKOFF: u8 = 0x03;
pub const ERR_UNAVAILABLE: u8 = 0x06;

#[derive(Debug, Default, Clone, PartialEq)]
pub struct Tlv(Vec<(u8, Vec<u8>)>);

impl Tlv {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn with(mut self, kind: u8, value: impl Into<Vec<u8>>) -> Self {
        self.0.push((kind, value.into()));
        self
    }

    pub fn get(&self, kind: u8) -> Option<&[u8]> {
        self.0.iter().find(|(k, _)| *k == kind).map(|(_, v)| v.as_slice())
    }

    pub fn byte(&self, kind: u8) -> Option<u8> {
        self.get(kind).and_then(|v| v.first().copied())
    }

    pub fn parse(mut data: &[u8]) -> Option<Self> {
        let mut out: Vec<(u8, Vec<u8>)> = Vec::new();
        let mut previous: Option<(u8, usize)> = None;
        while !data.is_empty() {
            let (&kind, rest) = data.split_first()?;
            let (&len, rest) = rest.split_first()?;
            let len = len as usize;
            if rest.len() < len {
                return None;
            }
            let (value, rest) = rest.split_at(len);
            match (previous, out.last_mut()) {
                (Some((k, 255)), Some(last)) if k == kind => last.1.extend_from_slice(value),
                _ => out.push((kind, value.to_vec())),
            }
            previous = Some((kind, len));
            data = rest;
        }
        Some(Self(out))
    }

    pub fn encode(&self) -> Vec<u8> {
        let mut out = Vec::new();
        for (kind, value) in &self.0 {
            if value.is_empty() {
                out.extend_from_slice(&[*kind, 0]);
            }
            for chunk in value.chunks(255) {
                out.push(*kind);
                out.push(chunk.len() as u8);
                out.extend_from_slice(chunk);
            }
        }
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn long_values_round_trip() {
        for len in [0, 1, 254, 255, 256, 384, 510, 511] {
            let t = Tlv::new().with(STATE, [2]).with(PUBLIC_KEY, vec![7; len]).with(SALT, [1; 16]);
            assert_eq!(Tlv::parse(&t.encode()), Some(t), "length {len}");
        }
    }

    #[test]
    fn truncated_input_is_rejected() {
        assert_eq!(Tlv::parse(&[6]), None);
        assert_eq!(Tlv::parse(&[6, 4, 1]), None);
    }
}
