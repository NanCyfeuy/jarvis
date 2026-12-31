enum AlarmRepeat { once, daily, weekly }

final _timeMark = RegExp(r'\n@(\d+)([dw]?)$');

/// Adds to the payload of an alarm when it rings, because the list of pending
/// notifications does not tell.
String markAlarmTime(String payload, DateTime time, AlarmRepeat repeat) =>
    '$payload\n@${time.millisecondsSinceEpoch}${switch (repeat) {
      AlarmRepeat.once => '',
      AlarmRepeat.daily => 'd',
      AlarmRepeat.weekly => 'w',
    }}';

/// Takes the mark of [markAlarmTime] off. An alarm that an older version of the
/// app set has no time.
({String payload, DateTime? time, AlarmRepeat repeat}) readAlarmTime(
  String marked,
) {
  final match = _timeMark.firstMatch(marked);
  return match == null
      ? (payload: marked, time: null, repeat: AlarmRepeat.once)
      : (
          payload: marked.substring(0, match.start),
          time: DateTime.fromMillisecondsSinceEpoch(int.parse(match[1]!)),
          repeat: switch (match[2]) {
            'd' => AlarmRepeat.daily,
            'w' => AlarmRepeat.weekly,
            _ => AlarmRepeat.once,
          },
        );
}

/// When an alarm that first rings at [time] rings next, or null when it is over.
DateTime? nextAlarmTime(DateTime time, AlarmRepeat repeat, DateTime now) {
  // Not with toLocal, which keeps a time of the package timezone in its zone.
  final first = DateTime.fromMillisecondsSinceEpoch(
    time.millisecondsSinceEpoch,
  );
  if (first.isAfter(now)) {
    return first;
  }
  if (repeat == AlarmRepeat.once) {
    return null;
  }
  final step = repeat == AlarmRepeat.daily ? 1 : 7;
  // By the calendar, so that a change of the clock does not move the time.
  DateTime after(int days) => DateTime(
    first.year,
    first.month,
    first.day + days,
    first.hour,
    first.minute,
  );
  var days = now.difference(first).inDays ~/ step * step;
  while (!after(days).isAfter(now)) {
    days += step;
  }
  return after(days);
}

/// When an alarm that first rings at [time] rang last. Its first time while it
/// has not rung.
DateTime lastAlarmTime(DateTime time, AlarmRepeat repeat, DateTime now) {
  final next = nextAlarmTime(time, repeat, now);
  if (repeat == AlarmRepeat.once || next == null) {
    return time;
  }
  final last = DateTime(
    next.year,
    next.month,
    next.day - (repeat == AlarmRepeat.daily ? 1 : 7),
    next.hour,
    next.minute,
  );
  return last.isBefore(time) ? time : last;
}

/// An alarm that the app wants on this phone, or that is set on it.
class PlannedAlarm {
  const PlannedAlarm({
    required this.payload,
    required this.name,
    required this.time,
    this.repeat = AlarmRepeat.once,
    required this.isSet,
  });

  /// Tells what it belongs to, as the notification does.
  final String payload;
  final String name;

  /// When it rings next. Null when that is not known.
  final DateTime? time;
  final AlarmRepeat repeat;

  /// Whether the phone will ring.
  final bool isSet;
}

/// What this phone will ring, and what it should ring but will not.
class AlarmPlan {
  const AlarmPlan({
    required this.alarms,
    required this.isAllowed,
    this.isSupported = true,
    this.isExact = true,
    this.isReadable = true,
    this.isFull = false,
  });

  /// By time, those without one last.
  final List<PlannedAlarm> alarms;

  /// Whether the app may show notifications.
  final bool isAllowed;

  /// Whether this device can ring at all.
  final bool isSupported;

  /// Whether alarms may ring on the minute.
  final bool isExact;

  /// Whether the phone told what is set.
  final bool isReadable;

  /// Whether there are more reminders than the phone can hold.
  final bool isFull;
}

/// Compares what the app [wanted] with the payloads that are [pending], given
/// with their titles. Null when the phone did not tell them.
List<PlannedAlarm> comparePlan({
  required Iterable<PlannedAlarm> wanted,
  required Map<String, String>? pending,
  required bool isAllowed,
  required DateTime now,
}) {
  final left = {...?pending};
  final alarms = <PlannedAlarm>[];
  void add(PlannedAlarm alarm, {required bool isSet}) {
    final time = alarm.time;
    final next = time == null ? null : nextAlarmTime(time, alarm.repeat, now);
    if (time == null || next != null) {
      alarms.add(
        PlannedAlarm(
          payload: alarm.payload,
          name: alarm.name,
          time: next,
          repeat: alarm.repeat,
          isSet: isSet && isAllowed,
        ),
      );
    }
  }

  for (final alarm in wanted) {
    final mark = markAlarmTime(alarm.payload, alarm.time!, alarm.repeat);
    add(alarm, isSet: left.remove(mark) != null);
  }
  for (final MapEntry(key: marked, value: title) in left.entries) {
    final (:payload, :time, :repeat) = readAlarmTime(marked);
    add(
      PlannedAlarm(
        payload: payload,
        name: title,
        time: time,
        repeat: repeat,
        isSet: true,
      ),
      isSet: true,
    );
  }
  return alarms..sort((a, b) {
    final (first, second) = (a.time, b.time);
    if (first == null || second == null) {
      return first == second ? 0 : (first == null ? 1 : -1);
    }
    return first.compareTo(second);
  });
}
