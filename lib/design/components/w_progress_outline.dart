import 'package:flutter/material.dart';

import '../tokens.dart';

/// Progress as an outline around a rounded thumbnail.
///
/// It fills from the bottom centre along both sides at once, and both ends
/// meet at the top centre. Ink while unfinished, the keep colour at 100%.
/// [size] is the outside; [child] gets [childSize] of it.
class WProgressOutline extends StatelessWidget {
  const WProgressOutline({
    super.key,
    required this.value,
    required this.size,
    required this.child,
  });

  /// 0 to 1.
  final double value;
  final double size;
  final Widget child;

  static const double _stroke = 3;
  static const double _inset = _stroke + 2;

  static double childSize(double size) => size - _inset * 2;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final v = value.clamp(0.0, 1.0);
    return Semantics(
      label: 'Review progress',
      value: '${(v * 100).floor()}%',
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(
          painter: _OutlinePainter(
            value: v,
            track: c.border,
            fill: v == 1 ? c.keep : c.ink,
          ),
          child: Padding(
            padding: const EdgeInsets.all(_inset),
            child: ClipRRect(borderRadius: WRadius.smAll, child: child),
          ),
        ),
      ),
    );
  }
}

class _OutlinePainter extends CustomPainter {
  const _OutlinePainter({
    required this.value,
    required this.track,
    required this.fill,
  });

  final double value;
  final Color track;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    const half = WProgressOutline._stroke / 2;
    // Same centre as the corners of the thumbnail, so the gap stays even.
    const corner = Radius.circular(WRadius.sm + WProgressOutline._inset - half);
    final box = (Offset.zero & size).deflate(half);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = WProgressOutline._stroke
      ..color = value == 1 ? fill : track;
    canvas.drawRRect(RRect.fromRectAndRadius(box, corner), paint);
    if (value == 0 || value == 1) return;

    // The right half, from the bottom centre up to the top centre.
    final right = Path()
      ..moveTo(box.center.dx, box.bottom)
      ..lineTo(box.right - corner.x, box.bottom)
      ..arcToPoint(
        Offset(box.right, box.bottom - corner.y),
        radius: corner,
        clockwise: false,
      )
      ..lineTo(box.right, box.top + corner.y)
      ..arcToPoint(
        Offset(box.right - corner.x, box.top),
        radius: corner,
        clockwise: false,
      )
      ..lineTo(box.center.dx, box.top);
    final metric = right.computeMetrics().single;
    final part = metric.extractPath(0, metric.length * value);
    paint.color = fill;
    canvas
      ..drawPath(part, paint)
      ..save()
      ..translate(size.width, 0)
      ..scale(-1, 1)
      ..drawPath(part, paint)
      ..restore();
  }

  @override
  bool shouldRepaint(_OutlinePainter old) =>
      old.value != value || old.track != track || old.fill != fill;
}
