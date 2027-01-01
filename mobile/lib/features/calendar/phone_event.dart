import '../../core/device/device_time_zone.dart';
import '../../core/device/phone_calendar.dart';
import '../../core/l10n.dart';
import '../../core/models/event_item.dart';
import '../events/events_controller.dart';

typedef PhoneRepeat = ({String? unit, int every, DateTime? until});

/// The repetition of [rule] as the form holds it, or null if it cannot.
/// [start] is the first local day of the series.
PhoneRepeat? readRepeat(String? rule, DateTime start) {
  if (rule == null) {
    return (unit: null, every: 1, until: null);
  }
  final parts = <String, String>{};
  for (final part in rule.toUpperCase().replaceFirst('RRULE:', '').split(';')) {
    final at = part.indexOf('=');
    if (at > 0) {
      parts[part.substring(0, at)] = part.substring(at + 1);
    }
  }
  parts.remove('WKST');
  var unit = parts.remove('FREQ')?.toLowerCase();
  var every = int.tryParse(parts.remove('INTERVAL') ?? '1') ?? 0;
  bool isOnly(String name, String value) =>
      (parts.remove(name) ?? value) == value;
  var isHeld = every > 0;
  if (unit == 'weekly') {
    const days = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
    isHeld = isHeld && isOnly('BYDAY', days[start.weekday - 1]);
  } else if (unit == 'monthly') {
    isHeld = isHeld && isOnly('BYMONTHDAY', '${start.day}');
  } else if (unit == 'yearly') {
    isHeld =
        isHeld &&
        isOnly('BYMONTHDAY', '${start.day}') &&
        isOnly('BYMONTH', '${start.month}');
    unit = 'monthly';
    every *= 12;
  } else if (unit != 'daily') {
    return null;
  }
  DateTime? until;
  if (parts.remove('UNTIL') case final raw?) {
    final moment = DateTime.tryParse(raw);
    if (moment == null) {
      return null;
    }
    final local = moment.toLocal();
    until = DateTime(local.year, local.month, local.day);
  }
  return isHeld && parts.isEmpty
      ? (unit: unit, every: every, until: until)
      : null;
}

String _two(int value) => '$value'.padLeft(2, '0');

String? writeRepeat(PhoneRepeat repeat, {required bool isAllDay}) {
  final unit = repeat.unit;
  if (unit == null) {
    return null;
  }
  var rule = 'FREQ=${unit.toUpperCase()}';
  if (repeat.every != 1) {
    rule += ';INTERVAL=${repeat.every}';
  }
  if (repeat.until case final day?) {
    final last = DateTime(day.year, day.month, day.day, 23, 59, 59).toUtc();
    rule += isAllDay
        ? ';UNTIL=${day.year}${_two(day.month)}${_two(day.day)}'
        : ';UNTIL=${last.year}${_two(last.month)}${_two(last.day)}T'
              '${_two(last.hour)}${_two(last.minute)}${_two(last.second)}Z';
  }
  return rule;
}

/// The local day of a moment, as Android writes a whole day as midnight UTC.
DateTime _dayOf(int millis, bool isAllDay) {
  final moment = DateTime.fromMillisecondsSinceEpoch(millis, isUtc: isAllDay);
  return DateTime(moment.year, moment.month, moment.day);
}

int _minutesOf(int millis) {
  final moment = DateTime.fromMillisecondsSinceEpoch(millis);
  return moment.hour * 60 + moment.minute;
}

/// The time [instance] of the event [row] as the form shows it, or null if the
/// form cannot hold it or it cannot be written.
EventItem? phoneItem(PhoneRow row, PhoneRow instance) {
  final start = row.startMs;
  if (start == null || !row.isWritable || row.isDeleted) {
    return null;
  }
  final isAllDay = row.isAllDay;
  final repeat = readRepeat(row.rrule, _dayOf(start, isAllDay));
  final day = _dayOf(instance.beginMs, isAllDay);
  var endDay = _dayOf(instance.finishMs, isAllDay);
  if (isAllDay && endDay.isAfter(day)) {
    endDay = DateTime(endDay.year, endDay.month, endDay.day - 1);
  }
  if (repeat == null || daysBetween(day, endDay) > 60) {
    return null;
  }
  return EventItem(
    id: 'device:${row.row}:${instance.beginMs}',
    title: row.title,
    day: day,
    endDay: endDay,
    start: isAllDay ? null : _minutesOf(instance.beginMs),
    end: isAllDay ? null : _minutesOf(instance.finishMs),
    place: row.place,
    note: row.note,
    repeat: repeat.unit,
    repeatEvery: repeat.every,
    repeatUntil: repeat.until,
  );
}

