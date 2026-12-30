//! QR codes: made to be shown, and read from what a camera sees.

use qrcode::{Color, EcLevel, QrCode};
use rqrr::PreparedImage;

/// A QR code: `size` squares each way, row by row.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct Qr {
    pub size: u32,
    pub dark: Vec<bool>,
}

impl Qr {
    /// `None` when the text is too long for one.
    pub fn new(text: &str) -> Option<Self> {
        let code = QrCode::with_error_correction_level(text, EcLevel::M).ok()?;
        Some(Self {
            size: code.width().try_into().ok()?,
            dark: code
                .into_colors()
                .into_iter()
                .map(|color| color == Color::Dark)
                .collect(),
        })
    }
}

/// What a code in a picture says. `light` has a byte for each pixel, and `line` bytes for each row of them. For a
/// system that cannot read codes by itself.
#[uniffi::export]
pub fn read_qr(light: &[u8], width: u32, height: u32, line: u32) -> Option<String> {
    let [width, height, line] = [width, height, line].map(|size| size as usize);
    // The last row may end with its last pixel.
    if width == 0 || width > line || light.len() < line.checked_mul(height.checked_sub(1)?)?.checked_add(width)? {
        return None;
    }
    let mut picture = PreparedImage::prepare_from_greyscale(width, height, |x, y| light[y * line + x]);
    let read = |grid: rqrr::Grid<_>| grid.decode().ok().map(|(_, text)| text);
    picture.detect_grids().into_iter().find_map(read)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_code_that_is_shown_can_be_read() {
        const SQUARE: usize = 6;
        const EDGE: usize = 4;
        let code = Qr::new("RD-1234-5678").unwrap();
        let count = code.size as usize;
        let width = (count + 2 * EDGE) * SQUARE;
        // A camera's rows are often longer than the picture.
        let line = width + 13;
        let mut light = vec![0xEE; line * width];
        for (place, _) in code.dark.iter().enumerate().filter(|(_, dark)| **dark) {
            let (left, top) = ((place % count + EDGE) * SQUARE, (place / count + EDGE) * SQUARE);
            for row in top..top + SQUARE {
                light[row * line + left..][..SQUARE].fill(0x22);
            }
        }
        light.truncate(line * (width - 1) + width);
        let read = |light: &[u8], height: usize| {
            let [width, height, line] = [width, height, line].map(|size| size.try_into().unwrap());
            read_qr(light, width, height, line)
        };
        assert_eq!(read(&light, width).as_deref(), Some("RD-1234-5678"));
        assert_eq!(read(&light, width + 1), None, "there are not that many rows");
        assert_eq!(read(&vec![0x80; line * width], width), None);
        assert_eq!(read_qr(&[], 0, 0, 0), None);
    }
}
