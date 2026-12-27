//! Asks the phone for its clock, so frame timestamps can be compared with ours.

use std::net::{SocketAddr, UdpSocket};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

/// Local monotonic time as 32.32 fixed-point seconds. All arithmetic on these wraps.
pub fn now() -> u64 {
    static START: OnceLock<Instant> = OnceLock::new();
    let t = START.get_or_init(Instant::now).elapsed();
    (t.as_secs() << 32) + ((u64::from(t.subsec_nanos()) << 32) / 1_000_000_000)
}

const EPOCH_1900_TO_1970: u64 = 2_208_988_800 << 32;

#[derive(Default)]
pub struct Clock {
    /// (round trip, phone minus local) for recent exchanges.
    samples: Mutex<Vec<(u64, u64)>>,
}

impl Clock {
    fn add(&self, round_trip: u64, offset: u64) {
        let mut s = self.samples.lock().unwrap();
        if s.len() == 8 {
            s.remove(0);
        }
        s.push((round_trip, offset));
    }

    /// Age of a frame stamped `stamp` by the phone. `None` until the clocks are compared, or
    /// when the result is not plausible.
    pub fn age(&self, stamp: u64) -> Option<Duration> {
        // The exchange with the shortest round trip has the least room for error.
        let (_, offset) = *self.samples.lock().unwrap().iter().min_by_key(|s| s.0)?;
        let age = now().wrapping_add(offset).wrapping_sub(stamp);
        // Clock replies may count from 1900 while frames count from 1970, or the reverse.
        [age, age.wrapping_sub(EPOCH_1900_TO_1970), age.wrapping_add(EPOCH_1900_TO_1970)]
            .into_iter()
            .find(|a| *a < 5 << 32)
            .map(|a| Duration::from_secs_f64(a as f64 / (1u64 << 32) as f64))
    }

    pub fn round_trip(&self) -> Option<Duration> {
        let rtt = self.samples.lock().unwrap().iter().map(|s| s.0).min()?;
        Some(Duration::from_secs_f64(rtt as f64 / (1u64 << 32) as f64))
    }
}

pub fn query(sequence: u16, sent: u64) -> [u8; 32] {
    let mut p = [0; 32];
    p[..2].copy_from_slice(&[0x80, 0xd2]);
    p[2..4].copy_from_slice(&sequence.to_be_bytes());
    p[24..].copy_from_slice(&sent.to_be_bytes());
    p
}

/// Phone side of the exchange, for the test sender.
pub fn answer(request: &[u8], phone_now: u64) -> Option<[u8; 32]> {
    let mut p = [0; 32];
    p[..2].copy_from_slice(&[0x80, 0xd3]);
    p[2..4].copy_from_slice(request.get(2..4)?);
    p[8..16].copy_from_slice(request.get(24..32)?);
    p[16..24].copy_from_slice(&phone_now.to_be_bytes());
    p[24..].copy_from_slice(&phone_now.to_be_bytes());
    Some(p)
}

/// Runs until `stop` is set. The socket needs a read timeout.
pub fn run(socket: UdpSocket, phone: SocketAddr, clock: Arc<Clock>, stop: Arc<AtomicBool>) {
    let mut sequence = 0u16;
    while !stop.load(Ordering::Relaxed) {
        sequence = sequence.wrapping_add(1);
        let sent = now();
        if socket.send_to(&query(sequence, sent), phone).is_ok() {
            let mut buf = [0; 64];
            // One read is enough: a late reply fails the check and the next round recovers.
            if let Ok((n, from)) = socket.recv_from(&mut buf) {
                let t3 = now();
                let word = |i: usize| u64::from_be_bytes(buf[i..i + 8].try_into().unwrap());
                if n >= 32 && from.ip() == phone.ip() && word(8) == sent {
                    let (t1, t2) = (word(16), word(24));
                    let round_trip = t3.wrapping_sub(sent).wrapping_sub(t2.wrapping_sub(t1));
                    let half = (t3 - sent) / 2;
                    let phone_mid = t1.wrapping_add(t2.wrapping_sub(t1) / 2);
                    clock.add(round_trip, phone_mid.wrapping_sub(sent.wrapping_add(half)));
                }
            }
        }
        let pause = if sequence < 8 { 200 } else { 3000 };
        for _ in 0..pause / 100 {
            if stop.load(Ordering::Relaxed) {
                return;
            }
            std::thread::sleep(Duration::from_millis(100));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn frame_age_survives_unrelated_clocks_and_epochs() {
        let c = Clock::default();
        assert_eq!(c.age(0), None);
        let offset = 0xdead_beef_0000_0000u64;
        c.add(1 << 24, offset);
        let stamp = now().wrapping_add(offset).wrapping_sub(1 << 31); // half a second old
        for s in [stamp, stamp.wrapping_sub(EPOCH_1900_TO_1970), stamp.wrapping_add(EPOCH_1900_TO_1970)] {
            let age = c.age(s).unwrap().as_secs_f64();
            assert!((0.5..0.6).contains(&age), "{age}");
        }
        assert_eq!(c.age(stamp.wrapping_sub(100 << 32)), None);
    }
}
