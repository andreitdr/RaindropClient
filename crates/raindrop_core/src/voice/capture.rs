//! What a call asks of the system: its cameras, its screens, and where sound comes out of a phone.

use std::sync::Arc;

use async_trait::async_trait;
pub use raindrop_media_api::{CameraDevice, NoSound, Program, ShareSound};
use raindrop_media_api::{Pixels, Size};
use tokio::runtime::Handle;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CameraWanted {
    /// `None` for the system's own choice, which on a phone is the one in front.
    pub device: Option<String>,
    pub size: Size,
    pub frame_rate: u32,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ScreenWanted {
    /// Of a screen or a window, as the system names it. `None` on a phone, which shares all there is on its screen.
    pub id: Option<String>,
    pub size: Size,
    pub frame_rate: u32,
    /// What is heard of it, when the person agreed to that.
    pub sound: Option<ShareSound>,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ScreenStarted {
    /// Whether the sound that was wanted comes too.
    pub has_sound: bool,
    /// Why it cannot be had later either, when only the system's answer to the person could tell.
    pub no_sound: Option<NoSound>,
}

type Take = dyn Fn(Size, Pixels, &[u8]) + Send + Sync;
type Hear = dyn Fn(&[u8]) + Send + Sync;

/// Takes the pictures, and the sound of a share. Cameras and screens may give them on any thread.
pub struct Film {
    take: Box<Take>,
    hear: Box<Hear>,
    end: Box<dyn Fn() + Send + Sync>,
    /// Where it was made. The system knows nothing of runtimes when it says that it is over.
    runtime: Option<Handle>,
}

impl Film {
    pub fn new(
        take: impl Fn(Size, Pixels, &[u8]) + Send + Sync + 'static,
        end: impl Fn() + Send + Sync + 'static,
    ) -> Self {
        Self {
            take: Box::new(take),
            hear: Box::new(|_| {}),
            end: Box::new(end),
            runtime: Handle::try_current().ok(),
        }
    }

    #[must_use]
    pub fn hearing(self, hear: impl Fn(&[u8]) + Send + Sync + 'static) -> Self {
        Self {
            hear: Box::new(hear),
            ..self
        }
    }

    /// `bytes` are the picture's rows, without gaps.
    pub fn take(&self, size: Size, pixels: Pixels, bytes: &[u8]) {
        (self.take)(size, pixels, bytes);
    }

    /// 10 ms of the share's sound, as [`SOUND_RATE`](raindrop_media_api::SOUND_RATE) says.
    pub fn hear(&self, sound: &[u8]) {
        (self.hear)(sound);
    }

    /// The system ended it, or the person did outside of the app: the window closed, the camera went.
    pub fn ended(&self) {
        let _entered = self.runtime.as_ref().map(Handle::enter);
        (self.end)();
    }
}

/// A screen or a window that can be shared.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ScreenSource {
    pub id: String,
    /// What the system calls it. Empty when it has no name.
    pub name: String,
    pub is_window: bool,
    /// Why its sound cannot come with it.
    pub no_sound: Option<NoSound>,
    /// Where the program is on the disk that a window belongs to, if that is known.
    pub path: Option<String>,
    /// A small picture of it, as a JPEG or a PNG.
    pub picture: Option<Arc<[u8]>>,
}

#[derive(Clone, Debug, PartialEq, Eq, thiserror::Error)]
pub enum ScreensError {
    /// The person has to allow it in the system's settings.
    #[error("this app may not see the screen")]
    NotAllowed,
    #[error("{0}")]
    Failed(String),
}

/// Each starts one thing at a time: what is started takes the place of what was before.
#[async_trait]
pub trait Capture: Send + Sync {
    /// Before the engine is started for the first time. Android's finds the sound devices through the app.
    fn load_engine(&self) {}

    async fn cameras(&self) -> Vec<CameraDevice>;

    /// Asks the person for leave first, if the system wants that. Fails with why there are no pictures.
    async fn start_camera(&self, wanted: CameraWanted, film: Film) -> Result<(), String>;

    async fn stop_camera(&self);

    /// Computers: everything that can be shared right now, but for this app's own windows.
    async fn screens(&self) -> Result<Vec<ScreenSource>, ScreensError>;

    /// The system's own question whether the screen may be seen, on a phone, and a browser's which tab it is to be. It
    /// comes before anybody is told that something is shared. Returns whether the person agrees.
    async fn prepare_screen(&self, id: Option<&str>, with_sound: bool) -> Result<bool, String>;

    async fn start_screen(&self, wanted: ScreenWanted, film: Film) -> Result<ScreenStarted, String>;

    /// Has the sound of what is shared now come too, or no longer. The picture goes on without a break. Returns whether
    /// it comes.
    async fn set_screen_sound(&self, sound: Option<ShareSound>) -> bool;

    /// Phones: why the sound of the whole screen cannot be shared.
    fn no_sound(&self) -> Option<NoSound> {
        None
    }

    /// The programs that play something, where the person has to say which is meant.
    async fn playing(&self) -> Vec<Program> {
        Vec::new()
    }

    /// Also takes back what [`prepare_screen`](Self::prepare_screen) got, when nothing came of it.
    async fn stop_screen(&self);

    /// Asks the person for the microphone, if the system wants that, and has a phone make room for a call's sound.
    /// Returns whether the person may be heard. Called again for another try.
    async fn begin_sound(&self, is_loud: bool) -> bool;

    /// Phones: the sound is to come out of the loudspeaker, or no longer.
    fn set_loud(&self, is_loud: bool);

    fn end_sound(&self);
}

/// Of a system without any, and of tests.
pub struct NoCapture;

#[async_trait]
impl Capture for NoCapture {
    async fn cameras(&self) -> Vec<CameraDevice> {
        Vec::new()
    }

    async fn start_camera(&self, _: CameraWanted, _: Film) -> Result<(), String> {
        Err("this device has no camera".into())
    }

    async fn stop_camera(&self) {}

    async fn screens(&self) -> Result<Vec<ScreenSource>, ScreensError> {
        Ok(Vec::new())
    }

    async fn prepare_screen(&self, _: Option<&str>, _: bool) -> Result<bool, String> {
        Ok(true)
    }

    async fn start_screen(&self, _: ScreenWanted, _: Film) -> Result<ScreenStarted, String> {
        Err("this device shares no screen".into())
    }

    async fn set_screen_sound(&self, _: Option<ShareSound>) -> bool {
        false
    }

    async fn stop_screen(&self) {}

    async fn begin_sound(&self, _: bool) -> bool {
        true
    }

    fn set_loud(&self, _: bool) {}

    fn end_sound(&self) {}
}
