//! State shared by the window, the renderer and the receiver, and the glue between them.

use crate::decoder::{Decoder, Picture};
use crate::gpu::Device;
use crate::model::{last_used, Model, PhoneRow, Screen, Tone};
use crate::settings::Settings;
use crate::stats::VideoStats;
use nearglass_airplay::identity::Identity;
use nearglass_airplay::ntp::Clock;
use nearglass_airplay::profile::PROFILES;
use nearglass_airplay::{AvcConfig, EncodedFrame, Event, Host, Receiver, ReceiverConfig, StreamStats, VideoSink};
use std::fmt::Write as _;
use std::io::{Seek as _, Write as _};
use std::net::IpAddr;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU16, AtomicU64, Ordering::Relaxed};
use std::sync::mpsc::{self, RecvTimeoutError};
use std::sync::{Arc, Condvar, Mutex, MutexGuard, OnceLock};
use std::time::{Duration, Instant};
use windows::Win32::System::Power::{SetThreadExecutionState, ES_CONTINUOUS, ES_DISPLAY_REQUIRED, ES_SYSTEM_REQUIRED};

const ANSWER_TIME: Duration = Duration::from_secs(30);
const CODE_TIME: Duration = Duration::from_secs(120);
const SEARCH_SHOWN: Duration = Duration::from_secs(15);
const FADE: Duration = Duration::from_millis(160);
const LOG_LINES: usize = 2000;

pub enum Command {
    Start,
    Stop,
    Disconnect,
    Quit,
}

#[derive(Default)]
struct Wake {
    redraw: bool,
    quit: bool,
    /// At most one picture. A newer one replaces it.
    picture: Option<Picture>,
}

pub enum Work {
    Quit,
    Redraw,
}

pub struct App {
    pub model: Mutex<Model>,
    pub stats: Mutex<VideoStats>,
    pub device: Mutex<Option<Device>>,
    /// Client size in physical pixels, packed as width << 32 | height.
    pub client: AtomicU64,
    pub dpi: AtomicU64,
    pub dark: AtomicBool,
    /// Set after the graphics card's decoder failed once.
    avoid_graphics_card: AtomicBool,
    pub hint_until: Mutex<Option<Instant>>,
    /// Windows is set to show animations.
    pub animate: AtomicBool,
    /// When a different screen appeared.
    changed: Mutex<Option<Instant>>,
    identity: OnceLock<Arc<Identity>>,
    network: Mutex<Option<Arc<StreamStats>>>,
    /// Port of the running receiver, 0 without one.
    pub port: AtomicU16,
    /// Searches heard from other devices, and when the last one came.
    searches: Mutex<(u32, Option<Instant>)>,
    /// When an iPhone last opened a connection.
    reached: Mutex<Option<Instant>>,
    wake: Mutex<Wake>,
    wake_signal: Condvar,
    log: Mutex<Log>,
    commands: mpsc::Sender<Command>,
    answer: Mutex<Option<mpsc::Sender<bool>>>,
    code_since: Mutex<Option<Instant>>,
    attention: Box<dyn Fn() + Send + Sync>,
    sync: Box<dyn Fn() + Send + Sync>,
}

struct Log {
    started: Instant,
    lines: std::collections::VecDeque<String>,
    file: Option<std::fs::File>,
}

pub fn data_folder() -> Option<PathBuf> {
    Some(PathBuf::from(std::env::var_os("LOCALAPPDATA")?).join("Nearglass"))
}

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

