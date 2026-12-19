import 'dart:math' as math;

import 'package:flutter/painting.dart';

/// The contrast between two opaque colors, from 1 to 21 (WCAG 2).
double contrastRatio(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

/// [color], made lighter or darker only as far as it takes to be read on every
/// one of [backgrounds] at [minimum] contrast. A theme can name any accent;
/// this is what keeps text in it legible while its hue stays the person's own.
Color readableOn(
  Color color,
  Iterable<Color> backgrounds, {
  double minimum = 4.5,
}) {
  bool reads(Color c) =>
      backgrounds.every((b) => contrastRatio(c, b) >= minimum);
  if (reads(color)) return color;

  final hsl = HSLColor.fromColor(color);
  // Both ways, nearest first: which one works depends on the backgrounds, and
  // in the middle greys either may.
  for (var step = 1; step <= 50; step++) {
    for (final by in [step / 50, -step / 50]) {
      final lightness = hsl.lightness + by;
      if (lightness < 0 || lightness > 1) continue;
      final candidate = hsl.withLightness(lightness).toColor();
      if (reads(candidate)) return candidate;
    }
  }
  // No color is read on all of them, such as on black and white at once: the
  // end that does best at its worst.
  double worst(Color c) =>
      backgrounds.map((b) => contrastRatio(c, b)).reduce(math.min);
  const white = Color(0xFFFFFFFF), black = Color(0xFF000000);
  return worst(white) >= worst(black) ? white : black;
}
