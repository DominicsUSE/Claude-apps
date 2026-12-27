#![cfg_attr(not(test), windows_subsystem = "windows")]
// Elsewhere only the logic that needs no window is built, for its tests.
#![cfg_attr(not(windows), allow(dead_code))]

mod model;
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
mod window;

#[cfg(windows)]
fn main() {
    window::run();
}

#[cfg(not(windows))]
fn main() {
    eprintln!("Nearglass runs on Windows.");
}
