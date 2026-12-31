//! What a call asks of the system: its cameras, its screens, and where sound comes out of a phone.

use async_trait::async_trait;
use raindrop_media_api::{Pixels, Size};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CameraDevice {
    pub id: String,
    pub name: String,
    /// It looks at the person, who then expects to see themself as in a mirror.
    pub is_front: bool,
}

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
    /// A window's, when the person agreed to it.
    pub with_sound: bool,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct ScreenStarted {
    /// Whether the sound that was wanted comes too.
    pub has_sound: bool,
}

type Take = dyn Fn(Size, Pixels, &[u8]) + Send + Sync;

/// Takes the pictures. Cameras and screens may give them on any thread.
pub struct Film {
    take: Box<Take>,
    end: Box<dyn Fn() + Send + Sync>,
}

impl Film {
    pub fn new(
        take: impl Fn(Size, Pixels, &[u8]) + Send + Sync + 'static,
        end: impl Fn() + Send + Sync + 'static,
    ) -> Self {
        Self {
            take: Box::new(take),
            end: Box::new(end),
        }
    }

    /// `bytes` are the picture's rows, without gaps.
    pub fn take(&self, size: Size, pixels: Pixels, bytes: &[u8]) {
        (self.take)(size, pixels, bytes);
    }

    /// The system ended it, or the person did outside of the app: the window closed, the camera went.
    pub fn ended(&self) {
        (self.end)();
    }
}

/// Each starts one thing at a time: what is started takes the place of what was before.
#[async_trait]
pub trait Capture: Send + Sync {
    async fn cameras(&self) -> Vec<CameraDevice>;

    /// Asks the person for leave first, if the system wants that. Fails with why there are no pictures.
    async fn start_camera(&self, wanted: CameraWanted, film: Film) -> Result<(), String>;

    async fn stop_camera(&self);

    /// Phones: the system's own question whether the screen may be seen. It comes before anybody is told that
    /// something is shared. Returns whether it may.
    async fn prepare_screen(&self) -> bool;

    async fn start_screen(&self, wanted: ScreenWanted, film: Film) -> Result<ScreenStarted, String>;

    /// Also takes back what [`prepare_screen`](Self::prepare_screen) got, when nothing came of it.
    async fn stop_screen(&self);

    /// The system is to make room for a call's sound, on a phone. Called again when it is to come out of the
    /// loudspeaker, or no longer.
    fn begin_sound(&self, is_loud: bool);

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

    async fn prepare_screen(&self) -> bool {
        true
    }

    async fn start_screen(&self, _: ScreenWanted, _: Film) -> Result<ScreenStarted, String> {
        Err("this device shares no screen".into())
    }

    async fn stop_screen(&self) {}

    fn begin_sound(&self, _: bool) {}

    fn end_sound(&self) {}
}
