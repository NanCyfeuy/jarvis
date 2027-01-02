import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/motion.dart';
import '../../core/theme.dart';

/// A thin ring around [child], filled as far as [share] of 1 says.
class ProgressRing extends StatelessWidget {
  const ProgressRing({
    super.key,
    required this.share,
    required this.child,
    this.size = 44,
    this.width = 3,
    this.color,
    this.track,
    this.fillsFromZero = false,
    this.duration,
    this.curve = Curves.easeOutCubic,
  });

  /// Null draws no ring.
  final double? share;
  final Widget child;
  final double size;

  /// Of the line.
  final double width;

  /// Null for the main colour.
  final Color? color;

  /// Behind the ring, on a surface where the usual one does not show.
  final Color? track;

  /// Whether the ring fills up when it first appears.
  final bool fillsFromZero;

  /// Of a change. Null for the usual fade.
  final Duration? duration;
  final Curve curve;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final share = this.share;
    return SizedBox.square(
      dimension: size,
      child: share == null
          ? child
          : TweenAnimationBuilder<double>(
              tween: Tween(
                begin: fillsFromZero && motionOf(context) == MotionLevel.full
                    ? 0
                    : share,
                end: share,
              ),
              duration: duration ?? fadeDuration(context),
              curve: curve,
              builder: (context, share, child) => CustomPaint(
                painter: _RingPainter(
                  share: share,
                  width: width,
                  color: color ?? tokens.brandAccent,
                  track: track ?? tokens.bgSurfaceRaised,
                ),
                child: child,
              ),
              child: child,
            ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.share,
    required this.width,
    required this.color,
    required this.track,
  });

  final double share;
  final double width;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final diameter = math.min(size.width, size.height) - width;
    final rect = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: diameter / 2,
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..color = track;
    canvas.drawOval(rect, paint);
    if (share > 0) {
      canvas.drawArc(
        rect,
        -math.pi / 2,
        2 * math.pi * share.clamp(0, 1),
        false,
        paint..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.share != share ||
      old.width != width ||
      old.color != color ||
      old.track != track;
}
