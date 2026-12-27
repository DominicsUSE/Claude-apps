//! nearglass-testsender <address:port> <seconds> [code]
//! Alternates between a portrait and a landscape picture, like a phone being turned.

use nearglass_testsender::{Clip, Control, Phone};
use std::io;
use std::time::{Duration, Instant};

fn main() -> io::Result<()> {
    let args: Vec<String> = std::env::args().collect();
    let [_, to, seconds, rest @ ..] = &args[..] else {
        eprintln!("usage: nearglass-testsender <address:port> <seconds> [code]");
        std::process::exit(2);
    };
    let to = to.parse().map_err(io::Error::other)?;
    let seconds = Duration::from_secs(seconds.parse().map_err(io::Error::other)?);
    let mut control = Control::connect(to)?;
    if let Some(code) = rest.first() {
        let mut phone = Phone::default();
        control.pair_with_code(&mut phone, code)?;
        control.verify(&phone)?;
    } else {
        control.pair_transient()?;
    }
    let mut video = control.start_video("Test iPhone")?;
    let clips = [Clip::portrait(), Clip::landscape()];
    let start = Instant::now();
    for clip in clips.iter().cycle() {
        if start.elapsed() >= seconds {
            break;
        }
        clip.play(&mut video, 60)?;
        control.send("POST", "/feedback", &[])?;
    }
    control.send("TEARDOWN", "rtsp://test/1", &[])?;
    println!("sent for {:.1} s", start.elapsed().as_secs_f32());
    Ok(())
}
