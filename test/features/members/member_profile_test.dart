import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:raindrop_client/features/members/models/member_profile.dart';

void main() {
  test('a profile round-trips through its encoding', () {
    final picture = Uint8List.fromList([1, 2, 3]);
    final decoded = MemberProfile.tryDecode(
      MemberProfile(picture: picture, about: '  hello 👋 ').encode(),
    )!;
    expect(decoded.picture, picture);
    expect(decoded.about, 'hello 👋');
  });

  test('no picture and no words is empty, and decodes as none', () {
    expect(const MemberProfile(about: '   ').isEmpty, isTrue);
    final decoded = MemberProfile.tryDecode(const MemberProfile().encode())!;
    expect(decoded.picture, isNull);
    expect(decoded.about, '');
  });

  test('the about line is cut to 190 characters, emoji whole', () {
    final long = '😀' * 200;
    final about = MemberProfile.tryDecode(MemberProfile(about: long).encode())!
        .about;
    expect(about.runes.length, MemberProfile.maxAbout);
    expect(about, '😀' * MemberProfile.maxAbout);
  });

  test('bytes that are not a profile decode to null', () {
    expect(MemberProfile.tryDecode(Uint8List.fromList([0xff, 0xff])), isNull);
  });

  test('a picture becomes a small square JPEG from its middle', () {
    final wide = img.Image(width: 900, height: 300);
    img.fill(wide, color: img.ColorRgb8(200, 30, 30));
    final picture = profilePictureFrom(img.encodePng(wide))!;
    final decoded = img.decodeJpg(picture)!;
    expect(decoded.width, MemberProfile.pictureEdge);
    expect(decoded.height, MemberProfile.pictureEdge);
    expect(picture.length, lessThanOrEqualTo(MemberProfile.maxPictureBytes));
  });

  test('a picture keeps nothing of the photo but its pixels', () {
    final photo = img.Image(width: 400, height: 400);
    photo.exif.gpsIfd['GPSLatitude'] = img.IfdValueRational(51, 1);
    photo.exif.imageIfd['Make'] = img.IfdValueAscii('Camera');
    final original = img.encodeJpg(photo);
    expect(img.decodeJpg(original)!.exif.isEmpty, isFalse);

    final picture = profilePictureFrom(original)!;
    expect(img.decodeJpg(picture)!.exif.isEmpty, isTrue);
  });

  test('something that is not a picture is refused', () {
    expect(profilePictureFrom(Uint8List.fromList([1, 2, 3])), isNull);
  });
}
