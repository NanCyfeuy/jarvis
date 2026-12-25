import 'package:timezone/timezone.dart' as tz;

import '../models/domain_models.dart';

/// Marks the alarms of routines among all alarms of the app.
const String kRoutineAlertPayloadPrefix = 'routine:';

/// A weekly or daily alarm at the time of a routine.
class RoutineAlert {
  const RoutineAlert({
    required this.routineId,
    required this.name,
    required this.weekday,
    required this.firstTime,
  });

  final String routineId;
  final String name;

  /// From [DateTime.monday] to [DateTime.sunday], or null for every day.
  final int? weekday;
  final tz.TZDateTime firstTime;

  String get payload => '$kRoutineAlertPayloadPrefix$routineId';
}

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
List<RoutineAlert> planRoutineAlerts(
  List<RoutineItem> routines,
  UserPreferences preferences,
  DateTime now,
) {
  tz.Location zone;
  try {
    zone = tz.getLocation(preferences.timezone);
  } on tz.LocationNotFoundException {
    zone = tz.UTC;
  }
  final start = tz.TZDateTime.from(now, zone);
  final alerts = <RoutineAlert>[];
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
    for (final weekday in weekdays) {
      for (var ahead = 0; ahead <= 7; ahead++) {
        final time = tz.TZDateTime(
          zone,
          start.year,
          start.month,
          start.day + ahead,
          minutes ~/ 60,
          minutes % 60,
        );
        if (time.isAfter(start) &&
            (weekday == null || time.weekday == weekday)) {
          alerts.add(
            RoutineAlert(
              routineId: routine.id,
              name: routine.name,
              weekday: weekday,
              firstTime: time,
            ),
          );
          break;
        }
      }
    }
  }
  return alerts;
}
