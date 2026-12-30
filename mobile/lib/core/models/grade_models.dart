/// Letters that a course can get, the best first.
const List<String> gradeLetters = ['A', 'B+', 'B', 'C+', 'C', 'D', 'E'];

const double highestAverage = 4;

double? _number(Object? value) => (value as num?)?.toDouble();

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
    required this.terms,
    required this.limits,
    required this.target,
  });

  factory Grades.fromJson(Map<String, dynamic> json) => Grades(
    average: _number(json['average']),
    credits: json['credits'] as int,
    terms: [
      for (final item in json['terms'] as List)
        GradeTerm.fromJson(item as Map<String, dynamic>),
    ],
    limits: {
      for (final MapEntry(:key, :value) in (json['limits'] as Map).entries)
        key as String: _number(value)!,
    },
    target: json['target'] == null
        ? null
        : GradeTarget.fromJson(json['target'] as Map<String, dynamic>),
  );

  /// Weighted by credits. Null while nothing counts.
  final double? average;
  final int credits;

  /// The latest first.
  final List<GradeTerm> terms;

  /// The lowest score of each letter but the last.
  final Map<String, double> limits;
  final GradeTarget? target;
}
