import 'package:timezone/timezone.dart' as tz;

import '../models/domain_models.dart';
import '../models/habit_item.dart';

/// Marks the alarms of routines among all alarms of the app.
const String kRoutineAlertPayloadPrefix = 'routine:';

/// Marks the alarms of habits among all alarms of the app.
const String kHabitAlertPayloadPrefix = 'habit:';

/// A weekly or daily alarm.
class RepeatingAlert {
  const RepeatingAlert({
    required this.payload,
    required this.name,
    required this.weekday,
    required this.firstTime,
  });

  /// Tells what it belongs to, starting with one of the prefixes above.
  final String payload;
  final String name;

  /// From [DateTime.monday] to [DateTime.sunday], or null for every day.
  final int? weekday;
  final tz.TZDateTime firstTime;
}

/// Minutes after midnight of a time written as `HH:MM`.
int? _minutes(Object? text) {
  final match = RegExp(r'^([01]\d|2[0-3]):([0-5]\d)$').firstMatch('$text');
  return match == null
      ? null
      : int.parse(match.group(1)!) * 60 + int.parse(match.group(2)!);
}

bool _isQuiet(Map<String, dynamic>? quietHours, int minutes) {
  if (quietHours == null || (quietHours['enabled'] ?? true) != true) {
    return false;
  }
  final start = _minutes(quietHours['start']);
  final end = _minutes(quietHours['end']);
  if (start == null || end == null || start == end) {
    return false;
  }
  return start < end
      ? start <= minutes && minutes < end
      : minutes >= start || minutes < end;
}

/// The alarms for the routines that run on a schedule. The server holds a
/// routine back during quiet hours, so it gets no alarm then.
List<RepeatingAlert> planRoutineAlerts(
  List<RoutineItem> routines,
  UserPreferences preferences,
  DateTime now,
) {
  final start = tz.TZDateTime.from(now, _zoneOf(preferences.timezone));
  final alerts = <RepeatingAlert>[];
  for (final routine in routines) {
    final minutes = _minutes(routine.scheduleTime);
    if (!routine.isEnabled ||
        routine.triggerType != 'schedule' ||
        minutes == null ||
        _isQuiet(preferences.quietHours, minutes)) {
      continue;
    }
    // The server counts from Monday as 0.
    final days = {for (final day in routine.scheduleDays ?? <int>[]) day + 1};
    final weekdays = days.isEmpty || days.length == 7
        ? const <int?>[null]
        : days.toList();
    alerts.addAll(
      _alertsAt(
        weekdays,
        minutes,
        start,
        payload: '$kRoutineAlertPayloadPrefix${routine.id}',
        name: routine.name,
      ),
    );
  }
  return alerts;
}

/// The alarms for the habits with a reminder. One that is done today rings
/// again on its next day.
List<RepeatingAlert> planHabitAlerts(
  List<HabitItem> habits,
  String timezone,
  DateTime now,
) {
  final start = tz.TZDateTime.from(now, _zoneOf(timezone));
  final alerts = <RepeatingAlert>[];
  for (final habit in habits) {
    final minutes = _minutes(habit.remindTime);
    if (minutes == null) {
      continue;
    }
    final doneToday = habit.isDoneOn(start);
    alerts.addAll(
      _alertsAt(
        habit.weekdays.length == 7 ? const <int?>[null] : habit.weekdays,
        minutes,
        start,
        payload: '$kHabitAlertPayloadPrefix${habit.id}',
        name: habit.name,
        skipToday: doneToday,
      ),
    );
  }
  return alerts;
}

tz.Location _zoneOf(String name) {
  try {
    return tz.getLocation(name);
  } on tz.LocationNotFoundException {
    return tz.UTC;
  }
}

/// One alarm per weekday, each at its first time after [start].
Iterable<RepeatingAlert> _alertsAt(
  List<int?> weekdays,
  int minutes,
  tz.TZDateTime start, {
  required String payload,
  required String name,
  bool skipToday = false,
}) sync* {
  for (final weekday in weekdays) {
    for (var ahead = skipToday ? 1 : 0; ahead <= 7; ahead++) {
      final time = tz.TZDateTime(
        start.location,
        start.year,
        start.month,
        start.day + ahead,
        minutes ~/ 60,
        minutes % 60,
      );
      if (time.isAfter(start) && (weekday == null || time.weekday == weekday)) {
        yield RepeatingAlert(
          payload: payload,
          name: name,
          weekday: weekday,
          firstTime: time,
        );
        break;
      }
    }
  }
}
