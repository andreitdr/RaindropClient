import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../../../core/network/grpc/protocol.dart' as pb;

/// What a member's profile holds: a picture and a short line about them.
/// Usernames stay the only names, so there is no display name here.
///
/// Sealed on the member's device before the server stores it, under a key
/// that only reaches others inside the member's encrypted messages — so a
/// profile shows once a message from its member has been read.
class MemberProfile {
  const MemberProfile({this.picture, this.about = ''});

  /// A square JPEG, or null for none.
  final Uint8List? picture;

  /// At most [maxAbout] characters; empty for none.
  final String about;

  /// The longest [about] line.
  static const maxAbout = 190;

  /// The side of a picture, in pixels.
  static const pictureEdge = 256;

  /// What a sealed profile may hold, leaving room under the server's 64 KiB
  /// for the sealing and the about line.
  static const maxPictureBytes = 60 * 1024;

  bool get isEmpty => picture == null && about.trim().isEmpty;

  /// The bytes to seal: `raindrop.v1.ProfileContent`.
  Uint8List encode() => pb.ProfileContent(
    pictureJpeg: picture,
    about: about.trim().characters(maxAbout),
  ).writeToBuffer();

  /// Null for bytes that are not a profile this build can read.
  static MemberProfile? tryDecode(Uint8List bytes) {
    try {
      final content = pb.ProfileContent.fromBuffer(bytes);
      return MemberProfile(
        picture: content.hasPictureJpeg()
            ? Uint8List.fromList(content.pictureJpeg)
            : null,
        about: content.about.characters(maxAbout),
      );
    } on Object {
      return null;
    }
  }
}

extension on String {
  /// At most [count] characters, never splitting a surrogate pair.
  String characters(int count) {
    final runes = this.runes.toList();
    return runes.length <= count
        ? this
        : String.fromCharCodes(runes.take(count));
  }
}

/// [image] made into a profile picture: its middle square, made
/// [MemberProfile.pictureEdge] pixels on a side, as a JPEG of at most
/// [MemberProfile.maxPictureBytes]. Null when [image] is not a picture this
/// build can read.
/// Slow on a large photo: run it off the UI isolate (`compute`).
Uint8List? profilePictureFrom(Uint8List image) {
  final img.Image? decoded;
  try {
    decoded = img.decodeImage(image);
  } on Object {
    // The decoders throw on some bytes that are not their format at all.
    return null;
  }
  if (decoded == null) return null;
  final oriented = img.bakeOrientation(decoded);
  final side = min(oriented.width, oriented.height);
  final square = img.copyCrop(
    oriented,
    x: (oriented.width - side) ~/ 2,
    y: (oriented.height - side) ~/ 2,
    width: side,
    height: side,
  );
  final small = img.copyResize(
    square,
    width: MemberProfile.pictureEdge,
    height: MemberProfile.pictureEdge,
    interpolation: img.Interpolation.average,
  );
  // The picture only: a photo's EXIF (where and when it was taken, the
  // camera) survives resizing here and would be written back out.
  small.exif = img.ExifData();
  for (final quality in const [85, 70, 55, 40]) {
    final jpeg = img.encodeJpg(small, quality: quality);
    if (jpeg.length <= MemberProfile.maxPictureBytes) return jpeg;
  }
  return null;
}
