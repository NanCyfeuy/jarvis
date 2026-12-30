import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/habit_item.dart';
import '../../core/theme.dart';

typedef HabitIcon = ({IconData icon, JarvisHue hue, String en, String id});

/// The icons a habit can have, by the name that is stored.
const Map<String, HabitIcon> habitIcons = {
  'run': (
    icon: LucideIcons.footprints,
    hue: JarvisHue.orange,
    en: 'Running',
    id: 'Lari',
  ),
  'book': (
    icon: LucideIcons.bookOpen,
    hue: JarvisHue.blue,
    en: 'Reading',
    id: 'Membaca',
  ),
  'water': (
    icon: LucideIcons.droplet,
    hue: JarvisHue.cyan,
    en: 'Water',
    id: 'Air',
  ),
  'sleep': (
    icon: LucideIcons.moon,
    hue: JarvisHue.violet,
    en: 'Sleep',
    id: 'Tidur',
  ),
  'notes': (
    icon: LucideIcons.notebookPen,
    hue: JarvisHue.green,
    en: 'Notes',
    id: 'Catatan',
  ),
  'gym': (
    icon: LucideIcons.dumbbell,
    hue: JarvisHue.violet,
    en: 'Training',
    id: 'Latihan',
  ),
  'morning': (
    icon: LucideIcons.sunrise,
    hue: JarvisHue.orange,
    en: 'Morning',
    id: 'Pagi',
  ),
  'pray': (
    icon: LucideIcons.sparkles,
    hue: JarvisHue.blue,
    en: 'Prayer',
    id: 'Ibadah',
  ),
  'health': (
    icon: LucideIcons.pill,
    hue: JarvisHue.green,
    en: 'Health',
    id: 'Kesehatan',
  ),
  'language': (
    icon: LucideIcons.languages,
    hue: JarvisHue.cyan,
    en: 'Language',
    id: 'Bahasa',
  ),
  'music': (
    icon: LucideIcons.music,
    hue: JarvisHue.violet,
    en: 'Music',
    id: 'Musik',
  ),
  'check': (
    icon: LucideIcons.check,
    hue: JarvisHue.grey,
    en: 'Other',
    id: 'Lainnya',
  ),
};

HabitIcon habitIconOf(String name) => habitIcons[name] ?? habitIcons['check']!;

/// Such as `Every day`, `Monday to Thursday` or `Mon, Wed, Fri`.
String formatWeekdays(List<int> weekdays) {
  if (weekdays.length == 7) {
    return tr('Every day', 'Setiap hari');
  }
  final days = [...weekdays]..sort();
  final isRow = days.last - days.first == days.length - 1;
  if (days.length > 2 && isRow) {
    return '${weekdayName(days.first)} ${tr('to', 'sampai')} '
        '${weekdayName(days.last)}';
  }
  return days.length == 1
      ? weekdayName(days.single)
      : days.map(weekdayShort).join(', ');
}

String formatStreak(int days) => switch (days) {
  1 => tr('1 day', '1 hari'),
  _ => tr('$days days in a row', '$days hari berturut-turut'),
};

/// Clock time of a habit's `HH:MM`.
String formatRemindTime(String time) => time.replaceFirst(':', tr(':', '.'));

String formatDone(int done, int total) =>
    tr('$done of $total done', '$done dari $total selesai');

/// The first day on which there is a sign of [habit].
DateTime _firstDayOf(HabitItem habit) =>
    habit.doneDays.fold(habit.startDate, (a, b) => a.isBefore(b) ? a : b);

/// How many of [habits] were due on [day], and how many of them were done. One
/// that did not exist yet is left out.
({int done, int due}) dayProgress(Iterable<HabitItem> habits, DateTime day) {
  final due = habits
      .where((habit) => habit.isDueOn(day) && !day.isBefore(_firstDayOf(habit)))
      .toList(growable: false);
  return (
    done: due.where((habit) => habit.isDoneOn(day)).length,
    due: due.length,
  );
}

/// Due days of the month up to [today], and how many of them were done. Days
/// before the first sign of the habit are left out.
({int done, int due}) monthProgress(
  HabitItem habit,
  DateTime month,
  DateTime today,
) {
  final first = _firstDayOf(habit);
  var done = 0;
  var due = 0;
  for (
    var day = DateTime(month.year, month.month);
    day.month == month.month && !day.isAfter(today);
    day = DateTime(day.year, day.month, day.day + 1)
  ) {
    if (day.isBefore(first) || !habit.isDueOn(day)) {
      continue;
    }
    due++;
    if (habit.isDoneOn(day)) {
      done++;
    }
  }
  return (done: done, due: due);
}
