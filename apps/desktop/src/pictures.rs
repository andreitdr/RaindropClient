//! Pictures from the disk, read and made smaller apart from the thread that draws.

use std::{
    cell::RefCell,
    collections::HashMap,
    fs::File,
    io::BufReader,
    path::Path,
    sync::mpsc::{Sender, channel},
    thread,
    time::Duration,
};

use image::{
    AnimationDecoder, DynamicImage, ImageDecoder, ImageFormat, ImageReader, RgbaImage,
    codecs::{gif::GifDecoder, webp::WebPDecoder},
    imageops::FilterType,
    metadata::Orientation,
};
use slint::{ComponentHandle, Image, Rgba8Pixel, SharedPixelBuffer, SharedString, Weak};

use crate::{MainWindow, Pictures};

/// How many pixels a picture that moves may have in all, so that a long one does not fill the memory.
const MOST_PIXELS: usize = 64 * 1024 * 1024;

type Pixels = SharedPixelBuffer<Rgba8Pixel>;

/// Each frame with how long it is shown. One that does not move has one.
type Frames = Vec<(Pixels, Duration)>;

struct Shown {
    frames: Vec<(Image, Duration)>,
    whole: Duration,
}

/// By path and longest edge. `None` while it is read, and when it cannot be.
type Known = HashMap<(String, i32), Option<Shown>>;

thread_local! {
    static KNOWN: RefCell<Known> = RefCell::default();
}

/// Has the window show pictures. `thumbnail` gives the small ones of files, and `portrait` the members', which are
/// JPEGs.
pub fn listen(
    ui: &MainWindow,
    thumbnail: impl Fn(&str) -> Option<Vec<u8>> + 'static,
    portrait: impl Fn(&str) -> Option<Vec<u8>> + 'static,
) {
    let reader = reader(ui.as_weak());
    let pictures = ui.global::<Pictures<'_>>();
    pictures.on_read(move |path, edge, _, now| {
        KNOWN.with_borrow_mut(|known| {
            let shown = known.entry((path.to_string(), edge)).or_insert_with(|| {
                let _ = reader.send((path.into(), edge));
                None
            });
            shown.as_ref().map(|shown| shown.at(now)).unwrap_or_default()
        })
    });
    pictures.on_moves(|path, _| {
        KNOWN.with_borrow(|known| {
            let mut shown = known.iter().filter(|((known, _), _)| *known == path.as_str());
            shown.any(|(_, shown)| shown.as_ref().is_some_and(|shown| shown.frames.len() > 1))
        })
    });
    pictures.on_thumbnail(remembered(thumbnail));
    pictures.on_portrait(remembered(portrait));
}

/// Each picture is decoded once.
fn remembered(read: impl Fn(&str) -> Option<Vec<u8>> + 'static) -> impl Fn(SharedString) -> Image {
    let known = RefCell::new(HashMap::<String, Image>::new());
    move |id| {
        let mut known = known.borrow_mut();
        if let Some(picture) = known.get(id.as_str()) {
            return picture.clone();
        }
        let decoded = read(&id).and_then(|jpeg| image::load_from_memory_with_format(&jpeg, ImageFormat::Jpeg).ok());
        let Some(decoded) = decoded else {
            // It may be here the next time.
            return Image::default();
        };
        let picture = Image::from_rgba8(pixels(&decoded.into_rgba8()));
        known.insert(id.into(), picture.clone());
        picture
    }
}

impl Shown {
    fn at(&self, now: i64) -> Image {
        let mut left = if self.whole.is_zero() {
            Duration::ZERO
        } else {
            let now = Duration::from_millis(now.unsigned_abs());
            Duration::from_nanos((now.as_nanos() % self.whole.as_nanos()) as u64)
        };
        for (picture, length) in &self.frames {
            match left.checked_sub(*length) {
                Some(rest) => left = rest,
                None => return picture.clone(),
            }
        }
        self.frames
            .first()
            .map(|(picture, _)| picture.clone())
            .unwrap_or_default()
    }
}

