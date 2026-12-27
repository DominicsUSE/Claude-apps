//! A stand-in for an iPhone, used to test the receiver end to end.
//!
//! It proves that both halves agree with each other and that decoding and drawing work. It
//! does not prove that a real iPhone behaves the same way.

use ed25519_dalek::{Signer, SigningKey};
use nearglass_airplay::crypto::{hkdf, open_named, random, seal_named, CounterCipher, TAG_LEN};
use nearglass_airplay::hap::Channel;
use nearglass_airplay::mirror::{self, HEADER_LEN};
use nearglass_airplay::tlv8::{self, Tlv};
use nearglass_airplay::{ntp, srp};
use plist::{Dictionary, Value};
use std::io::{self, Read, Write};
use std::net::{IpAddr, SocketAddr, TcpStream, UdpSocket};
use std::time::{Duration, Instant};
use x25519_dalek::{PublicKey, StaticSecret};

/// Gap between the pretend phone's clock and this computer's, so tests notice mix-ups.
const PHONE_CLOCK_AHEAD: u64 = 12_345 << 32;

pub struct Phone {
    pub id: String,
    pub key: SigningKey,
    receiver_key: Option<[u8; 32]>,
}

impl Default for Phone {
    fn default() -> Self {
        let id = random::<8>().map(|b| format!("{b:02X}")).join("");
        Self { id, key: SigningKey::from_bytes(&random()), receiver_key: None }
    }
}

pub struct Control {
    stream: TcpStream,
    channel: Option<Channel>,
    pub secret: Vec<u8>,
    sequence: u32,
}

#[derive(Debug)]
pub struct Reply {
    pub status: u16,
    pub body: Vec<u8>,
}

fn other(m: impl Into<String>) -> io::Error {
    io::Error::other(m.into())
}

impl Control {
    pub fn connect(to: SocketAddr) -> io::Result<Self> {
        let stream = TcpStream::connect(to)?;
        stream.set_nodelay(true)?;
        stream.set_read_timeout(Some(Duration::from_secs(20)))?;
        Ok(Self::from_stream(stream))
    }

    pub fn from_stream(stream: TcpStream) -> Self {
        Self { stream, channel: None, secret: Vec::new(), sequence: 0 }
    }

    pub fn peer(&self) -> io::Result<IpAddr> {
        Ok(self.stream.peer_addr()?.ip())
    }

