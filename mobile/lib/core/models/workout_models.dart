import '../l10n.dart';

enum ExerciseUnit { reps, seconds }

/// Parts of the body an exercise trains, by the name that is stored.
enum Muscle {
  chest('chest'),
  back('back'),
  shoulders('shoulders'),
  arms('arms'),
  core('core'),
  legs('legs'),
  fullBody('full_body');

  const Muscle(this.stored);

  final String stored;
}

int _int(Object? value, [int fallback = 0]) =>
    value is num ? value.toInt() : fallback;

String? _text(Object? value) {
  final text = value?.toString().trim() ?? '';
  return text.isEmpty ? null : text;
}

ExerciseUnit _unit(Object? value) =>
    value == 'seconds' ? ExerciseUnit.seconds : ExerciseUnit.reps;

DateTime _day(Object? value) => DateTime.tryParse('$value') ?? DateTime(2000);

List<T> _list<T>(Object? value, T Function(Map<String, dynamic>) read) => [
  if (value is List)
    for (final item in value.whereType<Map>()) read(item.cast()),
];

/// Such as 3 sets of 8 to 12.
class WorkoutTarget {
  const WorkoutTarget({required this.sets, required this.min, this.max});

  static const WorkoutTarget usual = WorkoutTarget(sets: 3, min: 8, max: 12);

  static WorkoutTarget? fromJson(Object? json) => json is Map
      ? WorkoutTarget(
          sets: _int(json['sets'], 1),
          min: _int(json['min'], 1),
          max: json['max'] is num ? _int(json['max']) : null,
        )
      : null;

  final int sets;

  /// Repetitions or seconds.
  final int min;
  final int? max;

  Map<String, dynamic> toJson() => {'sets': sets, 'min': min, 'max': max};
}

/// What was done of an exercise on a day.
class ExerciseResult {
  const ExerciseResult({
    required this.day,
    required this.workoutName,
    required this.unit,
    required this.perSide,
    required this.sets,
    required this.amount,
    this.note,
  });

  factory ExerciseResult.fromJson(Map<String, dynamic> json) => ExerciseResult(
    day: _day(json['day']),
    workoutName: '${json['workout_name'] ?? ''}',
    unit: _unit(json['unit']),
    perSide: json['per_side'] == true,
    sets: _int(json['sets'], 1),
    amount: _int(json['amount'], 1),
    note: _text(json['note']),
  );

  final DateTime day;
  final String workoutName;
  final ExerciseUnit unit;
  final bool perSide;
  final int sets;
  final int amount;
  final String? note;
}

class Exercise {
  const Exercise({
    required this.id,
    required this.name,
    required this.muscles,
    required this.unit,
    required this.perSide,
    required this.target,
    this.note,
    this.restSeconds,
    this.lastResult,
  });

  factory Exercise.fromJson(Map<String, dynamic> json) => Exercise(
    id: '${json['id'] ?? ''}',
    name: '${json['name'] ?? ''}',
    muscles: [
      if (json['muscles'] case final List<dynamic> stored)
        for (final muscle in Muscle.values)
          if (stored.contains(muscle.stored)) muscle,
    ],
    unit: _unit(json['unit']),
    perSide: json['per_side'] == true,
    target: WorkoutTarget.fromJson(json['target']) ?? WorkoutTarget.usual,
    note: _text(json['note']),
    restSeconds: json['rest_seconds'] is num
        ? _int(json['rest_seconds'])
        : null,
    lastResult: json['last_result'] is Map
        ? ExerciseResult.fromJson((json['last_result'] as Map).cast())
        : null,
  );

  final String id;
  final String name;
  final List<Muscle> muscles;
  final ExerciseUnit unit;

  /// Whether the amount is meant for each leg or arm.
  final bool perSide;
  final WorkoutTarget target;

  /// How to do it.
  final String? note;

  /// Seconds of rest after a set, 0 for none. Null for the usual rest.
  final int? restSeconds;
  final ExerciseResult? lastResult;
}

/// An exercise in a workout, with a target of its own or null.
typedef PlannedExercise = ({String exerciseId, WorkoutTarget? target});

/// The timed moves before and after the exercises of a training.
enum WorkoutPart {
  warmUp('warm_up'),
  coolDown('cool_down');

  const WorkoutPart(this.stored);

  final String stored;

  static WorkoutPart? of(String stored) =>
      values.where((part) => part.stored == stored).firstOrNull;

  String get label => switch (this) {
    warmUp => tr('Warm-up', 'Pemanasan'),
    coolDown => tr('Cool-down', 'Pendinginan'),
  };
}