impl App {
    /// `attention` is called when the person at the computer has to answer something.
    /// `sync` is called when the screen changed and the window frame may have to follow.
    pub fn new(
        computer: String,
        settings: Settings,
        attention: Box<dyn Fn() + Send + Sync>,
        sync: Box<dyn Fn() + Send + Sync>,
    ) -> (Arc<Self>, mpsc::Receiver<Command>) {
        let (commands, queue) = mpsc::channel();
        let file = data_folder().and_then(|d| {
            std::fs::create_dir_all(&d).ok()?;
            std::fs::File::create(d.join("log.txt")).ok()
        });
        let app = Arc::new(Self {
            model: Mutex::new(Model::new(computer, settings)),
            stats: Mutex::default(),
            device: Mutex::default(),
            client: AtomicU64::new(0),
            dpi: AtomicU64::new(96),
            dark: AtomicBool::new(true),
            avoid_graphics_card: AtomicBool::new(false),
            hint_until: Mutex::default(),
            animate: AtomicBool::new(true),
            changed: Mutex::default(),
            identity: OnceLock::new(),
            network: Mutex::default(),
            port: AtomicU16::new(0),
            searches: Mutex::default(),
            reached: Mutex::default(),
            wake: Mutex::default(),
            wake_signal: Condvar::new(),
            log: Mutex::new(Log { started: Instant::now(), lines: Default::default(), file }),
            commands,
            answer: Mutex::default(),
            code_since: Mutex::default(),
            attention,
            sync,
        });
        (app, queue)
    }

    pub fn command(&self, c: Command) {
        let _ = self.commands.send(c);
    }

    pub fn log(&self, text: &str) {
        let mut log = lock(&self.log);
        let line = format!("{:9.3}  {text}", log.started.elapsed().as_secs_f64());
        if let Some(f) = &mut log.file {
            let _ = writeln!(f, "{line}");
        }
        if log.lines.len() == LOG_LINES {
            log.lines.pop_front();
        }
        log.lines.push_back(line);
    }

    pub fn clear_log(&self) {
        let mut log = lock(&self.log);
        log.lines.clear();
        if let Some(f) = &mut log.file {
            let _ = f.set_len(0).and_then(|()| f.rewind());
        }
    }

    /// Changes settings and saves them.
    pub fn change(&self, f: impl FnOnce(&mut Settings)) {
        let mut settings = None;
        self.edit(|m| {
            f(&mut m.settings);
            settings = Some(m.settings.clone());
        });
        let saved = settings.zip(settings_file()).map(|(s, path)| s.save(&path));
        if let Some(Err(e)) = saved {
            self.log(&format!("settings not saved: {e}"));
        }
    }

    /// How much of the window colour still covers the current screen.
    pub fn fade(&self) -> f32 {
        let Some(since) = *lock(&self.changed) else { return 0.0 };
        if !self.animate.load(Relaxed) {
            return 0.0;
        }
        (1.0 - since.elapsed().as_secs_f32() / FADE.as_secs_f32()).max(0.0)
    }

    fn refresh_phones(&self) {
        let Some(identity) = self.identity.get() else { return };
        let row = |(id, p): (String, nearglass_airplay::identity::Phone)| PhoneRow {
            id,
            name: if p.name.is_empty() { "iPhone".into() } else { p.name },
            detail: last_used(p.last_used.map(|t| t.elapsed().unwrap_or_default())),
        };
        let phones = identity.phones().into_iter().map(row).collect();
        self.edit(|m| m.phones = phones);
    }

    /// Forgets one remembered phone, or all of them.
    pub fn forget(&self, id: Option<&str>) {
        let Some(identity) = self.identity.get() else { return };
        let done = id.map_or_else(|| identity.forget_all(), |id| identity.forget(id));
        if let Err(e) = done {
            self.log(&format!("forgetting failed: {e}"));
            self.edit(|m| m.note = Some((Tone::Error, "The change could not be saved. Try again.".into())));
        }
        self.refresh_phones();
    }

    /// Text for the clipboard. Holds no names, addresses, keys, codes or picture content.
    pub fn report(&self) -> String {
        let mut out =
            format!("Nearglass {} report\r\nWindows build {}\r\n", env!("CARGO_PKG_VERSION"), windows_build());
        if let Some(d) = lock(&self.device).as_ref() {
            let _ = write!(out, "Graphics: {}, H.264 decoding: {}\r\n", d.adapter, d.decodes_h264);
        }
        let (searches, last) = *lock(&self.searches);
        let ago = last.map_or("never".into(), |t| format!("{} s ago", t.elapsed().as_secs()));
        let _ = write!(out, "Searches heard from other devices: {searches}, last {ago}\r\n");
        for (k, v) in lock(&self.stats).lines() {
            let _ = write!(out, "{k}: {v}\r\n");
        }
        out.push_str("\r\n");
        for l in &lock(&self.log).lines {
            out.push_str(l);
            out.push_str("\r\n");
        }
        out
    }

