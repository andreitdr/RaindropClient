import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/tokens.dart';

/// The drop from the app's icon — a raindrop that is also a speech bubble, its
/// tail at the lower right. The same path as `DROP` in tool/icons/make_svgs.py,
/// on its 1024 canvas; change them together.
Path _iconDrop() => Path()
  ..moveTo(512, 150)
  ..cubicTo(452, 250, 276, 420, 276, 600)
  ..cubicTo(276, 730, 381, 836, 512, 836)
  ..cubicTo(548, 836, 582, 828, 612, 814)
  ..lineTo(728, 862)
  ..lineTo(702, 748)
  ..cubicTo(731, 707, 748, 656, 748, 600)
  ..cubicTo(748, 420, 572, 250, 512, 150)
  ..close();

const _iconDropBounds = Rect.fromLTRB(276, 150, 748, 862);

/// A shape between a circle ([t] 0) and the icon's drop ([t] 1). Only servers are drops, and only the
/// one being looked at is a whole one.
class DropBorder extends OutlinedBorder {
  const DropBorder({this.t = 1, super.side});

  final double t;

  @override
  OutlinedBorder copyWith({BorderSide? side, double? t}) =>
      DropBorder(side: side ?? this.side, t: t ?? this.t);

  @override
  ShapeBorder scale(double factor) =>
      DropBorder(t: t, side: side.scale(factor));

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) => a is DropBorder
      ? DropBorder(
          t: a.t + (this.t - a.t) * t,
          side: BorderSide.lerp(a.side, side, t),
        )
      : super.lerpFrom(a, t);

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) => b is DropBorder
      ? DropBorder(
          t: this.t + (b.t - this.t) * t,
          side: BorderSide.lerp(side, b.side, t),
        )
      : super.lerpTo(b, t);

  Path _path(Rect rect) {
    final r = rect.shortestSide / 2;
    final c = rect.center;
    // A drop as tall as the circle has much less to it, so it stands a little
    // taller to look the same size.
    final scale = 2.28 * r / _iconDropBounds.height;

    // Every point of the drop has one on the circle it grows out of: [x], [y]
    // on the icon's canvas, and [angle] clockwise from the bottom, [handle]
    // along the circle from there.
    Offset at(double x, double y, double angle, [double handle = 0]) {
      final sin = math.sin(angle), cos = math.cos(angle);
      final round = Offset(sin, cos) * r + Offset(cos, -sin) * (handle * r);
      final drop = Offset(
        (x - _iconDropBounds.center.dx) * scale,
        (y - _iconDropBounds.center.dy) * scale,
      );
      return c + Offset.lerp(round, drop, t)!;
    }

    const half = math.pi / 2;
    const quarter = 0.5523; // The handle of a quarter circle.
    // Where the tail leaves the drop and comes back to it.
    const out = 0.44, back = 0.91;
    final toTail = 4 / 3 * math.tan(out / 4);
    final toSide = 4 / 3 * math.tan((half - back) / 4);

    final path = Path();
    void curve(Offset a, Offset b, Offset to) =>
        path.cubicTo(a.dx, a.dy, b.dx, b.dy, to.dx, to.dy);
    void line(Offset to) => path.lineTo(to.dx, to.dy);

    final top = at(512, 150, math.pi);
    path.moveTo(top.dx, top.dy);
    curve(
      at(452, 250, math.pi, quarter),
      at(276, 420, -half, -quarter),
      at(276, 600, -half),
    );
    curve(
      at(276, 730, -half, quarter),
      at(381, 836, 0, -quarter),
      at(512, 836, 0),
    );
    curve(
      at(548, 836, 0, toTail),
      at(582, 828, out, -toTail),
      at(612, 814, out),
    );
    line(at(728, 862, (out + back) / 2));
    line(at(702, 748, back));
    curve(
      at(731, 707, back, toSide),
      at(748, 656, half, -toSide),
      at(748, 600, half),
    );
    curve(at(748, 420, half, quarter), at(572, 250, math.pi, -quarter), top);
    return path..close();
  }

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => _path(rect);

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      _path(rect.deflate(side.strokeInset));

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style == BorderStyle.none) return;
    canvas.drawPath(_path(rect.inflate(side.strokeOffset / 2)), side.toPaint());
  }

  @override
  bool operator ==(Object other) =>
      other is DropBorder && other.t == t && other.side == side;

  @override
  int get hashCode => Object.hash(t, side);
}

/// The app's mark, with its three dots.
class DropMark extends StatelessWidget {
  const DropMark({super.key, this.size = 72, this.color, this.dotColor});

  final double size;

  /// The accent by default, with dots in the color that reads on it.
  final Color? color;
  final Color? dotColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return CustomPaint(
      size: Size.square(size),
      painter: _MarkPainter(
        color ?? scheme.primary,
        dotColor ?? scheme.onPrimary,
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.color, this.dots);

  final Color color;
  final Color dots;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.height / _iconDropBounds.height;
    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2)
      ..scale(scale)
      ..translate(-_iconDropBounds.center.dx, -_iconDropBounds.center.dy)
      ..drawPath(_iconDrop(), Paint()..color = color);
    for (final x in const [420.0, 512.0, 604.0]) {
      canvas.drawCircle(Offset(x, 610), 40, Paint()..color = dots);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MarkPainter old) =>
      old.color != color || old.dots != dots;
}

/// The mark landing, once, when it first shows: it falls the last of its way
/// and the ground ripples under it. Already landed where the system asks for
/// less motion.
class FallingDrop extends StatefulWidget {
  const FallingDrop({super.key, this.size = 88});

  final double size;

  @override
  State<FallingDrop> createState() => _FallingDropState();
}

class _FallingDropState extends State<FallingDrop>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (Motion.reduced(context)) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final size = widget.size;
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: SizedBox(
          width: size * 2.2,
          height: size * 1.35,
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, mark) {
              final fall = const Interval(
                0,
                0.3,
                curve: Curves.easeIn,
              ).transform(_controller.value);
              final spread = const Interval(
                0.28,
                1,
                curve: Curves.easeOut,
              ).transform(_controller.value);
              return CustomPaint(
                painter: _PuddlePainter(scheme.primary, spread),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: Opacity(
                    opacity: fall,
                    child: Transform.translate(
                      offset: Offset(0, -size * 0.8 * (1 - fall)),
                      child: mark,
                    ),
                  ),
                ),
              );
            },
            child: DropMark(size: size),
          ),
        ),
      ),
    );
  }
}

/// Rings seen at a slant, as on water. They stay once they have spread.
class _PuddlePainter extends CustomPainter {
  const _PuddlePainter(this.color, this.spread);

  final Color color;
  final double spread;

  @override
  void paint(Canvas canvas, Size size) {
    if (spread == 0) return;
    final center = Offset(size.width / 2, size.height * 0.78);
    for (var ring = 1; ring <= 3; ring++) {
      final width = size.width * (ring / 3) * spread;
      canvas.drawOval(
        Rect.fromCenter(center: center, width: width, height: width * 0.22),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1, 2.4 - ring * 0.5)
          ..color = color.withValues(alpha: 0.5 - ring * 0.12),
      );
    }
  }

  @override
  bool shouldRepaint(_PuddlePainter old) =>
      old.spread != spread || old.color != color;
}
