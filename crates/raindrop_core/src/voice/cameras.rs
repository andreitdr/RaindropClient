//! The camera, which the call and the person's own preview may want at the same time. A system gives it to one at a
//! time, so there is one, and both see the same.

use std::{
    collections::BTreeMap,
    sync::{
        Arc,
        atomic::{AtomicBool, Ordering::Relaxed},
    },
};

use parking_lot::Mutex;
use raindrop_media_api::{Camera, Command, Lens};

use super::{
    capture::{CameraWanted, Capture, Film},
    engine::Engine,
    settings::CameraSettings,
};

/// Who wants it, and what they want.
type Uses = BTreeMap<u8, Use>;

struct Use {
    lens: Lens,
    wanted: CameraWanted,
    ended: Arc<dyn Fn() + Send + Sync>,
}

pub(super) struct Cameras {
    capture: Arc<dyn Capture>,
    engine: Box<dyn Fn() -> Option<Arc<dyn Engine>> + Send + Sync>,
    uses: Arc<Mutex<Uses>>,
    /// What is being filmed now. Held while that changes.
    filming: tokio::sync::Mutex<Option<CameraWanted>>,
    is_front: AtomicBool,
}

impl Cameras {
    pub fn new(
        capture: Arc<dyn Capture>,
        engine: impl Fn() -> Option<Arc<dyn Engine>> + Send + Sync + 'static,
    ) -> Self {
        Self {
            capture,
            engine: Box::new(engine),
            uses: Arc::default(),
            filming: tokio::sync::Mutex::default(),
            is_front: AtomicBool::new(true),
        }
    }

    /// Whether the person sees themself as in a mirror.
    pub fn is_front(&self) -> bool {
        self.is_front.load(Relaxed)
    }

    /// `ended` is called when the camera goes by itself.
    pub async fn start(
        &self,
        lens: Lens,
        settings: &CameraSettings,
        ended: impl Fn() + Send + Sync + 'static,
    ) -> Result<(), String> {
        let (size, frame_rate) = Camera::asked(settings.quality.height());
        let wanted = CameraWanted {
            device: settings.device.clone(),
            size,
            frame_rate,
        };
        let is_used = Use {
            lens,
            wanted,
            ended: Arc::new(ended),
        };
        self.uses.lock().insert(rank(lens), is_used);
        let filmed = self.film().await;
        if filmed.is_err() {
            self.stop(lens).await;
        }
        filmed
    }

    pub async fn stop(&self, lens: Lens) {
        if self.uses.lock().remove(&rank(lens)).is_some()
            && let Err(error) = self.film().await
        {
            log::warn!("the camera did not go on: {error}");
            tell_all(&self.uses);
        }
    }

    /// Has the camera do what is wanted now.
    async fn film(&self) -> Result<(), String> {
        let mut filming = self.filming.lock().await;
        let wanted = self.uses.lock().values().next().map(|first| first.wanted.clone());
        if *filming == wanted {
            return Ok(());
        }
        *filming = None;
        let Some(wanted) = wanted else {
            self.capture.stop_camera().await;
            return Ok(());
        };
        let known = match &wanted.device {
            Some(device) => {
                let cameras = self.capture.cameras().await;
                cameras.into_iter().find(|camera| camera.id == *device)
            }
            None => None,
        };
        self.is_front.store(known.is_none_or(|camera| camera.is_front), Relaxed);
        let engine = (self.engine)().ok_or("there is no call engine")?;
        let (uses, device) = (self.uses.clone(), wanted.device.clone());
        let ending = self.uses.clone();
        let film = Film::new(
            move |size, pixels, bytes| {
                // Whoever wants another camera gets no picture of this one.
                let lenses: Vec<_> = uses
                    .lock()
                    .values()
                    .filter(|used| used.wanted.device == device)
                    .map(|used| used.lens)
                    .collect();
                for from in lenses {
                    engine.say(&Command::Frame { from, size, pixels }, bytes);
                }
            },
            move || tell_all(&ending),
        );
        self.capture.start_camera(wanted.clone(), film).await?;
        *filming = Some(wanted);
        Ok(())
    }
}

/// The camera has gone from everybody who wants it.
fn tell_all(uses: &Mutex<Uses>) {
    let told: Vec<_> = uses.lock().values().map(|used| used.ended.clone()).collect();
    for ended in told {
        ended();
    }
}

