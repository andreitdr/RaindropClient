//! What the app and the call engine say to each other, and how the app gets hold of the engine.
//!
//! On Windows, Linux and Android the engine is a shared library of its own, loaded when a call starts (see
//! `docs/architecture.md` for why). So everything crosses a small C interface: a [`Command`] or an [`Event`] as
//! JSON, with an optional run of bytes beside it for what would be wasteful to write as text.

use std::ffi::c_void;

use serde::{Deserialize, Serialize};

/// Raised with every change to what crosses the interface. The app refuses an engine of another version.
pub const VERSION: u32 = 1;

/// The name of the engine's one entry point, a function of type [`Entry`].
pub const ENTRY: &str = "raindrop_media";

pub type Entry = extern "C" fn() -> *const Library;

pub type Headers = Vec<(String, String)>;

/// What the app tells the engine.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Command {
    /// A socket asked for with [`Event::OpenSocket`] is open.
    SocketOpened {
        id: u64,
    },
    /// The bytes beside this arrived on a socket.
    SocketReceived {
        id: u64,
    },
    SocketClosed {
        id: u64,
        reason: String,
    },
    /// The answer to [`Event::Request`], its body beside it.
    Responded {
        id: u64,
        status: u16,
        headers: Headers,
    },
    RequestFailed {
        id: u64,
        reason: String,
    },
    Join(Join),
    /// The key and slot to send with from now on. Earlier keys stay usable for what is still on its way.
    SetKey(MediaKey),
    Leave,
}

/// What the engine tells the app.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Event {
    /// Open a web socket, checked like every connection to that server.
    OpenSocket {
        id: u64,
        url: String,
        headers: Headers,
    },
    /// Send the bytes beside this.
    SendFrame {
        id: u64,
    },
    CloseSocket {
        id: u64,
    },
    /// Make one request over HTTP, with the bytes beside this as its body.
    Request {
        id: u64,
        post: bool,
        url: String,
        headers: Headers,
    },
    Joined,
    /// The call is over, or never began.
    Left {
        reason: String,
    },
    /// The call goes on, but nobody hears this device.
    MicrophoneFailed {
        reason: String,
    },
    /// Whether what `member` sends can be decrypted with the call's key.
    Encryption {
        member: String,
        trusted: bool,
    },
    Speaking {
        members: Vec<String>,
    },
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Join {
    pub url: String,
    pub token: String,
    pub key: Option<MediaKey>,
    pub microphone: bool,
}

/// A key that encrypts a call's media, and the slot of the key ring it belongs in.
#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct MediaKey {
    pub key: Vec<u8>,
    pub slot: u8,
}

impl std::fmt::Debug for MediaKey {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "MediaKey {{ slot: {} }}", self.slot)
    }
}

/// Who the engine reports to. `on_event` is called from the engine's own threads until [`Library::stop`] returns,
/// with JSON and then the bytes beside it, both valid only during the call.
#[derive(Clone, Copy)]
#[repr(C)]
pub struct Host {
    pub context: *const c_void,
    pub on_event: unsafe extern "C" fn(*const c_void, *const u8, usize, *const u8, usize),
}

// SAFETY: whoever makes a `Host` promises that `on_event` may be called with `context` from any thread.
unsafe impl Send for Host {}
unsafe impl Sync for Host {}

/// The engine's functions.
#[repr(C)]
pub struct Library {
    pub version: u32,
    /// Starts the engine and returns its handle.
    pub start: unsafe extern "C" fn(Host) -> *mut c_void,
    /// Hands it a [`Command`] as JSON, and the bytes beside it.
    pub command: unsafe extern "C" fn(*mut c_void, *const u8, usize, *const u8, usize),
    /// Ends the call, if there is one, and frees the handle.
    pub stop: unsafe extern "C" fn(*mut c_void),
}

/// The bytes a pointer and a length name, or none for a null pointer.
///
/// # Safety
/// `data` must point to `length` readable bytes for as long as `'a`, or be null.
pub unsafe fn bytes<'a>(data: *const u8, length: usize) -> &'a [u8] {
    if data.is_null() {
        &[]
    } else {
        // SAFETY: promised by the caller.
        unsafe { std::slice::from_raw_parts(data, length) }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keys_are_never_written_to_a_log() {
        let command = Command::SetKey(MediaKey {
            key: vec![77; 32],
            slot: 3,
        });
        assert_eq!(format!("{command:?}"), "SetKey(MediaKey { slot: 3 })");
        let written = serde_json::to_vec(&command).unwrap();
        assert_eq!(serde_json::from_slice::<Command>(&written).unwrap(), command);
    }
}