    pub fn send(&mut self, method: &str, path: &str, body: &[u8]) -> io::Result<Reply> {
        self.sequence += 1;
        let mut wire = format!(
            "{method} {path} RTSP/1.0\r\nCSeq: {}\r\nContent-Length: {}\r\n\r\n",
            self.sequence,
            body.len()
        )
        .into_bytes();
        wire.extend_from_slice(body);
        match &mut self.channel {
            Some(c) => c.write_all(&mut self.stream, &wire)?,
            None => self.stream.write_all(&wire)?,
        }
        let mut buf = Vec::new();
        loop {
            if let Some(end) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
                let head = String::from_utf8_lossy(&buf[..end]).to_string();
                let status = head.split(' ').nth(1).and_then(|s| s.parse().ok()).ok_or_else(|| other("bad reply"))?;
                let len = head
                    .lines()
                    .find_map(|l| l.strip_prefix("Content-Length: ")?.parse::<usize>().ok())
                    .unwrap_or(0);
                if buf.len() >= end + 4 + len {
                    return Ok(Reply { status, body: buf[end + 4..end + 4 + len].to_vec() });
                }
            }
            match &mut self.channel {
                Some(c) => c.read_frame(&mut self.stream, &mut buf)?,
                None => {
                    let mut chunk = [0; 4096];
                    let n = self.stream.read(&mut chunk)?;
                    if n == 0 {
                        return Err(io::ErrorKind::UnexpectedEof.into());
                    }
                    buf.extend_from_slice(&chunk[..n]);
                }
            }
        }
    }

    pub fn send_plist(&mut self, method: &str, path: &str, body: Dictionary) -> io::Result<(u16, Dictionary)> {
        let mut wire = Vec::new();
        Value::Dictionary(body).to_writer_binary(&mut wire).map_err(io::Error::other)?;
        let reply = self.send(method, path, &wire)?;
        let d = Value::from_reader(io::Cursor::new(&reply.body)).ok().and_then(Value::into_dictionary);
        Ok((reply.status, d.unwrap_or_default()))
    }

    fn pair(&mut self, path: &str, message: Tlv) -> io::Result<Tlv> {
        let reply = self.send("POST", path, &message.encode())?;
        let tlv = Tlv::parse(&reply.body).ok_or_else(|| other("bad pairing reply"))?;
        match tlv.byte(tlv8::ERROR) {
            Some(e) => Err(other(format!("pairing error {e}"))),
            None => Ok(tlv),
        }
    }

    fn prove(&mut self, code: &str, flags: u8) -> io::Result<[u8; 64]> {
        let m1 = Tlv::new().with(tlv8::METHOD, [0]).with(tlv8::STATE, [1]).with(tlv8::FLAGS, [flags]);
        let m2 = self.pair("/pair-setup", m1)?;
        let c = srp::client::respond(code, m2.get(tlv8::SALT).unwrap(), m2.get(tlv8::PUBLIC_KEY).unwrap());
        let m3 = Tlv::new().with(tlv8::STATE, [3]).with(tlv8::PUBLIC_KEY, c.public).with(tlv8::PROOF, c.proof);
        self.pair("/pair-setup", m3)?;
        Ok(c.key)
    }

    fn encrypt(&mut self, secret: &[u8]) {
        self.channel = Some(Channel::control_sender(secret));
        self.secret = secret.to_vec();
    }

    pub fn pair_transient(&mut self) -> io::Result<()> {
        let key = self.prove("3939", 0x10)?;
        self.encrypt(&key);
        Ok(())
    }

    pub fn pair_with_code(&mut self, phone: &mut Phone, code: &str) -> io::Result<()> {
        let key = self.prove(code, 0)?;
        let session = hkdf(&key, "Pair-Setup-Encrypt-Salt", "Pair-Setup-Encrypt-Info");
        let x = hkdf(&key, "Pair-Setup-Controller-Sign-Salt", "Pair-Setup-Controller-Sign-Info");
        let public = phone.key.verifying_key().to_bytes();
        let sig = phone.key.sign(&[&x[..], phone.id.as_bytes(), &public].concat());
        let inner = Tlv::new()
            .with(tlv8::IDENTIFIER, phone.id.as_bytes())
            .with(tlv8::PUBLIC_KEY, public)
            .with(tlv8::SIGNATURE, sig.to_bytes())
            .encode();
        let m5 = Tlv::new().with(tlv8::STATE, [5]).with(tlv8::ENCRYPTED, seal_named(&session, b"PS-Msg05", &inner));
        let m6 = self.pair("/pair-setup", m5)?;
        let inner = open_named(&session, b"PS-Msg06", m6.get(tlv8::ENCRYPTED).unwrap()).ok_or_else(|| other("M6"))?;
        let inner = Tlv::parse(&inner).ok_or_else(|| other("M6"))?;
        phone.receiver_key = inner.get(tlv8::PUBLIC_KEY).and_then(|k| k.try_into().ok());
        Ok(())
    }

    pub fn verify(&mut self, phone: &Phone) -> io::Result<()> {
        let secret = StaticSecret::from(random::<32>());
        let ours = PublicKey::from(&secret).to_bytes();
        let m2 = self.pair("/pair-verify", Tlv::new().with(tlv8::STATE, [1]).with(tlv8::PUBLIC_KEY, ours))?;
        let theirs: [u8; 32] = m2.get(tlv8::PUBLIC_KEY).unwrap().try_into().unwrap();
        let shared = secret.diffie_hellman(&PublicKey::from(theirs)).to_bytes();
        let session = hkdf(&shared, "Pair-Verify-Encrypt-Salt", "Pair-Verify-Encrypt-Info");
        let inner = open_named(&session, b"PV-Msg02", m2.get(tlv8::ENCRYPTED).unwrap()).ok_or_else(|| other("M2"))?;
        let inner = Tlv::parse(&inner).ok_or_else(|| other("M2"))?;
        if let Some(key) = phone.receiver_key {
            let signed = [&theirs[..], inner.get(tlv8::IDENTIFIER).unwrap(), &ours].concat();
            let sig = ed25519_dalek::Signature::from_slice(inner.get(tlv8::SIGNATURE).unwrap()).unwrap();
            let key = ed25519_dalek::VerifyingKey::from_bytes(&key).unwrap();
            key.verify_strict(&signed, &sig).map_err(|_| other("receiver signature"))?;
        }
        let sig = phone.key.sign(&[&ours[..], phone.id.as_bytes(), &theirs].concat());
        let inner = Tlv::new().with(tlv8::IDENTIFIER, phone.id.as_bytes()).with(tlv8::SIGNATURE, sig.to_bytes());
        let sealed = seal_named(&session, b"PV-Msg03", &inner.encode());
        self.pair("/pair-verify", Tlv::new().with(tlv8::STATE, [3]).with(tlv8::ENCRYPTED, sealed))?;
        self.encrypt(&shared);
        Ok(())
    }

    /// Session and video setup. Answers the receiver's clock questions in the background.
    pub fn start_video(&mut self, name: &str) -> io::Result<Video> {
        let clock = UdpSocket::bind(if self.peer()?.is_ipv6() { "[::]:0" } else { "0.0.0.0:0" })?;
        let mut d = Dictionary::new();
        d.insert("name".into(), name.into());
        d.insert("timingProtocol".into(), "NTP".into());
        d.insert("timingPort".into(), u64::from(clock.local_addr()?.port()).into());
        d.insert("isScreenMirroringSession".into(), true.into());
        std::thread::spawn(move || {
            let mut buf = [0; 64];
            while let Ok((n, from)) = clock.recv_from(&mut buf) {
                if let Some(a) = ntp::answer(&buf[..n], phone_now()) {
                    let _ = clock.send_to(&a, from);
                }
            }
        });
        let (status, _) = self.send_plist("SETUP", "rtsp://test/1", d)?;
        if status != 200 {
            return Err(other(format!("session SETUP answered {status}")));
        }
        self.send("RECORD", "rtsp://test/1", &[])?;

        // Above the signed range on purpose: the key uses the unsigned form.
        let id = u64::from_le_bytes(random()) | 1 << 63;
        let mut s = Dictionary::new();
        s.insert("type".into(), 110.into());
        s.insert("streamConnectionID".into(), id.into());
        let mut d = Dictionary::new();
        d.insert("streams".into(), Value::Array(vec![s.into()]));
        let (status, reply) = self.send_plist("SETUP", "rtsp://test/1", d)?;
        let port = (|| reply.get("streams")?.as_array()?.first()?.as_dictionary()?.get("dataPort")?.as_unsigned_integer())();
        let Some(port) = port else { return Err(other(format!("video SETUP answered {status}"))) };
        let stream = TcpStream::connect((self.peer()?, port as u16))?;
        stream.set_nodelay(true)?;
        Ok(Video { stream, cipher: CounterCipher::new(&mirror::video_key(&self.secret, id)) })
    }
}

