import 'package:flutter/material.dart';

/// The app's spacing steps. Anything that needs a gap takes one of these.
abstract final class Gap {
  static const double xs = 4;
  static const double s = 8;
  static const double m = 12;
  static const double l = 16;
  static const double xl = 24;
}

/// Corner radii, by what a thing is rather than by taste: the larger the
/// surface, the rounder it is, so nested corners stay concentric.
abstract final class Corner {
  /// The conversation's sheet, dialogs and bottom sheets.
  static const double sheet = 18;

  /// Cards, menus and tiles.
  static const double card = 14;

  /// Buttons, fields and rows that can be selected.
  static const double control = 10;

  /// Small things inside a control.
  static const double small = 6;
}

/// How long things take to move.
abstract final class Motion {
  /// Something answering the pointer.
  static const quick = Duration(milliseconds: 140);

  /// Something changing its shape or place.
  static const settle = Duration(milliseconds: 240);

  /// Whether the system asks for less motion; then nothing animates.
  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// [duration], or nothing at all when the system asks for less motion.
  static Duration of(BuildContext context, Duration duration) =>
      reduced(context) ? Duration.zero : duration;
}

/// The app's typeface (assets/fonts/, SIL Open Font License).
const String kFontFamily = 'Commissioner';

extension PlaceNames on TextStyle {
  /// The flared cut of the typeface, for the names of places: a server, a
  /// channel, a page. Everything else is in the plain cut, so a flare always
  /// says "this is where you are".
  TextStyle get place => copyWith(
    fontFamily: kFontFamily,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.2,
    fontVariations: const [
      FontVariation.weight(700),
      FontVariation('FLAR', 100),
      FontVariation('VOLM', 60),
    ],
  );

  /// Digits that keep their width, for times and counts.
  TextStyle get steadyDigits =>
      copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
}
