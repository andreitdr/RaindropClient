//! What the app and the call engine say to each other, and how the app gets hold of the engine.
//!
//! On Windows, Linux and Android the engine is a shared library of its own, loaded when a call starts (see
//! `docs/architecture.md` for why). So everything crosses a small C interface: a [`Command`] or an [`Event`] as
//! JSON, with an optional run of bytes beside it for what would be wasteful to write as text.

use std::{
    collections::{BTreeMap, BTreeSet},
    ffi::c_void,
};

use serde::{Deserialize, Serialize};

/// Raised with every change to what crosses the interface. The app refuses an engine of another version.
pub const VERSION: u32 = 5;

/// The name of the engine's one entry point, a function of type [`Entry`].
pub const ENTRY: &str = "raindrop_media";

pub type Entry = extern "C" fn() -> *const Library;

pub type Headers = Vec<(String, String)>;

/// A picture that moves, as the app draws it: somebody's camera or what they share, or one of this device's own.
pub type FeedId = u64;

/// What the app tells the engine. Those that say how things are to be, such as [`Hear`](Self::Hear), say all of it each
/// time, and hold from then on, also for whoever joins later.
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
    SetMicrophone {
        on: bool,
    },
    SetSound(Sound),
    /// Answered with [`Event::Devices`].
    ListDevices,
    Hear(Hearing),
    See(Seeing),
    /// How large a feed is on the screen, in pixels. `None` once nobody sees it, and then nothing is sent for it either.
    Draw {
        feed: FeedId,
        size: Option<Size>,
        pixels: Pixels,
    },
    /// Sends the camera, or changes how. Its pictures come as [`Frame`](Self::Frame)s.
    StartCamera(Camera),
    StopCamera,
    /// Another effect on a camera that is on, or on its preview.
    SetEffect {
        on: Lens,
        effect: Effect,
    },
    /// Shows the camera to the person alone, with an effect to try. It has nothing to do with a call.
    StartPreview(Effect),
    StopPreview,
    /// Sends a screen or a window. Its pictures come as [`Frame`](Self::Frame)s too.
    StartShare {
        quality: ShareQuality,
    },
    SetShareQuality(ShareQuality),
    StopShare,
    /// Sends the sound of what is shared too, or no longer. It comes as [`Heard`](Self::Heard).
    SetShareSound {
        on: bool,
    },
    /// Whether the sound of a share may go out in two versions: only when everybody in the call picks one of them, as they
    /// would hear both otherwise. It is not so until it is said.
    SplitShareSound(bool),
    /// One picture that the app took, its pixels beside this without any gaps.
    Frame {
        from: Lens,
        size: Size,
        pixels: Pixels,
    },
    /// Some of a share's sound beside this, as [`SOUND_RATE`] says.
    Heard,

    // Windows and Linux, where the engine also takes the pictures. It hands them to the app like any system would,
    // which decides where they go.
    /// Answered with [`Event::Cameras`].
    ListCameras,
    /// Answered with [`Event::Opened`]. Another takes the place of the one before.
    OpenCamera {
        /// `None` for the first there is.
        device: Option<String>,
        size: Size,
        frame_rate: u32,
    },
    CloseCamera,
    /// Answered with [`Event::Screens`].
    ListScreens,
    /// Answered with [`Event::Opened`]. Another takes the place of the one before.
    OpenScreen {
        id: String,
        frame_rate: u32,
        sound: Option<ShareSound>,
    },
    CloseScreen,
    /// Has the sound of the screen that is open come too, or no longer, while its picture goes on. Answered with
    /// [`Event::SoundOpened`].
    SetScreenSound(Option<ShareSound>),
    /// Answered with [`Event::Playing`].
    ListPlaying,
}

/// What is heard of a share. None of it ever has this app's own sound in it, or a call would hear itself.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ShareSound {
    /// All that this device plays, but for this app.
    Everything,
    /// What the program plays whose window is shared.
    Window,
    /// What one program plays, by its id in [`Event::Playing`]: where the system does not say whose a window is.
    Program { id: String },
}

