import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/l10n.dart';
import '../../core/models/statistics.dart';
import '../../core/theme.dart';
import '../../core/utils/currency_formatter.dart';
import '../calendar/calendar_labels.dart';
import '../focus/focus_labels.dart';

String periodLabel(StatisticsPeriod period) => switch (period) {
  StatisticsPeriod.month => tr('30 days', '30 hari'),
  StatisticsPeriod.semester => 'Semester',
  StatisticsPeriod.year => tr('One year', 'Setahun'),
};

({IconData icon, JarvisHue hue, String title}) measureLook(Measure measure) =>
    switch (measure) {
      Measure.tasks => (
        icon: LucideIcons.listChecks,
        hue: JarvisHue.orange,
        title: tr('Tasks finished per day', 'Tugas selesai per hari'),
      ),
      Measure.mood => (
        icon: LucideIcons.smile,
        hue: JarvisHue.blue,
        title: tr('Days that ended well', 'Hari yang berakhir baik'),
      ),
      Measure.spending => (
        icon: LucideIcons.wallet,
        hue: JarvisHue.green,
        // One large bill would decide an average.
        title: tr(
          'Spending per day (median)',
          'Pengeluaran per hari (nilai tengah)',
        ),
      ),
      Measure.sleep => (
        icon: LucideIcons.moon,
        hue: JarvisHue.violet,
        title: tr('Length of sleep', 'Lama tidur'),
      ),
      Measure.habits => (
        icon: LucideIcons.repeat,
        hue: JarvisHue.green,
        title: tr('Habits kept', 'Kebiasaan yang dijalankan'),
      ),
      Measure.focus => (
        icon: LucideIcons.timer,
        hue: JarvisHue.blue,
        title: tr('Focus per day', 'Fokus per hari'),
      ),
    };

/// The names of the two kinds of days.
(String, String) kindNames(Comparison item) => switch (item.split) {
  DaySplit.sleep => (
    tr('Slept 7 hours or more', 'Tidur 7 jam ke atas'),
    tr('Slept less than 7 hours', 'Tidur di bawah 7 jam'),
  ),
  DaySplit.workout when item.measure == Measure.sleep => (
    tr('Night after a workout', 'Malam setelah olahraga'),
    tr('Other nights', 'Malam lain'),
  ),
  DaySplit.workout => (
    tr('With a workout', 'Ada olahraga'),
    tr('Without a workout', 'Tanpa olahraga'),
  ),
  DaySplit.weekend => (
    tr('Weekend', 'Akhir pekan'),
    tr('Monday to Friday', 'Senin sampai Jumat'),
  ),
};

String formatValue(Measure measure, double value, String currency) =>
    switch (measure) {
      Measure.tasks => value.toStringAsFixed(1).replaceFirst('.', tr('.', ',')),
      Measure.mood || Measure.habits => '${value.round()}%',
      Measure.spending => shownMoney(value.roundToDouble(), currency),
      Measure.sleep || Measure.focus => formatMinutes(value.round()),
    };

String countDays(int days) =>
    tr('$days ${days == 1 ? 'day' : 'days'}', '$days hari');

/// What stands out, or null while the difference may be chance. It names what
/// goes together and never a cause.
String? describeComparison(Comparison item) {
  if (!item.isClear) {
    return null;
  }
  final isMore = item.isFirstHigher;
  if (item.measure == Measure.mood) {
    final days = switch (item.split) {
      DaySplit.sleep => tr(
        'Days after 7 hours of sleep or more',
        'Hari dengan tidur 7 jam ke atas',
      ),
      DaySplit.workout => tr('Days with a workout', 'Hari dengan olahraga'),
      DaySplit.weekend => tr('Days of a weekend', 'Hari di akhir pekan'),
    };
    return tr(
      '$days ended well ${isMore ? 'more' : 'less'} often',
      '$days lebih ${isMore ? 'sering' : 'jarang'} berakhir baik',
    );
  }
  final before = switch (item.split) {
    DaySplit.sleep => tr(
      'On days after 7 hours of sleep or more, ',
      'Di hari dengan tidur 7 jam ke atas, ',
    ),
    DaySplit.workout when item.measure == Measure.sleep => tr(
      'In the night after a workout, ',
      'Di malam setelah olahraga, ',
    ),
    DaySplit.workout => tr(
      'On days with a workout, ',
      'Di hari dengan olahraga, ',
    ),
    DaySplit.weekend => tr('On weekends, ', 'Di akhir pekan, '),
  };
  return before +
      switch (item.measure) {
        // Above.
        Measure.mood => '',
        Measure.tasks => tr(
          'you finished ${isMore ? 'more' : 'fewer'} tasks',
          '${isMore ? 'lebih banyak' : 'lebih sedikit'} tugas selesai',
        ),
        Measure.spending => tr(
          'you spent ${isMore ? 'more' : 'less'} per day',
          'pengeluaran per hari lebih ${isMore ? 'besar' : 'kecil'}',
        ),
        Measure.sleep => tr(
          'you slept ${isMore ? 'longer' : 'shorter'}',
          'tidur Anda lebih ${isMore ? 'lama' : 'singkat'}',
        ),
        Measure.habits => tr(
          'you kept ${isMore ? 'more' : 'fewer'} of your habits',
          '${isMore ? 'lebih banyak' : 'lebih sedikit'} kebiasaan yang '
              'dijalankan',
        ),
        Measure.focus => tr(
          'you focused ${isMore ? 'longer' : 'shorter'}',
          'waktu fokus lebih ${isMore ? 'lama' : 'singkat'}',
        ),
      };
}

/// The days of the period, such as `30 Nov – 29 Dec 2026`.
String describePeriod(Statistics statistics) {
  final Statistics(:start, :end, :semester) = statistics;
  final days = start == null || end == null ? null : rangeLabel(start, end);
  return [?semester, ?days].join(' · ');
}

/// What is sent to the assistant: the numbers of the page and nothing else.
/// Spending stays out while the amounts are hidden.
String askAboutText(Statistics statistics) {
  final lines = [
    for (final item in statistics.shown)
      if (item.measure != Measure.spending || !amountsHidden.value)
        _summaryLine(item, statistics.currency),
  ];
  return [
    tr(
      'These are my statistics for ${describePeriod(statistics)}:',
      'Ini statistik saya untuk ${describePeriod(statistics)}:',
    ),
    ...lines,
    tr(
      'What can I read from this? They are patterns and no proof of a cause.',
      'Apa yang bisa saya baca dari sini? Ini pola, bukan bukti sebab-akibat.',
    ),
  ].join('\n');
}

String _summaryLine(Comparison item, String currency) {
  final (first, second) = kindNames(item);
  String side(String name, KindOfDays kind) =>
      '$name ${formatValue(item.measure, kind.value ?? 0, currency)} '
      '(${countDays(kind.days)})';
  final unclear = item.isClear
      ? ''
      : tr('; the difference is not clear', '; bedanya belum jelas');
  return '- ${measureLook(item.measure).title}: ${side(first, item.first)}, '
      '${side(second, item.second)}$unclear';
}
