use nearglass_airplay::identity::Identity;
use nearglass_airplay::profile::PROFILES;
use nearglass_airplay::*;
use nearglass_testsender::{Clip, Control, Phone, Video};
use plist::Dictionary;
use std::io::Write;
use std::net::{IpAddr, SocketAddr};
use std::sync::atomic::{AtomicBool, Ordering::Relaxed};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

#[derive(Default)]
struct Seen {
    events: Mutex<Vec<Event>>,
    configs: Mutex<usize>,
    frames: Mutex<Vec<(usize, bool, Option<Duration>)>>,
    decline: AtomicBool,
    asked: AtomicBool,
}

struct TestHost(Arc<Seen>);
struct Sink(Arc<Seen>, Arc<StreamStats>);

impl Host for TestHost {
    fn event(&self, e: Event) {
        self.0.events.lock().unwrap().push(e);
    }
    fn approve(&self, _: IpAddr, _: &str) -> bool {
        self.0.asked.store(true, Relaxed);
        !self.0.decline.load(Relaxed)
    }
    fn open_video(&self, stats: Arc<StreamStats>) -> Box<dyn VideoSink> {
        Box::new(Sink(self.0.clone(), stats))
    }
}

impl VideoSink for Sink {
    fn configure(&mut self, _: &AvcConfig) {
        *self.0.configs.lock().unwrap() += 1;
    }
    fn frame(&mut self, f: EncodedFrame<'_>) {
        self.0.frames.lock().unwrap().push((f.data.len(), f.keyframe, self.1.clock.age(f.stamp)));
    }
}

fn receiver(profile: usize) -> (Receiver, Arc<Seen>, SocketAddr) {
    let seen = Arc::new(Seen::default());
    let config = ReceiverConfig {
        name: "Test".into(),
        profile: PROFILES[profile],
        identity: Arc::new(Identity::load(None).unwrap()),
        display: (1920, 1080),
        advertise: false,
    };
    let r = Receiver::start(config, Arc::new(TestHost(seen.clone()))).unwrap();
    let to = ([127, 0, 0, 1], r.port()).into();
    (r, seen, to)
}

fn wait(what: &str, mut ready: impl FnMut() -> bool) {
    let start = Instant::now();
    while !ready() {
        assert!(start.elapsed() < Duration::from_secs(10), "timed out waiting for {what}");
        std::thread::sleep(Duration::from_millis(5));
    }
}

fn has(seen: &Seen, f: impl Fn(&Event) -> bool) -> bool {
    seen.events.lock().unwrap().iter().any(f)
}

fn code(seen: &Seen) -> Option<String> {
    seen.events.lock().unwrap().iter().rev().find_map(|e| match e {
        Event::ShowCode { code } => Some(code.clone()),
        _ => None,
    })
}

#[test]
fn mirrors_rotates_disconnects_and_reconnects() {
    let (_r, seen, to) = receiver(0);
    for round in 1..=2 {
        let mut phone = Control::connect(to).unwrap();
        phone.pair_transient().unwrap();
        let mut video = phone.start_video("Phone").unwrap();
        for clip in [Clip::portrait(), Clip::landscape()] {
            clip.play(&mut video, 240).unwrap();
        }
        wait("all frames", || seen.frames.lock().unwrap().len() == 240 * round);
        phone.send("TEARDOWN", "rtsp://test/1", &[]).unwrap();
        wait("session end", || {
            seen.events.lock().unwrap().iter().filter(|e| matches!(e, Event::SessionEnded { .. })).count() == round
        });
    }
    assert!(seen.asked.load(Relaxed), "a phone without a code must be approved");
    assert_eq!(*seen.configs.lock().unwrap(), 4);
    let frames = seen.frames.lock().unwrap();
    assert_eq!(frames.iter().filter(|f| f.1).count(), 4);
    let ages: Vec<_> = frames.iter().filter_map(|f| f.2).collect();
    assert!(ages.len() > 200, "clock comparison worked for {} frames", ages.len());
    assert!(ages.iter().all(|a| *a < Duration::from_millis(500)));
}

#[test]
fn a_code_pairs_once_and_is_remembered() {
    let (_r, seen, to) = receiver(1);
    assert!(Control::connect(to).unwrap().pair_transient().is_err());
    let mut phone = Phone::default();
    // iOS asks for the code on its own connection first.
    Control::connect(to).unwrap().send("POST", "/pair-pin-start", &[]).unwrap();
    let shown = code(&seen).unwrap();
    let mut first = Control::connect(to).unwrap();
    first.pair_with_code(&mut phone, &shown).unwrap();
    first.verify(&phone).unwrap();
    drop(first);
    let mut again = Control::connect(to).unwrap();
    again.verify(&phone).unwrap();
    let mut video = again.start_video("Phone").unwrap();
    Clip::portrait().play(&mut video, 240).unwrap();
    wait("video", || has(&seen, |e| matches!(e, Event::VideoStarted)));
    assert!(!seen.asked.load(Relaxed), "the code already proved who it is");
    assert!(Control::connect(to).unwrap().verify(&Phone::default()).is_err(), "strangers are refused");
}

