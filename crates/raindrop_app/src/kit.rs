//! The emergency kit: one page to print, with what it takes to get back in when every device is gone. That is the
//! recovery words or the authenticator's backup codes, and the servers to recover from.
//!
//! It can only be made while those are on the screen: the words are nowhere once their dialog closes, and a server keeps
//! only hashes of the codes. The page is a PDF in the typeface that every reader of those has, so there is little to
//! write, and nothing in it but plain Latin letters.

use std::{fmt::Write, fs, sync::Arc};

use chrono::Local;
use zeroize::Zeroizing;

use crate::{
    app::App,
    page::{Button, Icon, Page},
    platform::SavePlace,
};

/// What is on the page besides its own words.
#[derive(Clone, Default)]
pub struct Kit {
    pub words: Vec<String>,
    pub backup_codes: Vec<String>,
    /// As `host:port`.
    pub servers: Vec<String>,
}

/// The id of its button.
pub const SAVE: &str = "kit";

pub fn button() -> Button {
    Button::quiet(SAVE, "Save emergency kit").icon(Icon::Pdf)
}

/// Every server the person is on, for the page.
pub async fn servers(app: &Arc<App>) -> Vec<String> {
    let known = app.blocking(|app| app.core().shared.vault.active_and_listed()).await;
    let known = known.unwrap_or_else(|error| {
        log::warn!("kit: could not read the servers: {error}");
        Vec::new()
    });
    known.iter().map(|server| server.key()).collect()
}

/// What came of saving it. `None` when the person thought better of it, or has not tried.
pub type Outcome = Option<Result<(), String>>;

/// Says so on the page that shows the words or the codes: what is said at the foot of the window is behind it.
pub fn told(page: Page, outcome: &Outcome) -> Page {
    match outcome {
        Some(Ok(())) => page.text("Emergency kit saved. Print it, then delete the file."),
        Some(Err(why)) => page.error(&Some(format!("Could not save the emergency kit: {why}"))),
        None => page,
    }
}

/// Has the person choose where it goes.
pub async fn save(app: &Arc<App>, kit: &Kit) -> Outcome {
    let now = Local::now();
    let name = format!("raindrop-emergency-kit-{}.pdf", now.format("%Y-%m-%d"));
    let pdf = Zeroizing::new(kit.pdf(&now.format("%-d %B %Y").to_string()));
    match keep(app, name, "application/pdf", pdf).await {
        Ok(is_saved) => is_saved.then_some(Ok(())),
        Err(why) => Some(Err(why)),
    }
}

/// Has the person choose where a file goes. Returns whether they did.
pub async fn keep(app: &Arc<App>, name: String, mime: &str, bytes: Zeroizing<Vec<u8>>) -> Result<bool, String> {
    match app.platform().choose_place(name.clone()).await {
        SavePlace::Nowhere => Ok(false),
        SavePlace::Path { path } => {
            let written = app.blocking(move |_| fs::write(path, &*bytes)).await;
            written.map(|()| true).map_err(|error| error.to_string())
        }
        SavePlace::Later => {
            // The system takes a file, which is gone as soon as it has its copy, or when the app next starts.
            let as_kept = name.clone();
            let written = app.blocking(move |app| {
                let path = app.core().shared.files.new_opened(&as_kept)?;
                fs::write(&path, &*bytes).map(|()| path)
            });
            let path = written.await.map_err(|error| error.to_string())?;
            let to_send = path.to_string_lossy().into_owned();
            let exported = app.platform().export_file(to_send, name, mime.into()).await;
            if let Err(error) = app.blocking(move |_| fs::remove_file(path)).await {
                log::warn!("a file that was handed over is still there: {error}");
            }
            exported.map_err(|error| error.to_string())
        }
    }
}

/// A4, in points.
const WIDTH: f64 = 595.28;
const HEIGHT: f64 = 841.89;
const MARGIN: f64 = 40.;
const INSET: f64 = 10.;

/// How wide each letter from the space on is in Helvetica, in thousandths of its size.
const WIDTHS: [u16; 95] = [
    278, 278, 355, 556, 556, 889, 667, 191, 333, 333, 389, 584, 278, 333, 278, 278, 556, 556, 556, 556, 556, 556, 556,
    556, 556, 556, 278, 278, 584, 584, 584, 556, 1015, 667, 667, 722, 722, 667, 611, 778, 722, 278, 500, 667, 556, 833,
    722, 778, 667, 778, 722, 667, 611, 722, 667, 944, 667, 667, 611, 278, 278, 278, 469, 556, 333, 556, 556, 500, 556,
    556, 278, 556, 556, 222, 222, 500, 222, 833, 556, 556, 556, 556, 333, 500, 278, 556, 500, 722, 500, 500, 500, 334,
    260, 334, 584,
];

