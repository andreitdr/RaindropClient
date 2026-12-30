//! Colours, and which of them can be read on which. The arithmetic is Flutter's, so a theme looks as it always has.

use std::fmt;

/// Red, green, blue and alpha, each from 0 to 1.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Color {
    r: f64,
    g: f64,
    b: f64,
    a: f64,
}

pub const WHITE: Color = Color::rgb(0xff_ff_ff);
pub const BLACK: Color = Color::rgb(0);

impl Color {
    /// Opaque, from `0xRRGGBB`.
    pub const fn rgb(value: u32) -> Self {
        Self::argb(0xff00_0000 | value)
    }

    pub const fn argb(value: u32) -> Self {
        const fn part(value: u32, shift: u32) -> f64 {
            (value >> shift & 0xff) as f64 / 255.0
        }
        Self {
            r: part(value, 16),
            g: part(value, 8),
            b: part(value, 0),
            a: part(value, 24),
        }
    }

    /// `0xAARRGGBB`, for whoever draws it.
    pub fn to_argb(self) -> u32 {
        let part = |value: f64, shift| ((value * 255.0).round() as u32 & 0xff) << shift;
        part(self.a, 24) | part(self.r, 16) | part(self.g, 8) | part(self.b, 0)
    }

    /// Reads `#RRGGBB`, with or without the `#`.
    pub fn parse(text: &str) -> Option<Self> {
        let digits = text.strip_prefix('#').unwrap_or(text);
        if !digits.bytes().all(|digit| digit.is_ascii_hexdigit()) {
            return None;
        }
        let value = u32::from_str_radix(digits, 16).ok()?;
        match digits.len() {
            6 => Some(Self::rgb(value)),
            8 => Some(Self::argb(value)),
            _ => None,
        }
    }

    pub fn with_alpha(self, a: f64) -> Self {
        Self { a, ..self }
    }

    /// From this colour to `other`, `part` of the way.
    pub fn mix(self, other: Self, part: f64) -> Self {
        let between = |a: f64, b: f64| (a * (1.0 - part) + b * part).clamp(0.0, 1.0);
        Self {
            r: between(self.r, other.r),
            g: between(self.g, other.g),
            b: between(self.b, other.b),
            a: between(self.a, other.a),
        }
    }

    fn luminance(self) -> f64 {
        let linear = |part: f64| {
            if part <= 0.03928 {
                part / 12.92
            } else {
                ((part + 0.055) / 1.055).powf(2.4)
            }
        };
        0.2126 * linear(self.r) + 0.7152 * linear(self.g) + 0.0722 * linear(self.b)
    }
}

/// `#RRGGBB`, as a theme's file has it.
impl fmt::Display for Color {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "#{:06X}", self.to_argb() & 0xff_ff_ff)
    }
}

/// Hue in degrees, saturation and lightness from 0 to 1.
#[derive(Clone, Copy)]
pub(super) struct Hsl {
    hue: f64,
    saturation: f64,
    lightness: f64,
    alpha: f64,
}

impl Hsl {
    /// The same hue at another `lightness`, no more saturated than `most`.
    pub fn shade(self, lightness: f64, most: f64) -> Color {
        Color::from(Self {
            lightness,
            saturation: self.saturation.min(most),
            ..self
        })
    }
}

impl From<Color> for Hsl {
    fn from(Color { r, g, b, a }: Color) -> Self {
        let (max, min) = (r.max(g).max(b), r.min(g).min(b));
        let delta = max - min;
        let hue = if delta == 0.0 {
            0.0
        } else if max == r {
            60.0 * ((g - b) / delta).rem_euclid(6.0)
        } else if max == g {
            60.0 * ((b - r) / delta + 2.0)
        } else {
            60.0 * ((r - g) / delta + 4.0)
        };
        let lightness = f64::midpoint(max, min);
        let saturation = if min == max {
            0.0
        } else {
            (delta / (1.0 - (2.0 * lightness - 1.0).abs())).clamp(0.0, 1.0)
        };
        Self {
            hue,
            saturation,
            lightness,
            alpha: a,
        }
    }
}

