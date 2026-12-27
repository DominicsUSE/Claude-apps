//! Accepts control connections and runs one mirroring session at a time.

use crate::advertise::{self, Advertisement, Searches};
use crate::hap::Channel;
use crate::identity::Identity;
use crate::mirror::{self, StreamStats};
use crate::net::{self, Closer, Patient};
use crate::ntp;
use crate::pairing::{Pairing, Shared, Step, Trust};
use crate::profile::Profile;
use crate::rtsp::{Request, Response};
use crate::{Event, Host};
use plist::{Dictionary, Value};
use socket2::{Domain, Protocol, Socket, Type};
use std::io::{self, Read, Write};
use std::net::{IpAddr, Ipv6Addr, Shutdown, SocketAddr, TcpListener, TcpStream, UdpSocket};
use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering::Relaxed};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

const PLIST: &str = "application/x-apple-binary-plist";
const TLV: &str = "application/octet-stream";
const PREFERRED_PORT: u16 = 7000;
const MAX_CONNECTIONS: usize = 16;
/// Long enough to read a code off the screen and type it.
const PAIRING_TIME: Duration = Duration::from_secs(150);
/// A mirroring phone sends feedback every two seconds.
const SILENCE_LIMIT: Duration = Duration::from_secs(20);

const STREAM_SCREEN: u64 = 110;
const STREAM_AUDIO: u64 = 96;

pub struct ReceiverConfig {
    pub name: String,
    pub profile: Profile,
    pub identity: Arc<Identity>,
    /// Size offered to the phone, in pixels.
    pub display: (u32, u32),
    pub advertise: bool,
}

struct Active {
    id: u64,
    peer: IpAddr,
    control: Arc<Closer>,
}

struct Core {
    config: ReceiverConfig,
    host: Arc<dyn Host>,
    pairing: Shared,
    active: Mutex<Option<Active>>,
    controls: Mutex<Vec<(u64, Arc<Closer>)>>,
    connections: AtomicUsize,
    next_id: AtomicU64,
    stopping: AtomicBool,
}

/// Listens until dropped.
pub struct Receiver {
    core: Arc<Core>,
    port: u16,
    advertisement: Option<Advertisement>,
    accept: Option<thread::JoinHandle<()>>,
}

fn any(port: u16) -> SocketAddr {
    (Ipv6Addr::UNSPECIFIED, port).into()
}

/// One socket for IPv4 and IPv6, falling back to IPv4 where IPv6 is switched off.
///
/// A taken port is an error and never a reason to fall back: Windows lets an IPv4 socket share
/// the port of a dual one, and phones would then reach whichever program it prefers.
fn bind(kind: Type, protocol: Protocol, port: u16) -> io::Result<Socket> {
    let v4 = Socket::new(Domain::IPV4, kind, Some(protocol))?;
    v4.bind(&SocketAddr::from(([0, 0, 0, 0], port)).into())?;
    let Ok(v6) = Socket::new(Domain::IPV6, kind, Some(protocol)) else { return Ok(v4) };
    if v6.set_only_v6(false).is_err() {
        return Ok(v4);
    }
    drop(v4);
    match v6.bind(&any(port).into()) {
        Ok(()) => Ok(v6),
        Err(e) if e.kind() == io::ErrorKind::AddrNotAvailable => {
            let v4 = Socket::new(Domain::IPV4, kind, Some(protocol))?;
            v4.bind(&SocketAddr::from(([0, 0, 0, 0], port)).into())?;
            Ok(v4)
        }
        Err(e) => Err(e),
    }
}

fn listen(port: u16) -> io::Result<TcpListener> {
    let s = bind(Type::STREAM, Protocol::TCP, port)?;
    s.listen(8)?;
    Ok(s.into())
}

fn udp() -> io::Result<UdpSocket> {
    let s: UdpSocket = bind(Type::DGRAM, Protocol::UDP, 0)?.into();
    s.set_read_timeout(Some(Duration::from_millis(250)))?;
    Ok(s)
}