fn width_of(text: &str, size: f64) -> f64 {
    let letter = |letter: char| {
        let place = (letter as usize).checked_sub(' ' as usize);
        let known = place.and_then(|place| WIDTHS.get(place));
        f64::from(known.copied().unwrap_or(WIDTHS[31]))
    };
    text.chars().map(letter).sum::<f64>() * size / 1000.
}

#[derive(Clone, Copy)]
enum Face {
    Plain,
    Bold,
    /// Small, and grey.
    Aside,
}

impl Kit {
    fn pdf(&self, made: &str) -> Vec<u8> {
        let mut sheet = Sheet::default();
        sheet.line("Raindrop emergency kit", Face::Bold, 22.);
        sheet.down(4.);
        sheet.line(&format!("Made {made}"), Face::Aside, 9.);
        sheet.down(12.);
        sheet.paragraph(
            "Keep this page somewhere safe and private, like a drawer at home or a safe. Anyone who has it can get into \
             your Raindrop accounts. Nobody can recover any of this for you, including the owners of your servers.",
        );
        if !self.words.is_empty() {
            sheet.heading("Recovery words");
            let words = self.words.iter().enumerate();
            let words: Vec<_> = words.map(|(at, word)| format!("{}. {word}", at + 1)).collect();
            sheet.boxed(|sheet| sheet.columns(&words, 4));
        }
        if !self.backup_codes.is_empty() {
            sheet.heading("Authenticator backup codes");
            sheet.boxed(|sheet| {
                sheet.line("Each works once in place of an authenticator code.", Face::Aside, 9.);
                sheet.down(6.);
                sheet.columns(&self.backup_codes, 2);
            });
        }
        sheet.heading("Your servers");
        sheet.boxed(|sheet| {
            let hint = "Recovering needs the address of one server you are on. Add any you join later.";
            sheet.line(hint, Face::Aside, 9.);
            sheet.down(6.);
            // As many as there is room for: one that can be reached is enough.
            for server in self.servers.iter().take(18) {
                sheet.line(server, Face::Plain, 12.);
            }
            for _ in self.servers.len()..4 {
                sheet.down(22.);
                sheet.rule();
            }
        });
        sheet.heading("If you lose every device");
        for step in [
            "Install Raindrop and choose \"Use my recovery words\".",
            "Enter one server address above and the 24 words.",
            "If you set up an authenticator, give a code from it, or one of the backup codes if it went with your \
             devices.",
            "Your other servers come back on their own. Then make new recovery words and a new emergency kit.",
        ] {
            sheet.bullet(step);
        }
        sheet.finish()
    }
}

/// What is drawn, from the top down.
struct Sheet {
    drawn: String,
    /// How far down the next line begins.
    top: f64,
    left: f64,
}

impl Default for Sheet {
    fn default() -> Self {
        Self {
            drawn: String::new(),
            top: MARGIN,
            left: MARGIN,
        }
    }
}

impl Sheet {
    fn down(&mut self, space: f64) {
        self.top += space;
    }

    fn write(&mut self, x: f64, text: &str, face: Face, size: f64) {
        let (font, grey) = match face {
            Face::Plain => ("F1", 0.),
            Face::Bold => ("F2", 0.),
            Face::Aside => ("F1", 0.38),
        };
        let y = HEIGHT - self.top - size;
        let mut shown = String::new();
        for letter in text.chars() {
            match letter {
                '(' | ')' | '\\' => shown.extend(['\\', letter]),
                ' '..='~' => shown.push(letter),
                // A host may be written in any letters. This typeface has only these.
                _ => shown.push('?'),
            }
        }
        // Writing to text does not fail.
        let _ = writeln!(
            self.drawn,
            "BT {grey} g /{font} {size} Tf {x:.2} {y:.2} Td ({shown}) Tj ET"
        );
    }

    fn line(&mut self, text: &str, face: Face, size: f64) {
        self.write(self.left, text, face, size);
        self.top += size * 1.25;
    }

    fn heading(&mut self, text: &str) {
        self.down(16.);
        self.line(text, Face::Bold, 14.);
        self.down(4.);
    }

    fn wrapped(&mut self, text: &str, room: f64) {
        let mut line = String::new();
        for word in text.split(' ') {
            let longer = if line.is_empty() {
                word.to_owned()
            } else {
                format!("{line} {word}")
            };
            if width_of(&longer, 12.) > room && !line.is_empty() {
                self.line(&line, Face::Plain, 12.);
                word.clone_into(&mut line);
            } else {
                line = longer;
            }
        }
        self.line(&line, Face::Plain, 12.);
    }

    fn paragraph(&mut self, text: &str) {
        self.wrapped(text, WIDTH - MARGIN - self.left);
    }

    fn bullet(&mut self, text: &str) {
        let left = self.left;
        self.write(left, "-", Face::Plain, 12.);
        self.left += 14.;
        self.paragraph(text);
        self.left = left;
        self.down(3.);
    }

