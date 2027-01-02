import 'package:flutter/material.dart';

import '../../core/l10n.dart';
import '../../core/theme.dart';

const double _timeWidth = 52;
const double _markWidth = 48;

/// The mark of what has no circle to tick.
class LineMark extends StatelessWidget {
  const LineMark(this.icon, this.hue, {super.key, this.isSquare = false});

  final IconData icon;
  final JarvisHue hue;
  final bool isSquare;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: _markWidth,
    child: Center(
      child: Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          color: context.jarvis.bgCanvas,
          borderRadius: BorderRadius.circular(isSquare ? 7 : 12),
          border: Border.all(color: hue.foreground(context), width: 1.75),
        ),
        child: Icon(icon, size: 13, color: hue.foreground(context)),
      ),
    ),
  );
}

/// One thing on the line of the day.
class LineEntry extends StatelessWidget {
  const LineEntry({
    super.key,
    required this.minute,
    required this.title,
    required this.detail,
    required this.mark,
    this.isDone = false,
    this.isQuiet = false,
    this.onTap,
  });

  /// Of the day. Null for what is late, which has no time of today.
  final int? minute;
  final String title;
  final String detail;

  /// On the line: a circle to tick, or a [LineMark].
  final Widget mark;

  /// Struck through.
  final bool isDone;

  /// Past or done.
  final bool isQuiet;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final tokens = context.jarvis;
    final minute = this.minute;
    return InkWell(
      onTap: onTap,
      child: Stack(
        children: [
          Positioned(
            left: _timeWidth + _markWidth / 2 - 1,
            top: 0,
            bottom: 0,
            width: 2,
            child: ColoredBox(color: tokens.borderSubtle),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Row(
              children: [
                SizedBox(
                  width: _timeWidth,
                  child: minute == null
                      ? null
                      : _Time(minute, style: textTheme.bodySmall),
                ),
                // The line does not run through an open circle.
                Stack(
                  alignment: Alignment.center,
                  children: [
                    CircleAvatar(radius: 11, backgroundColor: tokens.bgCanvas),
                    mark,
                  ],
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodyLarge?.copyWith(
                            color: isQuiet ? tokens.textSecondary : null,
                            decoration: isDone
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                        ),
                        Text(
                          detail,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The time of day in the column at the left.
class _Time extends StatelessWidget {
  const _Time(this.minute, {required this.style});

  final int minute;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerRight,
    // The column is narrow, so very large text shrinks to it.
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(formatClock(minute ~/ 60, minute % 60), style: style),
    ),
  );
}

/// Where the day is now.
class NowLine extends StatelessWidget {
  const NowLine({super.key, required this.minute});

  final int minute;

  @override
  Widget build(BuildContext context) {
    final accent = context.jarvis.brandAccent;
    return Semantics(
      label:
          '${tr('Now', 'Sekarang')} ${formatClock(minute ~/ 60, minute % 60)}',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            SizedBox(
              width: _timeWidth,
              child: _Time(
                minute,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: _markWidth / 2 - 5),
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
            ),
            Expanded(
              child: ColoredBox(
                color: accent,
                child: const SizedBox(height: 1.5),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