impl Receiver {
    pub fn start(config: ReceiverConfig, host: Arc<dyn Host>) -> io::Result<Self> {
        let listener = listen(PREFERRED_PORT).or_else(|_| listen(0))?;
        let port = listener.local_addr()?.port();
        let advertisement = config
            .advertise
            .then(|| Advertisement::start(&config.name, port, &config.identity, &config.profile))
            .transpose()
            .map_err(io::Error::other)?;
        let core = Arc::new(Core {
            config,
            host,
            pairing: Shared::default(),
            active: Mutex::default(),
            controls: Mutex::default(),
            connections: AtomicUsize::new(0),
            next_id: AtomicU64::new(1),
            stopping: AtomicBool::new(false),
        });
        if core.config.advertise {
            // Only helps to explain problems, so the receiver works without it.
            let core = core.clone();
            thread::Builder::new().name("searches".into()).spawn(move || hear_searches(&core))?;
        }
        let accept = thread::Builder::new().name("accept".into()).spawn({
            let core = core.clone();
            move || accept_loop(listener, core)
        })?;
        Ok(Self { core, port, advertisement, accept: Some(accept) })
    }

    pub fn port(&self) -> u16 {
        self.port
    }

    /// Ends the current session. The receiver stays available.
    pub fn disconnect(&self) {
        if let Some(a) = self.core.active.lock().unwrap().as_ref() {
            a.control.close("disconnected on this computer");
        }
    }
}

impl Drop for Receiver {
    fn drop(&mut self) {
        self.advertisement = None;
        self.core.stopping.store(true, Relaxed);
        for (_, c) in self.core.controls.lock().unwrap().iter() {
            c.close("the receiver stopped");
        }
        // Wakes the blocking accept call.
        let woken = TcpStream::connect_timeout(&([127, 0, 0, 1], self.port).into(), Duration::from_secs(1));
        // Security software can block even this. Leaving the thread behind beats never quitting.
        if let (Ok(_), Some(t)) = (woken, self.accept.take()) {
            let _ = t.join();
        }
        let deadline = Instant::now() + Duration::from_secs(3);
        while self.core.connections.load(Relaxed) > 0 && Instant::now() < deadline {
            thread::sleep(Duration::from_millis(10));
        }
    }
}

fn hear_searches(core: &Core) {
    while !core.stopping.load(Relaxed) {
        let searches = match Searches::listen() {
            Ok(s) => s,
            Err(e) => return core.host.event(Event::Log(format!("cannot listen for searches: {e}"))),
        };
        core.host.event(Event::Log(format!("listening for searches on {} networks", searches.adapters)));
        let mut checked = Instant::now();
        // Start over when a network appears or goes away.
        while !core.stopping.load(Relaxed) {
            if searches.heard() {
                core.host.event(Event::SearchHeard);
            }
            if checked.elapsed() > Duration::from_secs(10) {
                if searches.outdated() {
                    break;
                }
                checked = Instant::now();
            }
        }
    }
}

fn accept_loop(listener: TcpListener, core: Arc<Core>) {
    for stream in listener.incoming() {
        if core.stopping.load(Relaxed) {
            return;
        }
        let Ok(stream) = stream else {
            // Usually out of handles. Waiting avoids spinning on the same error.
            thread::sleep(Duration::from_millis(100));
            continue;
        };
        if core.connections.load(Relaxed) >= MAX_CONNECTIONS {
            continue; // dropping the stream closes it
        }
        core.connections.fetch_add(1, Relaxed);
        let task = core.clone();
        let spawned = thread::Builder::new().name("control".into()).spawn(move || {
            serve(stream, &task);
            task.connections.fetch_sub(1, Relaxed);
        });
        if spawned.is_err() {
            core.connections.fetch_sub(1, Relaxed);
        }
    }
}

fn serve(stream: TcpStream, core: &Arc<Core>) {
    let Ok(peer) = stream.peer_addr().map(|a| SocketAddr::new(a.ip().to_canonical(), a.port())) else { return };
    if net::prepare(&stream).is_err() {
        return;
    }
    let closer = Arc::new(Closer::default());
    let id = core.next_id.fetch_add(1, Relaxed);
    core.controls.lock().unwrap().push((id, closer.clone()));
    // Dropping the receiver may have closed every connection just before this one was listed.
    if core.stopping.load(Relaxed) {
        closer.close("the receiver stopped");
    }
    let mut connection = Connection {
        core: core.clone(),
        id,
        peer,
        stream,
        closer,
        channel: None,
        trust: Trust::Unproven,
        pairing: Pairing::default(),
        secret: Vec::new(),
        opened: Instant::now(),
        session: None,
    };
    let result = connection.run();
    connection.finish(result);
    core.controls.lock().unwrap().retain(|(i, _)| *i != id);
}

