//! The small picture that is sent along with an image or a video, so that nobody has to fetch it to see what it is.

use std::{fs::File, io::BufReader, path::Path};

use futures_util::future::BoxFuture;
use image::{
    DynamicImage, ImageDecoder, ImageReader, ImageResult, codecs::jpeg::JpegEncoder, imageops::FilterType,
    metadata::Orientation,
};

use super::extension;

const LONGEST_EDGE: u32 = 320;
const QUALITY: u8 = 75;
const LARGEST_IMAGE: u64 = 64 * 1024 * 1024;

/// How a file can be shown in the conversation.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PreviewKind {
    Image,
    Video,
    Audio,
}

impl PreviewKind {
    pub fn of(extension: &str) -> Option<Self> {
        Some(match extension {
            "png" | "jpg" | "jpeg" | "gif" | "webp" | "bmp" => Self::Image,
            "mp4" | "webm" | "mov" | "mkv" | "m4v" => Self::Video,
            "mp3" | "m4a" | "ogg" | "oga" | "wav" | "flac" | "opus" | "aac" => Self::Audio,
            _ => return None,
        })
    }
}

/// One frame of a video, encoded as any image there is a preview for.
#[derive(Clone, Debug, Default)]
pub struct Still {
    pub image: Vec<u8>,
    /// Of the video. The frame may be smaller.
    pub width: Option<u32>,
    pub height: Option<u32>,
    pub duration_ms: Option<i64>,
}

/// Takes a frame from a video, which each system has its own way of doing.
pub trait Stills: Send + Sync {
    /// `None` when it cannot: the video is then sent without a picture.
    fn take<'a>(&'a self, video: &'a Path) -> BoxFuture<'a, Option<Still>>;
}

#[derive(Debug)]
pub(super) struct Preview {
    pub jpeg: Vec<u8>,
    pub width: u32,
    pub height: u32,
    pub duration_ms: Option<i64>,
}

/// `None` for a file without one, and for one that is damaged.
pub(super) async fn preview(path: &Path, stills: &dyn Stills) -> Option<Preview> {
    let name = path.file_name()?.to_string_lossy();
    let decoded = match PreviewKind::of(&extension(&name))? {
        PreviewKind::Image => {
            let path = path.to_owned();
            crate::storage::blocking(move || {
                let file = File::open(path)?;
                if file.metadata()?.len() > LARGEST_IMAGE {
                    return Ok(None);
                }
                shrink(ImageReader::new(BufReader::new(file)), None).map(Some)
            })
            .await
        }
        PreviewKind::Video => {
            let still = stills.take(path).await?;
            crate::storage::blocking(move || {
                let reader = ImageReader::new(std::io::Cursor::new(&still.image));
                shrink(reader, Some(&still)).map(Some)
            })
            .await
        }
        PreviewKind::Audio => return None,
    };
    decoded.unwrap_or_else(|error| {
        log::warn!("files: no preview: {error}");
        None
    })
}

fn shrink(reader: ImageReader<impl std::io::BufRead + std::io::Seek>, video: Option<&Still>) -> ImageResult<Preview> {
    // By what it is, as everywhere: its name was checked before.
    let mut decoder = reader.with_guessed_format()?.into_decoder()?;
    let orientation = decoder.orientation().unwrap_or(Orientation::NoTransforms);
    let mut image = DynamicImage::from_decoder(decoder)?;
    image.apply_orientation(orientation);
    let (width, height) = (image.width(), image.height());
    if width.max(height) > LONGEST_EDGE {
        image = image.resize(LONGEST_EDGE, LONGEST_EDGE, FilterType::Triangle);
    }
    let mut jpeg = Vec::new();
    // A JPEG has no transparency, and what is transparent is black without this.
    let image = on_white(image);
    image.write_with_encoder(JpegEncoder::new_with_quality(&mut jpeg, QUALITY))?;
    Ok(Preview {
        jpeg,
        width: video.and_then(|video| video.width).unwrap_or(width),
        height: video.and_then(|video| video.height).unwrap_or(height),
        duration_ms: video.and_then(|video| video.duration_ms),
    })
}

/// Without what shows through.
pub(crate) fn on_white(image: DynamicImage) -> DynamicImage {
    if !image.color().has_alpha() {
        return DynamicImage::ImageRgb8(image.into_rgb8());
    }
    let mut ground = image::RgbaImage::from_pixel(image.width(), image.height(), image::Rgba([255; 4]));
    image::imageops::overlay(&mut ground, &image.into_rgba8(), 0, 0);
    DynamicImage::ImageRgb8(DynamicImage::ImageRgba8(ground).into_rgb8())
}

#[cfg(test)]
mod tests {
    use super::*;

    struct OneFrame;

    impl Stills for OneFrame {
        fn take<'a>(&'a self, _: &'a Path) -> BoxFuture<'a, Option<Still>> {
            let mut image = Vec::new();
            let frame = DynamicImage::new_rgb8(64, 36);
            frame.write_with_encoder(JpegEncoder::new(&mut image)).unwrap();
            let still = Still {
                image,
                width: Some(1920),
                height: Some(1080),
                duration_ms: Some(5000),
            };
            Box::pin(async { Some(still) })
        }
    }

    #[tokio::test]
    async fn images_and_videos_get_a_small_picture() {
        let folder = tempfile::tempdir().unwrap();
        let path = |name: &str| folder.path().join(name);
        DynamicImage::new_rgba8(1000, 500).save(path("wide.png")).unwrap();
        let wide = preview(&path("wide.png"), &OneFrame).await.unwrap();
        assert_eq!((wide.width, wide.height, wide.duration_ms), (1000, 500, None));
        let small = image::load_from_memory(&wide.jpeg).unwrap();
        assert_eq!((small.width(), small.height()), (320, 160));
        assert!(
            small
                .to_rgb8()
                .pixels()
                .all(|pixel| pixel.0.iter().all(|part| *part > 250))
        );

        let video = preview(&path("a.mp4"), &OneFrame).await.unwrap();
        assert_eq!((video.width, video.height, video.duration_ms), (1920, 1080, Some(5000)));
        std::fs::write(path("broken.png"), "text").unwrap();
        for name in ["broken.png", "missing.png", "a.txt", "a.mp3"] {
            assert!(preview(&path(name), &OneFrame).await.is_none(), "{name}");
        }
    }
}
