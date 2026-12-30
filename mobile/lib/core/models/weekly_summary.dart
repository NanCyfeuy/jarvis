import 'finance_models.dart';

/// What was done in a week from Monday to Sunday. A part without data is null.
class WeeklySummary {
  const WeeklySummary({
    required this.today,
    required this.timezone,
    required this.start,
    required this.nextWeek,
    this.tasks,
    this.workouts,
    this.habits,
    this.expenses,
  });

  factory WeeklySummary.fromJson(Map<String, dynamic> json) {
    T? part<T>(String key, T Function(Map<String, dynamic> json) read) {
      final value = json[key];
      return value is Map ? read(value.cast<String, dynamic>()) : null;
    }

    return WeeklySummary(
      today: DateTime.parse(json['today'] as String),
      timezone: json['timezone'] as String,
      start: DateTime.parse(json['start'] as String),
      tasks: part(
        'tasks',
        (tasks) => (done: tasks['done'] as int, dueNext: tasks['due_next'] as int?),
      ),
      workouts: part(
        'workouts',
        (workouts) => (
          done: workouts['done'] as int,
          planned: workouts['planned'] as int,
          extra: workouts['extra'] as int,
          missed: (workouts['missed'] as List).cast<String>(),
        ),
      ),
      habits: part(
        'habits',
        (habits) => (
          percent: habits['percent'] as int,
          best: habits['best'] as String?,
        ),
      ),
      expenses: part('expenses', WeekExpenses.fromJson),
      nextWeek: [
        for (final item in (json['next_week'] as List).cast<Map>())
          (title: '${item['title']}', day: DateTime.parse('${item['day']}')),
      ],
    );
  }

  /// The present day in the zone of the user.
  final DateTime today;
  final String timezone;

  /// The Monday.
  final DateTime start;
  final ({int done, int? dueNext})? tasks;
  final ({int done, int planned, int extra, List<String> missed})? workouts;
  final ({int percent, String? best})? habits;
  final WeekExpenses? expenses;

  /// Open tasks with their deadline in the week after.
  final List<({String title, DateTime day})> nextWeek;

  bool get isEmpty =>
      tasks == null && workouts == null && habits == null && expenses == null;

  bool get isPresent => today.difference(start).inDays < 7;
}

class WeekExpenses {
  const WeekExpenses({
    required this.currency,
    required this.total,
    required this.days,
    required this.topCategory,
  });

  factory WeekExpenses.fromJson(Map<String, dynamic> json) => WeekExpenses(
    currency: json['currency'] as String,
    total: (json['total'] as num).toDouble(),
    days: [
      for (final day in (json['days'] as List).cast<num>()) day.toDouble(),
    ],
    topCategory: StatsCategory.fromJson(json['top_category'] as Map),
  );

  final String currency;
  final double total;

  /// From Monday to Sunday.
  final List<double> days;
  final StatsCategory topCategory;
}
