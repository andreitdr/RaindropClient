//! Windows and Linux: the call engine takes the pictures too, as WebRTC knows how to there.

use std::{sync::Arc, time::Duration};

use async_trait::async_trait;
use parking_lot::Mutex;
use raindrop_media_api::{Command, Event as Said, Lens, Screen};
use tokio::{sync::oneshot, time::timeout};

use super::{
    capture::{
        CameraDevice, CameraWanted, Capture, Film, Program, ScreenSource, ScreenStarted, ScreenWanted, ScreensError,
        ShareSound,
    },
    engine::{Engine, EngineError},
};

/// How long the engine may take to say which there are.
const TO_LIST: Duration = Duration::from_secs(20);

type Opened = Result<ScreenStarted, String>;

pub(super) struct EngineCapture {
    engine: Box<dyn Fn() -> Result<Arc<dyn Engine>, EngineError> + Send + Sync>,
    camera: Slot,
    screen: Slot,
    cameras: Mutex<Vec<oneshot::Sender<Vec<CameraDevice>>>>,
    screens: Mutex<Vec<oneshot::Sender<Vec<ScreenSource>>>>,
    playing: Mutex<Vec<oneshot::Sender<Vec<Program>>>>,
    sounds: Mutex<Vec<oneshot::Sender<bool>>>,
}

/// What a camera or a screen gives, and whoever waits for it to begin.
#[derive(Default)]
struct Slot {
    film: Mutex<Option<Arc<Film>>>,
    waiting: Mutex<Option<oneshot::Sender<Opened>>>,
}

impl EngineCapture {
    pub fn new(engine: impl Fn() -> Result<Arc<dyn Engine>, EngineError> + Send + Sync + 'static) -> Self {
        Self {
            engine: Box::new(engine),
            camera: Slot::default(),
            screen: Slot::default(),
            cameras: Mutex::default(),
            screens: Mutex::default(),
            playing: Mutex::default(),
            sounds: Mutex::default(),
        }
    }

    fn slot(&self, lens: Lens) -> &Slot {
        match lens {
            Lens::Camera | Lens::Preview => &self.camera,
            Lens::Screen => &self.screen,
        }
    }

    fn film(&self, lens: Lens) -> Option<Arc<Film>> {
        self.slot(lens).film.lock().clone()
    }

    /// Returns what is about something else.
    pub fn hear(&self, said: Said, data: &[u8]) -> Option<Said> {
        match said {
            Said::Taken { by, size, pixels } => {
                if let Some(film) = self.film(by) {
                    film.take(size, pixels, data);
                }
            }
            Said::TakenSound => {
                if let Some(film) = self.film(Lens::Screen) {
                    film.hear(data);
                }
            }
            Said::Ended { what } => {
                if let Some(film) = self.film(what) {
                    film.ended();
                }
            }
            Said::Opened { what, has_sound, error } => {
                let started = ScreenStarted {
                    has_sound,
                    no_sound: None,
                };
                if let Some(waiting) = self.slot(what).waiting.lock().take() {
                    let _ = waiting.send(error.map_or(Ok(started), Err));
                }
            }
            Said::Cameras { cameras } => {
                for asked in self.cameras.lock().drain(..) {
                    let _ = asked.send(cameras.clone());
                }
            }
            Said::Screens { screens } => {
                let screens = with_pictures(screens, data);
                for asked in self.screens.lock().drain(..) {
                    let _ = asked.send(screens.clone());
                }
            }
            Said::Playing { programs } => {
                for asked in self.playing.lock().drain(..) {
                    let _ = asked.send(programs.clone());
                }
            }
            Said::SoundOpened { has_sound } => {
                for asked in self.sounds.lock().drain(..) {
                    let _ = asked.send(has_sound);
                }
            }
            said => return Some(said),
        }
        None
    }

