import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/class_item.dart';
import '../../core/models/domain_models.dart';
import '../../core/models/semester.dart';
import '../../core/theme.dart';
import '../../shared/widgets/app_ui.dart';
import '../tasks/task_labels.dart';

String formatMinutes(int minutes) => formatClock(minutes ~/ 60, minutes % 60);

/// Such as `08:00–09:40`.
String formatClassTime(ClassItem item) =>
    '${formatMinutes(item.start)}–${formatMinutes(item.end)}';

String formatClassReminder(int? minutes) => switch (minutes) {
  null => tr('None', 'Tidak ada'),
  0 => tr('At the start', 'Saat mulai'),
  1440 => tr('A day before', 'Sehari sebelumnya'),
  _ when minutes % 1440 == 0 => tr(
    '${minutes ~/ 1440} days before',
    '${minutes ~/ 1440} hari sebelumnya',
  ),
  _ when minutes > 60 && minutes % 60 == 0 => tr(
    '${minutes ~/ 60} hours before',
    '${minutes ~/ 60} jam sebelumnya',
  ),
  _ => tr('$minutes min before', '$minutes menit sebelumnya'),
};

String classCount(int count) =>
    tr('$count ${count == 1 ? 'class' : 'classes'}', '$count kuliah');

String semesterState(Semester semester, DateTime today) =>
    semester.isEnded(today)
    ? tr('Ended', 'Selesai')
    : semester.isComing(today)
    ? tr('Coming', 'Berikutnya')
    : tr('Now', 'Berjalan');

/// A calendar event or a class on one day.
typedef ScheduleEntry = ({CalendarEventItem? event, ClassItem? lesson});

/// [events] and the classes of [day] in one list: what lasts all day first,
/// then by time.
List<ScheduleEntry> scheduleOf(
  DateTime day,
  Iterable<CalendarEventItem> events,
  Iterable<ClassItem> classes,
) {
  final entries =
      [
        for (final event in events)
          (
            start: event.allDay ? DateTime(0) : event.start.toLocal(),
            name: event.summary,
            entry: (event: event, lesson: null),
          ),
        for (final item in classes.where((item) => item.isOn(day)))
          (
            start: DateTime(day.year, day.month, day.day, 0, item.start),
            name: item.course,
            entry: (event: null, lesson: item),
          ),
      ]..sort((a, b) {
        final byStart = a.start.compareTo(b.start);
        return byStart != 0 ? byStart : a.name.compareTo(b.name);
      });
  return [for (final item in entries) item.entry];
}

/// A class as a line of a card.
class ClassRow extends StatelessWidget {
  const ClassRow({
    super.key,
    required this.item,
    required this.onTap,
    this.isOver = false,
  });

  final ClassItem item;
  final VoidCallback onTap;

  /// Looks quieter.
  final bool isOver;

  @override
  Widget build(BuildContext context) => AppRow(
    leading: IconBubble(
      LucideIcons.graduationCap,
      isOver ? JarvisHue.grey : courseHue(item.course),
      size: 36,
    ),
    title: item.course,
    titleStyle: isOver ? TextStyle(color: context.jarvis.textSecondary) : null,
    subtitle: item.place,
    trailing: MutedText(formatClassTime(item)),
    onTap: onTap,
  );
}