    pub fn edit(&self, f: impl FnOnce(&mut Model)) {
        let changed = {
            let mut m = lock(&self.model);
            let (screen, section) = (m.screen.clone(), m.section);
            f(&mut m);
            let changed = m.screen != screen;
            if changed && matches!(m.screen, Screen::Ask(_) | Screen::Code(_) | Screen::Mirroring(_)) {
                m.section = None;
            }
            if changed || m.section.is_some() != section.is_some() {
                m.focus = None;
                *lock(&self.changed) = Some(Instant::now());
            }
            changed
        };
        if changed {
            (self.sync)();
        }
        self.redraw();
    }

    pub fn redraw(&self) {
        lock(&self.wake).redraw = true;
        self.wake_signal.notify_one();
    }

    pub fn quit_renderer(&self) {
        lock(&self.wake).quit = true;
        self.wake_signal.notify_one();
    }

    fn show(&self, picture: Option<Picture>) {
        let mut w = lock(&self.wake);
        let old = std::mem::replace(&mut w.picture, picture);
        w.redraw = true;
        drop(w);
        self.wake_signal.notify_one();
        if old.is_some() {
            lock(&self.stats).superseded += 1;
        }
    }

    /// Waits for something to draw. `refresh` limits the wait while live numbers are visible.
    pub fn wait_for_work(&self, refresh: Option<Duration>) -> Work {
        let mut w = lock(&self.wake);
        let deadline = refresh.map(|r| Instant::now() + r);
        while !w.redraw && !w.quit {
            w = match deadline.map(|d| d.saturating_duration_since(Instant::now())) {
                Some(Duration::ZERO) => break,
                Some(left) => self.wake_signal.wait_timeout(w, left).unwrap_or_else(|e| e.into_inner()).0,
                None => self.wake_signal.wait(w).unwrap_or_else(|e| e.into_inner()),
            };
        }
        w.redraw = false;
        if w.quit {
            Work::Quit
        } else {
            Work::Redraw
        }
    }

    pub fn take_picture(&self) -> Option<Picture> {
        lock(&self.wake).picture.take()
    }

    /// The phone's clock during a session.
    pub fn clock(&self) -> Option<Arc<Clock>> {
        lock(&self.network).as_ref().map(|n| n.clock.clone())
    }

    pub fn answer(&self, allow: bool) {
        if let Some(a) = lock(&self.answer).take() {
            let _ = a.send(allow);
        }
    }

    pub fn note(&self, tone: Tone, text: impl Into<String>) {
        let text = text.into();
        self.log(&format!("shown to the user: {text}"));
        self.edit(|m| m.note = Some((tone, text)));
    }

    /// When an iPhone last looked for this computer or connected to it.
    pub fn last_contact(&self) -> Option<Instant> {
        lock(&self.searches).1.max(*lock(&self.reached))
    }

    fn search_heard(&self) {
        let first = {
            let mut s = lock(&self.searches);
            *s = (s.0 + 1, Some(Instant::now()));
            s.0 == 1
        };
        if first {
            self.log("another device is looking for AirPlay receivers");
        }
        if !lock(&self.model).search_heard {
            self.edit(|m| m.search_heard = true);
        }
    }

    fn hide_code(&self) {
        *lock(&self.code_since) = None;
        self.edit(|m| {
            if matches!(m.screen, Screen::Code(_)) {
                m.screen = Screen::Ready;
            }
        });
    }
}

fn windows_build() -> String {
    use windows::core::w;
    use windows::Win32::System::Registry::{RegGetValueW, HKEY_LOCAL_MACHINE, RRF_RT_REG_SZ};
    let mut buf = [0u16; 32];
    let mut size = size_of_val(&buf) as u32;
    let read = unsafe {
        RegGetValueW(
            HKEY_LOCAL_MACHINE,
            w!("SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion"),
            w!("CurrentBuildNumber"),
            RRF_RT_REG_SZ,
            None,
            Some(buf.as_mut_ptr().cast()),
            Some(&mut size),
        )
    };
    if read.is_ok() {
        String::from_utf16_lossy(&buf).trim_end_matches('\0').into()
    } else {
        "unknown".into()
    }
}