struct Session {
    stop: Arc<Closer>,
    stats: Arc<StreamStats>,
    threads: Vec<thread::JoinHandle<()>>,
    has_video: bool,
}

struct Connection {
    core: Arc<Core>,
    id: u64,
    peer: SocketAddr,
    stream: TcpStream,
    closer: Arc<Closer>,
    channel: Option<Channel>,
    trust: Trust,
    pairing: Pairing,
    secret: Vec<u8>,
    opened: Instant,
    session: Option<Session>,
}

impl Connection {
    fn event(&self, e: Event) {
        self.core.host.event(e);
    }

    fn log(&self, text: impl Into<String>) {
        self.event(Event::Log(text.into()));
    }

    fn run(&mut self) -> io::Result<&'static str> {
        self.event(Event::PeerConnected { peer: self.peer.ip() });
        let mut buf = Vec::new();
        loop {
            let request = match Request::take(&mut buf) {
                Ok(Some(r)) => r,
                Ok(None) => {
                    if !self.fill(&mut buf)? {
                        return Ok("the phone disconnected");
                    }
                    continue;
                }
                Err(e) => return Err(io::Error::new(io::ErrorKind::InvalidData, e)),
            };
            let (response, step) = self.handle(&request);
            self.log(format!("{} {} -> {}", request.method, short_path(&request.path), response.status));
            let wire = response.encode(&request);
            match &mut self.channel {
                Some(c) => c.write_all(&mut self.stream, &wire)?,
                None => self.stream.write_all(&wire)?,
            }
            if let Some(Step::Established { secret, trust }) = step {
                if !buf.is_empty() {
                    return Err(io::Error::new(io::ErrorKind::InvalidData, "unencrypted data after pairing"));
                }
                self.channel = Some(Channel::control(&secret));
                self.secret = secret;
                self.trust = trust;
                self.event(Event::Paired { peer: self.peer.ip(), remembered: trust == Trust::Proven });
            }
            if request.method == "TEARDOWN" && self.session.is_none() {
                return Ok("the phone stopped mirroring");
            }
        }
    }

    /// Reads more input. Returns false at a clean end of the connection.
    fn fill(&mut self, buf: &mut Vec<u8>) -> io::Result<bool> {
        let limit =
            if self.session.is_some() { SILENCE_LIMIT } else { PAIRING_TIME.saturating_sub(self.opened.elapsed()) };
        let mut from = Patient { stream: &self.stream, closer: &self.closer, deadline: Some(Instant::now() + limit) };
        let result = match &mut self.channel {
            Some(c) => c.read_frame(&mut from, buf).map(|()| true),
            None => {
                let mut chunk = [0; 4096];
                from.read(&mut chunk).map(|n| {
                    buf.extend_from_slice(&chunk[..n]);
                    n > 0
                })
            }
        };
        match result {
            Err(e) if e.kind() == io::ErrorKind::UnexpectedEof => Ok(false),
            other => other,
        }
    }

    fn handle(&mut self, r: &Request) -> (Response, Option<Step>) {
        let path = r.path.split('?').next().unwrap_or("");
        match (r.method.as_str(), path) {
            ("GET", "/info") => return (self.info(r), None),
            ("OPTIONS", _) => {
                let mut ok = Response::status(200);
                let public = "SETUP, RECORD, FLUSH, TEARDOWN, OPTIONS, GET_PARAMETER, SET_PARAMETER, POST, GET";
                ok.extra.push(("Public", public.into()));
                return (ok, None);
            }
            // Some senders ask even when no code is needed. Then nothing should pop up.
            ("POST", "/pair-pin-start") if !self.core.config.profile.code => return (Response::status(200), None),
            ("POST", "/pair-pin-start") => {
                let code = self.core.pairing.show_code();
                self.event(Event::ShowCode { code });
                return (Response::status(200), None);
            }
            ("POST", "/pair-setup") if self.channel.is_none() => {
                let core = self.core.clone();
                let c = &core.config;
                let (reply, step) = self.pairing.setup(&r.body, &c.identity, &core.pairing, c.profile.code);
                return self.pairing_reply(reply.encode(), step);
            }
            ("POST", "/pair-verify") if self.channel.is_none() => {
                let core = self.core.clone();
                let (reply, step) = self.pairing.verify(&r.body, &core.config.identity);
                return self.pairing_reply(reply.encode(), step);
            }
            ("POST", "/fp-setup" | "/fp-setup2") => {
                self.event(Event::ProprietaryAuthRequested { peer: self.peer.ip(), what: "FairPlay" });
                return (Response::status(501), None);
            }
            ("POST", "/auth-setup") => {
                self.event(Event::ProprietaryAuthRequested { peer: self.peer.ip(), what: "MFi" });
                return (Response::status(501), None);
            }
            _ => {}
        }
        if self.channel.is_none() {
            return (Response::status(470), None);
        }
        let response = match (r.method.as_str(), path) {
            ("SETUP", _) => self.setup(r),
            ("RECORD", _) => {
                let mut ok = Response::status(200);
                ok.extra.push(("Audio-Latency", "0".into()));
                ok
            }
            ("GET_PARAMETER", _) if r.body.starts_with(b"volume") => {
                Response::body("text/parameters", b"volume: 0.000000\r\n".to_vec())
            }
            ("TEARDOWN", _) => self.teardown(r),
            ("GET_PARAMETER" | "SET_PARAMETER" | "SETPEERS" | "SETPEERSX" | "FLUSH" | "SETRATEANCHORTIME", _)
            | ("POST", "/feedback" | "/command" | "/audioMode") => Response::status(200),
            _ => Response::status(404),
        };
        (response, None)
    }

    fn pairing_reply(&mut self, body: Vec<u8>, step: Step) -> (Response, Option<Step>) {
        match &step {
            Step::ShowCode(code) => self.event(Event::ShowCode { code: code.clone() }),
            Step::Remembered => self.event(Event::HideCode),
            Step::Failed(why) => {
                self.event(Event::HideCode);
                self.event(Event::PairingFailed { peer: self.peer.ip(), reason: why.clone() });
            }
            Step::Continue | Step::Established { .. } => {}
        }
        (Response::body(TLV, body), Some(step))
    }

    fn info(&self, r: &Request) -> Response {
        let c = &self.core.config;
        let id = &c.identity;
        let wants_txt = Value::from_reader(io::Cursor::new(&r.body))
            .ok()
            .and_then(|v| v.as_dictionary()?.get("qualifier")?.as_array().cloned())
            .is_some_and(|q| q.iter().any(|v| v.as_string() == Some("txtAirPlay")));
        let mut d = Dictionary::new();
        if wants_txt {
            let mut txt = Vec::new();
            for (k, v) in advertise::txt(id, &c.profile) {
                let entry = format!("{k}={v}");
                txt.push(entry.len() as u8);
                txt.extend_from_slice(entry.as_bytes());
            }
            d.insert("txtAirPlay".into(), Value::Data(txt));
        }
        let (width, height) = c.display;
        let mut display = Dictionary::new();
        for (k, v) in [("width", width), ("height", height), ("widthPixels", width), ("heightPixels", height)] {
            display.insert(k.into(), v.into());
        }
        display.insert("widthPhysical".into(), 0.into());
        display.insert("heightPhysical".into(), 0.into());
        display.insert("uuid".into(), id.pairing_id.clone().into());
        display.insert("refreshRate".into(), Value::Real(1.0 / 60.0));
        display.insert("maxFPS".into(), 60.into());
        display.insert("overscanned".into(), false.into());
        // Bit 1: touch is not supported, but the size may change while running.
        display.insert("features".into(), 2.into());

        d.insert("deviceID".into(), id.device_id.clone().into());
        d.insert("macAddress".into(), id.device_id.clone().into());
        d.insert("features".into(), c.profile.features.into());
        d.insert("statusFlags".into(), c.profile.status_flags().into());
        d.insert("name".into(), c.name.clone().into());
        d.insert("model".into(), advertise::MODEL.into());
        d.insert("manufacturer".into(), "Nearglass".into());
        d.insert("sourceVersion".into(), advertise::SOURCE_VERSION.into());
        d.insert("protocolVersion".into(), "1.1".into());
        d.insert("pi".into(), id.pairing_id.clone().into());
        d.insert("pk".into(), Value::Data(id.signing.verifying_key().to_bytes().to_vec()));
        d.insert("keepAliveSendStatsAsBody".into(), true.into());
        d.insert("displays".into(), Value::Array(vec![display.into()]));
        plist_response(d)
    }

    fn setup(&mut self, r: &Request) -> Response {
        let Some(body) = Value::from_reader(io::Cursor::new(&r.body)).ok().and_then(Value::into_dictionary) else {
            return Response::status(400);
        };
        self.log(format!("SETUP {}", describe(&body)));
        let mut reply = Dictionary::new();
        if self.session.is_none() {
            if let Err(status) = self.begin_session(&body, &mut reply) {
                return Response::status(status);
            }
        }
        if let Some(streams) = body.get("streams").and_then(Value::as_array) {
            let mut answers = Vec::new();
            for s in streams.iter().filter_map(Value::as_dictionary).take(4) {
                match self.begin_stream(s) {
                    Ok(a) => answers.push(a.into()),
                    Err(e) => {
                        self.log(format!("stream refused: {e}"));
                        return Response::status(400);
                    }
                }
            }
            reply.insert("streams".into(), Value::Array(answers));
        }
        plist_response(reply)
    }

    fn begin_session(&mut self, body: &Dictionary, reply: &mut Dictionary) -> Result<(), u16> {
        let peer = self.peer.ip();
        let name = body.get("name").and_then(Value::as_string).unwrap_or("iPhone");
        // The name comes from the network and ends up on screen.
        let name: String = name.chars().filter(|c| !c.is_control()).take(64).collect();
        if body.contains_key("ekey") {
            self.event(Event::ProprietaryAuthRequested { peer, what: "FairPlay" });
        }
        self.claim(peer)?;
        if self.trust == Trust::Unproven {
            let asked = Instant::now();
            let waiting = || !self.closer.is_closed() && net::connected(&self.stream);
            if !self.core.host.approve(peer, &name, &waiting) {
                let who = if waiting() { "declined on this computer" } else { "the phone stopped waiting" };
                self.log(format!("{who} after {:.1} s", asked.elapsed().as_secs_f32()));
                return Err(403);
            }
        }
        if let Some(Err(e)) = self.pairing.phone.as_ref().map(|id| self.core.config.identity.used(id, &name)) {
            self.log(format!("could not note the phone's name: {e}"));
        }

        let stop = Arc::new(Closer::default());
        let stats = Arc::new(StreamStats::default());
        let mut threads = Vec::new();
        let started = (|| -> io::Result<()> {
            let events = listen(0)?;
            reply.insert("eventPort".into(), u64::from(events.local_addr()?.port()).into());
            threads.push(spawn("events", {
                let stop = stop.clone();
                move || hold_events(events, peer, &stop)
            })?);

            let mut local_timing = 0;
            let phone_port = body.get("timingPort").and_then(integer).and_then(|p| u16::try_from(p).ok());
            match body.get("timingProtocol").and_then(Value::as_string) {
                Some("PTP") => {
                    // This receiver keeps no PTP clock; it shows frames as they arrive.
                    let mut us = Dictionary::new();
                    us.insert("ID".into(), self.core.config.identity.pairing_id.clone().into());
                    let address = self.stream.local_addr()?.ip().to_canonical().to_string();
                    us.insert("Addresses".into(), Value::Array(vec![address.into()]));
                    reply.insert("timingPeerInfo".into(), us.into());
                }
                Some("None") => {}
                _ => {
                    if let Some(port) = phone_port.filter(|p| *p != 0) {
                        let socket = udp()?;
                        local_timing = socket.local_addr()?.port();
                        let v6 = socket.local_addr()?.is_ipv6();
                        let phone =
                            SocketAddr::new(if v6 { mapped(self.stream.peer_addr()?.ip()) } else { peer }, port);
                        let (clock, stop) = (stats.clock.clone(), stop.clone());
                        threads.push(spawn("clock", move || ntp::run(socket, phone, clock, stop))?);
                    }
                }
            }
            reply.insert("timingPort".into(), u64::from(local_timing).into());
            Ok(())
        })();
        self.session = Some(Session { stop, stats, threads, has_video: false });
        if let Err(e) = started {
            self.log(format!("session setup failed: {e}"));
            return Err(500);
        }
        self.event(Event::SessionStarting { peer, name });
        Ok(())
    }

    /// Makes this the one active session. The same phone may replace its own stale session.
    fn claim(&self, peer: IpAddr) -> Result<(), u16> {
        let deadline = Instant::now() + Duration::from_secs(3);
        loop {
            {
                let mut active = self.core.active.lock().unwrap();
                match active.as_ref() {
                    Some(a) if a.id == self.id => return Ok(()),
                    Some(a) if a.peer == peer => {
                        a.control.close("the phone started a new session");
                    }
                    Some(_) => return Err(453),
                    None => {
                        *active = Some(Active { id: self.id, peer, control: self.closer.clone() });
                        return Ok(());
                    }
                }
            }
            if Instant::now() > deadline {
                return Err(453);
            }
            thread::sleep(Duration::from_millis(20));
        }
    }

    fn begin_stream(&mut self, s: &Dictionary) -> io::Result<Dictionary> {
        let kind = s.get("type").and_then(integer).ok_or_else(|| io::Error::other("no stream type"))?;
        let peer = self.peer.ip();
        let core = self.core.clone();
        let session = self.session.as_mut().ok_or_else(|| io::Error::other("no session"))?;
        let mut reply = Dictionary::new();
        reply.insert("type".into(), kind.into());
        reply.insert("streamID".into(), 1.into());
        match kind {
            STREAM_SCREEN if session.has_video => return Err(io::Error::other("second video stream")),
            STREAM_SCREEN => {
                let id =
                    s.get("streamConnectionID").and_then(integer).ok_or_else(|| io::Error::other("no stream id"))?;
                let key = mirror::video_key(&self.secret, id);
                let listener = listen(0)?;
                reply.insert("dataPort".into(), u64::from(listener.local_addr()?.port()).into());
                let (stats, stop) = (session.stats.clone(), session.stop.clone());
                let control = self.closer.clone();
                session.threads.push(spawn("video", move || {
                    let why = mirror::run(listener, peer, key, stats, core.host.clone(), stop.clone());
                    if !stop.is_closed() {
                        control.close(why);
                    }
                })?);
                session.has_video = true;
            }
            STREAM_AUDIO => {
                // Sound is not played. The ports exist so that the phone keeps mirroring.
                for name in ["dataPort", "controlPort"] {
                    let socket = udp()?;
                    reply.insert(name.into(), u64::from(socket.local_addr()?.port()).into());
                    let stop = session.stop.clone();
                    session.threads.push(spawn("audio", move || {
                        let mut buf = [0; 2048];
                        while !stop.is_closed() {
                            let _ = socket.recv_from(&mut buf);
                        }
                    })?);
                }
            }
            other => return Err(io::Error::other(format!("unsupported stream type {other}"))),
        }
        Ok(reply)
    }

    fn teardown(&mut self, r: &Request) -> Response {
        let body = Value::from_reader(io::Cursor::new(&r.body)).ok().and_then(Value::into_dictionary);
        let kinds: Vec<u64> = body
            .as_ref()
            .and_then(|b| b.get("streams")?.as_array())
            .map(|s| s.iter().filter_map(|s| integer(s.as_dictionary()?.get("type")?)).collect())
            .unwrap_or_default();
        // Dropping only the sound keeps the picture. Anything else ends the session.
        if kinds.is_empty() || kinds.contains(&STREAM_SCREEN) {
            self.end_session("the phone stopped mirroring", false);
        }
        Response::status(200)
    }

    fn end_session(&mut self, reason: &str, broken: bool) {
        let Some(s) = self.session.take() else { return };
        s.stop.close(reason);
        for t in s.threads {
            let _ = t.join();
        }
        self.event(Event::SessionEnded { reason: reason.into(), broken });
    }

    fn finish(&mut self, result: io::Result<&'static str>) {
        let _ = self.stream.shutdown(Shutdown::Both);
        let (reason, broken) = match result {
            Ok(r) => (r.to_string(), false),
            // Deliberate endings on this side arrive as "aborted".
            Err(e) => (e.to_string(), e.kind() != io::ErrorKind::ConnectionAborted),
        };
        self.log(format!("connection closed: {reason}"));
        self.end_session(&reason, broken);
        let mut active = self.core.active.lock().unwrap();
        if active.as_ref().is_some_and(|a| a.id == self.id) {
            *active = None;
        }
    }
}