    async fn ask<T>(&self, asked: &Mutex<Vec<oneshot::Sender<T>>>, command: Command) -> Result<T, String> {
        let engine = (self.engine)().map_err(|error| error.to_string())?;
        let (asking, answer) = oneshot::channel();
        asked.lock().push(asking);
        engine.say(&command, &[]);
        let answered = timeout(TO_LIST, answer).await;
        answered
            .ok()
            .and_then(Result::ok)
            .ok_or_else(|| "the system does not say".into())
    }

    async fn open(&self, lens: Lens, film: Film, command: Command) -> Opened {
        let engine = (self.engine)().map_err(|error| error.to_string())?;
        let (waiting, opened) = oneshot::channel();
        let slot = self.slot(lens);
        *slot.film.lock() = Some(Arc::new(film));
        // Whoever waited for the one before is told that it did not come.
        *slot.waiting.lock() = Some(waiting);
        engine.say(&command, &[]);
        let opened = opened.await.unwrap_or_else(|_| Err("another was chosen".into()));
        if opened.is_err() {
            *slot.film.lock() = None;
        }
        opened
    }

    fn close(&self, lens: Lens, command: &Command) {
        let slot = self.slot(lens);
        let was_open = slot.film.lock().take().is_some();
        slot.waiting.lock().take();
        if was_open && let Ok(engine) = (self.engine)() {
            engine.say(command, &[]);
        }
    }
}

fn with_pictures(screens: Vec<Screen>, mut data: &[u8]) -> Vec<ScreenSource> {
    let screens = screens.into_iter().map(|screen| {
        let picture = screen.picture.and_then(|length| {
            let (picture, rest) = data.split_at_checked(length as usize)?;
            data = rest;
            Some(picture.into())
        });
        ScreenSource {
            id: screen.id,
            name: screen.name,
            is_window: screen.is_window,
            no_sound: screen.no_sound,
            path: screen.path,
            picture,
        }
    });
    screens.collect()
}

#[async_trait]
impl Capture for EngineCapture {
    async fn cameras(&self) -> Vec<CameraDevice> {
        let listed = self.ask(&self.cameras, Command::ListCameras).await;
        listed
            .inspect_err(|why| log::warn!("the cameras are not known: {why}"))
            .unwrap_or_default()
    }

    async fn start_camera(&self, wanted: CameraWanted, film: Film) -> Result<(), String> {
        let command = Command::OpenCamera {
            device: wanted.device,
            size: wanted.size,
            frame_rate: wanted.frame_rate,
        };
        self.open(Lens::Camera, film, command).await.map(drop)
    }

    async fn stop_camera(&self) {
        self.close(Lens::Camera, &Command::CloseCamera);
    }

    async fn screens(&self) -> Result<Vec<ScreenSource>, ScreensError> {
        let listed = self.ask(&self.screens, Command::ListScreens).await;
        listed.map_err(ScreensError::Failed)
    }

    async fn prepare_screen(&self, _: Option<&str>, _: bool) -> Result<bool, String> {
        Ok(true)
    }

    async fn start_screen(&self, wanted: ScreenWanted, film: Film) -> Result<ScreenStarted, String> {
        let command = Command::OpenScreen {
            id: wanted.id.ok_or("nothing was chosen")?,
            frame_rate: wanted.frame_rate,
            sound: wanted.sound,
        };
        self.open(Lens::Screen, film, command).await
    }

    async fn set_screen_sound(&self, sound: Option<ShareSound>) -> bool {
        let opened = self.ask(&self.sounds, Command::SetScreenSound(sound)).await;
        opened
            .inspect_err(|why| log::warn!("the sound of the share is not known: {why}"))
            .unwrap_or_default()
    }

    async fn playing(&self) -> Vec<Program> {
        let listed = self.ask(&self.playing, Command::ListPlaying).await;
        listed
            .inspect_err(|why| log::warn!("what plays is not known: {why}"))
            .unwrap_or_default()
    }

    async fn stop_screen(&self) {
        self.close(Lens::Screen, &Command::CloseScreen);
    }

    // A computer plays a call like anything else.
    async fn begin_sound(&self, _: bool) -> bool {
        true
    }

    fn set_loud(&self, _: bool) {}

    fn end_sound(&self) {}
}
