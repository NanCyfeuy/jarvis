import '../l10n.dart';

/// A term. Its classes take place from its first to its last day.
class Semester {
  const Semester({
    required this.id,
    required this.name,
    required this.start,
    required this.end,
    this.remindMinutes,
  });

  factory Semester.fromJson(Map<String, dynamic> json) => Semester(
    id: (json['id'] ?? '').toString(),
    name: (json['name'] ?? '').toString(),
    start: DateTime.parse('${json['start_day']}'),
    end: DateTime.parse('${json['end_day']}'),
    remindMinutes: json['remind_minutes'] is int
        ? json['remind_minutes']
        : null,
  );

  final String id;
  final String name;

  /// The first and the last day.
  final DateTime start;
  final DateTime end;

  /// For the classes that follow the semester. Null means none.
  final int? remindMinutes;

  bool isComing(DateTime day) => start.isAfter(dayOf(day));
  bool isEnded(DateTime day) => end.isBefore(dayOf(day));
}
