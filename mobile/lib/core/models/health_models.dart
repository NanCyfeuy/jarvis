DateTime _day(Object? value) => DateTime.tryParse('$value') ?? DateTime(2000);

double? _number(Object? value) => value is num ? value.toDouble() : null;

List<T> _list<T>(Object? json, T Function(Map<String, dynamic>) read) => [
  if (json is List)
    for (final item in json.whereType<Map>()) read(item.cast()),
];

/// The night that ended on [day], in local times such as `23:40`.
typedef SleepEntry = ({DateTime day, String start, String end, int minutes});

typedef WeightEntry = ({DateTime day, double kg});

/// The sleep, water and weight of the user.
class HealthLog {
  HealthLog.fromJson(Map<String, dynamic> json)
    : today = _day(json['today']),
      sleep = _list(
        json['sleep'],
        (night) => (
          day: _day(night['day']),
          start: '${night['start']}',
          end: '${night['end']}',
          minutes: _number(night['minutes'])?.round() ?? 0,
        ),
      ),
      glasses = _number((json['water'] as Map?)?['glasses'])?.round() ?? 0,
      waterGoal = _number((json['water'] as Map?)?['goal'])?.round() ?? 8,
      weights = _list(
        json['weights'],
        (weight) => (day: _day(weight['day']), kg: _number(weight['kg']) ?? 0),
      ),
      change = switch (json['weight_change']) {
        final Map change => (
          day: _day(change['since']),
          kg: _number(change['kg']) ?? 0,
        ),
        _ => null,
      },
      weightTarget = _number(json['weight_target']);

  /// The day in the time zone of the user.
  final DateTime today;

  /// The latest first.
  final List<SleepEntry> sleep;

  /// Of today.
  final int glasses;
  final int waterGoal;

  /// The latest first.
  final List<WeightEntry> weights;

  /// How far the latest weight is from the one on that day, about a month ago.
  final WeightEntry? change;

  /// Only what the user has entered.
  final double? weightTarget;
}
