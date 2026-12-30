/// How long a session and the breaks last, in minutes.
class FocusLengths {
  const FocusLengths({
    this.focus = 25,
    this.shortBreak = 5,
    this.longBreak = 15,
  });

  factory FocusLengths.fromJson(Map<String, dynamic> json) => FocusLengths(
    focus: json['focus_minutes'] as int,
    shortBreak: json['break_minutes'] as int,
    longBreak: json['long_break_minutes'] as int,
  );

  final int focus;
  final int shortBreak;

  /// The one after the last session of a row.
  final int longBreak;

  Map<String, dynamic> toJson() => {
    'focus_minutes': focus,
    'break_minutes': shortBreak,
    'long_break_minutes': longBreak,
  };
}

/// Time to focus, or the break after it.
class FocusSession {
  const FocusSession({
    required this.id,
    required this.isBreak,
    required this.round,
    required this.plannedMinutes,
    required this.minutes,
    required this.endsAt,
    this.taskId,
    this.title,
    this.course,
    this.pausedAt,
  });

  factory FocusSession.fromJson(Map<String, dynamic> json) => FocusSession(
    id: json['id'] as String,
    isBreak: json['kind'] == 'break',
    taskId: json['task_id'] as String?,
    title: json['title'] as String?,
    course: json['course'] as String?,
    round: json['round'] as int,
    plannedMinutes: json['planned_minutes'] as int,
    minutes: json['minutes'] as int,
    endsAt: DateTime.parse(json['ends_at'] as String),
    pausedAt: json['paused_at'] == null
        ? null
        : DateTime.parse(json['paused_at'] as String),
  );

  final String id;
  final bool isBreak;
  final String? taskId;

  /// Name of the task.
  final String? title;
  final String? course;

  /// Place in the row, from 1.
  final int round;
  final int plannedMinutes;

  /// What counts once it is over. Less than planned when it was stopped early.
  final int minutes;
  final DateTime endsAt;
  final DateTime? pausedAt;

  bool get isPaused => pausedAt != null;
}

/// What comes after a session.
class FocusStep {
  const FocusStep({
    required this.isBreak,
    required this.round,
    required this.minutes,
  });

  factory FocusStep.fromJson(Map<String, dynamic> json) => FocusStep(
    isBreak: json['kind'] == 'break',
    round: json['round'] as int,
    minutes: json['minutes'] as int,
  );

  final bool isBreak;

  /// For a break, that of the session before it.
  final int round;
  final int minutes;
}

class FocusState {
  const FocusState({
    required this.now,
    required this.lengths,
    required this.rounds,
    required this.session,
    required this.next,
  });

  factory FocusState.fromJson(Map<String, dynamic> json) => FocusState(
    now: DateTime.parse(json['now'] as String),
    lengths: FocusLengths.fromJson(json['lengths'] as Map<String, dynamic>),
    rounds: json['rounds'] as int,
    session: json['session'] == null
        ? null
        : FocusSession.fromJson(json['session'] as Map<String, dynamic>),
    next: FocusStep.fromJson(json['next'] as Map<String, dynamic>),
  );

  /// The clock of the server.
  final DateTime now;
  final FocusLengths lengths;

  /// Sessions in a row before the long break.
  final int rounds;

  /// The open one, or the last one of a row that still goes on.
  final FocusSession? session;
  final FocusStep next;
}

enum FocusPeriod { week, month, semester }

typedef FocusBucket = ({DateTime start, DateTime end, int minutes});
typedef CourseTime = ({String? course, int minutes});
typedef DoneSession = ({String id, DateTime start, int minutes});
typedef FocusWork = ({
  DateTime day,
  String? title,
  String? course,
  List<DoneSession> sessions,
  int minutes,
});

/// The study time of a period.
class FocusStats {
  const FocusStats({
    required this.period,
    required this.hasStart,
    required this.semester,
    required this.minutes,
    required this.buckets,
    required this.courses,
    required this.recent,
  });

  factory FocusStats.fromJson(Map<String, dynamic> json) {
    List<T> list<T>(String key, T Function(Map<String, dynamic> json) read) => [
      for (final item in json[key] as List) read(item as Map<String, dynamic>),
    ];
    DateTime day(Object? value) => DateTime.parse(value as String);
    return FocusStats(
      period: FocusPeriod.values.byName(json['period'] as String),
      hasStart: json['start'] != null,
      semester: json['semester'] as String?,
      minutes: json['minutes'] as int,
      buckets: list(
        'buckets',
        (item) => (
          start: day(item['start']),
          end: day(item['end']),
          minutes: item['minutes'] as int,
        ),
      ),
      courses: list(
        'courses',
        (item) => (
          course: item['course'] as String?,
          minutes: item['minutes'] as int,
        ),
      ),
      recent: list(
        'recent',
        (item) => (
          day: day(item['day']),
          title: item['title'] as String?,
          course: item['course'] as String?,
          sessions: [
            for (final session
                in (item['sessions'] as List).cast<Map<String, dynamic>>())
              (
                id: session['id'] as String,
                start: DateTime.parse(session['started_at'] as String),
                minutes: session['minutes'] as int,
              ),
          ],
          minutes: item['minutes'] as int,
        ),
      ),
    );
  }

  final FocusPeriod period;

  /// False for the semester when none has started.
  final bool hasStart;

  /// Name of the semester.
  final String? semester;
  final int minutes;

  /// Days of a week, parts of a month, or months of a semester.
  final List<FocusBucket> buckets;

  /// The longest first.
  final List<CourseTime> courses;

  /// The latest first.
  final List<FocusWork> recent;
}
