//! HomeKit-style pair-setup and pair-verify, receiver side.

use crate::crypto::{hkdf, open_named, random, seal_named};
use crate::identity::Identity;
use crate::srp;
use crate::tlv8::{self, Tlv};
use ed25519_dalek::{Signature, Signer, VerifyingKey};
use std::sync::Mutex;
use std::time::{Duration, Instant};
use x25519_dalek::{PublicKey, StaticSecret};

/// Fixed by the protocol for pairing without a code. It proves nothing about the sender, so
/// sessions made with it need approval on the computer.
const TRANSIENT_CODE: &str = "3939";
const FLAG_TRANSIENT: u8 = 0x10;

const CODE_LIFETIME: Duration = Duration::from_secs(120);
const MAX_FAILURES: u32 = 5;
const LOCKOUT: Duration = Duration::from_secs(60);

/// State shared by every connection: the code on screen and the wrong-guess limiter.
#[derive(Default)]
pub struct Shared {
    code: Mutex<Option<(String, Instant)>>,
    failures: Mutex<(u32, Option<Instant>)>,
}

impl Shared {
    /// The code to show. Reused while it is still on screen, because iOS may ask for it on one
    /// connection and use it on another.
    pub fn show_code(&self) -> String {
        let mut slot = self.code.lock().unwrap();
        if let Some((code, since)) = slot.as_ref() {
            if since.elapsed() < CODE_LIFETIME {
                return code.clone();
            }
        }
        // 10 000 divides 2^64 closely enough that the bias is far below one in a trillion.
        let code = format!("{:04}", u64::from_le_bytes(random()) % 10_000);
        *slot = Some((code.clone(), Instant::now()));
        code
    }

    pub fn clear_code(&self) {
        *self.code.lock().unwrap() = None;
    }

    fn locked_out(&self) -> bool {
        let mut f = self.failures.lock().unwrap();
        match f.1 {
            Some(until) if Instant::now() < until => true,
            Some(_) => {
                *f = (0, None);
                false
            }
            None => false,
        }
    }