fn spawn(name: &str, f: impl FnOnce() + Send + 'static) -> io::Result<thread::JoinHandle<()>> {
    thread::Builder::new().name(name.into()).spawn(f)
}

fn mapped(ip: IpAddr) -> IpAddr {
    match ip {
        IpAddr::V4(v4) => v4.to_ipv6_mapped().into(),
        v6 => v6,
    }
}

/// The phone opens an event connection and expects it to stay open. Nothing is sent on it.
fn hold_events(listener: TcpListener, peer: IpAddr, stop: &Closer) {
    if listener.set_nonblocking(true).is_err() {
        return;
    }
    let mut held: Option<TcpStream> = None;
    while !stop.is_closed() {
        if held.is_none() {
            held = listener.accept().ok().filter(|(_, a)| a.ip().to_canonical() == peer).map(|(s, _)| s);
        }
        thread::sleep(Duration::from_millis(100));
    }
}

fn plist_response(d: Dictionary) -> Response {
    let mut body = Vec::new();
    match Value::Dictionary(d).to_writer_binary(&mut body) {
        Ok(()) => Response::body(PLIST, body),
        Err(_) => Response::status(500),
    }
}

/// Property lists have no unsigned type, so a large ID may arrive as a negative number.
fn integer(v: &Value) -> Option<u64> {
    v.as_unsigned_integer().or_else(|| v.as_signed_integer().map(|i| i as u64))
}

