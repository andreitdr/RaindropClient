import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/theme_definition.dart';
import '../../../core/theme/tokens.dart';

/// The main view in small, in a theme's own colors: servers, a chosen channel
/// and an unread one, and the sheet with a few messages and the composer. What
/// each color of a theme is for can be seen without applying it.
class ThemeMiniature extends StatelessWidget {
  const ThemeMiniature({super.key, required this.theme});

  final AppThemeDefinition theme;

  @override
  Widget build(BuildContext context) {
    final data = theme.toThemeData();
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: _MiniaturePainter(theme.surfaces, data.colorScheme),
        ),
      ),
    );
  }
}

class _MiniaturePainter extends CustomPainter {
  const _MiniaturePainter(this.surfaces, this.scheme);

  final AppSurfaces surfaces;
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    // Drawn on a canvas 100 high, whatever the size.
    final unit = size.height / 100;
    canvas
      ..save()
      ..scale(unit);
    final width = size.width / unit;
    void box(double x, double y, double w, double h, Color color, double r) =>
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y, w, h),
            Radius.circular(r),
          ),
          Paint()..color = color,
        );
    void dot(double x, double y, double r, Color color) =>
        canvas.drawCircle(Offset(x, y), r, Paint()..color = color);

    final muted = scheme.onSurfaceVariant.withValues(alpha: 0.7);
    // The rail over the rest, so no seam shows where the two are one color.
    box(0, 0, width, 100, surfaces.sidebar, 0);
    if (surfaces.rail != surfaces.sidebar) {
      box(0, 0, 22, 100, surfaces.rail, 0);
    }

    dot(11, 14, 6, scheme.primary);
    dot(11, 31, 6, surfaces.raised);
    dot(11, 48, 6, surfaces.raised);

    box(26, 10, 22, 5, scheme.onSurface, 2.5);
    box(24, 24, 36, 12, surfaces.chat, 4);
    box(28, 28.5, 18, 3, scheme.onSurface, 1.5);
    box(28, 43.5, 22, 3, muted, 1.5);
    dot(55, 45, 2.2, surfaces.attention);
    box(28, 57.5, 15, 3, muted, 1.5);
    dot(30, 88, 4.5, surfaces.raised);
    dot(33, 91, 2, surfaces.onlineIndicator);

    final sheet = width - 68;
    box(64, 4, sheet, 92, surfaces.chat, 7);
    for (final (y, name, words) in [(16.0, 0.22, 0.6), (40.0, 0.16, 0.42)]) {
      dot(75, y + 4, 5, muted);
      box(84, y, sheet * name, 3.4, scheme.onSurface, 1.7);
      box(84, y + 7, sheet * words, 3, muted, 1.5);
    }
    box(84, 53, sheet * 0.3, 3, scheme.primary, 1.5);
    box(69, 76, sheet - 10, 14, surfaces.raised, 5);
    box(width - 20, 79, 8, 8, scheme.primary, 3);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MiniaturePainter old) =>
      old.surfaces != surfaces || old.scheme != scheme;
}

/// [ThemeMiniature] in the frame it is always shown in.
class ThemeMiniatureFrame extends StatelessWidget {
  const ThemeMiniatureFrame({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    foregroundDecoration: BoxDecoration(
      borderRadius: BorderRadius.circular(Corner.control),
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(Corner.control),
    ),
    child: child,
  );
}
