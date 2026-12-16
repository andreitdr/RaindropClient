import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../platform/platform_info.dart';

/// The width under which a phone's screen counts as a phone's: Material's
/// compact window class, measured on the shorter side so turning a phone on
/// its side does not make it a tablet.
const double kCompactShortestSide = 600;

/// Whether something that opens over the app — a member's card, a message's
/// actions, a picker — should rise from the bottom edge as a sheet.
///
/// Only on a phone: a sheet is where a thumb already is. With a pointer (the
/// desktops) or on a tablet's wide screen a sheet stretches a few rows across
/// the whole width, far from what was tapped, so those get a popover beside
/// it, or a dialog, instead ([showAdaptiveSheet]).
bool prefersBottomSheet(BuildContext context) =>
    isMobilePlatform &&
    MediaQuery.sizeOf(context).shortestSide < kCompactShortestSide;

/// Where [context]'s widget is on screen, for [showAdaptiveSheet]'s `anchor`.
/// Null while it is not laid out.
Rect? anchorRectOf(BuildContext context) {
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.hasSize || !box.attached) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

/// Shows [builder]'s content the way this device and window want it:
///
/// - on a phone, a bottom sheet with a drag handle ([prefersBottomSheet]);
/// - otherwise, with an [anchor] (in global coordinates: [anchorRectOf], or a
///   tap's position as a zero-sized rect), a popover beside it — to its left
///   or right, wherever there is more room, or above or below when neither
///   side has enough;
/// - otherwise a dialog in the middle of the window.
///
/// The popover and the dialog are at most [maxWidth] by [maxHeight]; the
/// sheet is as tall as its content, up to the whole screen. Content written
/// for a sheet starts right under the drag handle, so the popover and the
/// dialog add [contentPadding] around it to stand in for the handle's space.
///
/// Content that scrolls should be a `Column(mainAxisSize: min)` with the
/// scrolling part `Flexible`: every one of the three bounds its height.
Future<T?> showAdaptiveSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  Rect? anchor,
  double maxWidth = 400,
  double maxHeight = 640,
  EdgeInsets contentPadding = const EdgeInsets.only(top: 16),
}) {
  if (prefersBottomSheet(context)) {
    return showModalBottomSheet<T>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: builder,
    );
  }

  final limits = BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight);
  Widget content(BuildContext context) =>
      Padding(padding: contentPadding, child: builder(context));

  if (anchor == null) {
    return showDialog<T>(
      context: context,
      builder: (context) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(constraints: limits, child: content(context)),
      ),
    );
  }

  final navigator = Navigator.of(context, rootNavigator: true);
  final themes = InheritedTheme.capture(from: context, to: navigator.context);
  return navigator.push<T>(
    _PopoverRoute<T>(
      anchor: anchor,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      builder: (context) => themes.wrap(
        _PopoverSurface(
          child: ConstrainedBox(constraints: limits, child: content(context)),
        ),
      ),
    ),
  );
}

/// A popover's route: dismissed by a click or tap outside it, or Escape, and
/// with no dimming, because it belongs to what it opened beside rather than
/// taking over the window.
class _PopoverRoute<T> extends PopupRoute<T> {
  _PopoverRoute({
    required this.anchor,
    required this.builder,
    required this.barrierLabel,
  });

  final Rect anchor;
  final WidgetBuilder builder;

  @override
  final String barrierLabel;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 140);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final media = MediaQuery.of(context);
    return CustomSingleChildLayout(
      delegate: _PopoverLayout(
        anchor: anchor,
        // The keyboard as well as the notch, so a field inside stays in view.
        bounds: media.padding + media.viewInsets,
      ),
      child: builder(context),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = CurvedAnimation(parent: animation, curve: Curves.easeOut);
    return FadeTransition(
      opacity: curved,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.96, end: 1).animate(curved),
        child: child,
      ),
    );
  }
}

class _PopoverSurface extends StatelessWidget {
  const _PopoverSurface({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color:
          theme.dialogTheme.backgroundColor ??
          theme.colorScheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shadowColor: theme.colorScheme.shadow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: child,
    );
  }
}

/// Places a popover beside [anchor]: on whichever side has more room, its top
/// level with the anchor's; above or below it when neither side has room;
/// always inside the screen, [margin] in from its edges and from [bounds].
class _PopoverLayout extends SingleChildLayoutDelegate {
  _PopoverLayout({required this.anchor, required this.bounds});

  final Rect anchor;
  final EdgeInsets bounds;

  static const double margin = 8;
  static const double gap = 8;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(
        Size(
          math.max(0, constraints.maxWidth - bounds.horizontal - 2 * margin),
          math.max(0, constraints.maxHeight - bounds.vertical - 2 * margin),
        ),
      );

  @override
  Offset getPositionForChild(Size size, Size child) => popoverPosition(
    screen: size,
    bounds: bounds,
    anchor: anchor,
    child: child,
  );

  @override
  bool shouldRelayout(_PopoverLayout old) =>
      anchor != old.anchor || bounds != old.bounds;
}

/// Where a popover of size [child] goes beside [anchor] on a [screen] whose
/// edges [bounds] cover. Public for its tests.
@visibleForTesting
Offset popoverPosition({
  required Size screen,
  required EdgeInsets bounds,
  required Rect anchor,
  required Size child,
}) {
  const margin = _PopoverLayout.margin;
  const gap = _PopoverLayout.gap;
  final left = bounds.left + margin;
  final top = bounds.top + margin;
  final right = math.max(
    left,
    screen.width - bounds.right - margin - child.width,
  );
  final bottom = math.max(
    top,
    screen.height - bounds.bottom - margin - child.height,
  );

  final roomLeft = anchor.left - gap - left;
  final roomRight = screen.width - bounds.right - margin - anchor.right - gap;
  if (math.max(roomLeft, roomRight) >= child.width) {
    final x = roomLeft >= roomRight
        ? anchor.left - gap - child.width
        : anchor.right + gap;
    return Offset(x, anchor.top.clamp(top, bottom));
  }

  final x = (anchor.center.dx - child.width / 2).clamp(left, right);
  final below = anchor.bottom + gap;
  final above = anchor.top - gap - child.height;
  final y = below <= bottom
      ? below
      : above >= top
      ? above
      : bottom;
  return Offset(x, y);
}
