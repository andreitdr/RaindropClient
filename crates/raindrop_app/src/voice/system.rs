//! What a call needs of the system that only an app can ask for: the camera, the screen, and where the sound comes out.
//! On Windows and Linux the call engine does all of it.

use std::{slice, sync::Arc};

use raindrop_core::voice::capture::{
    CameraDevice, CameraWanted, Capture, Film, ScreenSource, ScreenStarted, ScreenWanted, ScreensError,
};
use raindrop_media_api::{Pixels, Size};

use crate::platform::PlatformError;

/// Each starts one thing at a time: what is started takes the place of what was before. Called on any thread but the one
/// that draws.
#[uniffi::export(with_foreign)]
#[async_trait::async_trait]
pub trait CallSystem: Send + Sync {
    /// Android: loads the library with the call engine, before it is used for the first time.
    fn load_engine(&self);

    async fn cameras(&self) -> Vec<SystemCamera>;
    /// Asks the person for leave first, if the system wants that. The pictures are upright.
    async fn start_camera(&self, wanted: CameraWish, film: Arc<CallFilm>) -> Result<(), PlatformError>;
    async fn stop_camera(&self);

    /// Computers: everything that can be shared right now, but for this app's own windows. `None` when the person has to
    /// allow it in the system's settings first.
    async fn screens(&self) -> Result<Option<Vec<SystemScreen>>, PlatformError>;
    /// Phones: the system's own question whether the screen may be seen, before anybody is told that something is shared.
    async fn prepare_screen(&self) -> bool;
    async fn start_screen(&self, wanted: ScreenWish, film: Arc<CallFilm>) -> Result<(), PlatformError>;
    /// Also takes back what [`prepare_screen`](Self::prepare_screen) got, when nothing came of it.
    async fn stop_screen(&self);

