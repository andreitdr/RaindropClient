//! What a file really is, from its first bytes. The server never sees them, so nobody else would notice a program that
//! calls itself a video.

use std::{fs::File, io, io::Read, path::Path};

/// How much of a file is looked at.
const HEAD: usize = 4096;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Format {
    Png,
    Jpeg,
    Gif,
    Webp,
    Bmp,
    /// MP4 and QuickTime.
    IsoMedia,
    /// Matroska and WebM.
    Ebml,
    Ogg,
    Wav,
    Avi,
    Flac,
    Id3,
    MpegAudio,
    Adts,
    Adif,
    Pdf,
    Rtf,
    Zip,
    /// Office documents from before 2007, and Windows Installer files.
    Ole,
    SevenZip,
    Rar,
    Gzip,
    Xz,
    Bzip2,
    Zstd,
    WindowsProgram,
    LinuxProgram,
    MacProgram,
    /// The same four bytes start a universal Mac program and a Java class.
    MacProgramOrJavaClass,
}

impl Format {
    fn describe(self) -> &'static str {
        match self {
            Self::Png => "a PNG image",
            Self::Jpeg => "a JPEG image",
            Self::Gif => "a GIF image",
            Self::Webp => "a WebP image",
            Self::Bmp => "a BMP image",
            Self::IsoMedia => "an MP4 or QuickTime file",
            Self::Ebml => "a Matroska or WebM file",
            Self::Ogg => "an Ogg file",
            Self::Wav => "a WAV file",
            Self::Avi => "an AVI file",
            Self::Flac => "a FLAC file",
            Self::Id3 => "an audio file with an ID3 tag",
            Self::MpegAudio => "an MP3 file",
            Self::Adts | Self::Adif => "an AAC file",
            Self::Pdf => "a PDF document",
            Self::Rtf => "an RTF document",
            Self::Zip => "a ZIP archive",
            Self::Ole => "an Office or Windows Installer file",
            Self::SevenZip => "a 7-Zip archive",
            Self::Rar => "a RAR archive",
            Self::Gzip => "a gzip archive",
            Self::Xz => "an xz archive",
            Self::Bzip2 => "a bzip2 archive",
            Self::Zstd => "a Zstandard archive",
            Self::WindowsProgram => "a Windows program",
            Self::LinuxProgram => "a Linux or Android program",
            Self::MacProgram => "a macOS or iOS program",
            Self::MacProgramOrJavaClass => "a macOS program or Java class",
        }
    }

    fn is_program(self) -> bool {
        use Format::*;
        matches!(self, WindowsProgram | LinuxProgram | MacProgram | MacProgramOrJavaClass)
    }

    fn detect(head: &[u8]) -> Option<Self> {
        let at = |offset: usize, bytes: &[u8]| head.get(offset..).is_some_and(|rest| rest.starts_with(bytes));
        let any = |starts: &[&[u8]]| starts.iter().any(|start| head.starts_with(start));
        let format = if is_windows_program(head) {
            Self::WindowsProgram
        } else if any(&[b"\x7fELF"]) {
            Self::LinuxProgram
        } else if any(&[
            b"\xfe\xed\xfa\xce",
            b"\xfe\xed\xfa\xcf",
            b"\xce\xfa\xed\xfe",
            b"\xcf\xfa\xed\xfe",
            b"\xca\xfe\xba\xbf",
        ]) {
            Self::MacProgram
        } else if any(&[b"\xca\xfe\xba\xbe"]) {
            Self::MacProgramOrJavaClass
        } else if any(&[b"\x89PNG\r\n\x1a\n"]) {
            Self::Png
        } else if any(&[b"\xff\xd8\xff"]) {
            Self::Jpeg
        } else if any(&[b"GIF87a", b"GIF89a"]) {
            Self::Gif
        } else if any(&[b"RIFF"]) && at(8, b"WEBP") {
            Self::Webp
        } else if any(&[b"RIFF"]) && at(8, b"WAVE") {
            Self::Wav
        } else if any(&[b"RIFF"]) && at(8, b"AVI ") {
            Self::Avi
        } else if any(&[b"BM"]) && is_bitmap(head) {
            Self::Bmp
        } else if [b"ftyp", b"moov", b"mdat", b"wide", b"free", b"skip", b"pnot"]
            .iter()
            .any(|kind| at(4, *kind))
        {
            Self::IsoMedia
        } else if any(&[b"\x1a\x45\xdf\xa3"]) {
            Self::Ebml
        } else if any(&[b"OggS"]) {
            Self::Ogg
        } else if any(&[b"fLaC"]) {
            Self::Flac
        } else if any(&[b"ID3"]) {
            Self::Id3
        } else if any(&[b"ADIF"]) {
            Self::Adif
        } else if matches!(head, [0xff, second, ..] if second & 0xf6 == 0xf0) {
            Self::Adts
        } else if matches!(head, [0xff, second, ..] if second & 0xe0 == 0xe0 && second & 0x06 != 0) {
            Self::MpegAudio
        } else if head[..head.len().min(1024)].windows(5).any(|bytes| bytes == b"%PDF-") {
            // Its header may come after something else.
            Self::Pdf
        } else if any(&[b"{\\rtf"]) {
            Self::Rtf
        } else if any(&[b"PK\x03\x04", b"PK\x05\x06", b"PK\x07\x08"]) {
            Self::Zip
        } else if any(&[b"\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1"]) {
            Self::Ole
        } else if any(&[b"7z\xbc\xaf\x27\x1c"]) {
            Self::SevenZip
        } else if any(&[b"Rar!\x1a\x07"]) {
            Self::Rar
        } else if any(&[b"\x1f\x8b"]) {
            Self::Gzip
        } else if any(&[b"\xfd7zXZ\0"]) {
            Self::Xz
        } else if any(&[b"BZh"]) {
            Self::Bzip2
        } else if any(&[b"\x28\xb5\x2f\xfd"]) {
            Self::Zstd
        } else {
            return None;
        };
        Some(format)
    }

    /// What a file with this extension has to be. `None` when anything but a program will do.
    fn expected(extension: &str) -> Option<&'static [Self]> {
        use Format::*;
        Some(match extension {
            "png" => &[Png],
            "jpg" | "jpeg" => &[Jpeg],
            "gif" => &[Gif],
            "webp" => &[Webp],
            "bmp" => &[Bmp],
            "mp4" | "m4v" | "mov" | "3gp" | "m4a" => &[IsoMedia],
            "mkv" | "webm" => &[Ebml],
            "avi" => &[Avi],
            "ogg" | "oga" | "opus" => &[Ogg],
            "wav" => &[Wav],
            "flac" => &[Flac, Id3],
            "mp3" => &[Id3, MpegAudio],
            "aac" => &[Adts, Adif, Id3],
            "pdf" => &[Pdf],
            "rtf" => &[Rtf],
            "docx" | "xlsx" | "pptx" | "odt" | "ods" | "odp" | "epub" | "zip" | "jar" | "apk" | "ipa" => &[Zip],
            "doc" | "xls" | "ppt" | "msi" => &[Ole],
            "7z" => &[SevenZip],
            "rar" => &[Rar],
            "gz" | "tgz" => &[Gzip],
            "xz" => &[Xz],
            "bz2" => &[Bzip2],
            "zst" => &[Zstd],
            "exe" | "dll" | "scr" | "sys" => &[WindowsProgram],
            "so" | "elf" => &[LinuxProgram],
            "dylib" => &[MacProgram, MacProgramOrJavaClass],
            "class" => &[MacProgramOrJavaClass],
            _ => return None,
        })
    }
}

