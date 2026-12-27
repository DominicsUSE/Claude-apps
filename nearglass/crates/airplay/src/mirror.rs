//! The video connection (stream type 110): 128-byte header, then a payload.
//!
//! Frames are decrypted and handed over on the reading thread. There is no queue here: when
//! the consumer is slow the TCP window closes, which tells the phone to send less.

use crate::crypto::{hkdf, CounterCipher, TAG_LEN};
use crate::ntp::Clock;
use crate::{Event, Host};
use std::io::{self, Read};
use std::net::{IpAddr, TcpListener, TcpStream};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering::Relaxed};
use std::sync::Arc;
use std::time::{Duration, Instant};

pub const HEADER_LEN: usize = 128;
const MAX_PAYLOAD: usize = 16 * 1024 * 1024;
const ACCEPT_TIMEOUT: Duration = Duration::from_secs(15);

pub const KIND_VIDEO: u8 = 0;
pub const KIND_CONFIG: u8 = 1;

/// H.264 parameter sets, from the `avcC` record the phone sends.
#[derive(Debug, Clone, PartialEq)]
pub struct AvcConfig {
    /// SPS and PPS with Annex B start codes.
    pub parameter_sets: Vec<u8>,
    pub nal_length_size: usize,
}

impl AvcConfig {
    pub fn parse(data: &[u8]) -> Option<Self> {
        if *data.first()? != 1 {
            return None;
        }
        let nal_length_size = (data.get(4)? & 3) as usize + 1;
        let mut parameter_sets = Vec::new();
        let mut rest = data.get(5..)?;
        for mask in [0x1f, 0xff] {
            let (&count, mut tail) = rest.split_first()?;
            if count & mask == 0 {
                return None;
            }
            for _ in 0..count & mask {
                let len = u16::from_be_bytes(tail.get(..2)?.try_into().ok()?) as usize;
                parameter_sets.extend_from_slice(&[0, 0, 0, 1]);
                parameter_sets.extend_from_slice(tail.get(2..2 + len)?);
                tail = &tail[2 + len..];
            }
            rest = tail;
        }
        Some(Self { parameter_sets, nal_length_size })
    }
}

/// Appends length-prefixed NAL units to `out` as Annex B. Returns whether a keyframe was
/// found, or `None` when the lengths do not add up.
pub fn to_annex_b(mut avcc: &[u8], length_size: usize, out: &mut Vec<u8>) -> Option<bool> {
    let mut keyframe = false;
    while !avcc.is_empty() {
        let len = avcc.get(..length_size)?.iter().fold(0usize, |n, b| n << 8 | *b as usize);
        let nal = avcc.get(length_size..length_size.checked_add(len)?)?;
        keyframe |= nal.first()? & 0x1f == 5;
        out.extend_from_slice(&[0, 0, 0, 1]);
        out.extend_from_slice(nal);
        avcc = &avcc[length_size + len..];
    }
    Some(keyframe)
}

pub struct EncodedFrame<'a> {
    /// One Annex B access unit. Keyframes carry the parameter sets.
    pub data: &'a [u8],
    pub keyframe: bool,
    /// The phone's timestamp, for [`Clock::age`].
    pub stamp: u64,
    /// When the last byte arrived.
    pub received: Instant,
}

/// Created, used and dropped on the thread that receives the stream.
pub trait VideoSink {
    /// A new stream format, sent before the keyframe that uses it.
    fn configure(&mut self, config: &AvcConfig);
    fn frame(&mut self, frame: EncodedFrame<'_>);
}

/// Counters for diagnostics. Written by the network side, read by anyone.
#[derive(Default)]
pub struct StreamStats {
    pub frames: AtomicU64,
    pub bytes: AtomicU64,
    pub keyframes: AtomicU64,
    pub clock: Arc<Clock>,
}

pub fn video_key(secret: &[u8], connection_id: u64) -> [u8; 32] {
    hkdf(secret, &format!("DataStream-Salt{connection_id}"), "DataStream-Output-Encryption-Key")
}

fn accept_from(listener: TcpListener, peer: IpAddr, stop: &AtomicBool) -> io::Result<TcpStream> {
    listener.set_nonblocking(true)?;
    let deadline = Instant::now() + ACCEPT_TIMEOUT;
    while !stop.load(Relaxed) && Instant::now() < deadline {
        match listener.accept() {
            Ok((s, from)) if from.ip().to_canonical() == peer => {
                s.set_nonblocking(false)?;
                return Ok(s);
            }
            Ok(_) => {}
            Err(e) if e.kind() == io::ErrorKind::WouldBlock => std::thread::sleep(Duration::from_millis(5)),
            Err(e) => return Err(e),
        }
    }
    Err(io::Error::new(io::ErrorKind::TimedOut, "the phone never opened the video connection"))
}

/// Receives one video stream until it ends. Returns the reason it ended.
pub fn run(
    listener: TcpListener,
    peer: IpAddr,
    key: [u8; 32],
    stats: Arc<StreamStats>,
    host: Arc<dyn Host>,
    stop: Arc<AtomicBool>,
) -> String {
    let stream = match accept_from(listener, peer, &stop) {
        Ok(s) => s,
        Err(e) => return e.to_string(),
    };
    // A short timeout only so that `stop` is noticed; a still screen sends nothing for a while.
    let _ = stream.set_read_timeout(Some(Duration::from_millis(250)));
    let mut sink = host.open_video(stats.clone());
    match receive(StopRead { stream, stop: &stop }, key, &stats, host.as_ref(), sink.as_mut()) {
        Ok(never) => match never {},
        Err(e) if e.kind() == io::ErrorKind::UnexpectedEof => "the phone stopped the stream".into(),
        Err(e) => e.to_string(),
    }
}

struct StopRead<'a> {
    stream: TcpStream,
    stop: &'a AtomicBool,
}

