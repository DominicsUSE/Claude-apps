//! headless <profile A-D>: runs the receiver without a window and prints events.
//! Accepts every phone, so it is for tests on a trusted network only.

use nearglass_airplay::{identity::Identity, profile::PROFILES, *};
use std::net::IpAddr;
use std::sync::Arc;

struct Printer;
struct Discard;

impl Host for Printer {
    fn event(&self, e: Event) {
        println!("{e:?}");
    }
    fn approve(&self, _: IpAddr, _: &str, _: &dyn Fn() -> bool) -> bool {
        true
    }
    fn open_video(&self, _: Arc<StreamStats>) -> Box<dyn VideoSink> {
        Box::new(Discard)
    }
}

impl VideoSink for Discard {
    fn configure(&mut self, _: &AvcConfig) {}
    fn frame(&mut self, _: EncodedFrame<'_>) {}
}

fn main() {
    let wanted = std::env::args().nth(1).unwrap_or("A".into());
    let profile = *PROFILES.iter().find(|p| p.name == wanted).expect("profile A, B, C or D");
    let config = ReceiverConfig {
        name: "Nearglass test".into(),
        profile,
        identity: Arc::new(Identity::load(None).expect("identity")),
        display: (1920, 1080),
        advertise: true,
    };
    let receiver = Receiver::start(config, Arc::new(Printer)).expect("start");
    println!("port {}", receiver.port());
    let mut line = String::new();
    let _ = std::io::stdin().read_line(&mut line);
}
