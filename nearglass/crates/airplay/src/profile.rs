//! What the receiver tells iPhones about itself. iOS picks the handshake from these bits, so
//! the test receiver offers several combinations. None of them claims FairPlay (bits 2, 12, 14,
//! 22) or MFi authentication (bits 26, 51), because neither is implemented.

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Profile {
    pub name: &'static str,
    pub summary: &'static str,
    pub features: u64,
    /// Ask for a code shown on the computer, instead of a click on the computer.
    pub code: bool,
}

const fn bits(list: &[u32]) -> u64 {
    let (mut out, mut i) = (0, 0);
    while i < list.len() {
        out |= 1 << list[i];
        i += 1;
    }
    out
}

const SCREEN: u64 = bits(&[7]);
const AUDIO: u64 = bits(&[9, 11, 18, 19, 20, 21]);
const UNIFIED: u64 = bits(&[30, 38]);
const HOMEKIT: u64 = bits(&[46]);
const TRANSIENT: u64 = bits(&[48]);
const PTP: u64 = bits(&[41]);

pub const FORBIDDEN: u64 = bits(&[2, 12, 14, 22, 26, 51]);

pub const PROFILES: [Profile; 4] = [
    Profile {
        name: "A",
        summary: "Ask on this computer each time (recommended)",
        features: SCREEN | AUDIO | UNIFIED | HOMEKIT | TRANSIENT,
        code: false,
    },
    Profile {
        name: "B",
        summary: "Enter a code once, then remember the iPhone",
        features: SCREEN | AUDIO | UNIFIED | HOMEKIT | TRANSIENT,
        code: true,
    },
    Profile {
        name: "C",
        summary: "Picture only, no sound offered",
        features: SCREEN | UNIFIED | HOMEKIT | TRANSIENT,
        code: false,
    },
    Profile {
        name: "D",
        summary: "Television-style clock",
        features: SCREEN | AUDIO | UNIFIED | HOMEKIT | TRANSIENT | PTP | bits(&[40, 47]),
        code: false,
    },
];

impl Profile {
    /// Status flags: bit 2 is "audio cable attached", bit 3 is "a code is required".
    pub fn status_flags(&self) -> u64 {
        0x4 | if self.code { 0x8 } else { 0 }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn no_profile_claims_proprietary_authentication() {
        for p in PROFILES {
            assert_eq!(p.features & FORBIDDEN, 0, "profile {}", p.name);
            assert_ne!(p.features & SCREEN, 0);
        }
    }
}
