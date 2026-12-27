//! AirPlay 2 screen-mirroring receiver that uses only the HomeKit-style pairing keys.
//!
//! There is deliberately no FairPlay or MFi code here. A sender that insists on either is
//! refused, and the refusal is reported as an [`Event`] so the app can say what happened.

pub mod advertise;
pub mod crypto;
pub mod hap;
pub mod identity;
pub mod mirror;
pub mod net;
pub mod ntp;
pub mod pairing;
pub mod profile;
pub mod rtsp;
pub mod server;
pub mod srp;
pub mod tlv8;

use std::net::IpAddr;
use std::sync::Arc;

pub use mirror::{AvcConfig, EncodedFrame, StreamStats, VideoSink};
pub use profile::Profile;
pub use server::{Receiver, ReceiverConfig};

/// Something the app may want to show or log.
#[derive(Debug, Clone)]
pub enum Event {
    /// Another device on the network is looking for AirPlay receivers. It may not be an iPhone.
    SearchHeard,
    PeerConnected {
        peer: IpAddr,
    },
    /// A pairing code must be shown until [`Event::HideCode`].
    ShowCode {
        code: String,
    },
    HideCode,
    Paired {
        peer: IpAddr,
        remembered: bool,
    },
    PairingFailed {
        peer: IpAddr,
        reason: String,
    },
    /// The control channel is encrypted and the sender told us its name.
    SessionStarting {
        peer: IpAddr,
        name: String,
    },
    /// The first video frame decrypted correctly.
    VideoStarted,
    SessionEnded {
        reason: String,
        /// The connection broke, rather than someone ending it.
        broken: bool,
    },
    /// The sender asked for an Apple-proprietary handshake this receiver does not implement.
    ProprietaryAuthRequested {
        peer: IpAddr,
        what: &'static str,
    },
    Log(String),
}

pub trait Host: Send + Sync + 'static {
    fn event(&self, event: Event);
    /// Ask the person at the computer whether `peer` may show its screen. May block.
    /// Only used when the sender did not prove knowledge of a code.
    /// Give up soon after `waiting` turns false: the phone has left or is trying again.
    fn approve(&self, peer: IpAddr, name: &str, waiting: &dyn Fn() -> bool) -> bool;
    /// Create the consumer for one video stream.
    fn open_video(&self, stats: Arc<StreamStats>) -> Box<dyn VideoSink>;
}
