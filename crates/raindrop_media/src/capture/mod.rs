//! Windows and Linux: the cameras and screens. Elsewhere the app takes the pictures, with what the system gives apps.
//!
//! What is taken goes to the app and comes back as a picture like any other, so that one place decides who sees what.
//! Nothing is copied on that way, as both are in one program.

#[cfg(any(windows, target_os = "linux"))]
mod camera;
mod screen;

use std::{sync::Arc, thread, time::Duration};

use parking_lot::{Condvar, Mutex};
use raindrop_media_api::{CameraDevice, Command, Event, Lens, Size};
use raindrop_window_sound::WindowSound;

use crate::engine::Report;

#[cfg(target_os = "macos")]
mod camera {
    //! The Mac's app has its own.

    use raindrop_media_api::{CameraDevice, Pixels, Size};

    use super::Stop;

    pub fn list() -> Vec<CameraDevice> {
        Vec::new()
    }

    pub fn film(
        _: Option<&str>,
        _: Size,
        _: u32,
        _: &Stop,
        _: impl Fn(Size, Pixels, &[u8]) + Send + Sync + 'static,
        opened: impl FnOnce(Result<(), String>),
    ) -> bool {
        opened(Err("no camera was found".into()));
        false
    }
}

/// Tells a thread that it is to end.
#[derive(Default)]
pub struct Stop {
    is_over: Mutex<bool>,
    changed: Condvar,
}

impl Stop {
    fn stop(&self) {
        *self.is_over.lock() = true;
        self.changed.notify_all();
    }

    /// Waits this long, or until it is over. Returns whether it is.
    pub fn wait(&self, long: Duration) -> bool {
        let mut is_over = self.is_over.lock();
        if !*is_over {
            self.changed.wait_for(&mut is_over, long);
        }
        *is_over
    }
}

/// Goes on until it is dropped. Its thread may need a moment after that, for which the next one waits.
struct Taking {
    stop: Arc<Stop>,
    thread: Option<thread::JoinHandle<()>>,
}

impl Drop for Taking {
    fn drop(&mut self) {
        self.stop.stop();
    }
}

pub struct Captures {
    report: Arc<dyn Report>,
    camera: Mutex<Option<Taking>>,
    screen: Mutex<Option<Taking>>,
}

impl Captures {
    pub fn new(report: Arc<dyn Report>) -> Self {
        Self {
            report,
            camera: Mutex::default(),
            screen: Mutex::default(),
        }
    }

    /// Returns the command if it is about something else.
    pub fn handle(&self, command: Command) -> Option<Command> {
        match command {
            Command::ListCameras => self.answer(|report| {
                let cameras: Vec<CameraDevice> = camera::list();
                report.report(Event::Cameras { cameras }, &[]);
            }),
            Command::ListScreens => self.answer(|report| {
                let (screens, pictures): (Vec<_>, Vec<_>) = screen::list().into_iter().unzip();
                report.report(Event::Screens { screens }, &pictures.concat());
            }),
            Command::OpenCamera {
                device,
                size,
                frame_rate,
            } => self.open(&self.camera, move |stop, report| {
                film_camera(device.as_deref(), size, frame_rate, stop, report);
            }),
            Command::OpenScreen {
                id,
                frame_rate,
                with_sound,
            } => self.open(&self.screen, move |stop, report| {
                film_screen(&id, frame_rate, with_sound, stop, report);
            }),
            Command::CloseCamera => close(&self.camera),
            Command::CloseScreen => close(&self.screen),
            command => return Some(command),
        }
        None
    }

    fn answer(&self, work: impl FnOnce(&Arc<dyn Report>) + Send + 'static) {
        let report = self.report.clone();
        start("raindrop-list", move || work(&report));
    }

    fn open(&self, slot: &Mutex<Option<Taking>>, film: impl FnOnce(&Stop, &Arc<dyn Report>) + Send + 'static) {
        let mut slot = slot.lock();
        let before = slot.take().and_then(|mut before| {
            before.stop.stop();
            before.thread.take()
        });
        let (stop, report) = (Arc::<Stop>::default(), self.report.clone());
        let stopping = stop.clone();
        let thread = start("raindrop-film", move || {
            // A camera opens once at a time.
            if let Some(before) = before {
                let _ = before.join();
            }
            film(&stopping, &report);
        });
        *slot = Some(Taking { stop, thread });
    }
}

/// Leaves it there, for the next one to wait for its thread.
fn close(slot: &Mutex<Option<Taking>>) {
    if let Some(taking) = &*slot.lock() {
        taking.stop.stop();
    }
}

fn start(name: &str, work: impl FnOnce() + Send + 'static) -> Option<thread::JoinHandle<()>> {
    let started = thread::Builder::new().name(name.into()).spawn(work);
    started
        .inspect_err(|error| log::error!("the system starts no thread: {error}"))
        .ok()
}

fn tell_opened(report: &Arc<dyn Report>, what: Lens, has_sound: bool, opened: Result<(), String>) {
    let error = opened.err();
    report.report(Event::Opened { what, has_sound, error }, &[]);
}

fn film_camera(device: Option<&str>, size: Size, frame_rate: u32, stop: &Stop, report: &Arc<dyn Report>) {
    let (what, taking) = (Lens::Camera, report.clone());
    let take = move |size, pixels, bytes: &[u8]| {
        taking.report(Event::Taken { by: what, size, pixels }, bytes);
    };
    let opened = |opened| tell_opened(report, what, false, opened);
    if camera::film(device, size, frame_rate, stop, take, opened) {
        report.report(Event::Ended { what }, &[]);
    }
}

fn film_screen(id: &str, frame_rate: u32, with_sound: bool, stop: &Stop, report: &Arc<dyn Report>) {
    let (what, taking) = (Lens::Screen, report.clone());
    let take = move |size, pixels, bytes: &[u8]| {
        taking.report(Event::Taken { by: what, size, pixels }, bytes);
    };
    let mut sound = None;
    let opened = |opened: Result<(), String>| {
        if opened.is_ok() && with_sound {
            sound = listen(id, report.clone());
        }
        tell_opened(report, what, sound.is_some(), opened);
    };
    if screen::film(id, frame_rate, stop, take, opened) {
        report.report(Event::Ended { what }, &[]);
    }
}

fn listen(id: &str, report: Arc<dyn Report>) -> Option<WindowSound> {
    let started = WindowSound::start(screen::window(id)?, move |bytes| {
        report.report(Event::TakenSound, bytes)
    });
    started
        .inspect_err(|why| log::warn!("the window's sound does not come: {why}"))
        .ok()
}