fn settings_file() -> Option<PathBuf> {
    data_folder().map(|d| d.join("settings.txt"))
}

pub fn load_settings() -> Settings {
    settings_file().map(|p| Settings::load(&p)).unwrap_or_default()
}

/// The pairing key and remembered phones. A damaged file is set aside, because refusing to start
/// would help nobody. Every phone then has to enter a code again.
fn load_identity(app: &App) -> std::io::Result<Identity> {
    let path = data_folder().map(|d| d.join("identity.plist"));
    match Identity::load(path.clone()) {
        Err(e) if e.kind() == std::io::ErrorKind::InvalidData => {
            app.log(&format!("identity: {e}"));
            let damaged = path.as_deref().map(|p| p.with_extension("damaged"));
            std::fs::rename(path.as_deref().unwrap_or(Path::new("")), damaged.unwrap_or_default())?;
            app.note(
                Tone::Warning,
                "The saved pairing data was damaged and has been reset. Remembered iPhones need a new code.",
            );
            Identity::load(path)
        }
        other => other,
    }
}

/// Starts and stops the receiver, away from the window thread because stopping can wait.
pub fn control(app: Arc<App>, queue: mpsc::Receiver<Command>) {
    let identity = match load_identity(&app) {
        Ok(i) => Arc::new(i),
        Err(e) => {
            app.log(&format!("identity: {e}"));
            app.note(Tone::Error, "The folder for the pairing data cannot be used. Check that your disk is not full, then open Nearglass again.");
            return;
        }
    };
    _ = app.identity.set(identity.clone());
    app.refresh_phones();
    let mut receiver: Option<Receiver> = None;
    loop {
        match queue.recv_timeout(Duration::from_secs(1)) {
            Ok(Command::Stop) => {
                app.answer(false);
                receiver = None;
                app.port.store(0, Relaxed);
                app.edit(|m| {
                    m.screen = Screen::Off;
                    m.note = None;
                });
                app.log("stopped receiving");
            }
            Ok(Command::Start) => {
                app.edit(|m| m.screen = Screen::Starting);
                app.answer(false);
                receiver = None;
                app.port.store(0, Relaxed);
                let config = ReceiverConfig {
                    name: lock(&app.model).computer.clone(),
                    profile: PROFILES[0],
                    identity: identity.clone(),
                    display: (1920, 1080),
                    advertise: true,
                };
                match Receiver::start(config, Arc::new(Link(app.clone()))) {
                    Ok(r) => {
                        app.log(&format!("receiving on port {}", r.port()));
                        app.port.store(r.port(), Relaxed);
                        receiver = Some(r);
                        app.edit(|m| m.screen = Screen::Ready);
                    }
                    Err(e) => {
                        app.log(&format!("start failed: {e}"));
                        app.note(Tone::Error, "This computer could not start listening for iPhones. Check that a network is connected, then try again.");
                        app.edit(|m| m.screen = Screen::Off);
                    }
                }
            }
            Ok(Command::Disconnect) => {
                if let Some(r) = &receiver {
                    r.disconnect();
                }
            }
            Ok(Command::Quit) | Err(RecvTimeoutError::Disconnected) => {
                app.answer(false);
                drop(receiver);
                return;
            }
            Err(RecvTimeoutError::Timeout) => {
                let expired = lock(&app.code_since).is_some_and(|t| t.elapsed() > CODE_TIME);
                if expired {
                    app.hide_code();
                }
                let quiet = lock(&app.searches).1.is_none_or(|t| t.elapsed() > SEARCH_SHOWN);
                if quiet && lock(&app.model).search_heard {
                    app.edit(|m| m.search_heard = false);
                }
                let left = lock(&app.reached).is_none_or(|t| t.elapsed() > SEARCH_SHOWN);
                if left && lock(&app.model).reached {
                    app.edit(|m| m.reached = false);
                }
            }
        }
    }
}

