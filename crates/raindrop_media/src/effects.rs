//! What is done to the camera's background. Windows and Linux have none: their engine is built without it.

#[cfg(any(target_vendor = "apple", target_os = "android"))]
pub use real::Effects;

#[cfg(not(any(target_vendor = "apple", target_os = "android")))]
pub use none::Effects;

#[cfg(any(target_vendor = "apple", target_os = "android"))]
mod real {
    use std::panic::{AssertUnwindSafe, catch_unwind};

    use livekit::webrtc::prelude::{I420Buffer, VideoBuffer};
    use raindrop_media_api::{Effect, EffectState};
    use raindrop_video::{Config, EffectKind, Error, frame::I420FrameMut, replace::Background};

    #[derive(Default)]
    pub struct Effects {
        wanted: Effect,
        running: Option<raindrop_video::Effects>,
        told: Option<EffectState>,
    }

    impl Effects {
        pub fn new() -> Self {
            Self::default()
        }

        /// Changing one effect for another costs nothing: finding the person is what takes the time.
        pub fn set(&mut self, effect: &Effect) -> Option<EffectState> {
            if *effect == self.wanted {
                return None;
            }
            self.wanted = effect.clone();
            self.told = None;
            let state = match self.start() {
                Ok(true) => EffectState::Starting,
                Ok(false) => return None,
                Err(error) => self.fail(error.to_string()),
            };
            self.tell(state)
        }

        fn start(&mut self) -> Result<bool, Error> {
            let (kind, strength, background) = match &self.wanted {
                Effect::None => {
                    self.running = None;
                    return Ok(false);
                }
                Effect::Blur { strength } => (EffectKind::Blur, *strength, None),
                Effect::Picture { path } => (EffectKind::Replace, 0., Some(Background::from_file(path)?)),
            };
            let config = Config {
                kind,
                blur_strength: strength.clamp(0., 1.),
                ..Config::default()
            };
            let mut effects = match self.running.take() {
                Some(mut running) => {
                    running.set_config(config)?;
                    running
                }
                None => raindrop_video::Effects::new(config)?,
            };
            if let Some(background) = background {
                effects.set_background(background)?;
            }
            self.running = Some(effects);
            Ok(true)
        }

        /// Returns how it is doing, when that is news.
        pub fn apply(&mut self, picture: &mut I420Buffer) -> Option<EffectState> {
            let effects = self.running.as_mut()?;
            let (width, height) = (picture.width() as usize, picture.height() as usize);
            let (stride_y, stride_u, stride_v) = picture.strides();
            let (y, u, v) = picture.data_mut();
            let (stride_y, stride_u, stride_v) = (stride_y as usize, stride_u as usize, stride_v as usize);
            let apply = || {
                I420FrameMut::from_slices(y, stride_y, u, stride_u, v, stride_v, width, height)
                    .and_then(|mut frame| effects.process(&mut frame))
            };
            // Whatever breaks in there ends the effect, which is let go of, and not the camera.
            let applied = catch_unwind(AssertUnwindSafe(apply));
            let state = match applied {
                Err(_) => self.fail("it broke down".into()),
                Ok(Err(error)) => self.fail(error.to_string()),
                Ok(Ok(())) => match effects.stats() {
                    stats if stats.degraded => EffectState::Reduced,
                    stats if stats.masks > 0 => EffectState::Running,
                    _ => EffectState::Starting,
                },
            };
            self.tell(state)
        }

        fn fail(&mut self, reason: String) -> EffectState {
            self.running = None;
            EffectState::Failed { reason }
        }

        fn tell(&mut self, state: EffectState) -> Option<EffectState> {
            (self.told.as_ref() != Some(&state)).then(|| self.told.insert(state).clone())
        }
    }
}

#[cfg(not(any(target_vendor = "apple", target_os = "android")))]
mod none {
    use livekit::webrtc::prelude::I420Buffer;
    use raindrop_media_api::{Effect, EffectState};

    pub struct Effects;

    impl Effects {
        pub fn new() -> Self {
            Self
        }

        pub fn set(&mut self, _: &Effect) -> Option<EffectState> {
            None
        }

        pub fn apply(&mut self, _: &mut I420Buffer) -> Option<EffectState> {
            None
        }
    }
}