/// `MZ` alone is how a text may begin.
fn is_windows_program(head: &[u8]) -> bool {
    let Some(Ok(offset)) = head.get(0x3c..0x40).map(<[u8; 4]>::try_from) else {
        return false;
    };
    let offset = u32::from_le_bytes(offset) as usize;
    head.starts_with(b"MZ") && offset >= 0x40 && head.get(offset..).is_some_and(|rest| rest.starts_with(b"PE\0\0"))
}

fn is_bitmap(head: &[u8]) -> bool {
    let size = head
        .get(14..18)
        .and_then(|size| size.try_into().ok())
        .map(u32::from_le_bytes);
    size.is_some_and(|size| [12, 16, 40, 52, 56, 64, 108, 124].contains(&size))
}

/// Whether a file is what its extension says.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Content {
    extension: String,
    detected: Option<Format>,
}

impl Content {
    pub fn of(extension: &str, bytes: &[u8]) -> Self {
        Self {
            extension: extension.to_owned(),
            detected: Format::detect(&bytes[..bytes.len().min(HEAD)]),
        }
    }

    /// Waits for the disk.
    pub fn of_file(extension: &str, path: &Path) -> io::Result<Self> {
        let mut head = Vec::with_capacity(HEAD);
        File::open(path)?.take(HEAD as u64).read_to_end(&mut head)?;
        Ok(Self::of(extension, &head))
    }

    pub fn is_as_named(&self) -> bool {
        match Format::expected(&self.extension) {
            Some(expected) => self.detected.is_some_and(|detected| expected.contains(&detected)),
            None => !self.is_program(),
        }
    }

    /// This is how programs that do harm get opened, so it never leaves the app.
    pub fn is_disguised_program(&self) -> bool {
        self.is_program() && !self.is_as_named()
    }