struct Link(Arc<App>);

fn describe(peer: IpAddr) -> &'static str {
    match peer {
        IpAddr::V4(_) => "IPv4",
        IpAddr::V6(a) if a.is_unicast_link_local() => "IPv6 link-local",
        IpAddr::V6(_) => "IPv6",
    }
}

impl Host for Link {
    fn event(&self, event: Event) {
        let app = &self.0;
        match event {
            Event::Log(t) => app.log(&t),
            Event::SearchHeard => app.search_heard(),
            Event::PeerConnected { peer } => {
                app.log(&format!("connection over {}", describe(peer)));
                *lock(&app.reached) = Some(Instant::now());
                app.edit(|m| m.reached = true);
            }
            Event::ShowCode { code } => {
                app.log("showing a pairing code");
                *lock(&app.code_since) = Some(Instant::now());
                app.edit(|m| {
                    if !matches!(m.screen, Screen::Mirroring(_) | Screen::Ask(_)) {
                        m.screen = Screen::Code(code);
                        m.note = None;
                    }
                });
                (app.attention)();
            }
            Event::HideCode => app.hide_code(),
            Event::Paired { remembered, .. } => {
                app.log(&format!("paired, control channel encrypted, by code: {remembered}"))
            }
            Event::PairingFailed { reason, .. } => {
                app.note(Tone::Warning, format!("Pairing did not finish: {reason}."))
            }
            Event::SessionStarting { name, .. } => {
                app.log("session starting");
                *lock(&app.stats) = VideoStats::default();
                app.edit(|m| {
                    m.screen = Screen::Connecting(name);
                    m.note = None;
                });
                app.refresh_phones();
            }
            Event::VideoStarted => app.log("first video frame decrypted"),
            Event::SessionEnded { reason, broken } => {
                app.log(&format!("session ended: {reason}"));
                for (k, v) in lock(&app.stats).lines() {
                    app.log(&format!("  {k}: {v}"));
                }
                app.show(None);
                let saw_picture = lock(&app.stats).total_decoded > 0;
                app.edit(|m| {
                    // Switching receiving off also ends the session, and says so itself.
                    if m.receiving() {
                        m.screen = Screen::Ready;
                    }
                });
                if !saw_picture {
                    app.note(Tone::Error, format!("The iPhone connected but no picture arrived: {reason}."));
                } else if broken {
                    app.note(Tone::Warning, "The connection to the iPhone was interrupted. Choose this computer in Screen Mirroring again to continue.");
                }
            }
            Event::ProprietaryAuthRequested { what, .. } => {
                app.note(Tone::Error, format!("The iPhone asked for Apple's {what} check, which this app does not imitate."));
            }
        }
    }

    fn approve(&self, _peer: IpAddr, name: &str, waiting: &dyn Fn() -> bool) -> bool {
        let app = &self.0;
        let (tx, rx) = mpsc::channel();
        *lock(&app.answer) = Some(tx);
        app.edit(|m| {
            m.screen = Screen::Ask(name.into());
            m.note = None;
            m.focus = None;
        });
        (app.attention)();
        let until = Instant::now() + ANSWER_TIME;
        let mut missed = None;
        let allowed = loop {
            match rx.recv_timeout(Duration::from_millis(100)) {
                Ok(allowed) => break allowed,
                Err(RecvTimeoutError::Disconnected) => break false,
                Err(RecvTimeoutError::Timeout) if !waiting() => {
                    missed = Some("The iPhone stopped waiting. Choose this computer in Screen Mirroring again, then Allow here.");
                    break false;
                }
                Err(RecvTimeoutError::Timeout) if Instant::now() >= until => {
                    missed = Some("Nobody chose Allow in time, so the iPhone was turned away. It can try again right away.");
                    break false;
                }
                Err(RecvTimeoutError::Timeout) => {}
            }
        };
        *lock(&app.answer) = None;
        app.log(&format!("allowed on this computer: {allowed}"));
        if !allowed {
            app.edit(|m| {
                if m.receiving() {
                    m.screen = Screen::Ready;
                }
            });
            if let Some(text) = missed {
                app.note(Tone::Warning, text);
            }
        }
        allowed
    }

