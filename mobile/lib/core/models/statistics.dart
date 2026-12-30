enum StatisticsPeriod { month, semester, year }

/// What is counted for a day.
enum Measure { tasks, mood, spending, sleep, habits, focus }

/// What divides the days into two kinds.
enum DaySplit { sleep, workout, weekend }

/// The number of days of one kind, and what they have on average. That is null
/// while there are too few of either kind.
typedef KindOfDays = ({int days, double? value});

class Comparison {
  const Comparison({
    required this.measure,
    required this.split,
    required this.first,
    required this.second,
    required this.isClear,
  });

  /// Null when this version of the app does not know it.
  static Comparison? parse(Map<String, dynamic> json) {
    final measure = Measure.values.asNameMap()[json['measure']];
    final split = DaySplit.values.asNameMap()[json['split']];
    KindOfDays read(String key) {
      final side = (json[key] as Map).cast<String, dynamic>();
      return (
        days: side['days'] as int,
        value: (side['value'] as num?)?.toDouble(),
      );
    }

    return measure == null || split == null
        ? null
        : Comparison(
            measure: measure,
            split: split,
            first: read('first'),
            second: read('second'),
            isClear: json['is_clear'] == true,
          );
  }

  final Measure measure;
  final DaySplit split;

  /// Days after a long night, with a workout, or of a weekend.
  final KindOfDays first;

  /// The other days.
  final KindOfDays second;

  /// Whether the difference is larger than what chance often makes.
  final bool isClear;

  bool get hasEnoughDays => first.value != null && second.value != null;

  bool get isFirstHigher => (first.value ?? 0) > (second.value ?? 0);
}

class Statistics {
  const Statistics({
    required this.comparisons,
    required this.leastDays,
    required this.currency,
    this.start,
    this.end,
    this.semester,
  });

  factory Statistics.fromJson(Map<String, dynamic> json) {
    DateTime? day(String key) => DateTime.tryParse('${json[key]}');
    return Statistics(
      comparisons: [
        for (final item in (json['comparisons'] as List? ?? const []))
          ?Comparison.parse((item as Map).cast<String, dynamic>()),
      ],
      leastDays: json['least_days'] as int? ?? 0,
      currency: json['currency'] as String? ?? '',
      start: day('start'),
      end: day('end'),
      semester: json['semester'] as String?,
    );
  }

  /// The clearest first.
  final List<Comparison> comparisons;

  /// How many days of each kind a comparison needs.
  final int leastDays;
  final String currency;

  /// Null while no semester has a whole day behind it.
  final DateTime? start;
  final DateTime? end;
  final String? semester;

  List<Comparison> get shown => [
    for (final item in comparisons)
      if (item.hasEnoughDays) item,
  ];

  List<Comparison> get waiting => [
    for (final item in comparisons)
      if (!item.hasEnoughDays) item,
  ];
}