/// The preview comes first: the person is looking at it, and trying things out.
fn rank(lens: Lens) -> u8 {
    match lens {
        Lens::Preview => 0,
        Lens::Camera | Lens::Screen => 1,
    }
}

#[cfg(test)]
mod tests {
    use async_trait::async_trait;
    use raindrop_media_api::{Pixels, Size};

    use super::*;
    use crate::{
        net::Pinner,
        voice::capture::{CameraDevice, ScreenSource, ScreenStarted, ScreenWanted, ScreensError, ShareSound},
    };

    #[derive(Default)]
    struct System {
        film: Mutex<Option<(CameraWanted, Film)>>,
        starts: Mutex<u32>,
        /// It was unplugged.
        lost: Mutex<Option<String>>,
    }

    impl System {
        fn takes_a_picture(&self) {
            let film = self.film.lock();
            let size = Size { width: 2, height: 2 };
            film.as_ref()
                .expect("a camera is on")
                .1
                .take(size, Pixels::Rgba, &[0; 16]);
        }
    }

    #[async_trait]
    impl Capture for System {
        async fn cameras(&self) -> Vec<CameraDevice> {
            let camera = |id: &str, is_front| CameraDevice {
                id: id.into(),
                name: id.into(),
                is_front,
            };
            vec![camera("front", true), camera("back", false)]
        }

        async fn start_camera(&self, wanted: CameraWanted, film: Film) -> Result<(), String> {
            if wanted.device.as_deref() == Some("broken")
                || wanted.device.is_some() && wanted.device == *self.lost.lock()
            {
                return Err("it is broken".into());
            }
            *self.starts.lock() += 1;
            *self.film.lock() = Some((wanted, film));
            Ok(())
        }

        async fn stop_camera(&self) {
            *self.film.lock() = None;
        }

        async fn screens(&self) -> Result<Vec<ScreenSource>, ScreensError> {
            Err(ScreensError::NotAllowed)
        }

        async fn prepare_screen(&self, _: Option<&str>, _: bool) -> Result<bool, String> {
            Ok(false)
        }

        async fn start_screen(&self, _: ScreenWanted, _: Film) -> Result<ScreenStarted, String> {
            Err(String::new())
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

    #[derive(Default)]
    struct Heard(Mutex<Vec<Lens>>);

    impl Engine for Heard {
        fn say(&self, command: &Command, _: &[u8]) {
            if let Command::Frame { from, .. } = command {
                self.0.lock().push(*from);
            }
        }

        fn reach(&self, _: Option<Arc<Pinner>>) {}
    }

    #[tokio::test]
    async fn the_call_and_the_preview_share_one_camera() {
        let (system, heard) = (Arc::new(System::default()), Arc::new(Heard::default()));
        let engine = heard.clone();
        let cameras = Cameras::new(system.clone(), move || Some(engine.clone() as Arc<dyn Engine>));
        let of = |device: &str| CameraSettings {
            device: Some(device.into()),
            ..Default::default()
        };
        let seen = || {
            system.takes_a_picture();
            std::mem::take(&mut *heard.0.lock())
        };
        cameras.start(Lens::Camera, &of("front"), || {}).await.unwrap();
        cameras.start(Lens::Preview, &of("front"), || {}).await.unwrap();
        assert_eq!(*system.starts.lock(), 1);
        assert_eq!(seen(), [Lens::Preview, Lens::Camera]);

        // Trying another out, the call stands still instead of showing it.
        cameras.start(Lens::Preview, &of("back"), || {}).await.unwrap();
        assert!(!cameras.is_front());
        assert_eq!(seen(), [Lens::Preview]);
        assert!(cameras.start(Lens::Preview, &of("broken"), || {}).await.is_err());
        assert_eq!(seen(), [Lens::Camera]);
        assert!(cameras.is_front());
        cameras.stop(Lens::Camera).await;
        assert!(system.film.lock().is_none());

        // The call's own went away while another was tried, and the call has to know.
        let is_told = Arc::new(AtomicBool::new(false));
        let telling = is_told.clone();
        let tell = move || telling.store(true, Relaxed);
        cameras.start(Lens::Camera, &of("front"), tell).await.unwrap();
        cameras.start(Lens::Preview, &of("back"), || {}).await.unwrap();
        *system.lost.lock() = Some("front".into());
        cameras.stop(Lens::Preview).await;
        assert!(is_told.load(Relaxed));
    }
}
