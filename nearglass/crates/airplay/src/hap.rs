//! Encrypted control channel: `[u16 LE length][ciphertext][16-byte tag]`, up to 1024 bytes of
//! plaintext per frame, with the length bytes as associated data.

use crate::crypto::{hkdf, CounterCipher, TAG_LEN};
use std::io::{self, Read, Write};

const MAX_WRITE: usize = 1024;

pub struct Channel {
    read: CounterCipher,
    write: CounterCipher,
}

impl Channel {
    /// Receiver side of the control channel. Names are from the sender's point of view.
    pub fn control(secret: &[u8]) -> Self {
        Self {
            read: CounterCipher::new(&hkdf(secret, "Control-Salt", "Control-Write-Encryption-Key")),
            write: CounterCipher::new(&hkdf(secret, "Control-Salt", "Control-Read-Encryption-Key")),
        }
    }

    /// Sender side, for tests.
    pub fn control_sender(secret: &[u8]) -> Self {
        let Self { read, write } = Self::control(secret);
        Self { read: write, write: read }
    }

    pub fn read_frame(&mut self, from: &mut impl Read, out: &mut Vec<u8>) -> io::Result<()> {
        let mut len = [0; 2];
        from.read_exact(&mut len)?;
        let mut frame = vec![0; u16::from_le_bytes(len) as usize + TAG_LEN];
        from.read_exact(&mut frame)?;
        let plain = self
            .read
            .open(&len, &mut frame)
            .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "control frame failed authentication"))?;
        out.extend_from_slice(plain);
        Ok(())
    }

    pub fn write_all(&mut self, to: &mut impl Write, data: &[u8]) -> io::Result<()> {
        let mut wire = Vec::with_capacity(data.len() + 64);
        for chunk in data.chunks(MAX_WRITE) {
            let len = (chunk.len() as u16).to_le_bytes();
            let mut body = chunk.to_vec();
            let tag = self.write.seal(&len, &mut body);
            wire.extend_from_slice(&len);
            wire.extend_from_slice(&body);
            wire.extend_from_slice(&tag);
        }
        to.write_all(&wire)
    }
}
