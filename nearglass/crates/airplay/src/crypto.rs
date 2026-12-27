use chacha20poly1305::{
    aead::{Aead, AeadInPlace, KeyInit, Payload},
    ChaCha20Poly1305, Key, Nonce, Tag,
};
use hkdf::Hkdf;
use sha2::Sha512;

pub const TAG_LEN: usize = 16;

pub fn random<const N: usize>() -> [u8; N] {
    let mut out = [0; N];
    // The operating system generator failing leaves no safe way to continue.
    getrandom::getrandom(&mut out).expect("system random generator");
    out
}

pub fn hkdf(secret: &[u8], salt: &str, info: &str) -> [u8; 32] {
    let mut out = [0; 32];
    Hkdf::<Sha512>::new(Some(salt.as_bytes()), secret)
        .expand(info.as_bytes(), &mut out)
        .expect("32 bytes is a valid HKDF length");
    out
}

/// Pairing messages use a fixed ASCII nonce such as `PV-Msg02`, once per key.
pub fn seal_named(key: &[u8; 32], nonce: &[u8; 8], plain: &[u8]) -> Vec<u8> {
    ChaCha20Poly1305::new(Key::from_slice(key))
        .encrypt(&nonce12(nonce), Payload { msg: plain, aad: b"" })
        .expect("in-memory encryption")
}

pub fn open_named(key: &[u8; 32], nonce: &[u8; 8], sealed: &[u8]) -> Option<Vec<u8>> {
    ChaCha20Poly1305::new(Key::from_slice(key))
        .decrypt(&nonce12(nonce), Payload { msg: sealed, aad: b"" })
        .ok()
}

fn nonce12(last8: &[u8; 8]) -> Nonce {
    let mut n = [0; 12];
    n[4..].copy_from_slice(last8);
    n.into()
}

/// One direction of a stream whose nonce is a message counter.
pub struct CounterCipher {
    cipher: ChaCha20Poly1305,
    counter: u64,
}

impl CounterCipher {
    pub fn new(key: &[u8; 32]) -> Self {
        Self { cipher: ChaCha20Poly1305::new(Key::from_slice(key)), counter: 0 }
    }

    fn next_nonce(&mut self) -> Nonce {
        let n = nonce12(&self.counter.to_le_bytes());
        self.counter += 1;
        n
    }

    /// Decrypts `data` (ciphertext followed by the tag) in place and returns the plaintext.
    pub fn open<'a>(&mut self, aad: &[u8], data: &'a mut [u8]) -> Option<&'a mut [u8]> {
        let split = data.len().checked_sub(TAG_LEN)?;
        let nonce = self.next_nonce();
        let (text, tag) = data.split_at_mut(split);
        self.cipher.decrypt_in_place_detached(&nonce, aad, text, Tag::from_slice(tag)).ok()?;
        Some(text)
    }

    /// Encrypts `data` in place and returns the tag.
    pub fn seal(&mut self, aad: &[u8], data: &mut [u8]) -> [u8; TAG_LEN] {
        let nonce = self.next_nonce();
        self.cipher
            .encrypt_in_place_detached(&nonce, aad, data)
            .expect("in-memory encryption")
            .into()
    }
}