    fn record(&self, ok: bool) {
        let mut f = self.failures.lock().unwrap();
        if ok {
            *f = (0, None);
        } else {
            f.0 += 1;
            if f.0 >= MAX_FAILURES {
                f.1 = Some(Instant::now() + LOCKOUT);
            }
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Trust {
    /// Paired without a code. The person at the computer has to approve.
    Unproven,
    /// Entered the code, now or in an earlier session.
    Proven,
}

pub enum Step {
    Continue,
    ShowCode(String),
    /// Pair-setup finished and the phone's key is stored. Pair-verify follows.
    Remembered,
    /// The control channel switches to encryption after this reply is sent.
    Established {
        secret: Vec<u8>,
        trust: Trust,
    },
    Failed(String),
}

#[derive(Default)]
enum State {
    #[default]
    Idle,
    SetupSent {
        srp: Box<srp::Server>,
        transient: bool,
    },
    SetupProved {
        key: [u8; 64],
    },
    VerifySent {
        ours: [u8; 32],
        theirs: [u8; 32],
        shared: [u8; 32],
        session: [u8; 32],
    },
}

#[derive(Default)]
pub struct Pairing {
    state: State,
    /// Identifier of the remembered phone that proved itself on this connection.
    pub phone: Option<String>,
}

fn error(state: u8, code: u8, why: impl Into<String>) -> (Tlv, Step) {
    (Tlv::new().with(tlv8::STATE, [state]).with(tlv8::ERROR, [code]), Step::Failed(why.into()))
}

fn message(parts: [&[u8]; 3]) -> Vec<u8> {
    parts.concat()
}

fn signature_ok(key: &[u8; 32], message: &[u8], signature: &[u8]) -> bool {
    let (Ok(key), Ok(sig)) = (VerifyingKey::from_bytes(key), Signature::from_slice(signature)) else {
        return false;
    };
    key.verify_strict(message, &sig).is_ok()
}

impl Pairing {
    pub fn setup(&mut self, body: &[u8], id: &Identity, shared: &Shared, need_code: bool) -> (Tlv, Step) {
        let Some(request) = Tlv::parse(body) else {
            return error(2, tlv8::ERR_UNAVAILABLE, "malformed pairing message");
        };
        match (request.byte(tlv8::STATE), std::mem::take(&mut self.state)) {
            (Some(1), _) => self.setup_start(&request, shared, need_code),
            (Some(3), State::SetupSent { srp, transient }) => self.setup_prove(&request, *srp, transient, shared),
            (Some(5), State::SetupProved { key }) => setup_exchange(&request, &key, id),
            (state, _) => {
                error(state.unwrap_or(1).wrapping_add(1), tlv8::ERR_UNAVAILABLE, "pairing message out of order")
            }
        }
    }

    fn setup_start(&mut self, request: &Tlv, shared: &Shared, need_code: bool) -> (Tlv, Step) {
        if shared.locked_out() {
            return error(2, tlv8::ERR_BACKOFF, "too many wrong codes, try again in a minute");
        }
        let transient = request.byte(tlv8::FLAGS).unwrap_or(0) & FLAG_TRANSIENT != 0;
        if transient && need_code {
            return error(2, tlv8::ERR_AUTHENTICATION, "the phone tried to pair without a code");
        }
        let (code, step) = if transient {
            (TRANSIENT_CODE.to_string(), Step::Continue)
        } else {
            let code = shared.show_code();
            (code.clone(), Step::ShowCode(code))
        };
        let srp = srp::Server::new(&code);
        let reply =
            Tlv::new().with(tlv8::STATE, [2]).with(tlv8::SALT, srp.salt).with(tlv8::PUBLIC_KEY, srp.public_key());
        self.state = State::SetupSent { srp: Box::new(srp), transient };
        (reply, step)
    }

    fn setup_prove(&mut self, request: &Tlv, srp: srp::Server, transient: bool, shared: &Shared) -> (Tlv, Step) {
        // Checked again here so that parallel connections cannot outrun the limiter.
        if shared.locked_out() {
            return error(4, tlv8::ERR_BACKOFF, "too many wrong codes, try again in a minute");
        }
        let (Some(a), Some(proof)) = (request.get(tlv8::PUBLIC_KEY), request.get(tlv8::PROOF)) else {
            return error(4, tlv8::ERR_AUTHENTICATION, "incomplete pairing proof");
        };
        let verified = srp.verify(a, proof);
        if !transient {
            shared.record(verified.is_some());
            shared.clear_code();
        }
        let Some(v) = verified else {
            return error(4, tlv8::ERR_AUTHENTICATION, "the code did not match");
        };
        let reply = Tlv::new().with(tlv8::STATE, [4]).with(tlv8::PROOF, v.proof);
        if transient {
            (reply, Step::Established { secret: v.key.to_vec(), trust: Trust::Unproven })
        } else {
            self.state = State::SetupProved { key: v.key };
            (reply, Step::Continue)
        }
    }

    pub fn verify(&mut self, body: &[u8], id: &Identity) -> (Tlv, Step) {
        let Some(request) = Tlv::parse(body) else {
            return error(2, tlv8::ERR_UNAVAILABLE, "malformed pairing message");
        };
        match (request.byte(tlv8::STATE), std::mem::take(&mut self.state)) {
            (Some(1), _) => self.verify_start(&request, id),
            (Some(3), State::VerifySent { ours, theirs, shared, session }) => {
                let failed = |why: &str| error(4, tlv8::ERR_AUTHENTICATION, why);
                let inner = request
                    .get(tlv8::ENCRYPTED)
                    .and_then(|e| open_named(&session, b"PV-Msg03", e))
                    .and_then(|p| Tlv::parse(&p));
                let Some(inner) = inner else { return failed("pairing check did not decrypt") };
                let (Some(name), Some(sig)) = (inner.get(tlv8::IDENTIFIER), inner.get(tlv8::SIGNATURE)) else {
                    return failed("incomplete pairing check");
                };
                let Some(key) = std::str::from_utf8(name).ok().and_then(|n| id.trusted_key(n)) else {
                    return failed("this phone is not paired with this computer");
                };
                if !signature_ok(&key, &message([&theirs, name, &ours]), sig) {
                    return failed("the phone's signature is wrong");
                }
                self.phone = Some(String::from_utf8_lossy(name).into());
                let step = Step::Established { secret: shared.to_vec(), trust: Trust::Proven };
                (Tlv::new().with(tlv8::STATE, [4]), step)
            }
            (state, _) => {
                error(state.unwrap_or(1).wrapping_add(1), tlv8::ERR_UNAVAILABLE, "pairing message out of order")
            }
        }
    }

    fn verify_start(&mut self, request: &Tlv, id: &Identity) -> (Tlv, Step) {
        let Some(theirs) = request.get(tlv8::PUBLIC_KEY).and_then(|k| <[u8; 32]>::try_from(k).ok()) else {
            return error(2, tlv8::ERR_AUTHENTICATION, "bad key in pairing check");
        };
        let secret = StaticSecret::from(random::<32>());
        let ours = PublicKey::from(&secret).to_bytes();
        let shared = secret.diffie_hellman(&PublicKey::from(theirs));
        if !shared.was_contributory() {
            return error(2, tlv8::ERR_AUTHENTICATION, "bad key in pairing check");
        }
        let shared = shared.to_bytes();
        let session = hkdf(&shared, "Pair-Verify-Encrypt-Salt", "Pair-Verify-Encrypt-Info");
        let name = id.pairing_id.as_bytes();
        let sig = id.signing.sign(&message([&ours, name, &theirs]));
        let inner = Tlv::new().with(tlv8::IDENTIFIER, name).with(tlv8::SIGNATURE, sig.to_bytes()).encode();
        let reply = Tlv::new()
            .with(tlv8::STATE, [2])
            .with(tlv8::PUBLIC_KEY, ours)
            .with(tlv8::ENCRYPTED, seal_named(&session, b"PV-Msg02", &inner));
        self.state = State::VerifySent { ours, theirs, shared, session };
        (reply, Step::Continue)
    }
}

fn setup_exchange(request: &Tlv, key: &[u8; 64], id: &Identity) -> (Tlv, Step) {
    let failed = |why: &str| error(6, tlv8::ERR_AUTHENTICATION, why);
    let session = hkdf(key, "Pair-Setup-Encrypt-Salt", "Pair-Setup-Encrypt-Info");
    let inner =
        request.get(tlv8::ENCRYPTED).and_then(|e| open_named(&session, b"PS-Msg05", e)).and_then(|p| Tlv::parse(&p));
    let Some(inner) = inner else { return failed("key exchange did not decrypt") };
    let (Some(name), Some(phone_key), Some(sig)) = (
        inner.get(tlv8::IDENTIFIER),
        inner.get(tlv8::PUBLIC_KEY).and_then(|k| <[u8; 32]>::try_from(k).ok()),
        inner.get(tlv8::SIGNATURE),
    ) else {
        return failed("incomplete key exchange");
    };
    let phone_x = hkdf(key, "Pair-Setup-Controller-Sign-Salt", "Pair-Setup-Controller-Sign-Info");
    let Ok(name_text) = std::str::from_utf8(name) else { return failed("bad device name") };
    if name_text.len() > 128 || !signature_ok(&phone_key, &message([&phone_x, name, &phone_key]), sig) {
        return failed("the phone's signature is wrong");
    }
    if let Err(e) = id.trust(name_text, phone_key) {
        return error(6, tlv8::ERR_UNAVAILABLE, format!("could not remember the phone: {e}"));
    }

    let our_x = hkdf(key, "Pair-Setup-Accessory-Sign-Salt", "Pair-Setup-Accessory-Sign-Info");
    let our_key = id.signing.verifying_key().to_bytes();
    let our_name = id.pairing_id.as_bytes();
    let sig = id.signing.sign(&message([&our_x, our_name, &our_key]));
    let inner = Tlv::new()
        .with(tlv8::IDENTIFIER, our_name)
        .with(tlv8::PUBLIC_KEY, our_key)
        .with(tlv8::SIGNATURE, sig.to_bytes())
        .encode();
    let reply = Tlv::new().with(tlv8::STATE, [6]).with(tlv8::ENCRYPTED, seal_named(&session, b"PS-Msg06", &inner));
    (reply, Step::Remembered)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn guess(shared: &Shared, id: &Identity, code: &str) -> Option<u8> {
        let mut p = Pairing::default();
        let (m2, _) = p.setup(&Tlv::new().with(tlv8::METHOD, [0]).with(tlv8::STATE, [1]).encode(), id, shared, true);
        let (Some(salt), Some(b)) = (m2.get(tlv8::SALT), m2.get(tlv8::PUBLIC_KEY)) else {
            return m2.byte(tlv8::ERROR);
        };
        let c = srp::client::respond(code, salt, b);
        let m3 = Tlv::new().with(tlv8::STATE, [3]).with(tlv8::PUBLIC_KEY, c.public).with(tlv8::PROOF, c.proof);
        p.setup(&m3.encode(), id, shared, true).0.byte(tlv8::ERROR)
    }

    #[test]
    fn wrong_codes_change_the_code_and_then_lock_out() {
        let (shared, id) = (Shared::default(), Identity::load(None).unwrap());
        for _ in 0..MAX_FAILURES {
            shared.show_code();
            assert_eq!(guess(&shared, &id, "nope"), Some(tlv8::ERR_AUTHENTICATION));
            assert!(shared.code.lock().unwrap().is_none(), "a guessed code must not be reused");
        }
        let right = shared.show_code();
        assert_eq!(guess(&shared, &id, &right), Some(tlv8::ERR_BACKOFF));
    }

    #[test]
    fn codeless_pairing_is_refused_when_a_code_is_required() {
        let (shared, id) = (Shared::default(), Identity::load(None).unwrap());
        let m1 = Tlv::new().with(tlv8::STATE, [1]).with(tlv8::FLAGS, [FLAG_TRANSIENT]).encode();
        let (reply, _) = Pairing::default().setup(&m1, &id, &shared, true);
        assert_eq!(reply.byte(tlv8::ERROR), Some(tlv8::ERR_AUTHENTICATION));
    }

    #[test]
    fn out_of_order_messages_never_establish() {
        let (shared, id) = (Shared::default(), Identity::load(None).unwrap());
        for state in [0, 2, 3, 4, 5, 6, 255] {
            let m = Tlv::new().with(tlv8::STATE, [state]).encode();
            assert!(matches!(Pairing::default().setup(&m, &id, &shared, false).1, Step::Failed(_)));
            assert!(matches!(Pairing::default().verify(&m, &id).1, Step::Failed(_)));
        }
    }
}