fn short_path(path: &str) -> &str {
    // Session URLs contain addresses and identifiers.
    if path.starts_with('/') {
        path
    } else {
        "(session)"
    }
}

/// Request contents for the log: every key, but only values that identify nobody.
fn describe(d: &Dictionary) -> String {
    const SAFE: [&str; 16] = [
        "type",
        "timingProtocol",
        "model",
        "osVersion",
        "osBuildVersion",
        "osName",
        "sourceVersion",
        "isScreenMirroringSession",
        "et",
        "ct",
        "sr",
        "spf",
        "audioFormat",
        "latencyMs",
        "isMultiSelectAirPlay",
        "statsCollectionEnabled",
    ];
    let mut parts = Vec::new();
    for (k, v) in d {
        let k: String = k.chars().filter(|c| c.is_ascii_graphic()).take(40).collect();
        parts.push(match v {
            Value::Array(a) if k == "streams" => {
                let all: Vec<_> = a.iter().filter_map(Value::as_dictionary).map(describe).collect();
                format!("streams=[{}]", all.join(", "))
            }
            Value::String(s) if SAFE.contains(&k.as_str()) => {
                format!("{k}={}", s.chars().filter(|c| c.is_ascii_graphic()).take(40).collect::<String>())
            }
            Value::Boolean(b) if SAFE.contains(&k.as_str()) => format!("{k}={b}"),
            Value::Integer(i) if SAFE.contains(&k.as_str()) => format!("{k}={i}"),
            _ => k,
        });
    }
    format!("{{{}}}", parts.join(" "))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_taken_port_is_never_shared() {
        let ours = listen(0).unwrap();
        assert!(listen(ours.local_addr().unwrap().port()).is_err(), "shared with another receiver");
        let theirs = TcpListener::bind("0.0.0.0:0").unwrap();
        assert!(listen(theirs.local_addr().unwrap().port()).is_err(), "shared with an IPv4 program");
    }
}