    fn is_program(&self) -> bool {
        self.detected.is_some_and(Format::is_program)
    }

    /// What is wrong with it, in words for the person.
    pub fn problem(&self) -> Option<String> {
        if self.is_as_named() {
            return None;
        }
        let named = match self.extension.as_str() {
            "" => "This file".into(),
            extension => format!("This .{extension} file"),
        };
        Some(match self.detected {
            Some(format) => format!("{named} is actually {}.", format.describe()),
            None => format!("{named} is not what its name says."),
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn windows_program() -> Vec<u8> {
        let mut head = vec![0; 512];
        head[..2].copy_from_slice(b"MZ");
        head[0x3c] = 0x80;
        head[0x80..0x84].copy_from_slice(b"PE\0\0");
        head
    }

    fn padded(head: &[u8]) -> Vec<u8> {
        let mut bytes = head.to_vec();
        bytes.resize(head.len().max(64), 0);
        bytes
    }

    #[test]
    fn a_file_is_known_by_its_first_bytes() {
        let mut bitmap = padded(b"BM");
        bitmap[14] = 40;
        let mut late_pdf = vec![b' '; 100];
        late_pdf.extend(b"%PDF-");
        for (head, format) in [
            (padded(b"\x89PNG\r\n\x1a\n"), Format::Png),
            (padded(b"\xff\xd8\xff\xe0"), Format::Jpeg),
            (padded(b"GIF89a"), Format::Gif),
            (padded(b"RIFF\x24\0\0\0WEBP"), Format::Webp),
            (bitmap, Format::Bmp),
            (padded(b"\0\0\0\x20ftypisom"), Format::IsoMedia),
            (padded(b"\0\0\0\x20moovisom"), Format::IsoMedia),
            (padded(b"\x1a\x45\xdf\xa3"), Format::Ebml),
            (padded(b"OggS"), Format::Ogg),
            (padded(b"RIFF\x24\0\0\0WAVE"), Format::Wav),
            (padded(b"RIFF\x24\0\0\0AVI "), Format::Avi),
            (padded(b"fLaC"), Format::Flac),
            (padded(b"ID3"), Format::Id3),
            (padded(b"\xff\xfb\x90\0"), Format::MpegAudio),
            (padded(b"\xff\xf1\x50\x80"), Format::Adts),
            (padded(b"%PDF-1.7\n"), Format::Pdf),
            (late_pdf, Format::Pdf),
            (padded(b"PK\x03\x04"), Format::Zip),
            (padded(b"\x1f\x8b\x08"), Format::Gzip),
            (padded(b"\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1"), Format::Ole),
            (windows_program(), Format::WindowsProgram),
            (padded(b"\x7fELF\x02\x01\x01"), Format::LinuxProgram),
            (padded(b"\xcf\xfa\xed\xfe"), Format::MacProgram),
            (padded(b"\xca\xfe\xba\xbe"), Format::MacProgramOrJavaClass),
        ] {
            assert_eq!(Format::detect(&head), Some(format), "{:x?}", &head[..12]);
        }
        for text in ["MZ was here, and so was I.", "hello, world\n", "BMW", ""] {
            assert_eq!(Format::detect(text.as_bytes()), None, "{text}");
            assert_eq!(Format::detect(&padded(text.as_bytes())), None, "{text}");
        }
    }

    #[test]
    fn a_file_has_to_be_what_it_is_called() {
        let video = padded(b"\0\0\0\x20ftypqt  ");
        for (extension, bytes) in [
            ("mp4", &video),
            ("mov", &video),
            ("mp3", &padded(b"ID3")),
            ("docx", &padded(b"PK\x03\x04")),
            ("exe", &windows_program()),
            ("txt", &padded(b"hello")),
            ("txt", &video),
            ("", &padded(b"hello")),
        ] {
            assert!(Content::of(extension, bytes).is_as_named(), "{extension}");
        }
        let disguised = Content::of("mp4", &windows_program());
        assert!(disguised.is_disguised_program());
        let problem = |content: &Content| content.problem().unwrap();
        assert_eq!(problem(&disguised), "This .mp4 file is actually a Windows program.");
        assert_eq!(
            problem(&Content::of("", &windows_program())),
            "This file is actually a Windows program."
        );
        let other = Content::of("mp4", &padded(b"RIFF\x24\0\0\0WAVE"));
        assert!(!other.is_as_named() && !other.is_disguised_program());
        assert_eq!(
            problem(&Content::of("png", b"text")),
            "This .png file is not what its name says."
        );
        assert!(!Content::of("exe", &windows_program()).is_disguised_program());
    }
}
