import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';

/// The seven local days beginning with [first]. Each is built from calendar
/// fields, so a day with a clock change is neither skipped nor repeated.
List<DateTime> weekDays(DateTime first) => [
  for (var i = 0; i < 7; i++) DateTime(first.year, first.month, first.day + i),
];

String _dayAndMonth(DateTime day) => '${day.day} ${monthShort(day.month)}';

String _fullDate(DateTime day) =>
    '${weekdayShort(day.weekday)} ${_dayAndMonth(day)} ${day.year}';

String clockLabel(DateTime value) {
  final local = value.toLocal();
  return '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
}

String rangeLabel(DateTime first, DateTime last) {
  final start = first.year == last.year
      ? _dayAndMonth(first)
      : '${_dayAndMonth(first)} ${first.year}';
  return '$start – ${_dayAndMonth(last)} ${last.year}';
}

String dayHeading(DateTime day, DateTime today) {
  final date = '${weekdayShort(day.weekday)} ${_dayAndMonth(day)}';
  for (final (offset, name) in [
    (-1, tr('Yesterday', 'Kemarin')),
    (0, tr('Today', 'Hari ini')),
    (1, tr('Tomorrow', 'Besok')),
  ]) {
    if (day == DateTime(today.year, today.month, today.day + offset)) {
      return '$name · $date';
    }
  }
  return date;
}

/// The time of [event] as it applies to [day], one of the days it is on.
String dayTimeLabel(CalendarEventItem event, DateTime day) {
  if (event.allDay) {
    return tr('All day', 'Seharian');
  }
  if (!event.end.isAfter(event.start)) {
    return clockLabel(event.start);
  }
  final next = DateTime(day.year, day.month, day.day + 1);
  final start = event.start.toLocal();
  final end = event.end.toLocal();
  final startsHere = !start.isBefore(day);
  final endsHere = !end.isAfter(next);
  if (startsHere && endsHere) {
    // Midnight to midnight.
    if (start == day && end == next) {
      return tr('All day', 'Seharian');
    }
    return '${clockLabel(start)}–${clockLabel(end)}';
  }
  if (startsHere) {
    return tr('From ${clockLabel(start)}', 'Dari ${clockLabel(start)}');
  }
  return end.isBefore(next) ? tr('Until ${clockLabel(end)}', 'Sampai ${clockLabel(end)}') : tr('All day', 'Seharian');
}

/// The full date and time of [event].
String whenLabel(CalendarEventItem event) {
  final first = event.firstDay;
  final last = event.lastDay;
  if (event.allDay) {
    final dates = first == last
        ? _fullDate(first)
        : '${_fullDate(first)} – ${_fullDate(last)}';
    return tr('$dates · All day', '$dates · Seharian');
  }
  final from = '${_fullDate(first)}, ${clockLabel(event.start)}';
  if (!event.end.isAfter(event.start)) {
    return from;
  }
  if (first == last) {
    return '$from–${clockLabel(event.end)}';
  }
  final end = event.end.toLocal();
  return '$from – ${_fullDate(end)}, ${clockLabel(end)}';
}
