import 'dart:io';
import 'dart:typed_data';

/// What a file really is, read from its first bytes (its "magic number"),
/// whatever its name says.
///
/// A file's extension is only a claim. A sender writes it, and the server
/// cannot check it because it never sees a file's plaintext: files are end-to-end
/// encrypted. So a `.mp4` might hold a program, or a document crafted for some
/// other decoder. This device is the only place where the claim can be checked
/// against the content, and it is checked before a file is sent
/// ([checkFileContent]) and before a received one is shown or saved.
enum FileFormat {
  png('a PNG image'),
  jpeg('a JPEG image'),
  gif('a GIF image'),
  webp('a WebP image'),
  bmp('a BMP image'),

  /// MP4, MOV, M4A, M4V, 3GP: the ISO base media file format, `ftyp` first
  /// (or, in older QuickTime files, another top-level atom).
  isoMedia('an MP4 or QuickTime file'),

  /// Matroska and WebM.
  ebml('a Matroska or WebM file'),
  ogg('an Ogg file'),
  wav('a WAV file'),
  avi('an AVI file'),
  flac('a FLAC file'),

  /// An ID3 tag, which MP3 (and sometimes AAC or FLAC) files start with.
  id3('an audio file with an ID3 tag'),
  mpegAudio('an MP3 file'),
  adts('an AAC file'),
  adif('an AAC file'),

  pdf('a PDF document'),
  rtf('an RTF document'),

  /// ZIP, and every format built on it (Office, OpenDocument, JAR, APK, EPUB).
  zip('a ZIP archive'),

  /// The old Office formats (DOC, XLS, PPT) and Windows Installer packages.
  ole('an Office or Windows Installer file'),
  sevenZip('a 7-Zip archive'),
  rar('a RAR archive'),
  gzip('a gzip archive'),
  xz('an xz archive'),
  bzip2('a bzip2 archive'),
  zstd('a Zstandard archive'),

  /// Programs: a Windows executable or library, a Linux or Android one, a
  /// macOS or iOS one, and a Java class (which shares its magic number with a
  /// universal Mach-O binary).
  windowsExecutable('a Windows program', executable: true),
  elfExecutable('a Linux or Android program', executable: true),
  machO('a macOS or iOS program', executable: true),
  machOOrJavaClass('a macOS program or Java class', executable: true);

  const FileFormat(this.description, {this.executable = false});

  /// What it is, in words for a person: "a Windows program".
  final String description;

  /// Code a computer can run directly.
  final bool executable;
}

/// How many bytes from the start of a file [sniffFileFormat] reads: enough for
/// the PE header of any ordinary Windows program and for a PDF header within
/// its first kilobyte.
const fileSignatureBytes = 4096;

/// The extensions whose content this build can check, and what each may hold.
/// A file with one of these extensions **must** be one of the listed formats.
/// Any other extension is checked only for not being a program in disguise.
const Map<String, Set<FileFormat>> expectedFormats = {
  // Images.
  'png': {FileFormat.png},
  'jpg': {FileFormat.jpeg},
  'jpeg': {FileFormat.jpeg},
  'gif': {FileFormat.gif},
  'webp': {FileFormat.webp},
  'bmp': {FileFormat.bmp},
  // Video.
  'mp4': {FileFormat.isoMedia},
  'm4v': {FileFormat.isoMedia},
  'mov': {FileFormat.isoMedia},
  '3gp': {FileFormat.isoMedia},
  'mkv': {FileFormat.ebml},
  'webm': {FileFormat.ebml},
  'avi': {FileFormat.avi},
  // Audio.
  'm4a': {FileFormat.isoMedia},
  'ogg': {FileFormat.ogg},
  'oga': {FileFormat.ogg},
  'opus': {FileFormat.ogg},
  'wav': {FileFormat.wav},
  'flac': {FileFormat.flac, FileFormat.id3},
  'mp3': {FileFormat.id3, FileFormat.mpegAudio},
  'aac': {FileFormat.adts, FileFormat.adif, FileFormat.id3},
  // Documents.
  'pdf': {FileFormat.pdf},
  'rtf': {FileFormat.rtf},
  'docx': {FileFormat.zip},
  'xlsx': {FileFormat.zip},
  'pptx': {FileFormat.zip},
  'odt': {FileFormat.zip},
  'ods': {FileFormat.zip},
  'odp': {FileFormat.zip},
  'epub': {FileFormat.zip},
  'doc': {FileFormat.ole},
  'xls': {FileFormat.ole},
  'ppt': {FileFormat.ole},
  'msi': {FileFormat.ole},
  // Archives and packages.
  'zip': {FileFormat.zip},
  'jar': {FileFormat.zip},
  'apk': {FileFormat.zip},
  'ipa': {FileFormat.zip},
  '7z': {FileFormat.sevenZip},
  'rar': {FileFormat.rar},
  'gz': {FileFormat.gzip},
  'tgz': {FileFormat.gzip},
  'xz': {FileFormat.xz},
  'bz2': {FileFormat.bzip2},
  'zst': {FileFormat.zstd},
  // Programs, where the extension says so honestly.
  'exe': {FileFormat.windowsExecutable},
  'dll': {FileFormat.windowsExecutable},
  'scr': {FileFormat.windowsExecutable},
  'sys': {FileFormat.windowsExecutable},
  'so': {FileFormat.elfExecutable},
  'elf': {FileFormat.elfExecutable},
  'dylib': {FileFormat.machO, FileFormat.machOOrJavaClass},
  'class': {FileFormat.machOOrJavaClass},
};

