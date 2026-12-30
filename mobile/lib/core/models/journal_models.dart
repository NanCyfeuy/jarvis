DateTime _day(Object? value) => DateTime.tryParse('$value') ?? DateTime(2000);

int? _mood(Object? value) =>
    value is num && value >= 1 && value <= 5 ? value.toInt() : null;

/// How one day was.
class JournalDay {
  JournalDay.fromJson(Map<String, dynamic> json)
    : day = _day(json['day']),
      mood = _mood(json['mood']),
      text = '${json['text'] ?? ''}',
      habitsDone = (json['habits_done'] as num?)?.toInt() ?? 0,
      tasksDone = (json['tasks_done'] as num?)?.toInt() ?? 0;

  final DateTime day;

  /// From 1, a hard day, to 5, a happy one.
  final int? mood;
  final String text;

  /// What the user has done that day.
  final int habitsDone;
  final int tasksDone;
}

typedef JournalMark = ({int? mood, bool hasText});

/// The days of a month that have an entry.
class JournalMonth {
  JournalMonth.fromJson(Map<String, dynamic> json)
    : today = _day(json['today']),
      month = _day(json['month']),
      marks = {
        if (json['days'] case final List days)
          for (final day in days.whereType<Map>())
            _day(day['day']): (
              mood: _mood(day['mood']),
              hasText: day['has_text'] == true,
            ),
      },
      goodDays = (json['good_days'] as num?)?.toInt() ?? 0,
      workoutsHelp = json['workouts_help'] == true;

  /// The day in the time zone of the user.
  final DateTime today;

  /// The first day of the month.
  final DateTime month;
  final Map<DateTime, JournalMark> marks;
  final int goodDays;

  /// Whether days with a workout ended well more often.
  final bool workoutsHelp;
}
