import 'package:timezone/timezone.dart' as tz;

import '../l10n.dart';
import '../models/card_item.dart';
import '../models/class_item.dart';
import '../models/domain_models.dart';
import '../models/focus_models.dart';
import '../models/habit_item.dart';
import '../models/workout_models.dart';
import 'alarm_plan.dart';

/// Marks the alarms of routines among all alarms of the app.
const String kRoutineAlertPayloadPrefix = 'routine:';

/// Marks the alarms of habits among all alarms of the app.
const String kHabitAlertPayloadPrefix = 'habit:';

/// Marks the alarms of classes among all alarms of the app.
const String kClassAlertPayloadPrefix = 'class:';

/// Marks the alarms of workouts among all alarms of the app.
const String kWorkoutAlertPayloadPrefix = 'workout:';

/// Marks the alarm for the summary of the week.
const String kWeeklyAlertPayloadPrefix = 'week:';

/// Marks the alarm for the end of a focus session or a break.
const String kFocusAlertPayloadPrefix = 'focus:';
const String kRestAlertPayloadPrefix = 'rest:';

/// Marks the alarms for flash cards that wait.
const String kCardAlertPayloadPrefix = 'cards:';

/// Most alarms for classes with a last day. Each of their weeks has its own.
const int kMaxDatedClassAlerts = 60;

/// A weekly or daily alarm, or a single one.
class RepeatingAlert {
  const RepeatingAlert({
    required this.payload,
    required this.name,
    required this.weekday,
    required this.firstTime,
    this.repeats = true,
    this.body,
  });

  /// Tells what it belongs to, starting with one of the prefixes above.
  final String payload;
  final String name;

  /// From [DateTime.monday] to [DateTime.sunday], or null for every day.
  final int? weekday;
  final tz.TZDateTime firstTime;

  /// Whether it rings again after [firstTime].
  final bool repeats;

  AlarmRepeat get repeat => !repeats
      ? AlarmRepeat.once
      : weekday == null
      ? AlarmRepeat.daily
      : AlarmRepeat.weekly;

  /// Replaces the text that all alarms of its kind share.
  final String? body;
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

/// The alarm for the end of [session], which is at [endsAt] on this phone. None
/// while it does not run.
List<RepeatingAlert> planFocusAlert(
  FocusSession? session,
  FocusStep next,
  DateTime endsAt,
  DateTime now,
) {
  if (session == null || session.pausedAt != null || !endsAt.isAfter(now)) {
    return const <RepeatingAlert>[];
  }
  final isBreak = session.isBreak;
  return [
    RepeatingAlert(
      payload: '$kFocusAlertPayloadPrefix${session.id}',
      name: isBreak
          ? tr('The break is over', 'Istirahat selesai')
          : tr('Focus session done', 'Sesi fokus selesai'),
      body: next.isBreak
          ? tr(
              'Take a break of ${next.minutes} minutes.',
              'Istirahat dulu ${next.minutes} menit.',
            )
          : tr(
              'Session ${next.round} can start.',
              'Sesi ${next.round} bisa dimulai.',
            ),
      weekday: null,
      firstTime: tz.TZDateTime.from(endsAt, tz.UTC),
      repeats: false,
    ),
  ];
}

/// One alarm for each of the coming days on which cards wait. It says how many
/// and never what is on them. They end after a week without the app.
List<RepeatingAlert> planCardAlerts(CardOverview overview, DateTime now) {
  final minutes = _minutes(overview.remindTime);
  if (minutes == null) {
    return const <RepeatingAlert>[];
  }
  final location = _zoneOf(overview.timezone);
  final alerts = <RepeatingAlert>[];
  for (final (:day, :due) in overview.days) {
    final time = tz.TZDateTime(
      location,
      day.year,
      day.month,
      day.day,
      minutes ~/ 60,
      minutes % 60,
    );
    if (due > 0 && time.isAfter(now)) {
      alerts.add(
        RepeatingAlert(
          payload: '${kCardAlertPayloadPrefix}due',
          name: tr(
            due == 1 ? '1 card to review' : '$due cards to review',
            '$due kartu menunggu diulang',
          ),
          weekday: null,
          firstTime: time,
          repeats: false,
        ),
      );
    }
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
        body: _atTime(
          tr('Time for your habit', 'Waktunya kebiasaan Anda'),
          minutes,
        ),
        skipToday: doneToday,
      ),
    );
  }
  return alerts;
}