/// How often a second the sound of a share is measured, for each of its two channels in turns, as 16-bit numbers in
/// the machine's own order.
pub const SOUND_RATE: u32 = 48_000;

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
    /// Says that the engine begins to join: what comes before it belongs to a call that is over.
    Joining {
        id: u64,
    },
    Joined,
    /// The call is over, or never began.
    Left {
        why: Left,
        reason: String,
    },
    /// Whether media flows. While it does not, the engine tries to get the connection back.
    Connection {
        is_up: bool,
    },
    /// What the media server takes from this device now.
    Rights(Rights),
    /// Whether the microphone could be opened. While it does not work the call goes on, but nobody hears this device.
    Microphone {
        works: bool,
    },
    Encryption(Encryption),
    Speaking {
        members: BTreeSet<String>,
    },
    Feeds(Feeds),
    /// Whether the camera is being sent. It may end by itself.
    Camera {
        is_on: bool,
        why: Option<Stopped>,
    },
    /// Whether the screen is.
    Share {
        is_on: bool,
        why: Option<Stopped>,
    },
    /// What really goes out of a share, every two seconds.
    Sending(Sending),
    /// How the effect on the camera, or on its preview, is doing.
    Effect {
        on: Lens,
        state: EffectState,
    },
    /// Somebody's camera or share could not be received, though it was tried twice.
    NotReceived {
        member: String,
    },
    /// One picture of a feed that is drawn, its pixels beside this without any gaps.
    Picture {
        feed: FeedId,
        size: Size,
        /// Clockwise, in degrees: how it has to be turned to be upright.
        turned: u16,
    },
    Devices {
        microphones: Vec<Device>,
        speakers: Vec<Device>,
    },
    /// The sound of a share is no longer sent, while its picture goes on.
    ShareSoundStopped {
        why: Stopped,
    },
    Cameras {
        cameras: Vec<CameraDevice>,
    },
    /// Their pictures are beside this, one after the other.
    Screens {
        screens: Vec<Screen>,
    },
    /// Whether the camera or the screen that was asked for gives pictures now.
    Opened {
        what: Lens,
        /// Whether the sound that was wanted comes too.
        has_sound: bool,
        /// Why it does not, in the system's words.
        error: Option<String>,
    },
    /// One picture it took, its pixels beside this without any gaps.
    Taken {
        by: Lens,
        size: Size,
        pixels: Pixels,
    },
    /// Some of the sound of what is open beside this, as [`SOUND_RATE`] says.
    TakenSound,
    /// Whether the sound that was asked for while the screen was open already comes now.
    SoundOpened {
        has_sound: bool,
    },
    /// The programs that play something.
    Playing {
        programs: Vec<Program>,
    },
    /// The camera or the screen went by itself.
    Ended {
        what: Lens,
    },
    /// For the app's own log: a library that is loaded has none.
    Log {
        level: LogLevel,
        /// The part of the engine that says so.
        of: String,
        line: String,
    },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum LogLevel {
    Error,
    Warning,
    Info,
    Debug,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Join {
    /// Another one each time, to tell what is said of this call from what is still said of the last one.
    pub id: u64,
    pub url: String,
    pub token: String,
    pub key: Option<MediaKey>,
    pub microphone: bool,
    pub sound: Sound,
    pub hearing: Hearing,
    pub seeing: Seeing,
}

/// The sound devices, and what is done to the microphone's sound.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Sound {
    /// `None` for the system's own choice, as on phones, which route sound by themselves.
    pub microphone: Option<String>,
    pub speaker: Option<String>,
    pub cancels_echo: bool,
    pub suppresses_noise: bool,
    pub evens_volume: bool,
    /// For tests: no device is opened, and a steady tone is sent in the place of the microphone's sound.
    pub is_tone: bool,
}

/// How loud each member plays here: 0 is silent, 1 as sent, and up to 10 is louder.
#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Hearing {
    /// For whoever is not named below.
    pub usual: f64,
    pub voices: BTreeMap<String, f64>,
    /// The sound of what they share.
    pub shares: BTreeMap<String, f64>,
}

/// Whose video is wanted, before anybody asks how large it is drawn.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Seeing {
    /// Every camera is, but for these.
    pub hidden_cameras: BTreeSet<String>,
    /// No share is, but for these.
    pub watched_shares: BTreeMap<String, Version>,
}

/// Which of the versions of a share is wanted at most.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Version {
    /// The largest that the connection carries.
    #[default]
    Automatic,
    High,
    Medium,
    Low,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct Size {
    pub width: u32,
    pub height: u32,
}

/// How the pixels of a picture are written.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Pixels {
    /// Brightness, then both colours in turns at half the size. What Apple's cameras give and its layers draw.
    Nv12,
    /// Brightness, then one colour and the other at half the size.
    I420,
    /// Four bytes each: red, green, blue and an opacity that is always whole.
    Rgba,
    /// The same with blue first, as desktops give their screens.
    Bgra,
}

impl Pixels {
    /// How many bytes a picture of this size takes.
    pub fn length(self, size: Size) -> usize {
        let (width, height) = (size.width as usize, size.height as usize);
        match self {
            Self::Nv12 | Self::I420 => width * height + 2 * width.div_ceil(2) * height.div_ceil(2),
            Self::Rgba | Self::Bgra => width * height * 4,
        }
    }
}

/// Where a picture comes from on this device.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Lens {
    Camera,
    Preview,
    Screen,
}

impl Lens {
    pub const ALL: [Self; 3] = [Self::Camera, Self::Preview, Self::Screen];

