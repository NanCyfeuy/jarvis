/// The most that a letter can be worth.
const double highestAverage = 4;

double? _number(Object? value) => (value as num?)?.toDouble();

/// A letter with what it is worth, and the lowest score that gives it.
class ScaleLetter {
  const ScaleLetter({
    required this.letter,
    required this.points,
    required this.minScore,
  });

  factory ScaleLetter.fromJson(Map<String, dynamic> json) => ScaleLetter(
    letter: json['letter'] as String,
    points: _number(json['points'])!,
    minScore: _number(json['min_score'])!,
  );

  final String letter;
  final double points;
  final double minScore;

  Map<String, dynamic> toJson() => {
    'letter': letter,
    'points': points,
    'min_score': minScore,
  };
}

/// A part of the grade of a course, such as an exam.
class GradeComponent {
  const GradeComponent({
    required this.name,
    required this.weight,
    required this.score,
  });

  factory GradeComponent.fromJson(Map<String, dynamic> json) => GradeComponent(
    name: json['name'] as String,
    weight: _number(json['weight'])!,
    score: _number(json['score']),
  );

  final String name;

  /// In percent of the whole grade.
  final double weight;

  /// Null while it is unknown.
  final double? score;

  GradeComponent withScore(double? score) =>
      GradeComponent(name: name, weight: weight, score: score);

  Map<String, dynamic> toJson() => {
    'name': name,
    'weight': weight,
    'score': score,
  };
}

enum NeededState { possible, unreachable, safe }

/// What the open parts need, on average, for a letter.
typedef NeededScore = ({String letter, NeededState state, double score});

/// A course with its grade.
class CourseGrade {
  const CourseGrade({
    required this.id,
    required this.semesterId,
    required this.course,
    required this.credits,
    required this.letter,
    required this.points,
    required this.targetLetter,
    required this.components,
    required this.knownAverage,
    required this.needed,
    required this.finalScore,
    required this.finalLetter,
  });

  factory CourseGrade.fromJson(Map<String, dynamic> json) => CourseGrade(
    id: json['id'] as String,
    semesterId: json['semester_id'] as String?,
    course: json['course'] as String,
    credits: json['credits'] as int,
    letter: json['letter'] as String?,
    points: _number(json['points']),
    targetLetter: json['target_letter'] as String?,
    components: [
      for (final item in json['components'] as List)
        GradeComponent.fromJson(item as Map<String, dynamic>),
    ],
    knownAverage: _number(json['known_average']),
    needed: [
      for (final item in (json['needed'] as List).cast<Map<String, dynamic>>())
        (
          letter: item['letter'] as String,
          state: NeededState.values.byName(item['state'] as String),
          score: _number(item['score'])!,
        ),
    ],
    finalScore: _number(json['final_score']),
    finalLetter: json['final_letter'] as String?,
  );

  final String id;
  final String? semesterId;
  final String course;
  final int credits;

  /// Null while the course has no grade yet.
  final String? letter;

  /// What [letter] is worth.
  final double? points;
  final String? targetLetter;
  final List<GradeComponent> components;

  /// The weighted average of the parts that are known.
  final double? knownAverage;

  /// The best letter first. Empty when no part is open.
  final List<NeededScore> needed;

  /// The whole score and its letter once every part is known.
  final double? finalScore;
  final String? finalLetter;

  List<GradeComponent> get openComponents => [
    for (final component in components)
      if (component.score == null) component,
  ];
}

/// A semester with its courses, or an earlier one with only its average.
class GradeTerm {
  const GradeTerm({
    required this.semesterId,
    required this.earlierId,
    required this.name,
    required this.number,
    required this.average,
    required this.credits,
    required this.grades,
  });

  factory GradeTerm.fromJson(Map<String, dynamic> json) => GradeTerm(
    semesterId: json['semester_id'] as String?,
    earlierId: json['earlier_id'] as String?,
    name: json['name'] as String?,
    number: json['number'] as int?,
    average: _number(json['average']),
    credits: json['credits'] as int,
    grades: [
      for (final item in json['grades'] as List)
        CourseGrade.fromJson(item as Map<String, dynamic>),
    ],
  );

  /// Neither id: the courses without a semester.
  final String? semesterId;
  final String? earlierId;
  final String? name;

  /// Of an earlier semester.
  final int? number;

  /// Null while no course has a letter and credits.
  final double? average;

  /// Those that count for [average].
  final int credits;
  final List<CourseGrade> grades;
}

enum GradeTargetState { possible, unreachable, safe, reached, noCredits }

/// The average over all semesters that the user wants.
class GradeTarget {
  const GradeTarget({
    required this.average,
    required this.credits,
    required this.followsOpenCourses,
    required this.state,
    required this.needed,
  });

  factory GradeTarget.fromJson(Map<String, dynamic> json) => GradeTarget(
    average: _number(json['average'])!,
    credits: json['credits'] as int,
    followsOpenCourses: json['follows_open_courses'] as bool,
    state: switch (json['state']) {
      'possible' => GradeTargetState.possible,
      'unreachable' => GradeTargetState.unreachable,
      'safe' => GradeTargetState.safe,
      'reached' => GradeTargetState.reached,
      _ => GradeTargetState.noCredits,
    },
    needed: _number(json['needed']),
  );

  final double average;

  /// The coming credits in which the average is needed.
  final int credits;

  /// Whether [credits] are those of the courses without a letter.
  final bool followsOpenCourses;
  final GradeTargetState state;
  final double? needed;
}

class Grades {
  const Grades({
    required this.average,
    required this.credits,
    required this.hasRepeatedCourses,
    required this.terms,
    required this.scale,
    required this.target,
  });

  factory Grades.fromJson(Map<String, dynamic> json) => Grades(
    average: _number(json['average']),
    credits: json['credits'] as int,
    hasRepeatedCourses: json['has_repeated_courses'] as bool,
    terms: [
      for (final item in json['terms'] as List)
        GradeTerm.fromJson(item as Map<String, dynamic>),
    ],
    scale: [
      for (final item in json['scale'] as List)
        ScaleLetter.fromJson(item as Map<String, dynamic>),
    ],
    target: json['target'] == null
        ? null
        : GradeTarget.fromJson(json['target'] as Map<String, dynamic>),
  );

  /// Weighted by credits. Null while nothing counts.
  final double? average;
  final int credits;

  /// Whether a course is in several semesters. Its best letter counts, once.
  final bool hasRepeatedCourses;

  /// The latest first.
  final List<GradeTerm> terms;

  /// The letters that a course can get, the best first.
  final List<ScaleLetter> scale;
  final GradeTarget? target;

  double pointsOf(String letter) =>
      scale.where((item) => item.letter == letter).firstOrNull?.points ?? 0;
}