/// The alarms for the classes with a reminder. A weekly alarm would go on after
/// the last day of a term while the app stays closed, so a class with a last
/// day gets single alarms. The nearest ones are set, the others on a later load.
List<RepeatingAlert> planClassAlerts(
  List<ClassItem> classes,
  String timezone,
  DateTime now,
) {
  final start = tz.TZDateTime.from(now, _zoneOf(timezone));
  final weekly = <RepeatingAlert>[];
  final dated = <RepeatingAlert>[];
  for (final item in classes) {
    final minutes = item.remindMinutes;
    if (minutes == null) {
      continue;
    }
    final repeats = item.until == null;
    final place = item.place ?? '';
    final body =
        tr('Starts at ', 'Mulai pukul ') +
        formatClock(item.start ~/ 60, item.start % 60) +
        (place.isEmpty ? '' : ' · $place');
    // The day of the class: its alarm can ring on the evening before.
    final since = item.since;
    final first = since != null && item.isComing(start)
        ? since
        : DateTime(start.year, start.month, start.day);
    var day = DateTime(
      first.year,
      first.month,
      first.day + (item.weekday - first.weekday) % 7,
    );
    var planned = 0;
    while (planned < (repeats ? 1 : kMaxDatedClassAlerts) &&
        !item.isEnded(day)) {
      final time = tz.TZDateTime(
        start.location,
        day.year,
        day.month,
        day.day,
        0,
        item.start - minutes,
      );
      if (time.isAfter(start)) {
        planned++;
        (repeats ? weekly : dated).add(
          RepeatingAlert(
            payload: '$kClassAlertPayloadPrefix${item.id}',
            name: item.course,
            weekday: time.weekday,
            firstTime: time,
            repeats: repeats,
            body: body,
          ),
        );
      }
      day = DateTime(day.year, day.month, day.day + 7);
    }
  }
  dated.sort((a, b) => a.firstTime.compareTo(b.firstTime));
  return [...weekly, ...dated.take(kMaxDatedClassAlerts)];
}

/// The alarms for the workouts with a reminder, on their weekdays. They stay
/// quiet on a day that is in [trainedDays].
List<RepeatingAlert> planWorkoutAlerts(
  List<Workout> workouts,
  Set<DateTime> trainedDays,
  String timezone,
  DateTime now,
) {
  final start = tz.TZDateTime.from(now, _zoneOf(timezone));
  final trainedToday = trainedDays.contains(
    DateTime(start.year, start.month, start.day),
  );
  return [
    for (final workout in workouts)
      if (_minutes(workout.remindTime) case final minutes?)
        ..._alertsAt(
          workout.weekdays.length == 7
              ? const <int?>[null]
              : workout.weekdays,
          minutes,
          start,
          payload: '$kWorkoutAlertPayloadPrefix${workout.id}',
          name: workout.name,
          body: _atTime(tr('Time for your workout', 'Waktunya olahraga'), minutes),
          skipToday: trainedToday,
        ),
  ];
}

/// The alarm for the summary of the week, on Sundays at 17:00.
RepeatingAlert planWeeklyAlert(String timezone, DateTime now) => _alertsAt(
  const [DateTime.sunday],
  17 * 60,
  tz.TZDateTime.from(now, _zoneOf(timezone)),
  payload: '${kWeeklyAlertPayloadPrefix}summary',
  name: tr('Your week', 'Minggu Anda'),
).single;

tz.Location _zoneOf(String name) {
  try {
    return tz.getLocation(name);
  } on tz.LocationNotFoundException {
    return tz.UTC;
  }
}

String _atTime(String text, int minutes) =>
    '$text · ${formatClock(minutes ~/ 60, minutes % 60)}';

/// One alarm per weekday, each at its first time after [start].
Iterable<RepeatingAlert> _alertsAt(
  List<int?> weekdays,
  int minutes,
  tz.TZDateTime start, {
  required String payload,
  required String name,
  bool skipToday = false,
  String? body,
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
          body: body,
        );
        break;
      }
    }
  }
}

/// The alarm at the end of [rest] in a training, none without one or when it is
/// about to end.
List<RepeatingAlert> planRestAlerts(
  ({String workoutId, DateTime endsAt, String body})? rest,
  DateTime now, {
  String? title,
}) => [
  if (rest != null && rest.endsAt.isAfter(now.add(const Duration(seconds: 1))))
    RepeatingAlert(
      payload: '$kRestAlertPayloadPrefix${rest.workoutId}',
      name: title ?? tr('Rest is over', 'Istirahat selesai'),
      weekday: null,
      firstTime: tz.TZDateTime.from(rest.endsAt, tz.UTC),
      repeats: false,
      body: rest.body,
    ),
];
