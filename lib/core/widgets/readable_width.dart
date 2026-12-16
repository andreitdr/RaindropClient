import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// The widest a page of settings, lists and forms is drawn. Past this a line of
/// text, a switch at the end of its row and the card around both drift so far
/// apart that the page reads like a phone app stretched over a tablet: on a
/// wide window the content stays this wide and sits in the middle.
const double kReadableWidth = 720;

/// Padding for a scrolling page that keeps its content in a centred column at
/// most [maxWidth] wide, with at least [gutter] on each side and [gutter] above
/// and below.
///
/// It is padding rather than a [ConstrainedBox] around the list so the list
/// still fills the window: the scrollbar stays at the window's edge, and the
/// whole width scrolls under a mouse wheel, as a desktop app's does.
///
/// Measured from the window, so it is for a page that fills it (a pushed
/// route); [readablePaddingFor] takes the width from anywhere else.
EdgeInsets readablePadding(
  BuildContext context, {
  double maxWidth = kReadableWidth,
  double gutter = 16,
}) => readablePaddingFor(
  MediaQuery.sizeOf(context).width,
  maxWidth: maxWidth,
  gutter: gutter,
);

/// [readablePadding] for a list [width] logical pixels wide.
EdgeInsets readablePaddingFor(
  double width, {
  double maxWidth = kReadableWidth,
  double gutter = 16,
}) {
  final side = math.max(gutter, (width - maxWidth) / 2);
  return EdgeInsets.symmetric(horizontal: side, vertical: gutter);
}
