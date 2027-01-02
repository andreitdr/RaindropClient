//! People in a call, with a camera and a window that are painted as they go.

use std::{
    net::SocketAddr,
    sync::{Arc, OnceLock},
    time::{Duration, Instant},
};

use async_trait::async_trait;
use parking_lot::Mutex;
use raindrop_core::{
    app::Raindrop,
    device_sync::finding::NoDiscovery,
    servers::OpenServer,
    voice::{
        CallHost, ShareWanted,
        capture::{
            CameraDevice, CameraWanted, Capture, Film, ScreenSource, ScreenStarted, ScreenWanted, ScreensError,
            ShareSound,
        },
    },
};
use raindrop_media_api::{Pixels, SOUND_RATE, Size};
use tempfile::TempDir;
use tokio::{task::JoinHandle, time::interval};

use crate::{join, start, until};

/// What Bob shares.
pub const WINDOW: &str = "Blueprints";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Scene {
    /// Somebody in front of an evening sky, who does not sit still.
    Camera,
    /// A drawing with a line that goes across.
    Screen,
}

/// How a scene looks now, as red, green, blue and opacity.
pub fn paint(scene: Scene, size: Size) -> Vec<u8> {
    static BEGAN: OnceLock<Instant> = OnceLock::new();
    let now = BEGAN.get_or_init(Instant::now).elapsed().as_secs_f32();
    let (width, height) = (size.width as f32, size.height as f32);
    let mut pixels = Vec::with_capacity(size.width as usize * size.height as usize * 4);
    let sway = (now * 1.3).sin() * 0.04;
    for row in 0..size.height {
        for column in 0..size.width {
            let (x, y) = ((column as f32 + 0.5) / width, (row as f32 + 0.5) / height);
            let from = |to_x: f32, to_y: f32| ((x - to_x) * width / height).hypot(y - to_y);
            let color = match scene {
                Scene::Camera if from(0.5 + sway, 0.42) < 0.17 => [0xE8, 0xB8, 0x94],
                Scene::Camera if from(0.5 + sway / 2., 1.05) < 0.42 => [0x2F, 0x5D, 0x62],
                Scene::Camera => [(90. + 120. * y) as u8, (80. + 60. * y) as u8, (140. - 40. * y) as u8],
                Scene::Screen if (x - (now / 6.) % 1.).abs() < 0.003 => [0xFF, 0xC8, 0x57],
                Scene::Screen if (x * 16.).fract() < 0.03 || (y * 9.).fract() < 0.03 => [0x3E, 0x6E, 0xA8],
                Scene::Screen if (from(0.5, 0.5) - 0.3).abs() < 0.006 => [0xF4, 0xF7, 0xFB],
                Scene::Screen => [0x1B, 0x3A, 0x5C],
            };
            pixels.extend([color[0], color[1], color[2], 255]);
        }
    }
    pixels
}

/// A system whose camera and window are painted.
#[derive(Default)]
struct Painted {
    camera: Mutex<Option<JoinHandle<()>>>,
    screen: Mutex<Option<JoinHandle<()>>>,
    film: Mutex<Option<Arc<Film>>>,
    sound: Mutex<Option<JoinHandle<()>>>,
}

/// What plays in Bob's window: two notes in turns, which nobody takes for the one tone that he speaks with.
fn play(film: Arc<Film>) -> JoinHandle<()> {
    tokio::spawn(async move {
        let mut ticks = interval(Duration::from_millis(10));
        let step = SOUND_RATE / 100;
        for start in (0u32..).step_by(step as usize) {
            ticks.tick().await;
            let note = if (start / (SOUND_RATE / 2)).is_multiple_of(2) {
                660.
            } else {
                880.
            };
            let sample = |at: u32| {
                let turn = (at % SOUND_RATE) as f32 / SOUND_RATE as f32;
                ((turn * note * std::f32::consts::TAU).sin() * 6_000.) as i16
            };
            let sound: Vec<u8> = (start..start + step)
                .flat_map(|at| [sample(at); 2])
                .flat_map(i16::to_ne_bytes)
                .collect();
            film.hear(&sound);
        }
    })
}

