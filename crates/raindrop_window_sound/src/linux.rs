//! Linux: PulseAudio or PipeWire, and on X11 whose a window is. Wayland tells nobody.

use std::{env, fs};

use raindrop_media_api::{NoSound, ShareSound};
use x11rb::{
    connection::{Connection, RequestConnection},
    protocol::{
        res::{self, ClientIdMask, ClientIdSpec, ConnectionExt as _},
        xproto::{AtomEnum, ConnectionExt as _},
    },
};

pub use crate::pulse::playing;
use crate::{
    players::Whose,
    pulse::{self, Hearing},
};

/// Why the sound of a window, which is known by its number, cannot be shared.
pub fn refusal(window: u64) -> Option<NoSound> {
    if let Some(why) = screen_refusal() {
        return Some(why);
    }
    match owner(window) {
        None => Some(NoSound::ProgramUnknown),
        Some(owner) if owner == std::process::id() => Some(NoSound::OwnWindow),
        Some(_) => None,
    }
}

/// Why what the whole device plays cannot be shared.
pub fn screen_refusal() -> Option<NoSound> {
    (!pulse::is_there()).then_some(NoSound::NotHere)
}

/// Where the program is that a window belongs to.
pub fn program(window: u64) -> Option<String> {
    let program = fs::read_link(format!("/proc/{}/exe", owner(window)?)).ok()?;
    Some(program.to_string_lossy().into_owned())
}

/// The process that made a window. X11 knows it itself, where what the window says may be from inside of a Flatpak.
fn owner(window: u64) -> Option<u32> {
    if env::var_os("WAYLAND_DISPLAY").is_some() {
        return None;
    }
    let window = u32::try_from(window).ok()?;
    let (display, _) = x11rb::connect(None).ok()?;
    let known = display
        .extension_information(res::X11_EXTENSION_NAME)
        .ok()
        .flatten()
        .and_then(|_| {
            let spec = ClientIdSpec {
                client: window,
                mask: ClientIdMask::LOCAL_CLIENT_PID,
            };
            let ids = display.res_query_client_ids(&[spec]).ok()?.reply().ok()?.ids;
            ids.into_iter().find_map(|id| id.value.first().copied())
        });
    let said = || {
        let atom = display.intern_atom(true, b"_NET_WM_PID").ok()?.reply().ok()?.atom;
        let property = display
            .get_property(false, window, atom, AtomEnum::CARDINAL, 0, 1)
            .ok()?;
        property.reply().ok()?.value32()?.next()
    };
    let owner = known.or_else(said)?;
    let _ = display.flush();
    fs::exists(format!("/proc/{owner}")).ok()?.then_some(owner)
}

/// WebRTC lists it.
pub fn usual_microphone() -> Option<String> {
    None
}

/// WebRTC lists it.
pub fn usual_speaker() -> Option<String> {
    None
}

/// Heard until it is dropped.
pub struct Listening {
    _hearing: Hearing,
}

impl Listening {
    /// `take` gets pieces of 10 ms, as [`SOUND_RATE`](raindrop_media_api::SOUND_RATE) says.
    pub fn start(
        sound: &ShareSound,
        window: Option<u64>,
        take: impl Fn(&[u8]) + Send + 'static,
    ) -> Result<Self, String> {
        let whose = match sound {
            ShareSound::Everything => Whose::Everybody,
            ShareSound::Program { id } => Whose::Program(id.clone()),
            ShareSound::Window => Whose::Family(window.and_then(owner).ok_or("nobody knows whose window it is")?),
        };
        Ok(Self {
            _hearing: Hearing::start(whose, take)?,
        })
    }
}
