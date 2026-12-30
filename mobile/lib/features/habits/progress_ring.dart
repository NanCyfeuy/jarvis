import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme.dart';

/// A thin ring around [child], filled as far as [share] of 1 says.
class ProgressRing extends StatelessWidget {
  const ProgressRing({super.key, required this.share, required this.child});

  static const double _size = 44;

  /// Null draws no ring.
  final double? share;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final share = this.share;
    return SizedBox.square(
      dimension: _size,
      child: share == null
          ? child
          : TweenAnimationBuilder<double>(
              tween: Tween(end: share),
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              builder: (context, share, child) => CustomPaint(
                painter: _RingPainter(
                  share: share,
                  color: tokens.brandAccent,
                  track: tokens.bgSurfaceRaised,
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
    required this.color,
    required this.track,
  });

  static const double _width = 3;

  final double share;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final diameter = math.min(size.width, size.height) - _width;
    final rect = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: diameter / 2,
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _width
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
      old.share != share || old.color != color || old.track != track;
}
