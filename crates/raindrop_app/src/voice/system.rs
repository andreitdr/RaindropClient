//! What a call needs of the system that only an app can ask for: the camera, the screen, and where the sound comes out.
//! On Windows and Linux the call engine does all of it.

use std::{slice, sync::Arc};

use parking_lot::Mutex;
use raindrop_core::voice::capture::{
    CameraDevice, CameraWanted, Capture, Film, NoSound, ScreenSource, ScreenStarted, ScreenWanted, ScreensError,
    ShareSound,
};
use raindrop_media_api::{Pixels, SOUND_RATE, Size};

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
    async fn prepare_screen(&self, with_sound: bool) -> bool;
    async fn start_screen(&self, wanted: ScreenWish, film: Arc<CallFilm>) -> Result<ScreenBegun, PlatformError>;
    /// Has the sound of what is shared now come too, or no longer, while the picture goes on. Returns whether it comes.
    async fn set_screen_sound(&self, on: bool) -> bool;
    /// Phones: why the sound of the whole screen cannot be shared.
    fn no_screen_sound(&self) -> Option<WithoutSound>;

    /// Computers: everything that the system opens web pages with.
    fn browsers(&self) -> Vec<SystemBrowser>;
    /// Opens a page in the one at `path`.
    fn open_page(&self, path: String, url: String) -> Result<(), PlatformError>;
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
    /// Where the program is on the disk that a window belongs to.
    pub path: Option<String>,
    /// A small picture of it, as a JPEG or a PNG.
    pub picture: Option<Vec<u8>>,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct SystemBrowser {
    pub name: String,
    pub path: String,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct ScreenWish {
    /// `None` on a phone, which shares all there is on its screen.
    pub id: Option<String>,
    /// More than this is made smaller, so the system need not give it.
    pub width: u32,
    pub height: u32,
    pub frame_rate: u32,
    /// What it plays comes too: a window's program, or the whole device without this app, whose sound is never in it.
    pub with_sound: bool,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, uniffi::Record)]
pub struct ScreenBegun {
    /// Whether the sound that was wanted comes too.
    pub has_sound: bool,
    /// Why it cannot be had later either.
    pub no_sound: Option<WithoutSound>,
}

/// Why there is no sound with a share.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum WithoutSound {
    /// Newer versions of this system can.
    NeedsNewerSystem,
    /// Only the whole screen has any, and the system does not say whether that is what is shared now.
    OnlyFromTheStart,
}

impl From<WithoutSound> for NoSound {
    fn from(why: WithoutSound) -> Self {
        match why {
            WithoutSound::NeedsNewerSystem => Self::NeedsNewerSystem,
            WithoutSound::OnlyFromTheStart => Self::OnlyFromTheStart,
        }
    }
}

/// How sound is written, measured as often as [`SOUND_RATE`] says.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum SoundFormat {
    /// Whole numbers of 16 bits.
    Whole,
    /// Between -1 and 1, in 32 bits.
    Float,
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

/// Takes the pictures, and the sound of a share. They may come on any thread.
#[derive(uniffi::Object)]
pub struct CallFilm {
    film: Film,
    /// Sound that is less than a piece so far.
    rest: Mutex<Vec<u8>>,
}

/// 10 ms of two channels with 16 bits each, which is how the call takes it.
const PIECE: usize = SOUND_RATE as usize / 100 * 4;