    fn columns(&mut self, texts: &[String], columns: usize) {
        let width = (WIDTH - 2. * (MARGIN + INSET)) / columns as f64;
        for row in texts.chunks(columns) {
            for (column, text) in row.iter().enumerate() {
                self.write(self.left + width * column as f64, text, Face::Plain, 12.);
            }
            self.down(20.);
        }
        self.down(-5.);
    }

    /// A line to write on.
    fn rule(&mut self) {
        let (from, to, y) = (self.left, WIDTH - MARGIN - INSET, HEIGHT - self.top);
        let _ = writeln!(self.drawn, "0.74 G 0.5 w {from:.2} {y:.2} m {to:.2} {y:.2} l S");
    }

    fn boxed(&mut self, draw: impl FnOnce(&mut Self)) {
        let (from, left) = (self.top, self.left);
        self.top += INSET;
        self.left += INSET;
        draw(self);
        self.top += INSET;
        self.left = left;
        let (width, height) = (WIDTH - 2. * MARGIN, self.top - from);
        let y = HEIGHT - self.top;
        let _ = writeln!(self.drawn, "0.46 G 0.8 w {left:.2} {y:.2} {width:.2} {height:.2} re S");
    }

    fn finish(self) -> Vec<u8> {
        let font =
            |name: &str| format!("<< /Type /Font /Subtype /Type1 /BaseFont /{name} /Encoding /WinAnsiEncoding >>");
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R >>".to_owned(),
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>".to_owned(),
            format!(
                "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {WIDTH} {HEIGHT}] /Resources << /Font << /F1 4 0 R /F2 5 0 \
                 R >> >> /Contents 6 0 R >>"
            ),
            font("Helvetica"),
            font("Helvetica-Bold"),
            format!("<< /Length {} >>\nstream\n{}endstream", self.drawn.len(), self.drawn),
            "<< /Title (Raindrop emergency kit) /Creator (Raindrop) >>".to_owned(),
        ];
        let mut pdf = "%PDF-1.4\n".to_owned();
        let mut places = Vec::new();
        for (number, object) in objects.iter().enumerate() {
            places.push(pdf.len());
            let _ = write!(pdf, "{} 0 obj\n{object}\nendobj\n", number + 1);
        }
        let start = pdf.len();
        let _ = write!(pdf, "xref\n0 {}\n0000000000 65535 f \n", objects.len() + 1);
        for place in places {
            // Each of these lines is twenty bytes long, which the space before its end makes up.
            let _ = writeln!(pdf, "{place:010} 00000 n ");
        }
        let _ = write!(
            pdf,
            "trailer\n<< /Size {} /Root 1 0 R /Info 7 0 R >>\nstartxref\n{start}\n%%EOF\n",
            objects.len() + 1
        );
        pdf.into_bytes()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn kit() -> Kit {
        Kit {
            words: (1..=24).map(|number| format!("word{number}")).collect(),
            backup_codes: Vec::new(),
            servers: vec!["raindrop.example.com:5001".into(), "(home)\\é:1".into()],
        }
    }

    #[test]
    fn it_says_everything_there_is_to_say() {
        let pdf = String::from_utf8(kit().pdf("31 December 2026")).unwrap();
        for said in [
            "(Made 31 December 2026)",
            "(1. word1)",
            "(24. word24)",
            "(raindrop.example.com:5001)",
            "(\\(home\\)\\\\?:1)",
            "(Recovery words)",
        ] {
            assert!(pdf.contains(said), "{said}");
        }
        assert!(!pdf.contains("backup codes)"));
        let codes = Kit {
            backup_codes: vec!["ABCD-EFGH".into()],
            ..Kit::default()
        };
        let pdf = String::from_utf8(codes.pdf("today")).unwrap();
        assert!(pdf.contains("(ABCD-EFGH)") && !pdf.contains("(Recovery words)"));
        if let Some(folder) = std::env::var_os("RAINDROP_PICTURES") {
            std::fs::write(
                std::path::Path::new(&folder).join("kit.pdf"),
                kit().pdf("31 December 2026"),
            )
            .unwrap();
        }
    }

    #[test]
    fn every_part_is_where_the_table_at_its_end_says() {
        let pdf = String::from_utf8(kit().pdf("today")).unwrap();
        let start: usize = pdf.lines().rev().nth(1).unwrap().parse().unwrap();
        assert!(pdf[start..].starts_with("xref"));
        let places = pdf[start..].lines().skip(3).take(7);
        for (number, place) in places.enumerate() {
            let place: usize = place[..10].parse().unwrap();
            assert!(pdf[place..].starts_with(&format!("{} 0 obj", number + 1)));
        }
        // The longest page still ends above the edge.
        let lines = pdf.lines().filter_map(|line| line.split_once(" Td ("));
        let lowest = lines.filter_map(|(before, _)| before.rsplit(' ').next()?.parse::<f64>().ok());
        assert!(lowest.fold(HEIGHT, f64::min) > MARGIN);
    }
}
