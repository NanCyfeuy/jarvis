/// What gives points, and the average of the grades, which only gives a badge.
enum AchievementKind {
  tasks('tasks'),
  habitDays('habit_days'),
  habitStreak('habit_streak'),
  workouts('workouts'),
  focusHours('focus_hours'),
  goals('goals'),
  average('average');

  const AchievementKind(this.code);

  final String code;

  static AchievementKind? parse(dynamic code) =>
      values.where((kind) => kind.code == code).firstOrNull;
}

/// What each of a kind is worth, and how many there were this week.
typedef KindPoints = ({
  AchievementKind kind,
  int each,
  int weekCount,
  int weekPoints,
});

class AchievementBadge {
  const AchievementBadge({
    required this.key,
    required this.kind,
    required this.goal,
    required this.progress,
    this.earnedOn,
  });

  final String key;
  final AchievementKind kind;
  final double goal;

  /// How much of [goal] is reached by now.
  final double progress;

  /// Null until the badge is earned. It then stays.
  final DateTime? earnedOn;

  bool get isEarned => earnedOn != null;
}

class Achievements {
  const Achievements({
    required this.points,
    required this.level,
    required this.nextLevelPoints,
    required this.weekPoints,
    required this.byKind,
    required this.badges,
  });

  factory Achievements.fromJson(Map<String, dynamic> json) {
    int count(Map<dynamic, dynamic> from, String key) =>
        (from[key] as num?)?.toInt() ?? 0;
    double number(dynamic value) => (value as num?)?.toDouble() ?? 0;
    Iterable<Map<dynamic, dynamic>> items(String key) =>
        (json[key] as List? ?? const []).whereType<Map<dynamic, dynamic>>();
    return Achievements(
      points: count(json, 'points'),
      level: count(json, 'level'),
      nextLevelPoints: count(json, 'next_level_points'),
      weekPoints: count(json, 'week_points'),
      byKind: [
        for (final item in items('points_by_kind'))
          if (AchievementKind.parse(item['kind']) case final kind?)
            (
              kind: kind,
              each: count(item, 'each'),
              weekCount: count(item, 'week_count'),
              weekPoints: count(item, 'week_points'),
            ),
      ],
      badges: [
        for (final item in items('badges'))
          if (AchievementKind.parse(item['kind']) case final kind?)
            AchievementBadge(
              key: '${item['key']}',
              kind: kind,
              goal: number(item['goal']),
              progress: number(item['progress']),
              earnedOn: DateTime.tryParse('${item['earned_on']}'),
            ),
      ],
    );
  }

  final int points;
  final int level;

  /// The points at which the next level begins.
  final int nextLevelPoints;
  final int weekPoints;
  final List<KindPoints> byKind;
  final List<AchievementBadge> badges;
}
