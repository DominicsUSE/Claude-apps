#![cfg_attr(not(test), windows_subsystem = "windows")]
// Elsewhere only the logic that needs no window is built, for its tests.
#![cfg_attr(not(windows), allow(dead_code))]

mod model;
mod settings;
mod stats;

#[cfg(windows)]
mod app;
#[cfg(windows)]
mod decoder;
#[cfg(windows)]
mod gpu;
#[cfg(windows)]
mod network;
#[cfg(windows)]
mod paint;
#[cfg(windows)]
mod render;
#[cfg(windows)]
mod shell;
#[cfg(windows)]
mod window;

#[cfg(windows)]
fn main() {
    let rule = |allow| std::process::exit(shell::set_firewall_rule(allow).is_err().into());
    match std::env::args().nth(1).as_deref() {
        // Run by the installer, the uninstaller, and the button in the app.
        Some("--allow-firewall") => rule(true),
        Some("--remove-firewall") => rule(false),
        Some("--make-private") => {
            let id = std::env::args().nth(2).unwrap_or_default();
            if network::make_private(&id).is_err() {
                std::process::exit(1);
            }
            rule(true)
        }
        Some("--quit") => window::quit_other(),
        // Used when Windows starts.
        Some("--background") => window::run(true),
        _ => window::run(false),
    }
}

#[cfg(not(windows))]
fn main() {
    eprintln!("Nearglass runs on Windows.");
}
