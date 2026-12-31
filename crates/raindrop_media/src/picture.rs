//! One picture: read from what the app took, made smaller, and written the way the app draws.

use livekit::webrtc::{
    native::yuv_helper,
    prelude::{I420Buffer, VideoBuffer},
};
use raindrop_media_api::{Pixels, Size};

pub fn size_of(picture: &impl VideoBuffer) -> Size {
    Size {
        width: picture.width(),
        height: picture.height(),
    }
}

/// `None` when there are fewer bytes than the picture needs.
pub fn read(size: Size, pixels: Pixels, bytes: &[u8]) -> Option<I420Buffer> {
    let Size { width, height } = size;
    if width == 0 || height == 0 || bytes.len() < pixels.length(size) {
        return None;
    }
    let (columns, rows) = (width as i32, height as i32);
    let mut picture = I420Buffer::new(width, height);
    let (stride_y, stride_u, stride_v) = picture.strides();
    let (y, u, v) = picture.data_mut();
    let (luma, colour) = bytes.split_at((width * height) as usize);
    match pixels {
        Pixels::Nv12 => {
            let stride = 2 * width.div_ceil(2);
            yuv_helper::nv12_to_i420(
                luma, width, colour, stride, y, stride_y, u, stride_u, v, stride_v, columns, rows,
            );
        }
        Pixels::I420 => {
            let half = width.div_ceil(2) as usize;
            let (first, second) = colour.split_at(half * height.div_ceil(2) as usize);
            copy(luma, width as usize, y, stride_y);
            copy(first, half, u, stride_u);
            copy(second, half, v, stride_v);
        }
        // The library names them by the number they are, whose lowest byte comes first.
        Pixels::Rgba => {
            yuv_helper::abgr_to_i420(bytes, 4 * width, y, stride_y, u, stride_u, v, stride_v, columns, rows);
        }
        Pixels::Bgra => {
            yuv_helper::argb_to_i420(bytes, 4 * width, y, stride_y, u, stride_u, v, stride_v, columns, rows);
        }
    }
    Some(picture)
}

/// Into rows without any gaps.
pub fn write(picture: &I420Buffer, pixels: Pixels) -> Vec<u8> {
    let size = size_of(picture);
    let Size { width, height } = size;
    let (columns, rows) = (width as i32, height as i32);
    let (stride_y, stride_u, stride_v) = picture.strides();
    let (y, u, v) = picture.data();
    let mut bytes = vec![0; pixels.length(size)];
    match pixels {
        Pixels::Nv12 => {
            let (luma, colour) = bytes.split_at_mut((width * height) as usize);
            let stride = 2 * width.div_ceil(2);
            yuv_helper::i420_to_nv12(
                y, stride_y, u, stride_u, v, stride_v, luma, width, colour, stride, columns, rows,
            );
        }
        Pixels::I420 => {
            let half = width.div_ceil(2);
            let (luma, colour) = bytes.split_at_mut((width * height) as usize);
            let (first, second) = colour.split_at_mut((half * height.div_ceil(2)) as usize);
            copy(y, stride_y as usize, luma, width);
            copy(u, stride_u as usize, first, half);
            copy(v, stride_v as usize, second, half);
        }
        Pixels::Rgba => {
            yuv_helper::i420_to_abgr(
                y,
                stride_y,
                u,
                stride_u,
                v,
                stride_v,
                &mut bytes,
                4 * width,
                columns,
                rows,
            );
        }
        Pixels::Bgra => {
            yuv_helper::i420_to_argb(
                y,
                stride_y,
                u,
                stride_u,
                v,
                stride_v,
                &mut bytes,
                4 * width,
                columns,
                rows,
            );
        }
    }
    bytes
}

