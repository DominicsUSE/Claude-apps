//! SRP-6a server side, RFC 5054 3072-bit group with SHA-512, as HomeKit pairing uses it.

use crate::crypto::random;
use num_bigint::BigUint;
use sha2::{Digest, Sha512};
use subtle::ConstantTimeEq;

const USER: &[u8] = b"Pair-Setup";
const LEN: usize = 384;
const N_HEX: &[u8] = b"FFFFFFFFFFFFFFFFC90FDAA22168C234C4C6628B80DC1CD129024E088A67CC74\
020BBEA63B139B22514A08798E3404DDEF9519B3CD3A431B302B0A6DF25F1437\
4FE1356D6D51C245E485B576625E7EC6F44C42E9A637ED6B0BFF5CB6F406B7ED\
EE386BFB5A899FA5AE9F24117C4B1FE649286651ECE45B3DC2007CB8A163BF05\
98DA48361C55D39A69163FA8FD24CF5F83655D23DCA3AD961C62F356208552BB\
9ED529077096966D670C354E4ABC9804F1746C08CA18217C32905E462E36CE3B\
E39E772C180E86039B2783A2EC07A28FB5C55DF06F4C52C9DE2BCBF695581718\
3995497CEA956AE515D2261898FA051015728E5A8AAAC42DAD33170D04507A33\
A85521ABDF1CBA64ECFB850458DBEF0A8AEA71575D060C7DB3970F85A6E1E4C7\
ABF5AE8CDB0933D71E8C94E04A25619DCEE3D2261AD2EE6BF12FFA06D98A0864\
D87602733EC86A64521F2B18177B200CBBE117577A615D6C770988C0BAD946E2\
08E24FA074E5AB3143DB5BFCE0FD108E4B82D120A93AD2CAFFFFFFFFFFFFFFFF";

fn modulus() -> BigUint {
    BigUint::parse_bytes(N_HEX, 16).expect("constant modulus")
}

fn generator() -> BigUint {
    BigUint::from(5u8)
}

fn hash(parts: &[&[u8]]) -> [u8; 64] {
    let mut h = Sha512::new();
    parts.iter().for_each(|p| h.update(p));
    h.finalize().into()
}

fn pad(n: &BigUint) -> Vec<u8> {
    let bytes = n.to_bytes_be();
    let mut out = vec![0; LEN - bytes.len()];
    out.extend(bytes);
    out
}

fn verifier_exponent(salt: &[u8], password: &str) -> BigUint {
    let inner = hash(&[USER, b":", password.as_bytes()]);
    BigUint::from_bytes_be(&hash(&[salt, &inner]))
}

fn proof(salt: &[u8], a_pub: &[u8], b_pub: &[u8], key: &[u8; 64]) -> [u8; 64] {
    let hn = hash(&[&modulus().to_bytes_be()]);
    let hg = hash(&[&generator().to_bytes_be()]);
    let xor: Vec<u8> = hn.iter().zip(hg).map(|(a, b)| a ^ b).collect();
    hash(&[&xor, &hash(&[USER]), salt, a_pub, b_pub, key])
}

pub struct Server {
    pub salt: [u8; 16],
    b: BigUint,
    b_pub: BigUint,
    v: BigUint,
}

pub struct Verified {
    pub key: [u8; 64],
    pub proof: [u8; 64],
}

impl Server {
    pub fn new(password: &str) -> Self {
        let (n, g) = (modulus(), generator());
        let salt = random::<16>();
        let v = g.modpow(&verifier_exponent(&salt, password), &n);
        let k = BigUint::from_bytes_be(&hash(&[&n.to_bytes_be(), &pad(&g)]));
        loop {
            let b = BigUint::from_bytes_be(&random::<32>());
            let b_pub = (&k * &v + g.modpow(&b, &n)) % &n;
            // A full-length B makes the padded and unpadded encodings identical.
            if b_pub.bits() > (LEN as u64 - 1) * 8 {
                return Self { salt, b, b_pub, v };
            }
        }
    }

    pub fn public_key(&self) -> Vec<u8> {
        pad(&self.b_pub)
    }

    /// Checks the sender's proof. Consumes the exchange, so a guess can never be retried.
    pub fn verify(self, a_wire: &[u8], sender_proof: &[u8]) -> Option<Verified> {
        let n = modulus();
        let a = BigUint::from_bytes_be(a_wire);
        if a_wire.len() > LEN || &a % &n == BigUint::ZERO || a >= n {
            return None;
        }
        let u = BigUint::from_bytes_be(&hash(&[&pad(&a), &pad(&self.b_pub)]));
        let s = (&a * self.v.modpow(&u, &n) % &n).modpow(&self.b, &n);
        // Implementations disagree on whether leading zero bytes of S and A are hashed. That
        // matters once in 256 pairings, so accept either form of the same correct value.
        let b_pub = pad(&self.b_pub);
        for s_bytes in [s.to_bytes_be(), pad(&s)] {
            let key = hash(&[&s_bytes]);
            for a_bytes in [a.to_bytes_be(), pad(&a)] {
                let expected = proof(&self.salt, &a_bytes, &b_pub, &key);
                if bool::from(expected.as_slice().ct_eq(sender_proof)) {
                    return Some(Verified { key, proof: hash(&[&a_bytes, &expected, &key]) });
                }
            }
        }
        None
    }
}

/// Sender side, used by the loopback tests and the test sender.
pub mod client {
    use super::*;

    pub struct Client {
        pub public: Vec<u8>,
        pub proof: [u8; 64],
        pub key: [u8; 64],
    }

    pub fn respond(password: &str, salt: &[u8], b_wire: &[u8]) -> Client {
        let (n, g) = (modulus(), generator());
        let a = BigUint::from_bytes_be(&random::<32>());
        let a_pub = g.modpow(&a, &n);
        let b_pub = BigUint::from_bytes_be(b_wire);
        let k = BigUint::from_bytes_be(&hash(&[&n.to_bytes_be(), &pad(&g)]));
        let u = BigUint::from_bytes_be(&hash(&[&pad(&a_pub), &pad(&b_pub)]));
        let x = verifier_exponent(salt, password);
        let kv = k * g.modpow(&x, &n) % &n;
        let s = ((b_pub.clone() + &n - kv) % &n).modpow(&(a + u * x), &n);
        let key = hash(&[&s.to_bytes_be()]);
        let public = a_pub.to_bytes_be();
        let proof = proof(salt, &public, &b_pub.to_bytes_be(), &key);
        Client { public, proof, key }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn right_code_agrees_and_wrong_code_fails() {
        let s = Server::new("1234");
        let c = client::respond("1234", &s.salt.clone(), &s.public_key());
        let v = s.verify(&c.public, &c.proof).expect("proof accepted");
        assert_eq!(v.key, c.key);
        assert_eq!(v.proof, hash(&[&c.public, &c.proof, &c.key]));

        let s = Server::new("1234");
        let c = client::respond("1235", &s.salt.clone(), &s.public_key());
        assert!(s.verify(&c.public, &c.proof).is_none());
    }

    #[test]
    fn degenerate_public_keys_are_rejected() {
        for a in [vec![0; LEN], modulus().to_bytes_be(), vec![], vec![1; LEN + 1]] {
            let s = Server::new("1234");
            assert!(s.verify(&a, &[0; 64]).is_none());
        }
    }
}
