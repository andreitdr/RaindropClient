import 'package:flutter/material.dart';

/// Eight muted tones, each dark enough for a white initial. Hues are spread
/// apart so that neighbours in a list rarely look alike, and kept clear of the
/// theme's lamp and error colors, which mean something.
const personTones = [
  Color(0xFF3F6FB5),
  Color(0xFF2F7D7A),
  Color(0xFF7A5FB0),
  Color(0xFF4B7A45),
  Color(0xFF9A5286),
  Color(0xFF5A6B8C),
  Color(0xFF8A6A3A),
  Color(0xFF39789B),
];

/// The tone of somebody without a picture: always the same for the same
/// account, on every device and in every run, which a `hashCode` is not.
Color personTone(String userId) {
  var hash = 0x811c9dc5;
  for (final unit in userId.codeUnits) {
    hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
  }
  // The low bits of this hash alone follow the last characters too closely.
  hash ^= hash >> 16;
  hash = (hash * 0x45d9f3b) & 0xffffffff;
  hash ^= hash >> 16;
  return personTones[hash % personTones.length];
}