/// What [head], the first bytes of a file, says the file is; null when it is
/// nothing this build recognises (plain text, for one, has no signature).
FileFormat? sniffFileFormat(Uint8List head) {
  bool at(int offset, List<int> bytes) {
    if (head.length < offset + bytes.length) return false;
    for (var i = 0; i < bytes.length; i++) {
      if (head[offset + i] != bytes[i]) return false;
    }
    return true;
  }

  bool ascii(int offset, String text) => at(offset, text.codeUnits);

  // Programs first, so nothing else can claim one.
  if (_isPortableExecutable(head)) return FileFormat.windowsExecutable;
  if (at(0, const [0x7F, 0x45, 0x4C, 0x46])) return FileFormat.elfExecutable;
  if (at(0, const [0xFE, 0xED, 0xFA, 0xCE]) ||
      at(0, const [0xFE, 0xED, 0xFA, 0xCF]) ||
      at(0, const [0xCE, 0xFA, 0xED, 0xFE]) ||
      at(0, const [0xCF, 0xFA, 0xED, 0xFE]) ||
      at(0, const [0xCA, 0xFE, 0xBA, 0xBF])) {
    return FileFormat.machO;
  }
  if (at(0, const [0xCA, 0xFE, 0xBA, 0xBE])) {
    return FileFormat.machOOrJavaClass;
  }

  if (at(0, const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
    return FileFormat.png;
  }
  if (at(0, const [0xFF, 0xD8, 0xFF])) return FileFormat.jpeg;
  if (ascii(0, 'GIF87a') || ascii(0, 'GIF89a')) return FileFormat.gif;
  if (ascii(0, 'RIFF')) {
    if (ascii(8, 'WEBP')) return FileFormat.webp;
    if (ascii(8, 'WAVE')) return FileFormat.wav;
    if (ascii(8, 'AVI ')) return FileFormat.avi;
  }
  if (ascii(0, 'BM') && _isBitmap(head)) return FileFormat.bmp;
  if (_isIsoMedia(head)) return FileFormat.isoMedia;
  if (at(0, const [0x1A, 0x45, 0xDF, 0xA3])) return FileFormat.ebml;
  if (ascii(0, 'OggS')) return FileFormat.ogg;
  if (ascii(0, 'fLaC')) return FileFormat.flac;
  if (ascii(0, 'ID3')) return FileFormat.id3;
  if (ascii(0, 'ADIF')) return FileFormat.adif;
  if (head.length >= 2 && head[0] == 0xFF) {
    // An MPEG audio frame's sync word is eleven set bits. ADTS (AAC) is the
    // same sync with the layer bits zero.
    if ((head[1] & 0xF6) == 0xF0) return FileFormat.adts;
    if ((head[1] & 0xE0) == 0xE0 && (head[1] & 0x06) != 0) {
      return FileFormat.mpegAudio;
    }
  }

  // A PDF's header may sit anywhere in its first kilobyte.
  if (_indexOf(head, '%PDF-'.codeUnits, limit: 1024) >= 0) {
    return FileFormat.pdf;
  }
  if (ascii(0, r'{\rtf')) return FileFormat.rtf;
  if (at(0, const [0x50, 0x4B, 0x03, 0x04]) ||
      at(0, const [0x50, 0x4B, 0x05, 0x06]) ||
      at(0, const [0x50, 0x4B, 0x07, 0x08])) {
    return FileFormat.zip;
  }
  if (at(0, const [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1])) {
    return FileFormat.ole;
  }
  if (at(0, const [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C])) {
    return FileFormat.sevenZip;
  }
  if (ascii(0, 'Rar!\x1A\x07')) return FileFormat.rar;
  if (at(0, const [0x1F, 0x8B])) return FileFormat.gzip;
  if (at(0, const [0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00])) return FileFormat.xz;
  if (ascii(0, 'BZh')) return FileFormat.bzip2;
  if (at(0, const [0x28, 0xB5, 0x2F, 0xFD])) return FileFormat.zstd;
  return null;
}

/// `MZ`, and the `PE\0\0` signature where the DOS header says it is. `MZ`
/// alone is too easily the start of some text.
bool _isPortableExecutable(Uint8List head) {
  if (head.length < 0x40 || head[0] != 0x4D || head[1] != 0x5A) return false;
  final offset =
      head[0x3C] | head[0x3D] << 8 | head[0x3E] << 16 | head[0x3F] << 24;
  return offset >= 0x40 &&
      offset + 4 <= head.length &&
      head[offset] == 0x50 &&
      head[offset + 1] == 0x45 &&
      head[offset + 2] == 0 &&
      head[offset + 3] == 0;
}

/// `BM` and a bitmap info header of a size some version of it has.
bool _isBitmap(Uint8List head) {
  if (head.length < 18) return false;
  final header = head[14] | head[15] << 8 | head[16] << 16 | head[17] << 24;
  return const {12, 16, 40, 52, 56, 64, 108, 124}.contains(header);
}

/// An ISO base media file: its first box is `ftyp`, or, in a QuickTime file
/// older than `ftyp`, one of the other top-level atoms.
bool _isIsoMedia(Uint8List head) {
  if (head.length < 8) return false;
  final type = String.fromCharCodes(head.sublist(4, 8));
  return const {
    'ftyp',
    'moov',
    'mdat',
    'wide',
    'free',
    'skip',
    'pnot',
  }.contains(type);
}

int _indexOf(Uint8List haystack, List<int> needle, {required int limit}) {
  final end =
      (limit < haystack.length ? limit : haystack.length) - needle.length;
  outer:
  for (var i = 0; i <= end; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) continue outer;
    }
    return i;
  }
  return -1;
}

