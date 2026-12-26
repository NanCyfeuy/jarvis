import '../l10n.dart';

/// A class that a course holds every week on the same day.
class ClassItem {
  const ClassItem({
    required this.id,
    required this.course,
    required this.weekday,
    required this.start,
    required this.end,
    this.place,
    this.note,
    this.remindMinutes,
    this.until,
  });

  factory ClassItem.fromJson(Map<String, dynamic> json) => ClassItem(
    id: (json['id'] ?? '').toString(),
    course: (json['course'] ?? '').toString(),
    weekday: json['weekday'] is int ? json['weekday'] : DateTime.monday,
    start: _minutes(json['start_time']),
    end: _minutes(json['end_time']),
    place: json['place']?.toString(),
    note: json['note']?.toString(),
    remindMinutes: json['remind_minutes'] is int
        ? json['remind_minutes']
        : null,
    until: DateTime.tryParse('${json['until']}'),
  );

  static int _minutes(Object? time) {
    final parts = '$time'.split(':').map(int.tryParse).toList();
    return parts.length == 2 && !parts.contains(null)
        ? parts[0]! * 60 + parts[1]!
        : 0;
  }

  final String id;
  final String course;

  /// From [DateTime.monday] to [DateTime.sunday].
  final int weekday;

  /// Local times in minutes after midnight.
  final int start;
  final int end;
  final String? place;
  final String? note;

  /// The reminder rings this long before [start]. Null means none.
  final int? remindMinutes;

  /// The last day on which it can take place.
  final DateTime? until;

  bool isOn(DateTime day) => day.weekday == weekday && !isEnded(day);

  /// Whether the term was over before [day].
  bool isEnded(DateTime day) => until?.isBefore(dayOf(day)) ?? false;

  bool isOverAt(DateTime time) => time.hour * 60 + time.minute >= end;
}