    /// Asks the person for the microphone, if the system wants that, and has a phone make room for a call's sound.
    /// Returns whether the person may be heard. Called again for another try.
    async fn begin_sound(&self, is_loud: bool) -> bool;
    /// Phones: the sound is to come out of the loudspeaker, or no longer.
    fn set_loud(&self, is_loud: bool);
    fn end_sound(&self);
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct SystemCamera {
    pub id: String,
    pub name: String,
    /// It looks at the person, who then expects to see themself as in a mirror.
    pub is_front: bool,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct CameraWish {
    /// `None` for the system's own choice, which on a phone is the one in front.
    pub camera: Option<String>,
    /// About this large.
    pub width: u32,
    pub height: u32,
    pub frame_rate: u32,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct SystemScreen {
    pub id: String,
    /// Empty when it has none.
    pub name: String,
    pub is_window: bool,
    /// A small picture of it, as a JPEG or a PNG.
    pub picture: Option<Vec<u8>>,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct ScreenWish {
    /// `None` on a phone, which shares all there is on its screen.
    pub id: Option<String>,
    /// More than this is made smaller, so the system need not give it.
    pub width: u32,
    pub height: u32,
    pub frame_rate: u32,
}

/// How the pixels of a picture are written.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum PictureFormat {
    /// Brightness, then both colours in turns at half the size: two planes.
    Nv12,
    /// Four bytes each, in one plane.
    Rgba,
    Bgra,
}

/// Rows of a picture in the app's memory.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct PicturePlane {
    /// Where the first begins.
    pub address: u64,
    /// How many bytes later the next one does.
    pub stride: u32,
}

/// Takes the pictures. They may come on any thread.
#[derive(uniffi::Object)]
pub struct CallFilm(Film);

#[uniffi::export]
impl CallFilm {
    /// The planes have to be there, and stay as they are, until this returns.
    pub fn take(&self, width: u32, height: u32, format: PictureFormat, planes: &[PicturePlane]) {
        let (half, half_height) = (width.div_ceil(2) as usize, height.div_ceil(2) as usize);
        let (whole, rows) = (width as usize, height as usize);
        let (pixels, sizes): (_, &[_]) = match format {
            PictureFormat::Nv12 => (Pixels::Nv12, &[(whole, rows), (half * 2, half_height)]),
            PictureFormat::Rgba => (Pixels::Rgba, &[(whole * 4, rows)]),
            PictureFormat::Bgra => (Pixels::Bgra, &[(whole * 4, rows)]),
        };
        let size = Size { width, height };
        let is_odd =
            |(plane, (row, _)): (&PicturePlane, &(usize, usize))| plane.address == 0 || (plane.stride as usize) < *row;
        if planes.len() != sizes.len() || width == 0 || height == 0 || planes.iter().zip(sizes).any(is_odd) {
            log::warn!("a picture is not as it says");
            return;
        }
        // Most systems leave no gaps, and then nothing is copied.
        if let ([plane], [(row, rows)]) = (planes, sizes)
            && plane.stride as usize == *row
        {
            // SAFETY: the app promises that the plane is there until this returns.
            let bytes = unsafe { slice::from_raw_parts(plane.address as *const u8, row * rows) };
            return self.0.take(size, pixels, bytes);
        }
        let mut bytes = Vec::with_capacity(pixels.length(size));
        for (plane, (row, rows)) in planes.iter().zip(sizes) {
            for at in 0..*rows {
                let start = plane.address as usize + at * plane.stride as usize;
                // SAFETY: as above, for this row.
                bytes.extend_from_slice(unsafe { slice::from_raw_parts(start as *const u8, *row) });
            }
        }
        self.0.take(size, pixels, &bytes);
    }

    /// The system ended it, or the person did outside of the app.
    pub fn ended(&self) {
        self.0.ended();
    }
}

/// The system, as the core knows it.
pub(crate) struct SystemCapture(pub Arc<dyn CallSystem>);

#[async_trait::async_trait]
impl Capture for SystemCapture {
    fn load_engine(&self) {
        self.0.load_engine();
    }

    async fn cameras(&self) -> Vec<CameraDevice> {
        let cameras = self.0.cameras().await.into_iter();
        cameras
            .map(|camera| CameraDevice {
                id: camera.id,
                name: camera.name,
                is_front: camera.is_front,
            })
            .collect()
    }

    async fn start_camera(&self, wanted: CameraWanted, film: Film) -> Result<(), String> {
        let wish = CameraWish {
            camera: wanted.device,
            width: wanted.size.width,
            height: wanted.size.height,
            frame_rate: wanted.frame_rate,
        };
        let started = self.0.start_camera(wish, Arc::new(CallFilm(film))).await;
        started.map_err(|error| error.to_string())
    }

    async fn stop_camera(&self) {
        self.0.stop_camera().await;
    }

    async fn screens(&self) -> Result<Vec<ScreenSource>, ScreensError> {
        let screens = self.0.screens().await;
        let screens = screens.map_err(|error| ScreensError::Failed(error.to_string()))?;
        let screens = screens.ok_or(ScreensError::NotAllowed)?.into_iter();
        Ok(screens
            .map(|screen| ScreenSource {
                id: screen.id,
                name: screen.name,
                is_window: screen.is_window,
                // No system whose app this asks lets it have the sound of another.
                no_sound: Some(raindrop_media_api::NoSound::NotHere),
                picture: screen.picture.map(Into::into),
            })
            .collect())
    }

    async fn prepare_screen(&self) -> bool {
        self.0.prepare_screen().await
    }

    async fn start_screen(&self, wanted: ScreenWanted, film: Film) -> Result<ScreenStarted, String> {
        let wish = ScreenWish {
            id: wanted.id,
            width: wanted.size.width,
            height: wanted.size.height,
            frame_rate: wanted.frame_rate,
        };
        let started = self.0.start_screen(wish, Arc::new(CallFilm(film))).await;
        started
            .map(|()| ScreenStarted::default())
            .map_err(|error| error.to_string())
    }

    async fn stop_screen(&self) {
        self.0.stop_screen().await;
    }

    async fn begin_sound(&self, is_loud: bool) -> bool {
        self.0.begin_sound(is_loud).await
    }

    fn set_loud(&self, is_loud: bool) {
        self.0.set_loud(is_loud);
    }

    fn end_sound(&self) {
        self.0.end_sound();
    }
}

#[cfg(test)]
mod tests {
    use parking_lot::Mutex;

    use super::*;

    #[test]
    fn rows_are_taken_without_what_is_between_them() {
        let taken = Arc::new(Mutex::new(Vec::new()));
        let taking = taken.clone();
        let film = CallFilm(Film::new(
            move |size, pixels, bytes| taking.lock().push((size, pixels, bytes.to_vec())),
            || {},
        ));
        // Three pixels wide, two high, and each row is four bytes after the one before.
        let (luma, colour) = ([1, 2, 3, 0, 4, 5, 6, 0], [7, 8, 9, 10]);
        let plane = |bytes: &[u8]| PicturePlane {
            address: bytes.as_ptr() as u64,
            stride: 4,
        };
        film.take(3, 2, PictureFormat::Nv12, &[plane(&luma), plane(&colour)]);
        film.take(1, 2, PictureFormat::Bgra, &[plane(&luma)]);
        // Too little for what it says it is.
        film.take(2, 2, PictureFormat::Rgba, &[plane(&luma)]);
        film.take(3, 2, PictureFormat::Nv12, &[plane(&luma)]);
        let size = |width, height| Size { width, height };
        assert_eq!(
            *taken.lock(),
            [
                (size(3, 2), Pixels::Nv12, vec![1, 2, 3, 4, 5, 6, 7, 8, 9, 10]),
                (size(1, 2), Pixels::Bgra, vec![1, 2, 3, 0, 4, 5, 6, 0]),
            ]
        );
    }
}