impl From<Hsl> for Color {
    fn from(hsl: Hsl) -> Self {
        let chroma = (1.0 - (2.0 * hsl.lightness - 1.0).abs()) * hsl.saturation;
        let secondary = chroma * (1.0 - ((hsl.hue / 60.0) % 2.0 - 1.0).abs());
        let base = hsl.lightness - chroma / 2.0;
        let (r, g, b) = match hsl.hue {
            hue if hue < 60.0 => (chroma, secondary, 0.0),
            hue if hue < 120.0 => (secondary, chroma, 0.0),
            hue if hue < 180.0 => (0.0, chroma, secondary),
            hue if hue < 240.0 => (0.0, secondary, chroma),
            hue if hue < 300.0 => (secondary, 0.0, chroma),
            _ => (chroma, 0.0, secondary),
        };
        // Whole steps, as Flutter makes them.
        let step = |part: f64| ((part + base) * 255.0).round() / 255.0;
        Self {
            r: step(r),
            g: step(g),
            b: step(b),
            a: (hsl.alpha * 255.0).round() / 255.0,
        }
    }
}

/// The contrast between two opaque colours, from 1 to 21 (WCAG 2).
pub fn contrast(a: Color, b: Color) -> f64 {
    let (a, b) = (a.luminance(), b.luminance());
    (a.max(b) + 0.05) / (a.min(b) + 0.05)
}

/// `color`, made lighter or darker only as far as it takes to be read on every one of `backgrounds` with a contrast of
/// `minimum`. A theme can name any accent: this keeps text in it legible while its hue stays the person's own.
pub fn readable_on(color: Color, backgrounds: &[Color], minimum: f64) -> Color {
    let reads = |color: Color| backgrounds.iter().all(|under| contrast(color, *under) >= minimum);
    if reads(color) {
        return color;
    }
    let hsl = Hsl::from(color);
    // Both ways, nearest first: which one works depends on the backgrounds, and in the middle greys either may.
    for step in 1..=50 {
        for by in [f64::from(step) / 50.0, -f64::from(step) / 50.0] {
            let lightness = hsl.lightness + by;
            if (0.0..=1.0).contains(&lightness) {
                let candidate = Color::from(Hsl { lightness, ..hsl });
                if reads(candidate) {
                    return candidate;
                }
            }
        }
    }
    // No colour is read on all of them, such as on black and white at once: the end that does best at its worst.
    let worst = |color: Color| {
        let each = backgrounds.iter().map(|under| contrast(color, *under));
        each.fold(f64::INFINITY, f64::min)
    };
    if worst(WHITE) >= worst(BLACK) { WHITE } else { BLACK }
}

/// Eight muted tones for people without a picture, each dark enough for a white initial. Their hues are spread apart,
/// so that neighbours in a list rarely look alike, and kept clear of the lamp and error colours, which mean something.
const PERSON_TONES: [u32; 8] = [
    0x3f_6f_b5, 0x2f_7d_7a, 0x7a_5f_b0, 0x4b_7a_45, 0x9a_52_86, 0x5a_6b_8c, 0x8a_6a_3a, 0x39_78_9b,
];

/// The tone of somebody without a picture: the same for the same account on every device.
pub fn person_tone(user_id: &str) -> Color {
    let mut hash = 0x811c_9dc5_u32;
    for unit in user_id.encode_utf16() {
        hash = (hash ^ u32::from(unit)).wrapping_mul(0x0100_0193);
    }
    // The low bits of this hash alone follow the last characters too closely.
    hash ^= hash >> 16;
    hash = hash.wrapping_mul(0x045d_9f3b);
    hash ^= hash >> 16;
    Color::rgb(PERSON_TONES[hash as usize % PERSON_TONES.len()])
}