/// One move of a warm-up or cool-down.
class WorkoutMove {
  const WorkoutMove({
    required this.name,
    required this.seconds,
    this.perSide = false,
    this.note,
  });

  factory WorkoutMove.fromJson(Map<String, dynamic> json) => WorkoutMove(
    name: '${json['name'] ?? ''}',
    seconds: _int(json['seconds'], 30),
    perSide: json['per_side'] == true,
    note: _text(json['note']),
  );

  static const most = 12;

  final String name;

  /// For each side when [perSide].
  final int seconds;
  final bool perSide;
  final String? note;

  Map<String, dynamic> toJson() => {
    'name': name,
    'seconds': seconds,
    'per_side': perSide,
    'note': note,
  };
}

/// A kind of training day.
class Workout {
  const Workout({
    required this.id,
    required this.name,
    required this.weekdays,
    required this.remindTime,
    required this.exercises,
    this.warmUp = const [],
    this.coolDown = const [],
  });

  factory Workout.fromJson(Map<String, dynamic> json) => Workout(
    id: '${json['id'] ?? ''}',
    name: '${json['name'] ?? ''}',
    weekdays: [
      if (json['weekdays'] case final List<dynamic> days)
        ...days.whereType<int>(),
    ],
    remindTime: json['remind_time']?.toString(),
    exercises: _list(
      json['exercises'],
      (item) => (
        exerciseId: '${item['exercise_id']}',
        target: WorkoutTarget.fromJson(item['target']),
      ),
    ),
    warmUp: _list(json['warm_up'], WorkoutMove.fromJson),
    coolDown: _list(json['cool_down'], WorkoutMove.fromJson),
  );

  final String id;
  final String name;

  /// Days on which it is planned, from [DateTime.monday] to
  /// [DateTime.sunday]. Empty for one without a fixed day.
  final List<int> weekdays;

  /// Local time `HH:MM` of its reminder.
  final String? remindTime;
  final List<PlannedExercise> exercises;
  final List<WorkoutMove> warmUp;
  final List<WorkoutMove> coolDown;

  List<WorkoutMove> movesOf(WorkoutPart part) =>
      part == WorkoutPart.warmUp ? warmUp : coolDown;

  bool isPlannedOn(DateTime day) => weekdays.contains(day.weekday);
}

/// One exercise of a [WorkoutSession].
class WorkoutEntry {
  const WorkoutEntry({
    required this.exerciseId,
    required this.name,
    required this.unit,
    required this.perSide,
    required this.sets,
    required this.amount,
    this.note,
  });

  factory WorkoutEntry.fromJson(Map<String, dynamic> json) => WorkoutEntry(
    exerciseId: json['exercise_id']?.toString(),
    name: '${json['name'] ?? ''}',
    unit: _unit(json['unit']),
    perSide: json['per_side'] == true,
    sets: _int(json['sets'], 1),
    amount: _int(json['amount'], 1),
    note: _text(json['note']),
  );

  /// Null once the exercise was deleted.
  final String? exerciseId;
  final String name;
  final ExerciseUnit unit;
  final bool perSide;
  final int sets;
  final int amount;
  final String? note;

  Map<String, dynamic> toJson() => {
    'exercise_id': exerciseId,
    'name': name,
    'unit': unit.name,
    'per_side': perSide,
    'sets': sets,
    'amount': amount,
    'note': note,
  };
}

/// A workout that was done on a day.
class WorkoutSession {
  const WorkoutSession({
    required this.id,
    required this.workoutId,
    required this.workoutName,
    required this.day,
    required this.note,
    required this.entries,
    this.partsDone = const {},
  });

  factory WorkoutSession.fromJson(Map<String, dynamic> json) => WorkoutSession(
    id: '${json['id'] ?? ''}',
    workoutId: json['workout_id']?.toString(),
    workoutName: '${json['workout_name'] ?? ''}',
    day: dayOf(_day(json['day'])),
    note: _text(json['note']),
    entries: _list(json['entries'], WorkoutEntry.fromJson),
    partsDone: {
      for (final part in WorkoutPart.values)
        if (json['${part.stored}_done'] == true) part,
    },
  );

  final String id;

  /// Null once the workout was deleted.
  final String? workoutId;
  final String workoutName;
  final DateTime day;
  final String? note;
  final List<WorkoutEntry> entries;

  /// The warm-up and cool-down that were done.
  final Set<WorkoutPart> partsDone;

  int get sets => entries.fold(0, (sum, entry) => sum + entry.sets);
}