impl CallFilm {
    fn new(film: Film) -> Self {
        Self {
            film,
            rest: Mutex::default(),
        }
    }
}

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
            return self.film.take(size, pixels, bytes);
        }
        let mut bytes = Vec::with_capacity(pixels.length(size));
        for (plane, (row, rows)) in planes.iter().zip(sizes) {
            for at in 0..*rows {
                let start = plane.address as usize + at * plane.stride as usize;
                // SAFETY: as above, for this row.
                bytes.extend_from_slice(unsafe { slice::from_raw_parts(start as *const u8, *row) });
            }
        }
        self.film.take(size, pixels, &bytes);
    }

    /// `frames` measurements of each channel. `channels` has where each of them begins, or one place for all of them in
    /// turns. They have to be there until this returns.
    pub fn hear(&self, frames: u32, channel_count: u32, format: SoundFormat, channels: &[u64]) {
        let (frames, count) = (frames as usize, channel_count as usize);
        let is_in_turns = channels.len() == 1;
        if count == 0 || channels.contains(&0) || !(is_in_turns || channels.len() == count) {
            log::warn!("some sound is not as it says");
            return;
        }
        let sample = |channel: usize, frame: usize| {
            // One that there is only once is heard on both sides.
            let channel = channel.min(count - 1);
            let (start, at) = if is_in_turns {
                (channels[0], frame * count + channel)
            } else {
                (channels[channel], frame)
            };
            // SAFETY: the app promises that as much is there as it says, until this returns.
            unsafe {
                match format {
                    SoundFormat::Whole => (start as *const i16).add(at).read_unaligned(),
                    SoundFormat::Float => {
                        let sample = (start as *const f32).add(at).read_unaligned();
                        (sample * f32::from(i16::MAX)) as i16
                    }
                }
            }
        };
        let mut rest = self.rest.lock();
        rest.reserve(frames * 4);
        for frame in 0..frames {
            for side in 0..2 {
                rest.extend_from_slice(&sample(side, frame).to_ne_bytes());
            }
        }
        let whole = rest.len() / PIECE * PIECE;
        for piece in rest[..whole].as_chunks::<PIECE>().0 {
            self.film.hear(piece);
        }
        rest.drain(..whole);
    }

    /// The system ended it, or the person did outside of the app.
    pub fn ended(&self) {
        self.film.ended();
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
        let started = self.0.start_camera(wish, Arc::new(CallFilm::new(film))).await;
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
                // Every system whose app this asks takes sound apart.
                no_sound: None,
                path: screen.path,
                picture: screen.picture.map(Into::into),
            })
            .collect())
    }

    async fn prepare_screen(&self, _: Option<&str>, with_sound: bool) -> Result<bool, String> {
        Ok(self.0.prepare_screen(with_sound).await)
    }

    async fn start_screen(&self, wanted: ScreenWanted, film: Film) -> Result<ScreenStarted, String> {
        let wish = ScreenWish {
            id: wanted.id,
            width: wanted.size.width,
            height: wanted.size.height,
            frame_rate: wanted.frame_rate,
            with_sound: wanted.sound.is_some(),
        };
        let started = self.0.start_screen(wish, Arc::new(CallFilm::new(film))).await;
        started
            .map(|begun| ScreenStarted {
                has_sound: begun.has_sound,
                no_sound: begun.no_sound.map(Into::into),
            })
            .map_err(|error| error.to_string())
    }

    async fn set_screen_sound(&self, sound: Option<ShareSound>) -> bool {
        self.0.set_screen_sound(sound.is_some()).await
    }

    fn no_sound(&self) -> Option<NoSound> {
        self.0.no_screen_sound().map(Into::into)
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
    use super::*;

    #[test]
    fn rows_are_taken_without_what_is_between_them() {
        let taken = Arc::new(Mutex::new(Vec::new()));
        let taking = taken.clone();
        let film = CallFilm::new(Film::new(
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

    #[test]
    fn sound_comes_in_pieces_of_two_channels_however_the_system_writes_it() {
        let heard = Arc::new(Mutex::new(Vec::new()));
        let hearing = heard.clone();
        let film = CallFilm::new(Film::new(|_, _, _| {}, || {}).hearing(move |piece| {
            let samples = piece.as_chunks().0.iter().copied().map(i16::from_ne_bytes);
            hearing.lock().push(samples.collect::<Vec<_>>());
        }));
        // A Mac's: each channel by itself.
        let (left, right) = ([0.5f32; 300], [-1f32; 300]);
        let places = [left.as_ptr() as u64, right.as_ptr() as u64];
        film.hear(300, 2, SoundFormat::Float, &places);
        assert!(heard.lock().is_empty(), "it waits until there is enough");
        // Android's: in turns.
        let turns = [7i16, -7].repeat(700);
        film.hear(700, 2, SoundFormat::Whole, &[turns.as_ptr() as u64]);
        let pieces = std::mem::take(&mut *heard.lock());
        assert_eq!(pieces.iter().map(Vec::len).collect::<Vec<_>>(), [960, 960]);
        assert_eq!(pieces[0][..2], [16_383, -32_767]);
        assert_eq!(pieces[0][598..602], [16_383, -32_767, 7, -7]);
        // What was left over, and then one channel, which is heard on both sides.
        let one = [5i16; 440];
        film.hear(440, 1, SoundFormat::Whole, &[one.as_ptr() as u64]);
        let pieces = heard.lock();
        assert_eq!(pieces.len(), 1);
        assert_eq!(pieces[0][78..82], [7, -7, 5, 5]);
        // Not what it says it is.
        film.hear(1, 2, SoundFormat::Whole, &[]);
        film.hear(1, 2, SoundFormat::Whole, &[0]);
    }
}
