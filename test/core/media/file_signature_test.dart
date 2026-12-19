import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:raindrop_client/core/media/file_signature.dart';

Uint8List bytes(List<int> head, [int padTo = 64]) {
  final out = Uint8List(head.length > padTo ? head.length : padTo);
  out.setAll(0, head);
  return out;
}

List<int> ascii(String s) => s.codeUnits;

/// The start of a Windows program: `MZ`, the PE offset at 0x3C, `PE\0\0`.
Uint8List portableExecutable() {
  final head = Uint8List(512);
  head[0] = 0x4D;
  head[1] = 0x5A;
  head[0x3C] = 0x80;
  head.setAll(0x80, const [0x50, 0x45, 0, 0]);
  return head;
}

Uint8List isoMedia(String box, [String brand = 'isom']) =>
    bytes([0, 0, 0, 0x20, ...ascii(box), ...ascii(brand)]);

Uint8List riff(String form) =>
    bytes([...ascii('RIFF'), 0x24, 0, 0, 0, ...ascii(form)]);

void main() {
  group('sniffFileFormat', () {
    test('recognises images', () {
      final png = img.encodePng(img.Image(width: 2, height: 2));
      final jpeg = img.encodeJpg(img.Image(width: 2, height: 2));
      final gif = img.encodeGif(img.Image(width: 2, height: 2));
      final bmp = img.encodeBmp(img.Image(width: 2, height: 2));
      expect(sniffFileFormat(png), FileFormat.png);
      expect(sniffFileFormat(jpeg), FileFormat.jpeg);
      expect(sniffFileFormat(gif), FileFormat.gif);
      expect(sniffFileFormat(bmp), FileFormat.bmp);
      expect(sniffFileFormat(riff('WEBP')), FileFormat.webp);
    });

    test('recognises video and audio containers', () {
      expect(sniffFileFormat(isoMedia('ftyp')), FileFormat.isoMedia);
      expect(sniffFileFormat(isoMedia('moov')), FileFormat.isoMedia);
      expect(
        sniffFileFormat(bytes(const [0x1A, 0x45, 0xDF, 0xA3])),
        FileFormat.ebml,
      );
      expect(sniffFileFormat(bytes(ascii('OggS'))), FileFormat.ogg);
      expect(sniffFileFormat(riff('WAVE')), FileFormat.wav);
      expect(sniffFileFormat(riff('AVI ')), FileFormat.avi);
      expect(sniffFileFormat(bytes(ascii('fLaC'))), FileFormat.flac);
      expect(sniffFileFormat(bytes(ascii('ID3'))), FileFormat.id3);
      expect(
        sniffFileFormat(bytes(const [0xFF, 0xFB, 0x90, 0x00])),
        FileFormat.mpegAudio,
      );
      expect(
        sniffFileFormat(bytes(const [0xFF, 0xF1, 0x50, 0x80])),
        FileFormat.adts,
      );
    });

    test('recognises documents and archives', () {
      expect(sniffFileFormat(bytes(ascii('%PDF-1.7\n'))), FileFormat.pdf);
      // A PDF's header may come after some junk in the first kilobyte.
      expect(
        sniffFileFormat(bytes([...List.filled(100, 0x20), ...ascii('%PDF-')])),
        FileFormat.pdf,
      );
      expect(
        sniffFileFormat(bytes(const [0x50, 0x4B, 0x03, 0x04])),
        FileFormat.zip,
      );
      expect(sniffFileFormat(bytes(const [0x1F, 0x8B, 0x08])), FileFormat.gzip);
      expect(
        sniffFileFormat(
          bytes(const [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]),
        ),
        FileFormat.ole,
      );
    });

    test('recognises programs', () {
      expect(
        sniffFileFormat(portableExecutable()),
        FileFormat.windowsExecutable,
      );
      expect(
        sniffFileFormat(bytes(const [0x7F, 0x45, 0x4C, 0x46, 2, 1, 1])),
        FileFormat.elfExecutable,
      );
      expect(
        sniffFileFormat(bytes(const [0xCF, 0xFA, 0xED, 0xFE])),
        FileFormat.machO,
      );
      expect(
        sniffFileFormat(bytes(const [0xCA, 0xFE, 0xBA, 0xBE])),
        FileFormat.machOOrJavaClass,
      );
    });

    test('does not call text starting with MZ a program', () {
      expect(
        sniffFileFormat(bytes(ascii('MZ was here, and so was I.'))),
        isNull,
      );
    });

    test('recognises nothing in plain text or an empty file', () {
      expect(sniffFileFormat(bytes(ascii('hello, world\n'))), isNull);
      expect(sniffFileFormat(Uint8List(0)), isNull);
    });
  });

  group('FileContentCheck', () {
    test('accepts a file that is what its extension says', () {
      expect(checkContent('mp4', isoMedia('ftyp')).matches, isTrue);
      expect(checkContent('mov', isoMedia('ftyp', 'qt  ')).matches, isTrue);
      expect(checkContent('m4a', isoMedia('ftyp', 'M4A ')).matches, isTrue);
      expect(
        checkContent('webm', bytes(const [0x1A, 0x45, 0xDF, 0xA3])).matches,
        isTrue,
      );
      expect(checkContent('mp3', bytes(ascii('ID3'))).matches, isTrue);
      expect(
        checkContent('docx', bytes(const [0x50, 0x4B, 0x03, 0x04])).matches,
        isTrue,
      );
      expect(checkContent('exe', portableExecutable()).matches, isTrue);
    });

    test('refuses a .mp4 that is a program', () {
      final check = checkContent('mp4', portableExecutable());
      expect(check.matches, isFalse);
      expect(check.problem, 'This .mp4 file is actually a Windows program.');
      expect(check.disguisedProgram, isTrue);
    });

    test('only a program under another name is a disguised program', () {
      // Honestly named programs, and mismatches that are not programs, are not.
      expect(
        checkContent('exe', portableExecutable()).disguisedProgram,
        isFalse,
      );
      expect(checkContent('mp4', riff('WAVE')).disguisedProgram, isFalse);
      expect(
        checkContent('mp4', bytes(ascii('#EXTM3U\n'))).disguisedProgram,
        isFalse,
      );
      // A program under an extension with no signature, or none, is.
      expect(
        checkContent('txt', portableExecutable()).disguisedProgram,
        isTrue,
      );
      expect(
        checkContent(
          '',
          bytes(const [0x7F, 0x45, 0x4C, 0x46]),
        ).disguisedProgram,
        isTrue,
      );
      expect(
        checkContent(
          'pdf',
          bytes(const [0xCF, 0xFA, 0xED, 0xFE]),
        ).disguisedProgram,
        isTrue,
      );
    });

    test('refuses a .mp4 that is something else, or nothing known', () {
      expect(
        checkContent('mp4', bytes(const [0x50, 0x4B, 3, 4])).matches,
        isFalse,
      );
      expect(checkContent('mp4', bytes(ascii('#EXTM3U\n'))).matches, isFalse);
      expect(
        checkContent('mp4', bytes(ascii('#EXTM3U\n'))).problem,
        'This .mp4 file is not what its name says.',
      );
      expect(checkContent('png', riff('WEBP')).matches, isFalse);
      expect(checkContent('jpg', Uint8List(0)).matches, isFalse);
    });

    test(
      'lets an extension with no signature through unless it is a program',
      () {
        expect(checkContent('txt', bytes(ascii('hello'))).matches, isTrue);
        expect(checkContent('csv', bytes(ascii('a,b,c'))).matches, isTrue);
        expect(checkContent('txt', portableExecutable()).matches, isFalse);
        expect(
          checkContent('', bytes(const [0x7F, 0x45, 0x4C, 0x46])).matches,
          isFalse,
        );
      },
    );

    test('reads only the start of a large buffer', () {
      final big = Uint8List(fileSignatureBytes * 4)
        ..setAll(0, const [0xFF, 0xD8, 0xFF, 0xE0]);
      expect(checkContent('jpeg', big).matches, isTrue);
    });
  });

  test('checkFileContent reads the file from disk', () async {
    final dir = await Directory.systemTemp.createTemp('signature');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/movie.mp4')
      ..writeAsBytesSync(portableExecutable());
    final check = await checkFileContent(file.path, extension: 'mp4');
    expect(check.detected, FileFormat.windowsExecutable);
    expect(check.matches, isFalse);
  });
}