class _Problem implements Exception {
  _Problem(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Lets the form of activities change one event of the calendar of the phone.
/// It writes only what the user changed, and only on save or delete.
class PhoneEventsController extends EventsController implements PhoneTarget {
  PhoneEventsController({
    required super.apiClient,
    required this.phone,
    required this.row,
    required this.instance,
    required this.item,
    super.onChanged,
  });

  final PhoneCalendar phone;

  /// The event as it was when the form opened.
  final PhoneRow row;
  final PhoneRow instance;
  final EventItem item;

  @override
  PhoneTarget get phoneTarget => this;

  @override
  bool get isSeries => row.rrule != null && !row.isException;

  /// A time that was changed on its own cannot repeat.
  @override
  bool get canRepeat => !row.isException;

  @override
  bool get hasGuests => row.hasGuests;

  @override
  bool onlyThis = false;

  /// Nothing is written over what was changed since the form opened.
  Future<void> _checkUnchanged() async {
    final now = (await phone.events([row.row])).firstOrNull;
    if (now == null ||
        now.isDeleted ||
        !now.isWritable ||
        now.title != row.title ||
        now.startMs != row.startMs) {
      throw _Problem(
        tr(
          'This event changed meanwhile. Open it again.',
          'Acara ini baru saja berubah. Buka lagi.',
        ),
      );
    }
  }

  Future<void> _guard(Future<void> Function() work) async {
    try {
      await _checkUnchanged();
      await work();
      await phone.syncNow(row.calendarId);
    } on _Problem {
      rethrow;
    } catch (_) {
      throw _Problem(
        tr(
          'The calendar of the phone did not take the change.',
          'Kalender ponsel tidak menerima perubahannya.',
        ),
      );
    }
  }

  @override
  Future<bool> remove(String id) => write(
    () => _guard(() async {
      if (row.isException) {
        // Taking the row away would bring the usual time back.
        await phone.put(
          {'status': 2},
          calendarId: row.calendarId,
          row: row.row,
        );
      } else if (isSeries && onlyThis) {
        await phone.deleteOne(row.row, instance.beginMs);
      } else {
        await phone.delete(row.row);
      }
    }),
  );

  @override
  Future<bool> save(Map<String, dynamic> fields, {String? id}) => write(
    () => _guard(() => _save(fields)),
  );

  Future<void> _save(Map<String, dynamic> fields) async {
    final changed = <String, Object?>{};
    String text(String name) => '${fields[name] ?? ''}'.trim();
    if (text('title') != item.title.trim()) {
      changed['title'] = text('title');
    }
    if (text('note') != (item.note ?? '').trim()) {
      changed['note'] = text('note');
    }
    if (text('place') != (item.place ?? '').trim()) {
      changed['place'] = text('place');
    }
    final day = DateTime.parse('${fields['day']}');
    final endDay = DateTime.parse('${fields['end_day']}');
    int? minutes(Object? time) {
      final parts = '${time ?? ''}'.split(':');
      return parts.length == 2
          ? int.parse(parts[0]) * 60 + int.parse(parts[1])
          : null;
    }

    final start = minutes(fields['start_time']);
    final end = minutes(fields['end_time']);
    final isAllDay = start == null;
    final PhoneRepeat repeat = (
      unit: fields['repeat'] as String?,
      every: fields['repeat'] == null ? 1 : fields['repeat_every'] as int,
      until: DateTime.tryParse('${fields['repeat_until']}'),
    );
    final isRepeatChanged =
        repeat.unit != item.repeat ||
        (repeat.unit != null &&
            (repeat.every != item.repeatEvery ||
                repeat.until != item.repeatUntil));
    final isTimeChanged =
        day != item.day ||
        endDay != item.endDay ||
        start != item.start ||
        end != item.end;

    int moment(DateTime date, int? minutes) => isAllDay
        ? DateTime.utc(date.year, date.month, date.day).millisecondsSinceEpoch
        : DateTime(
            date.year,
            date.month,
            date.day,
            minutes! ~/ 60,
            minutes % 60,
          ).millisecondsSinceEpoch;

    /// Between the times of day, whatever the clocks do in between.
    String length() {
      final days = daysBetween(day, endDay);
      return isAllDay
          ? 'P${days + 1}D'
          : 'P${(days * 24 * 60 + end! - start) * 60}S';
    }

    Future<String> zone() async {
      if (isAllDay) {
        return 'UTC';
      }
      final own = row.isAllDay ? null : row.timeZone;
      return own != null && own.isNotEmpty
          ? own
          : await readDeviceTimeZone() ?? 'UTC';
    }

    if (isSeries && onlyThis) {
      if (isRepeatChanged) {
        throw _Problem(
          tr(
            'The repetition belongs to the whole series.',
            'Pengulangan berlaku untuk seluruh rangkaian.',
          ),
        );
      }
      if (isTimeChanged) {
        changed.addAll({
          'start_ms': moment(day, start),
          'duration': length(),
          'all_day': isAllDay,
          'time_zone': await zone(),
        });
      }
      if (changed.isNotEmpty) {
        await phone.putOne(row.row, instance.beginMs, changed);
      }
      return;
    }

    if (isTimeChanged || isRepeatChanged) {
      final isRepeating = repeat.unit != null;
      var first = day;
      // A series moves by as many days as this one time of it.
      final shift = daysBetween(item.day, day);
      if (isSeries && isRepeating) {
        final master = _dayOf(row.startMs!, row.isAllDay);
        first = DateTime(master.year, master.month, master.day + shift);
      }
      changed.addAll({
        'start_ms': moment(first, start),
        'all_day': isAllDay,
        'time_zone': await zone(),
        'duration': isRepeating ? length() : null,
        'end_ms': isRepeating
            ? null
            : moment(
                DateTime(
                  first.year,
                  first.month,
                  first.day + daysBetween(day, endDay) + (isAllDay ? 1 : 0),
                ),
                end,
              ),
      });
      // A rule that stays is not written again, as it can say more than the form.
      if (isRepeatChanged || (isSeries && shift != 0)) {
        changed['rrule'] = writeRepeat(repeat, isAllDay: isAllDay);
      }
    }
    if (changed.isNotEmpty) {
      await phone.put(changed, calendarId: row.calendarId, row: row.row);
    }
  }
}