pub fn phone_now() -> u64 {
    ntp::now().wrapping_add(PHONE_CLOCK_AHEAD)
}

pub struct Video {
    pub stream: TcpStream,
    cipher: CounterCipher,
}

impl Video {
    pub fn header(kind: u8, size: usize, stamp: u64) -> [u8; HEADER_LEN] {
        let mut h = [0; HEADER_LEN];
        h[..4].copy_from_slice(&(size as u32).to_le_bytes());
        h[4] = kind;
        h[8..16].copy_from_slice(&stamp.to_le_bytes());
        h
    }

    pub fn config(&mut self, avcc: &[u8]) -> io::Result<()> {
        self.stream.write_all(&[&Self::header(mirror::KIND_CONFIG, avcc.len(), phone_now())[..], avcc].concat())
    }

    pub fn frame(&mut self, avcc_units: &[u8]) -> io::Result<()> {
        let header = Self::header(mirror::KIND_VIDEO, avcc_units.len() + TAG_LEN, phone_now());
        let mut body = avcc_units.to_vec();
        let tag = self.cipher.seal(&header, &mut body);
        self.stream.write_all(&[&header[..], &body, &tag].concat())
    }
}

/// An H.264 file with access unit delimiters, repackaged the way a phone sends it.
pub struct Clip {
    pub config: Vec<u8>,
    pub frames: Vec<Vec<u8>>,
}

impl Clip {
    pub fn parse(annex_b: &[u8]) -> Self {
        let starts: Vec<usize> = annex_b.windows(3).enumerate().filter(|(_, w)| *w == [0, 0, 1]).map(|(i, _)| i + 3).collect();
        let (mut sps, mut pps) = (Vec::new(), Vec::new());
        let mut frames: Vec<Vec<u8>> = Vec::new();
        for (i, &s) in starts.iter().enumerate() {
            let end = starts.get(i + 1).map_or(annex_b.len(), |n| n - 3);
            let mut nal = &annex_b[s..end];
            while nal.last() == Some(&0) {
                nal = &nal[..nal.len() - 1];
            }
            match nal[0] & 0x1f {
                9 => frames.push(Vec::new()),
                7 => sps = nal.to_vec(),
                8 => pps = nal.to_vec(),
                1 | 5 => {
                    let f = frames.last_mut().expect("clip needs access unit delimiters");
                    f.extend_from_slice(&(nal.len() as u32).to_be_bytes());
                    f.extend_from_slice(nal);
                }
                _ => {}
            }
        }
        let mut config = vec![1, sps[1], sps[2], sps[3], 0xff, 0xe1];
        for (set, count) in [(&sps, None), (&pps, Some(1u8))] {
            config.extend(count);
            config.extend_from_slice(&(set.len() as u16).to_be_bytes());
            config.extend_from_slice(set);
        }
        Self { config, frames }
    }

    pub fn portrait() -> Self {
        Self::parse(include_bytes!("../clips/portrait.h264"))
    }

    pub fn landscape() -> Self {
        Self::parse(include_bytes!("../clips/landscape.h264"))
    }

    pub fn play(&self, video: &mut Video, fps: u32) -> io::Result<()> {
        video.config(&self.config)?;
        let start = Instant::now();
        for (i, frame) in self.frames.iter().enumerate() {
            let due = Duration::from_secs(1) * i as u32 / fps;
            std::thread::sleep(due.saturating_sub(start.elapsed()));
            video.frame(frame)?;
        }
        Ok(())
    }
}