    /// This device's own feeds have the same numbers for good. Those of others begin after them.
    pub const fn feed(self) -> FeedId {
        match self {
            Self::Camera => 1,
            Self::Preview => 2,
            Self::Screen => 3,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Camera {
    /// How high its pictures are at most.
    pub height: u32,
    pub effect: Effect,
}

#[derive(Clone, Debug, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Effect {
    #[default]
    None,
    /// From 0 to 1.
    Blur { strength: f32 },
    /// The picture at this path takes the background's place.
    Picture { path: String },
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EffectState {
    /// The first pictures go through untouched, as finding the person in them takes a moment.
    Starting,
    Running,
    /// Something was given up to keep up.
    Reduced,
    /// The camera goes on without it.
    Failed {
        reason: String,
    },
}

impl Camera {
    /// The size that a camera of this height is asked for, and how many pictures a second.
    pub fn asked(height: u32) -> (Size, u32) {
        let (width, height, frame_rate) = match height {
            720.. => (1280, 720, 30),
            540.. => (960, 540, 25),
            _ => (640, 360, 20),
        };
        (Size { width, height }, frame_rate)
    }
}

/// The most a share is sent at.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ShareQuality {
    /// 480, 720 or 1080.
    pub height: u32,
    pub frame_rate: u32,
    /// What to give up first when the connection is short: a document keeps its sharpness and drops pictures.
    pub is_document: bool,
}

impl ShareQuality {
    /// What its pictures have to fit into, whichever way that is turned.
    pub fn room(self) -> Size {
        let (width, height) = match self.height {
            1080.. => (1920, 1080),
            720.. => (1280, 720),
            _ => (854, 480),
        };
        Size { width, height }
    }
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

/// Why a call is over.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Left {
    /// The app said so.
    HungUp,
    /// The same person joined from another device.
    Replaced,
    Removed,
    Ended,
    /// Nobody decided it: the connection went and did not come back, or there never was one.
    Lost,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Rights {
    pub microphone: bool,
    pub camera: bool,
    pub screen: bool,
    pub screen_sound: bool,
}

/// Whether anybody but the members can hear or see the call.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Encryption {
    #[default]
    None,
    Active,
    /// Somebody's media is not encrypted, or not with this key. It is neither played nor shown.
    Degraded,
}

/// Every feed there is to draw, this device's own first, and who else sends something.
#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Feeds {
    pub feeds: Vec<Feed>,
    /// Members whose camera is not to be trusted.
    pub untrusted_cameras: BTreeSet<String>,
    /// Members who share something, watched or not.
    pub shares: BTreeSet<String>,
    pub untrusted_shares: BTreeSet<String>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Feed {
    pub id: FeedId,
    /// `None` for this device's own.
    pub member: Option<String>,
    pub of: Lens,
}

/// Why a camera or a share stopped by itself.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Stopped {
    /// The media server no longer takes it.
    NotAllowed,
    /// It would have gone out for the media server to see.
    NotEncrypted,
    Failed {
        reason: String,
    },
}

/// What goes out of a share: the largest version, and what all of them cost together.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct Sending {
    /// `None` while nobody watches, as then nothing is sent.
    pub size: Option<Size>,
    pub frame_rate: u32,
    pub bits_per_second: u64,
    pub limited_by: Option<Limit>,
    /// `None` without any.
    pub sound: Option<SentSound>,
}

/// How the sound of a share goes out.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SentSound {
    Stereo,
    /// The connection carries no more.
    Mono,
}

/// Why less goes out than was asked for.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Limit {
    Connection,
    Device,
    /// Nobody draws it any larger.
    Viewers,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct CameraDevice {
    pub id: String,
    pub name: String,
    /// It looks at the person, who then expects to see themself as in a mirror.
    pub is_front: bool,
}

/// A screen or a window that can be shared.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Screen {
    pub id: String,
    /// What the system calls it. Empty when it has no name.
    pub name: String,
    pub is_window: bool,
    /// Why its sound cannot come with it.
    pub no_sound: Option<NoSound>,
    /// Where the program is on the disk that a window belongs to, if that is known.
    pub path: Option<String>,
    /// How many bytes its small picture takes, a JPEG.
    pub picture: Option<u32>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum NoSound {
    /// Nothing on this system takes sound apart, so the call would be in it.
    NotHere,
    /// Newer versions of this system can.
    NeedsNewerSystem,
    /// The server takes no sound with a screen.
    OldServer,
    /// The system does not say which program the window belongs to. The person can, out of [`Event::Playing`].
    ProgramUnknown,
    /// The system hands out sound only with the whole screen, and did not say what is shared now.
    OnlyFromTheStart,
    /// A browser plays all its tabs as one. This one can share a single tab, sound and all.
    SharesTabs,
    /// A browser plays all its tabs as one, and this one has no way to take them apart.
    MixesTabs,
    /// A browser of a kind that this app knows nothing of.
    UnknownBrowser,
    /// The browser was told not to share the tab's sound.
    TabIsSilent,
    /// The call would hear itself.
    OwnWindow,
    /// The window's program has started this one, and its sound comes with that of all it started.
    IncludesThisApp,
    WindowClosed,
}

/// A program that plays something.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Program {
    pub id: String,
    pub name: String,
    /// Where it is on the disk, if that is known.
    pub path: Option<String>,
}

/// A microphone or a speaker.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Device {
    pub id: String,
    pub name: String,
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

    #[test]
    fn a_picture_with_an_odd_size_has_room_for_its_last_colours() {
        let size = Size { width: 5, height: 3 };
        assert_eq!(Pixels::Nv12.length(size), 15 + 2 * 3 * 2);
        assert_eq!(Pixels::Rgba.length(size), 60);
    }
}
