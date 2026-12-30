import 'package:flutter/widgets.dart';

import 'storage/token_storage.dart';

enum AppLanguage {
  id('Indonesia'),
  en('English');

  const AppLanguage(this.label);

  /// The language in its own words.
  final String label;
}

/// The language of the texts in the app.
final ValueNotifier<AppLanguage> appLanguage = ValueNotifier<AppLanguage>(
  AppLanguage.en,
);

/// The text in the language of the app.
String tr(String en, String id) =>
    appLanguage.value == AppLanguage.id ? id : en;

/// Reads the chosen language. Every isolate that shows a text calls this first.
Future<void> loadAppLanguage(TokenStorage storage) async {
  try {
    final stored = await storage.readAppLanguage();
    appLanguage.value =
        AppLanguage.values.asNameMap()[stored] ?? AppLanguage.id;
  } catch (_) {
    appLanguage.value = AppLanguage.id;
  }
}

/// Builds everything below [context] again, also widgets that did not change.
void rebuildTexts(BuildContext context) {
  void visit(Element element) {
    element.markNeedsBuild();
    element.visitChildren(visit);
  }

  (context as Element).visitChildren(visit);
}

const _daysEn = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];
const _daysId = [
  'Senin',
  'Selasa',
  'Rabu',
  'Kamis',
  'Jumat',
  'Sabtu',
  'Minggu',
];
const _monthsEn = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];
const _monthsId = [
  'Januari',
  'Februari',
  'Maret',
  'April',
  'Mei',
  'Juni',
  'Juli',
  'Agustus',
  'September',
  'Oktober',
  'November',
  'Desember',
];

/// Name of a [DateTime.weekday].
String weekdayName(int weekday) =>
    tr(_daysEn[weekday - 1], _daysId[weekday - 1]);

String weekdayShort(int weekday) => weekdayName(weekday).substring(0, 3);

String monthName(int month) => tr(_monthsEn[month - 1], _monthsId[month - 1]);

String monthShort(int month) => monthName(month).substring(0, 3);

DateTime dayOf(DateTime time) => DateTime(time.year, time.month, time.day);

/// `YYYY-MM-DD`, as the server reads a date.
String dateOnly(DateTime day) => day.toIso8601String().substring(0, 10);

/// Whole days from [from] to [to], also across a change of the clock.
int daysBetween(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

/// Such as `Saturday, 26 December`.
String formatLongDay(DateTime day) =>
    '${weekdayName(day.weekday)}, ${day.day} ${monthName(day.month)}';

/// Such as `28 Dec`, with the year when the day is not near.
String formatShortDay(DateTime day, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final isNear =
      day.year == today.year || daysBetween(today, day).abs() <= 180;
  return '${day.day} ${monthShort(day.month)}${isNear ? '' : ' ${day.year}'}';
}

/// Such as `Today` or `Mon 28 Dec`.
String formatDay(DateTime day, {DateTime? now}) =>
    switch (daysBetween(now ?? DateTime.now(), day)) {
      0 => tr('Today', 'Hari ini'),
      1 => tr('Tomorrow', 'Besok'),
      -1 => tr('Yesterday', 'Kemarin'),
      _ => '${weekdayShort(day.weekday)} ${formatShortDay(day, now: now)}',
    };

/// Clock time such as `16:30`, or `16.30` in Indonesian.
String formatClock(int hour, int minute) =>
    '${'$hour'.padLeft(2, '0')}${tr(':', '.')}${'$minute'.padLeft(2, '0')}';

String formatTime(DateTime time) {
  final local = time.toLocal();
  return formatClock(local.hour, local.minute);
}

/// `every month`, `every 3 months`.
String everyPeriod(String frequency, int interval) {
  final (one, many) = switch (frequency) {
    'daily' => (tr('day', 'hari'), tr('days', 'hari')),
    'weekly' => (tr('week', 'minggu'), tr('weeks', 'minggu')),
    'yearly' => (tr('year', 'tahun'), tr('years', 'tahun')),
    _ => (tr('month', 'bulan'), tr('months', 'bulan')),
  };
  return interval <= 1
      ? tr('every $one', 'tiap $one')
      : tr('every $interval $many', 'tiap $interval $many');
}