impl Read for StopRead<'_> {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        loop {
            if self.stop.load(Relaxed) {
                return Err(io::Error::other("stopped"));
            }
            match self.stream.read(buf) {
                Err(e) if matches!(e.kind(), io::ErrorKind::WouldBlock | io::ErrorKind::TimedOut) => {}
                other => return other,
            }
        }
    }
}

pub enum Never {}

pub fn receive(
    mut from: impl Read,
    key: [u8; 32],
    stats: &StreamStats,
    host: &dyn Host,
    sink: &mut dyn VideoSink,
) -> io::Result<Never> {
    let bad = |m: &str| io::Error::new(io::ErrorKind::InvalidData, m.to_string());
    let mut cipher = CounterCipher::new(&key);
    let mut config: Option<AvcConfig> = None;
    let mut waiting_for_keyframe = true;
    let mut started = false;
    let mut payload = Vec::new();
    let mut access_unit = Vec::new();
    let mut header = [0; HEADER_LEN];
    loop {
        from.read_exact(&mut header)?;
        let size = u32::from_le_bytes(header[..4].try_into().unwrap()) as usize;
        if size > MAX_PAYLOAD {
            return Err(bad("video packet is impossibly large"));
        }
        // Grows to the largest frame once and is reused after that.
        payload.resize(size, 0);
        from.read_exact(&mut payload)?;
        let received = Instant::now();
        stats.bytes.fetch_add((HEADER_LEN + size) as u64, Relaxed);
        match header[4] {
            KIND_VIDEO if size > TAG_LEN => {
                let Some(plain) = cipher.open(&header, &mut payload) else {
                    return Err(bad(if started {
                        "a video frame failed authentication"
                    } else {
                        "the first video frame did not decrypt with the pairing key"
                    }));
                };
                if !started {
                    started = true;
                    host.event(Event::VideoStarted);
                }
                let Some(c) = &config else { continue };
                access_unit.clear();
                access_unit.extend_from_slice(&c.parameter_sets);
                let keyframe = to_annex_b(plain, c.nal_length_size, &mut access_unit)
                    .ok_or_else(|| bad("a video frame is malformed"))?;
                if waiting_for_keyframe && !keyframe {
                    continue;
                }
                waiting_for_keyframe = false;
                stats.frames.fetch_add(1, Relaxed);
                stats.keyframes.fetch_add(keyframe as u64, Relaxed);
                let skip = if keyframe { 0 } else { c.parameter_sets.len() };
                sink.frame(EncodedFrame {
                    data: &access_unit[skip..],
                    keyframe,
                    stamp: u64::from_le_bytes(header[8..16].try_into().unwrap()),
                    received,
                });
            }
            KIND_CONFIG if size > 0 => {
                if payload.get(4..8) == Some(b"hvc1") {
                    return Err(bad("the phone chose HEVC, which this build does not decode"));
                }
                let new = AvcConfig::parse(&payload).ok_or_else(|| bad("unreadable video format"))?;
                if config.as_ref() != Some(&new) {
                    sink.configure(&new);
                    waiting_for_keyframe = true;
                    config = Some(new);
                }
            }
            _ => {} // heartbeats and sender reports
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn avcc_config_becomes_annex_b() {
        let c = AvcConfig::parse(&[1, 100, 0, 40, 0xff, 0xe1, 0, 2, 0x67, 9, 1, 0, 1, 0x68]).unwrap();
        assert_eq!(c.nal_length_size, 4);
        assert_eq!(c.parameter_sets, [0, 0, 0, 1, 0x67, 9, 0, 0, 0, 1, 0x68]);
        for cut in 0..14 {
            let full = [1, 100, 0, 40, 0xff, 0xe1, 0, 2, 0x67, 9, 1, 0, 1, 0x68];
            assert_eq!(AvcConfig::parse(&full[..cut]), None, "cut at {cut}");
        }
    }

    #[test]
    fn bad_nal_lengths_do_not_panic() {
        let mut out = Vec::new();
        assert_eq!(to_annex_b(&[0, 0, 0, 1, 0x65], 4, &mut out), Some(true));
        assert_eq!(to_annex_b(&[0, 0, 0, 2, 0x65], 4, &mut out), None);
        assert_eq!(to_annex_b(&[0xff, 0xff, 0xff, 0xff, 0x65], 4, &mut out), None);
        assert_eq!(to_annex_b(&[0, 0, 0, 0], 4, &mut out), None);
        assert_eq!(to_annex_b(&[0, 0], 4, &mut out), None);
    }
}
