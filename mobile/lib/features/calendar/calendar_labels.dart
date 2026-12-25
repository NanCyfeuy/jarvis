import '../../core/models/domain_models.dart';

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// The seven local days beginning with [first]. Each is built from calendar
/// fields, so a day with a clock change is neither skipped nor repeated.
List<DateTime> weekDays(DateTime first) => [
  for (var i = 0; i < 7; i++) DateTime(first.year, first.month, first.day + i),
];

String _dayAndMonth(DateTime day) => '${day.day} ${_months[day.month - 1]}';

String _fullDate(DateTime day) =>
    '${_weekdays[day.weekday - 1]} ${_dayAndMonth(day)} ${day.year}';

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
  final date = '${_weekdays[day.weekday - 1]} ${_dayAndMonth(day)}';
  for (final (offset, name) in const [
    (-1, 'Yesterday'),
    (0, 'Today'),
    (1, 'Tomorrow'),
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
    return 'All day';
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
      return 'All day';
    }
    return '${clockLabel(start)}–${clockLabel(end)}';
  }
  if (startsHere) {
    return 'From ${clockLabel(start)}';
  }
  return end.isBefore(next) ? 'Until ${clockLabel(end)}' : 'All day';
}

/// The full date and time of [event].
String whenLabel(CalendarEventItem event) {
  final first = event.firstDay;
  final last = event.lastDay;
  if (event.allDay) {
    final dates = first == last
        ? _fullDate(first)
        : '${_fullDate(first)} – ${_fullDate(last)}';
    return '$dates · All day';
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
