import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/tokens.dart';

/// Rings spreading from [child] while somebody is [active] — speaking, and
/// nothing else in the app ripples. They are painted around the child and take
/// no room, so nothing moves when somebody starts or stops.
///
/// Where the system asks for less motion it is one still ring.
class Ripple extends StatefulWidget {
  const Ripple({
    super.key,
    required this.active,
    required this.child,
    this.reach = 10,
    this.borderRadius,
  });

  final bool active;
  final Widget child;

  /// How far past the child the last ring gets.
  final double reach;

  /// The child's corners; null for something round.
  final double? borderRadius;

  @override
  State<Ripple> createState() => _RippleState();
}

class _RippleState extends State<Ripple> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );
  bool _still = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _still = Motion.reduced(context);
    _sync();
  }

  @override
  void didUpdateWidget(Ripple oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    final run = widget.active && !_still;
    if (run && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!run && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    foregroundPainter: widget.active
        ? _RipplePainter(
            progress: _controller,
            still: _still,
            color: context.surfaces.onlineIndicator,
            reach: widget.reach,
            borderRadius: widget.borderRadius,
          )
        : null,
    child: widget.child,
  );
}

class _RipplePainter extends CustomPainter {
  _RipplePainter({
    required this.progress,
    required this.still,
    required this.color,
    required this.reach,
    required this.borderRadius,
  }) : super(repaint: progress);

  final Animation<double> progress;
  final bool still;
  final Color color;
  final double reach;
  final double? borderRadius;

  void _ring(Canvas canvas, Rect rect, double out, double alpha) {
    final radius = borderRadius;
    final grown = rect.inflate(out);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = color.withValues(alpha: alpha);
    radius == null
        ? canvas.drawOval(grown, paint)
        : canvas.drawRRect(
            RRect.fromRectAndRadius(grown, Radius.circular(radius + out)),
            paint,
          );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    // Always there while speaking, so it reads at a glance between rings.
    _ring(canvas, rect, 1, 1);
    if (still) return;
    for (final start in const [0.0, 0.5]) {
      final at = (progress.value + start) % 1;
      _ring(canvas, rect, 1 + at * reach, (1 - at) * 0.6);
    }
  }

  @override
  bool shouldRepaint(_RipplePainter old) =>
      old.still != still ||
      old.color != color ||
      old.reach != reach ||
      old.borderRadius != borderRadius;
}
