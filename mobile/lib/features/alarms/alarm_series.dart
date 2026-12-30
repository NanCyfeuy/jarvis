import '../../core/l10n.dart';
import '../../core/notifications/alarm_plan.dart';

/// Alarms that belong to one thing and ring at the same time of the day, shown
/// as one line. A class with a last day has an alarm for each of its weeks.
class AlarmSeries {
  AlarmSeries(this.alarms) : assert(alarms.isNotEmpty);

  /// By time.
  final List<PlannedAlarm> alarms;

  PlannedAlarm get next => alarms.first;
  bool get isSet => alarms.every((alarm) => alarm.isSet);

  /// Whether only later alarms are missing.
  bool get isPartlySet => next.isSet && !isSet;

  /// Such as `Every Monday`, or null when it rings once.
  String? get repeatLabel {
    final time = next.time;
    if (time == null) {
      return null;
    }
    String weekly() {
      final day = weekdayName(time.weekday);
      return tr('Every $day', 'Setiap $day');
    }

    switch (next.repeat) {
      case AlarmRepeat.daily:
        return tr('Every day', 'Setiap hari');
      case AlarmRepeat.weekly:
        return weekly();
      case AlarmRepeat.once:
        final last = alarms.last.time;
        if (alarms.length == 1 || last == null) {
          return null;
        }
        final until = formatShortDay(last, now: time);
        return tr('${weekly()} until $until', '${weekly()} sampai $until');
    }
  }
}

/// Joins the alarms of one thing, in the order of their next time.
List<AlarmSeries> alarmSeriesOf(List<PlannedAlarm> alarms) {
  final groups = <Object, List<PlannedAlarm>>{};
  for (final alarm in alarms) {
    final key = (
      alarm.payload,
      alarm.repeat,
      alarm.repeat == AlarmRepeat.weekly ? alarm.time?.weekday : null,
    );
    (groups[key] ??= []).add(alarm);
  }
  return [for (final group in groups.values) AlarmSeries(group)];
}