/// Whether a file's content is what its extension says.
class FileContentCheck {
  const FileContentCheck({required this.extension, required this.detected});

  /// The extension the file is named with (lower case, no dot).
  final String extension;

  /// What its first bytes say it is; null for nothing recognised.
  final FileFormat? detected;

  /// The file is what its name says, as far as this build can tell: one of
  /// the [expectedFormats] for its extension, or, for an extension with no
  /// signature to check (`.txt`, `.csv`), at least not a program.
  bool get matches {
    final expected = expectedFormats[extension];
    if (expected != null) return expected.contains(detected);
    return !(detected?.executable ?? false);
  }

  /// A program under a name that does not say so — a `.mp4` that is really a
  /// Windows executable. Never saved, whatever the member says: there is no
  /// honest reason to name a program after something else.
  bool get disguisedProgram => !matches && (detected?.executable ?? false);

  /// Why it does not match, in words for a person, or null when it does.
  String? get problem {
    if (matches) return null;
    final named = extension.isEmpty ? 'This file' : 'This .$extension file';
    final actually = detected?.description;
    return actually == null
        ? '$named is not what its name says.'
        : '$named is actually $actually.';
  }
}

/// Checks [bytes], a whole file or its start, against [extension].
FileContentCheck checkContent(String extension, Uint8List bytes) =>
    FileContentCheck(
      extension: extension,
      detected: sniffFileFormat(
        bytes.length > fileSignatureBytes
            ? Uint8List.sublistView(bytes, 0, fileSignatureBytes)
            : bytes,
      ),
    );

/// Reads the start of the file at [path] and checks it against [extension].
Future<FileContentCheck> checkFileContent(
  String path, {
  required String extension,
}) async {
  final file = await File(path).open();
  try {
    return checkContent(extension, await file.read(fileSignatureBytes));
  } finally {
    await file.close();
  }
}