fn film(scene: Scene, size: Size, film: Arc<Film>) -> Option<JoinHandle<()>> {
    Some(tokio::spawn(async move {
        let mut ticks = interval(Duration::from_millis(100));
        loop {
            ticks.tick().await;
            film.take(size, Pixels::Rgba, &paint(scene, size));
        }
    }))
}

fn end(filming: &Mutex<Option<JoinHandle<()>>>) {
    if let Some(filming) = filming.lock().take() {
        filming.abort();
    }
}

#[async_trait]
impl Capture for Painted {
    async fn cameras(&self) -> Vec<CameraDevice> {
        Vec::new()
    }

    async fn start_camera(&self, wanted: CameraWanted, to: Film) -> Result<(), String> {
        end(&self.camera);
        *self.camera.lock() = film(Scene::Camera, wanted.size, Arc::new(to));
        Ok(())
    }

    async fn stop_camera(&self) {
        end(&self.camera);
    }

    async fn screens(&self) -> Result<Vec<ScreenSource>, ScreensError> {
        Ok(Vec::new())
    }

    async fn prepare_screen(&self, _: Option<&str>, _: bool) -> Result<bool, String> {
        Ok(true)
    }

    async fn start_screen(&self, wanted: ScreenWanted, to: Film) -> Result<ScreenStarted, String> {
        let size = Size {
            width: 1280,
            height: 720,
        };
        let to = Arc::new(to);
        *self.film.lock() = Some(to.clone());
        let has_sound = self.set_screen_sound(wanted.sound).await;
        *self.screen.lock() = film(Scene::Screen, size, to);
        Ok(ScreenStarted {
            has_sound,
            no_sound: None,
        })
    }

    async fn set_screen_sound(&self, sound: Option<ShareSound>) -> bool {
        end(&self.sound);
        let film = self.film.lock().clone().filter(|_| sound.is_some());
        *self.sound.lock() = film.map(play);
        sound.is_some()
    }

    async fn stop_screen(&self) {
        end(&self.sound);
        end(&self.screen);
    }

    async fn begin_sound(&self, _: bool) -> bool {
        true
    }

    fn set_loud(&self, _: bool) {}

    fn end_sound(&self) {}
}

/// Bob's way into calls.
pub(crate) fn host() -> CallHost {
    CallHost {
        capture: Some(Arc::new(Painted::default())),
        ..CallHost::silent()
    }
}

/// Bob sits in the lounge with his camera on, and shares a window while `there_is_company`.
pub(crate) async fn sit(app: Arc<Raindrop>, open: Arc<OpenServer>) {
    let lounge = until(open.channels().list().watch(), |list| {
        let mut channels = list.ready()?.channels.iter();
        let lounge = channels.find(|channel| channel.name == "Lounge");
        lounge.map(|channel| channel.id.clone())
    });
    let lounge = lounge.await;
    let server = open.session.server.id.clone();
    app.calls.join(&server, &lounge).await.expect("Bob joins the call");
    app.calls.start_camera().await;
    let window = ShareWanted {
        id: Some("1".into()),
        name: WINDOW.into(),
        is_window: true,
        sound: Ok(ShareSound::Window),
        with_sound: true,
    };
    app.calls.share(window).await;
}

/// Somebody who has come to listen.
pub(crate) async fn listen(server: SocketAddr) -> (Raindrop, TempDir) {
    let folder = tempfile::tempdir().expect("a folder");
    let app = start(&folder, "linux", "Laptop", Arc::new(NoDiscovery), CallHost::silent());
    let voice = &app.shared.voice;
    voice.change(|voice| voice.toggle_deafen()).expect("it is kept");
    let open = join(&app, server, "cleo").await;
    let lounge = until(open.channels().list().watch(), |list| {
        let mut channels = list.ready()?.channels.iter();
        let lounge = channels.find(|channel| channel.name == "Lounge");
        lounge.map(|channel| channel.id.clone())
    });
    let joined = app.calls.join(&open.session.server.id, &lounge.await).await;
    joined.expect("she joins the call");
    (app, folder)
}
