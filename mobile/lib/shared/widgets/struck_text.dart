import 'package:flutter/material.dart';

import '../../core/motion.dart';

/// A title that is struck through from left to right when it is finished, while
/// its colour fades to [finishedColor].
class StruckText extends StatelessWidget {
  const StruckText(
    this.span, {
    super.key,
    required this.isStruck,
    required this.style,
    this.finishedColor,
    this.maxLines = 2,
  });

  final TextSpan span;
  final bool isStruck;
  final TextStyle? style;

  /// Null keeps the colour of [style].
  final Color? finishedColor;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final finishedColor = this.finishedColor;
    return AnimatedDefaultTextStyle(
      duration: fadeDuration(context, 200),
      curve: Curves.ease,
      style: DefaultTextStyle.of(context).style
          .merge(style)
          .merge(
            finishedColor == null ? null : TextStyle(color: finishedColor),
          ),
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: isStruck ? 1 : 0),
        duration: fadeDuration(context, 350),
        // The line starts a moment after the tick.
        curve: const Interval(100 / 350, 1, curve: Curves.ease),
        child: Text.rich(
          span,
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
        ),
        builder: (context, drawn, child) => CustomPaint(
          foregroundPainter: drawn == 0
              ? null
              : StrikePainter(
                  drawn: drawn,
                  text: TextSpan(
                    style: DefaultTextStyle.of(context).style,
                    children: [span],
                  ),
                  maxLines: maxLines,
                  textScaler: MediaQuery.textScalerOf(context),
                  textDirection: Directionality.of(context),
                ),
          child: child,
        ),
      ),
    );
  }
}

/// A line through each line of [text], one after the other, as far as [drawn]
/// of 1 says.
@visibleForTesting
class StrikePainter extends CustomPainter {
  const StrikePainter({
    required this.drawn,
    required this.text,
    required this.maxLines,
    required this.textScaler,
    required this.textDirection,
  });

  final double drawn;
  final TextSpan text;
  final int maxLines;
  final TextScaler textScaler;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    final painter = TextPainter(
      text: text,
      maxLines: maxLines,
      ellipsis: '…',
      textScaler: textScaler,
      textDirection: textDirection,
    )..layout(maxWidth: size.width + 0.5);
    final lines = painter.computeLineMetrics();
    final paint = Paint()..color = text.style?.color ?? const Color(0xFF000000);
    var left = drawn * lines.fold(0.0, (sum, line) => sum + line.width);
    for (final line in lines) {
      if (left <= 0) {
        break;
      }
      final width = left < line.width ? left : line.width;
      final y = line.baseline - line.ascent + line.height * 0.55;
      final start = textDirection == TextDirection.ltr
          ? line.left
          : line.left + line.width - width;
      canvas.drawRect(Rect.fromLTWH(start, y - 0.75, width, 1.5), paint);
      left -= width;
    }
    painter.dispose();
  }

  @override
  bool shouldRepaint(StrikePainter old) =>
      old.drawn != drawn ||
      old.text != text ||
      old.textScaler != textScaler ||
      old.textDirection != textDirection;
}