/// Reads one after another, for as long as the window is there.
fn reader(ui: Weak<MainWindow>) -> Sender<(String, i32)> {
    let (ask, asked) = channel::<(String, i32)>();
    thread::spawn(move || {
        for (path, edge) in asked {
            let frames = read(Path::new(&path), edge.unsigned_abs());
            let done = ui.upgrade_in_event_loop(move |ui| {
                let shown = frames.map(|frames| Shown {
                    whole: frames.iter().map(|(_, length)| *length).sum(),
                    frames: frames
                        .into_iter()
                        .map(|(pixels, length)| (Image::from_rgba8(pixels), length))
                        .collect(),
                });
                KNOWN.with_borrow_mut(|known| known.insert((path, edge), shown));
                let pictures = ui.global::<Pictures<'_>>();
                pictures.set_ready(pictures.get_ready().wrapping_add(1));
            });
            if done.is_err() {
                return;
            }
        }
    });
    ask
}

fn pixels(picture: &RgbaImage) -> Pixels {
    Pixels::clone_from_slice(picture.as_raw(), picture.width(), picture.height())
}

fn smaller(picture: DynamicImage, edge: u32) -> DynamicImage {
    if picture.width().max(picture.height()) <= edge {
        return picture;
    }
    picture.resize(edge, edge, FilterType::Triangle)
}

fn read(path: &Path, edge: u32) -> Option<Frames> {
    let open = || {
        let file = File::open(path).ok()?;
        ImageReader::new(BufReader::new(file)).with_guessed_format().ok()
    };
    let reader = open()?;
    let moving = match reader.format()? {
        ImageFormat::Gif => Some(GifDecoder::new(reader.into_inner()).ok()?.into_frames()),
        ImageFormat::WebP => {
            let decoder = WebPDecoder::new(reader.into_inner()).ok()?;
            decoder.has_animation().then(|| decoder.into_frames())
        }
        _ => None,
    };
    if let Some(moving) = moving {
        let (mut frames, mut room) = (Frames::new(), MOST_PIXELS);
        for frame in moving {
            let Ok(frame) = frame else { break };
            let length = Duration::from(frame.delay()).max(Duration::from_millis(20));
            let picture = smaller(frame.into_buffer().into(), edge).into_rgba8();
            let size = picture.width() as usize * picture.height() as usize;
            let Some(left) = room.checked_sub(size) else { break };
            room = left;
            frames.push((pixels(&picture), length));
        }
        return (!frames.is_empty()).then_some(frames);
    }
    let mut decoder = open()?.into_decoder().ok()?;
    let turned = decoder.orientation().unwrap_or(Orientation::NoTransforms);
    let mut picture = smaller(DynamicImage::from_decoder(decoder).ok()?, edge);
    // As the camera was held.
    picture.apply_orientation(turned);
    Some(vec![(pixels(&picture.into_rgba8()), Duration::ZERO)])
}

#[cfg(test)]
mod tests {
    use image::{
        Delay, Frame,
        codecs::gif::{GifEncoder, Repeat},
    };

    use super::*;

    #[test]
    fn a_picture_that_moves_is_read_whole_and_a_large_one_made_smaller() {
        let folder = tempfile::tempdir().unwrap();
        let path = folder.path().join("moves.gif");
        let mut encoder = GifEncoder::new(File::create(&path).unwrap());
        encoder.set_repeat(Repeat::Infinite).unwrap();
        for shade in [0, 120, 240] {
            let picture = RgbaImage::from_pixel(8, 4, image::Rgba([shade, shade, shade, 255]));
            let delay = Delay::from_saturating_duration(Duration::from_millis(100));
            encoder.encode_frame(Frame::from_parts(picture, 0, 0, delay)).unwrap();
        }
        drop(encoder);
        let frames = read(&path, 100).unwrap();
        assert_eq!(frames.len(), 3);
        assert!(frames.iter().all(|(_, length)| *length == Duration::from_millis(100)));

        let path = folder.path().join("large.png");
        RgbaImage::new(400, 200).save(&path).unwrap();
        let frames = read(&path, 100).unwrap();
        assert_eq!((frames[0].0.width(), frames[0].0.height()), (100, 50));
        assert!(read(&folder.path().join("none.png"), 100).is_none());
    }
}