#[test]
fn nothing_starts_without_pairing_or_approval() {
    let (_r, seen, to) = receiver(0);
    let mut c = Control::connect(to).unwrap();
    assert_eq!(c.send_plist("SETUP", "rtsp://test/1", Dictionary::new()).unwrap().0, 470);
    assert_eq!(c.send("GET", "/info", &[]).unwrap().status, 200);
    seen.decline.store(true, Relaxed);
    c.pair_transient().unwrap();
    assert!(c.start_video("Phone").is_err());
    assert!(!has(&seen, |e| matches!(e, Event::SessionStarting { .. })));
}

#[test]
fn a_second_phone_cannot_take_over() {
    let (_r, _seen, to) = receiver(0);
    let mut a = Control::connect(to).unwrap();
    a.pair_transient().unwrap();
    let _video = a.start_video("A").unwrap();
    // A different loopback address counts as a different phone. macOS lacks 127.0.0.2.
    if cfg!(any(windows, target_os = "linux")) {
        let s = socket2_connect([127, 0, 0, 2], to);
        let mut b = Control::from_stream(s);
        b.pair_transient().unwrap();
        assert!(b.start_video("B").err().unwrap().to_string().contains("453"));
    }
    assert_eq!(a.send("POST", "/feedback", &[]).unwrap().status, 200);
    // The same phone may replace its own stale session.
    let mut a2 = Control::connect(to).unwrap();
    a2.pair_transient().unwrap();
    a2.start_video("A").unwrap();
}

fn socket2_connect(from: [u8; 4], to: SocketAddr) -> std::net::TcpStream {
    let s = socket2::Socket::new(socket2::Domain::IPV4, socket2::Type::STREAM, None).unwrap();
    s.bind(&SocketAddr::from((from, 0)).into()).unwrap();
    s.connect(&to.into()).unwrap();
    s.into()
}

#[test]
fn tampered_video_ends_the_session_and_the_receiver_survives() {
    let (_r, seen, to) = receiver(0);
    let mut c = Control::connect(to).unwrap();
    c.pair_transient().unwrap();
    let mut video = c.start_video("Phone").unwrap();
    video.stream.write_all(&Video::header(0, 100, 0)).unwrap();
    video.stream.write_all(&[0x55; 100]).unwrap();
    wait("rejection", || has(&seen, |e| matches!(e, Event::SessionEnded { .. })));
    assert!(!has(&seen, |e| matches!(e, Event::VideoStarted)));

    // A size that would exhaust memory is refused before anything is allocated.
    let mut c = Control::connect(to).unwrap();
    c.pair_transient().unwrap();
    let mut video = c.start_video("Phone").unwrap();
    video.stream.write_all(&Video::header(0, u32::MAX as usize, 0)).unwrap();
    wait("second rejection", || {
        seen.events.lock().unwrap().iter().filter(|e| matches!(e, Event::SessionEnded { .. })).count() == 2
    });
}

#[test]
fn proprietary_handshakes_are_refused_and_reported() {
    let (_r, seen, to) = receiver(0);
    let mut c = Control::connect(to).unwrap();
    assert_eq!(c.send("POST", "/fp-setup", &[0; 16]).unwrap().status, 501);
    assert_eq!(c.send("POST", "/auth-setup", &[0; 33]).unwrap().status, 501);
    assert!(has(&seen, |e| matches!(e, Event::ProprietaryAuthRequested { what: "FairPlay", .. })));
    assert!(has(&seen, |e| matches!(e, Event::ProprietaryAuthRequested { what: "MFi", .. })));
}

#[test]
fn stopping_mid_stream_is_prompt() {
    let (r, seen, to) = receiver(0);
    let mut c = Control::connect(to).unwrap();
    c.pair_transient().unwrap();
    let mut video = c.start_video("Phone").unwrap();
    Clip::portrait().play(&mut video, 240).unwrap();
    let start = Instant::now();
    drop(r);
    assert!(start.elapsed() < Duration::from_secs(2), "{:?}", start.elapsed());
    assert!(has(&seen, |e| matches!(e, Event::SessionEnded { .. })));
}
