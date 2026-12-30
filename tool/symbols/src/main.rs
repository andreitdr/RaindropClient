//! Draws `assets/symbols/*.svg`, which the Android and the Slint app show, from Google's Material Icons font. Apple's
//! have symbols of their own. Run it after adding a line to `symbols.txt`:
//!
//! `cargo run --manifest-path tool/symbols/Cargo.toml -- MaterialIcons-Regular.otf`

use std::{fmt::Write, fs, path::Path};

use ttf_parser::{Face, OutlineBuilder};

/// Writes a path on a canvas of 24 by 24, with y pointing down.
struct Pen {
    path: String,
    scale: f32,
    top: f32,
}

impl Pen {
    fn to(&mut self, command: char, points: &[(f32, f32)]) {
        self.path.push(command);
        for (place, (x, y)) in points.iter().enumerate() {
            let round = |value: f32| (value * 1000.0).round() / 1000.0;
            let (x, y) = (round(x * self.scale), round((self.top - y) * self.scale));
            let space = if place > 0 { " " } else { "" };
            write!(self.path, "{space}{x} {y}").expect("a string takes it");
        }
    }
}

impl OutlineBuilder for Pen {
    fn move_to(&mut self, x: f32, y: f32) {
        self.to('M', &[(x, y)]);
    }

    fn line_to(&mut self, x: f32, y: f32) {
        self.to('L', &[(x, y)]);
    }

    fn quad_to(&mut self, x1: f32, y1: f32, x: f32, y: f32) {
        self.to('Q', &[(x1, y1), (x, y)]);
    }

    fn curve_to(&mut self, x1: f32, y1: f32, x2: f32, y2: f32, x: f32, y: f32) {
        self.to('C', &[(x1, y1), (x2, y2), (x, y)]);
    }

    fn close(&mut self) {
        self.path.push('Z');
    }
}

fn main() {
    let font = std::env::args().nth(1).expect("the path of MaterialIcons-Regular.otf");
    let font = fs::read(font).expect("the font");
    let face = Face::parse(&font, 0).expect("a font");
    let here = Path::new(env!("CARGO_MANIFEST_DIR"));
    let drawn = here.join("../../assets/symbols");
    let names = fs::read_to_string(here.join("symbols.txt")).expect("symbols.txt");
    for line in names.lines().filter(|line| !line.is_empty() && !line.starts_with('#')) {
        let mut words = line.split_whitespace();
        let (Some(name), Some(code)) = (words.next(), words.next()) else {
            panic!("{line:?} is not a name and a code");
        };
        let code = u32::from_str_radix(code, 16)
            .ok()
            .and_then(char::from_u32)
            .expect("a code point");
        let glyph = face
            .glyph_index(code)
            .unwrap_or_else(|| panic!("the font has no {name}"));
        let mut pen = Pen {
            path: String::new(),
            scale: 24.0 / f32::from(face.units_per_em()),
            top: f32::from(face.ascender()),
        };
        face.outline_glyph(glyph, &mut pen).expect("an outline");
        let svg = format!(
            "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 24 24\"><path d=\"{}\"/></svg>\n",
            pen.path
        );
        fs::write(drawn.join(format!("{name}.svg")), svg).expect("a file");
    }
}
