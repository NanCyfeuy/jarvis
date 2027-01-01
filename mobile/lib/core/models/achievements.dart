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

/// What a goal of the user counts.
enum GoalKind {
  tasks('tasks'),
  habitDays('habit_days'),
  habitStreak('habit_streak'),
  workouts('workouts'),
  focusHours('focus_hours'),
  journalDays('journal_days');

  const GoalKind(this.code);

  final String code;

  bool get ofHabit => this == habitDays || this == habitStreak;
  bool get hasCategory => this == tasks || this == focusHours;

  static GoalKind? parse(dynamic code) =>
      values.where((kind) => kind.code == code).firstOrNull;
}

/// A goal that the user made.
class OwnGoal {
  const OwnGoal({
    required this.id,
    required this.name,
    required this.kind,
    required this.target,
    this.progress = 0,
    this.category,
    this.habitId,
    this.habitName,
    this.isHabitDeleted = false,
    this.startDate,
    this.deadline,
    this.reachedOn,
  });

  final String id;
  final String name;
  final GoalKind kind;
  final int target;
  final int progress;
  final String? category;
  final String? habitId;
  final String? habitName;
  final bool isHabitDeleted;

  /// Null counts from the beginning.
  final DateTime? startDate;
  final DateTime? deadline;

  /// Null until the goal is reached. It then stays.
  final DateTime? reachedOn;

  bool get isReached => reachedOn != null;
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
    this.goals = const <OwnGoal>[],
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
      goals: [
        for (final item in items('goals'))
          if (GoalKind.parse(item['kind']) case final kind?)
            OwnGoal(
              id: '${item['id']}',
              name: '${item['name']}',
              kind: kind,
              target: count(item, 'target'),
              progress: count(item, 'progress'),
              category: item['category'] as String?,
              habitId: item['habit_id'] as String?,
              habitName: item['habit_name'] as String?,
              isHabitDeleted: item['habit_deleted'] == true,
              startDate: DateTime.tryParse('${item['start_date']}'),
              deadline: DateTime.tryParse('${item['deadline']}'),
              reachedOn: DateTime.tryParse('${item['reached_on']}'),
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
  final List<OwnGoal> goals;
}