/// A picture of the four bytes that desktops use, made to fit into `room`, as a JPEG.
#[cfg(not(any(target_os = "ios", target_os = "android")))]
pub fn small_jpeg(size: Size, bytes: &[u8], room: Size) -> Option<Vec<u8>> {
    let mut picture = read(size, Pixels::Bgra, bytes)?;
    let small = scaled(&mut picture, fitted(size, room)).unwrap_or(picture);
    let Size { width, height } = size_of(&small);
    let colours: Vec<u8> = write(&small, Pixels::Rgba)
        .as_chunks::<4>()
        .0
        .iter()
        .flat_map(|[red, green, blue, _]| [*red, *green, *blue])
        .collect();
    let mut jpeg = Vec::new();
    let mut encoder = image::codecs::jpeg::JpegEncoder::new_with_quality(&mut jpeg, 80);
    encoder
        .encode(&colours, width, height, image::ExtendedColorType::Rgb8)
        .ok()?;
    Some(jpeg)
}

fn copy(from: &[u8], stride: usize, to: &mut [u8], to_stride: u32) {
    let to_stride = to_stride as usize;
    for (from, to) in from.chunks(stride).zip(to.chunks_mut(to_stride)) {
        let length = from.len().min(to.len());
        to[..length].copy_from_slice(&from[..length]);
    }
}

/// `size` made to fit into `room`, whichever way that is turned, in the same shape and never larger. The sides are even,
/// as the encoder wants them.
pub fn fitted(size: Size, room: Size) -> Size {
    let sides = |size: Size| (size.width.max(size.height).max(1), size.width.min(size.height).max(1));
    let ((long, short), (most_long, most_short)) = (sides(size), sides(room));
    let scale = (f64::from(most_long) / f64::from(long)).min(f64::from(most_short) / f64::from(short));
    if scale >= 1. {
        return Size {
            width: size.width & !1,
            height: size.height & !1,
        };
    }
    let scaled = |side: u32| ((f64::from(side) * scale / 2.).round() as u32 * 2).max(2);
    Size {
        width: scaled(size.width),
        height: scaled(size.height),
    }
}

/// `None` when it has that size already.
pub fn scaled(picture: &mut I420Buffer, to: Size) -> Option<I420Buffer> {
    (size_of(picture) != to).then(|| picture.scale(to.width as i32, to.height as i32))
}

#[cfg(test)]
mod tests {
    use super::*;

    const fn size(width: u32, height: u32) -> Size {
        Size { width, height }
    }

    #[test]
    fn a_picture_comes_back_as_it_was() {
        let size = size(6, 4);
        for pixels in [Pixels::Nv12, Pixels::I420] {
            let bytes: Vec<u8> = (0..pixels.length(size)).map(|n| n as u8 * 3).collect();
            let picture = read(size, pixels, &bytes).unwrap();
            assert_eq!(write(&picture, pixels), bytes, "{pixels:?}");
        }
        // Red in both, whichever end it is written from.
        for (pixels, red) in [(Pixels::Rgba, [255, 0, 0, 255]), (Pixels::Bgra, [0, 0, 255, 255])] {
            let picture = read(size, pixels, &red.repeat(24)).unwrap();
            let bytes = write(&picture, pixels);
            let near = |(a, b): (&u8, &u8)| a.abs_diff(*b) < 6;
            assert!(bytes.iter().zip(red.iter().cycle()).all(near), "{pixels:?}: {bytes:?}");
        }
        assert!(read(size, Pixels::Rgba, &[0; 95]).is_none(), "too few bytes");
        assert!(read(self::size(0, 4), Pixels::Rgba, &[]).is_none());
    }

    #[test]
    fn a_picture_is_fitted_in_its_own_shape_and_never_made_larger() {
        let room = size(1920, 1080);
        assert_eq!(fitted(size(3840, 2160), room), room);
        assert_eq!(fitted(size(5120, 1440), room), size(1920, 540));
        // Held upright, the room is too.
        assert_eq!(fitted(size(1170, 2532), room), size(888, 1920));
        assert_eq!(fitted(size(901, 601), room), size(900, 600));
        assert_eq!(fitted(size(1920, 1080), size(854, 480)), size(854, 480));
        assert_eq!(fitted(size(4000, 3), room), size(1920, 2));
    }
}
