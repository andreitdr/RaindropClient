//! What is heard of a share, and never with the call in it: everything that this device plays but for this app, or what
//! one program plays. The systems take sound apart by program, and never by window.
//!
//! On Windows that is a program and all that it started. That is right for a game with a launcher, and wrong for the
//! Explorer, which has started nearly everything, a call in Raindrop included.
//!
//! On Linux it is whoever the sound server names, so this app is left out wherever it was started from.
//!
//! Also which devices Windows uses for calls, as WebRTC does not list its default there.

#[cfg(target_os = "linux")]
mod linux;
#[cfg(any(target_os = "linux", test))]
mod players;
#[cfg(target_os = "linux")]
mod pulse;
#[cfg(windows)]
mod windows;

#[cfg(target_os = "linux")]
pub use linux::{Listening, playing, program, refusal, screen_refusal, usual_microphone, usual_speaker};

#[cfg(windows)]
pub use windows::{Listening, playing, program, refusal, screen_refusal, usual_microphone, usual_speaker};

#[cfg(not(any(windows, target_os = "linux")))]
pub use elsewhere::{Listening, playing, program, refusal, screen_refusal, usual_microphone, usual_speaker};

#[cfg(any(windows, test))]
mod family {
    use std::collections::HashMap;

    use raindrop_media_api::NoSound;

    /// Whether the call would be in the sound of a window that `owner` has, given which program each was started by.
    pub fn refusal(owner: u32, own: u32, parents: &HashMap<u32, u32>) -> Option<NoSound> {
        if owner == own {
            return Some(NoSound::OwnWindow);
        }
        let mut ancestors = Vec::new();
        let mut current = own;
        // The numbers are used again, so a family may seem to go in circles.
        while let Some(parent) = parents.get(&current).copied().filter(|parent| *parent != 0) {
            if ancestors.contains(&parent) {
                break;
            }
            ancestors.push(parent);
            current = parent;
        }
        ancestors.contains(&owner).then_some(NoSound::IncludesThisApp)
    }

    #[cfg(test)]
    mod tests {
        use super::*;

        #[test]
        fn a_window_whose_sound_has_the_call_in_it_is_refused() {
            // The Explorer (10) started a terminal (20), which started this (30), and a browser (40).
            let parents = HashMap::from([(10, 1), (20, 10), (30, 20), (40, 10)]);
            assert_eq!(refusal(40, 30, &parents), None);
            assert_eq!(refusal(30, 30, &parents), Some(NoSound::OwnWindow));
            assert_eq!(refusal(20, 30, &parents), Some(NoSound::IncludesThisApp));
            assert_eq!(refusal(10, 30, &parents), Some(NoSound::IncludesThisApp));
            let circle = HashMap::from([(30, 20), (20, 30)]);
            assert_eq!(refusal(40, 30, &circle), None);
        }
    }
}

#[cfg(not(any(windows, target_os = "linux")))]
mod elsewhere {
    use raindrop_media_api::{NoSound, Program, ShareSound};

    /// Why the sound of a window cannot be shared.
    pub fn refusal(_: u64) -> Option<NoSound> {
        Some(NoSound::NotHere)
    }

    /// Why that of a whole screen cannot.
    pub fn screen_refusal() -> Option<NoSound> {
        Some(NoSound::NotHere)
    }

    /// Where the program is that a window belongs to.
    pub fn program(_: u64) -> Option<String> {
        None
    }

    /// The programs that play something, where a window does not say whose it is.
    pub fn playing() -> Vec<Program> {
        Vec::new()
    }

    /// WebRTC lists it.
    pub fn usual_microphone() -> Option<String> {
        None
    }

    /// WebRTC lists it.
    pub fn usual_speaker() -> Option<String> {
        None
    }

    pub struct Listening;

    impl Listening {
        pub fn start(_: &ShareSound, _: Option<u64>, _: impl Fn(&[u8]) + Send + 'static) -> Result<Self, String> {
            Err("this system cannot take sound apart".into())
        }
    }
}
