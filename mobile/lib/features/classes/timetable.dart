import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/class_item.dart';
import '../../core/theme.dart';
import '../tasks/task_labels.dart';
import 'class_labels.dart';

/// Of the column that holds the times, at the usual size of the text.
const double _timeWidth = 58;
const double _markWidth = 24;
const double _markSize = 16;

/// Whether the text is so large that the time needs a line of its own.
bool _isLarge(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(10) > 15;

double _timeWidthOf(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(_timeWidth);

/// A line of a timetable: the time in a column that all lines share, a mark
/// for the kind, and what takes place.
class TimetableRow extends StatelessWidget {
  const TimetableRow({
    super.key,
    required this.time,
    required this.mark,
    required this.title,
    this.titleLines = 2,
    this.details = const <Widget>[],
    this.isOver = false,
    this.trailing,
    required this.onTap,
  });

  /// A class in the colour of its course.
  TimetableRow.lesson(
    ClassItem item, {
    super.key,
    String? detail,
    this.isOver = false,
    required this.onTap,
  }) : time = formatClassTime(item),
       mark = _CourseDot(isOver ? JarvisHue.grey : courseHue(item.course)),
       title = item.course,
       titleLines = 2,
       trailing = null,
       details = [
         if (detail ?? item.place case final text? when text.isNotEmpty)
           TimetableDetail(text),
       ];

  /// Such as `08:00–09:40` or `All day`. The end stands below the start.
  final String time;
  final Widget mark;
  final String title;
  final int titleLines;
  final List<Widget> details;

  /// Looks quieter.
  final bool isOver;

  /// Such as a switch, at the end of the line.
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.jarvis;
    final textTheme = Theme.of(context).textTheme;
    final isLarge = _isLarge(context);
    final color = isOver ? tokens.textSecondary : tokens.textPrimary;
    final titleStyle = textTheme.bodyLarge?.copyWith(
      color: color,
      fontWeight: FontWeight.w500,
    );
    // The mark is centred on the first line.
    final line = MediaQuery.textScalerOf(
      context,
    ).scale(titleStyle!.fontSize! * titleStyle.height!);
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!isLarge)
                SizedBox(
                  width: _timeWidthOf(context),
                  child: _buildTime(context, color),
                ),
              SizedBox(
                width: _markWidth,
                height: line,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: SizedBox(
                    width: _markSize,
                    child: Center(child: mark),
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (isLarge)
                      Text(
                        time,
                        style: textTheme.bodySmall?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    Text(
                      title,
                      maxLines: titleLines,
                      overflow: TextOverflow.ellipsis,
                      style: titleStyle,
                    ),
                    ...details,
                  ],
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTime(BuildContext context, Color color) {
    final textTheme = Theme.of(context).textTheme;
    const digits = [FontFeature.tabularFigures()];
    final start = textTheme.bodyLarge?.copyWith(
      color: color,
      fontFeatures: digits,
    );
    final end = textTheme.bodySmall?.copyWith(fontFeatures: digits);
    final parts = time.split('–');
    if (parts.length != 2) {
      return Padding(
        // On the line of the title, which has larger letters.
        padding: const EdgeInsets.only(top: 1.5),
        child: Text(time, style: end?.copyWith(color: color)),
      );
    }
    return Semantics(
      label: time,
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(parts.first, style: start),
          Text(parts.last, style: end),
        ],
      ),
    );
  }
}

/// Further line of a [TimetableRow].
class TimetableDetail extends StatelessWidget {
  const TimetableDetail(this.text, {super.key, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: color == null ? 2 : null,
    overflow: color == null ? TextOverflow.ellipsis : null,
    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: color),
  );
}

class _CourseDot extends StatelessWidget {
  const _CourseDot(this.hue);

  final JarvisHue hue;

  @override
  Widget build(BuildContext context) => Container(
    width: 10,
    height: 10,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: hue.foreground(context),
    ),
  );
}

/// Tells an event from a class, and an activity of JARVIS from an event that
/// is only in the connected calendar.
class EventMark extends StatelessWidget {
  const EventMark({super.key, this.isOwn = false, this.isOver = false});

  final bool isOwn;
  final bool isOver;

  @override
  Widget build(BuildContext context) => Icon(
    LucideIcons.calendarDays,
    size: _markSize,
    color: isOwn && !isOver
        ? context.jarvis.brandAccent
        : context.jarvis.textSecondary,
  );
}

/// The present time between what has begun and what still comes.
class NowLine extends StatelessWidget {
  const NowLine(this.now, {super.key});

  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final color = context.jarvis.brandAccent;
    final time = formatTime(now);
    return Semantics(
      label: tr('Now, $time', 'Sekarang, $time'),
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
        child: Row(
          children: [
            SizedBox(
              width: _isLarge(context) ? null : _timeWidthOf(context),
              child: Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Text(
                  time,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: color,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
            const SizedBox(width: (_markSize - 10) / 2),
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(shape: BoxShape.circle, color: color),
            ),
            Expanded(child: Container(height: 1.5, color: color)),
          ],
        ),
      ),
    );
  }
}