    fn open_video(&self, network: Arc<StreamStats>) -> Box<dyn VideoSink> {
        // Watching a phone involves no mouse or keyboard, so Windows would dim the screen.
        unsafe { SetThreadExecutionState(ES_CONTINUOUS | ES_DISPLAY_REQUIRED | ES_SYSTEM_REQUIRED) };
        *lock(&self.0.network) = Some(network.clone());
        Box::new(Video { app: self.0.clone(), network, decoder: None, last_report: Instant::now() })
    }
}

struct Video {
    app: Arc<App>,
    network: Arc<StreamStats>,
    decoder: Option<Decoder>,
    last_report: Instant,
}

impl Video {
    fn open_decoder(&mut self) {
        let wanted = lock(&self.app.model).settings.graphics_card && !self.app.avoid_graphics_card.load(Relaxed);
        let device = lock(&self.app.device).clone().filter(|_| wanted);
        self.decoder = match Decoder::new(device.as_ref()) {
            Ok(d) => Some(d),
            Err(e) if device.is_some() => {
                self.app.log(&format!("graphics card decoder unavailable: {e}"));
                self.app.avoid_graphics_card.store(true, Relaxed);
                return self.open_decoder();
            }
            Err(e) => {
                self.app.log(&format!("decoder unavailable: {e}"));
                self.app.note(
                    Tone::Error,
                    "Windows has no H.264 decoder. On Windows N editions, install the Media Feature Pack.",
                );
                self.app.command(Command::Disconnect);
                None
            }
        };
    }
}

impl VideoSink for Video {
    fn configure(&mut self, _: &AvcConfig) {
        self.app.log("video format received");
        if self.decoder.is_none() {
            self.open_decoder();
        }
    }

    fn frame(&mut self, frame: EncodedFrame<'_>) {
        let Some(decoder) = &mut self.decoder else { return };
        let app = &self.app;
        let result = decoder.decode(frame.data, frame.received, frame.stamp, &mut |p| {
            let first = {
                let mut s = lock(&app.stats);
                s.decoded.tick(Instant::now());
                s.decode.add(p.decode_time);
                s.size = p.size;
                s.total_decoded += 1;
                s.total_decoded == 1
            };
            if first {
                app.log(&format!(
                    "first picture {}x{} full range {} BT.601 {}",
                    p.size.0, p.size.1, p.full_range, p.bt601
                ));
                app.edit(|m| {
                    if let Screen::Connecting(n) = &m.screen {
                        m.screen = Screen::Mirroring(n.clone());
                    }
                });
            }
            app.show(Some(p));
        });
        {
            let mut s = lock(&app.stats);
            s.held_by_decoder = decoder.held();
            s.decoder = if decoder.hardware() { "Graphics card" } else { "Processor" };
        }
        if let Err(e) = result {
            // Later frames build on the lost one, and only a new session makes the phone send a
            // complete picture again.
            app.log(&format!("decoder stopped: {e}"));
            let device_gone =
                lock(&app.device).as_ref().is_some_and(|d| unsafe { d.d3d.GetDeviceRemovedReason() }.is_err());
            if !device_gone {
                app.avoid_graphics_card.store(true, Relaxed);
            }
            app.note(Tone::Warning, "The picture was interrupted. Start Screen Mirroring on the iPhone again.");
            app.command(Command::Disconnect);
            self.decoder = None;
        }
        if self.last_report.elapsed() > Duration::from_secs(5) {
            self.last_report = Instant::now();
            let frames = self.network.frames.load(Relaxed);
            let kib = self.network.bytes.load(Relaxed) / 1024;
            let trip = self
                .network
                .clock
                .round_trip()
                .map_or("unknown".into(), |d| format!("{:.1} ms", d.as_secs_f64() * 1e3));
            app.log(&format!("received {frames} frames, {kib} KiB, network round trip {trip}"));
        }
    }
}

impl Drop for Video {
    fn drop(&mut self) {
        *lock(&self.app.network) = None;
        unsafe { SetThreadExecutionState(ES_CONTINUOUS) };
    }
}
