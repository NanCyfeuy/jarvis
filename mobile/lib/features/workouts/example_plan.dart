import '../../core/l10n.dart';
import '../../core/models/workout_models.dart';
import 'warm_up_lists.dart';

/// An exercise of the example plan, in the language of the app.
typedef ExampleExercise = ({
  String name,
  List<Muscle> muscles,
  ExerciseUnit unit,
  bool perSide,
  WorkoutTarget target,
  String note,
});

/// A workout of the example plan. Its exercises are named by their key.
typedef ExampleWorkout = ({
  String name,
  int weekday,
  Map<String, WorkoutTarget?> exercises,
});

ExampleExercise _exercise(
  String name,
  List<Muscle> muscles,
  WorkoutTarget target,
  String note, {
  ExerciseUnit unit = ExerciseUnit.reps,
  bool perSide = false,
}) => (
  name: name,
  muscles: muscles,
  unit: unit,
  perSide: perSide,
  target: target,
  note: note,
);

WorkoutTarget _three(int min, int max) =>
    WorkoutTarget(sets: 3, min: min, max: max);

/// Common exercises that need no more than a bar, a chair and a wall.
Map<String, ExampleExercise> exampleExercises() => {
  'push_up': _exercise(
    'Push-up',
    [Muscle.chest, Muscle.shoulders, Muscle.arms],
    _three(8, 12),
    tr(
      'Keep the body in one line and lower the chest close to the floor.',
      'Jaga badan tetap lurus dan turunkan dada sampai dekat lantai.',
    ),
  ),
  'pike_push_up': _exercise(
    'Pike push-up',
    [Muscle.shoulders, Muscle.arms],
    _three(6, 10),
    tr(
      'Hips high, then lower the head between the hands.',
      'Angkat pinggul tinggi, lalu turunkan kepala di antara tangan.',
    ),
  ),
  'dip': _exercise(
    tr('Chair dip', 'Dip di kursi'),
    [Muscle.arms, Muscle.chest],
    _three(8, 12),
    tr(
      'Hands on a chair that cannot slide. Keep the back close to it.',
      'Tangan di kursi yang tidak bergeser. Punggung tetap dekat kursi.',
    ),
  ),
  'plank': _exercise(
    'Plank',
    [Muscle.core],
    _three(30, 60),
    tr(
      'Tighten the stomach and do not let the hips sink.',
      'Kencangkan perut dan jangan biarkan pinggul turun.',
    ),
    unit: ExerciseUnit.seconds,
  ),
  'pull_up': _exercise(
    'Pull-up',
    [Muscle.back, Muscle.arms],
    _three(3, 8),
    tr(
      'Start with straight arms and pull until the chin is over the bar.',
      'Mulai dengan lengan lurus, tarik sampai dagu melewati palang.',
    ),
  ),
  'inverted_row': _exercise(
    tr('Inverted row', 'Row terbalik'),
    [Muscle.back, Muscle.arms],
    _three(8, 12),
    tr(
      'Hang under a low bar and pull the chest to it with a straight body.',
      'Bergantung di bawah palang rendah, tarik dada ke palang dengan badan '
          'lurus.',
    ),
  ),
  'superman': _exercise(
    'Superman',
    [Muscle.back],
    _three(10, 15),
    tr(
      'Lie face down, lift arms and legs together and lower them slowly.',
      'Tengkurap, angkat lengan dan kaki bersamaan, lalu turunkan perlahan.',
    ),
  ),
  'dead_hang': _exercise(
    tr('Dead hang', 'Bergantung di palang'),
    [Muscle.back, Muscle.arms],
    _three(20, 40),
    tr(
      'Hang from the bar with straight arms and breathe calmly.',
      'Bergantung dengan lengan lurus dan bernapas tenang.',
    ),
    unit: ExerciseUnit.seconds,
  ),
  'squat': _exercise(
    'Squat',
    [Muscle.legs],
    _three(15, 20),
    tr(
      'Heels stay on the floor and the knees point where the toes point.',
      'Tumit tetap di lantai dan lutut searah dengan jari kaki.',
    ),
  ),
  'lunge': _exercise(
    'Lunge',
    [Muscle.legs],
    _three(10, 12),
    tr(
      'Take a long step and lower the back knee close to the floor.',
      'Langkahkan kaki jauh, turunkan lutut belakang sampai dekat lantai.',
    ),
    perSide: true,
  ),
  'split_squat': _exercise(
    'Bulgarian split squat',
    [Muscle.legs],
    _three(8, 12),
    tr(
      'The back foot rests on a chair and the front leg does the work.',
      'Kaki belakang bertumpu di kursi, kaki depan yang bekerja.',
    ),
    perSide: true,
  ),
  'glute_bridge': _exercise(
    'Glute bridge',
    [Muscle.legs, Muscle.core],
    _three(12, 15),
    tr(
      'Push through the heels and hold for a moment at the top.',
      'Dorong lewat tumit dan tahan sebentar di atas.',
    ),
  ),
  'calf_raise': _exercise(
    tr('Calf raise', 'Angkat tumit'),
    [Muscle.legs],
    _three(15, 20),
    tr(
      'Rise as high as you can and lower the heels slowly.',
      'Naik setinggi mungkin, lalu turunkan tumit perlahan.',
    ),
  ),
  'leg_raise': _exercise(
    tr('Leg raise', 'Angkat kaki'),
    [Muscle.core],
    _three(8, 12),
    tr(
      'Lie on the back and keep the lower back on the floor.',
      'Berbaring telentang dan jaga pinggang tetap menempel di lantai.',
    ),
  ),
  'side_plank': _exercise(
    tr('Side plank', 'Plank samping'),
    [Muscle.core],
    _three(20, 40),
    tr(
      'Elbow under the shoulder, and the body in one line.',
      'Siku di bawah bahu dan badan lurus.',
    ),
    unit: ExerciseUnit.seconds,
    perSide: true,
  ),
};

List<ExampleWorkout> exampleWorkouts() => [
  (
    name: 'Push',
    weekday: DateTime.monday,
    exercises: {'push_up': null, 'pike_push_up': null, 'dip': null, 'plank': null},
  ),
  (
    name: 'Pull',
    weekday: DateTime.tuesday,
    exercises: {
      'pull_up': null,
      'inverted_row': null,
      'superman': null,
      'dead_hang': null,
    },
  ),
  (
    name: tr('Legs', 'Kaki'),
    weekday: DateTime.wednesday,
    exercises: {
      'squat': null,
      'lunge': null,
      'glute_bridge': null,
      'calf_raise': null,
      'leg_raise': null,
    },
  ),
  (
    name: tr('Upper body', 'Badan atas'),
    weekday: DateTime.friday,
    exercises: {
      'push_up': _three(10, 15),
      'inverted_row': _three(10, 12),
      'pike_push_up': null,
      'dip': null,
      'side_plank': null,
    },
  ),
  (
    name: tr('Lower body', 'Badan bawah'),
    weekday: DateTime.saturday,
    exercises: {
      'split_squat': null,
      'squat': _three(12, 15),
      'glute_bridge': null,
      'calf_raise': null,
      'plank': null,
    },
  ),
];

Map<String, dynamic> _partsFor(List<Muscle> muscles) {
  final ready = readyMoves(muscles);
  return {
    'warm_up': [for (final move in ready.warmUp) move.toJson()],
    'cool_down': [for (final move in ready.coolDown) move.toJson()],
  };
}

/// The whole plan as the server takes it.
Map<String, dynamic> examplePlanRequest() {
  final exercises = exampleExercises();
  final keys = exercises.keys.toList();
  return {
    'exercises': [
      for (final exercise in exercises.values)
        {
          'name': exercise.name,
          'muscles': [for (final muscle in exercise.muscles) muscle.stored],
          'unit': exercise.unit.name,
          'per_side': exercise.perSide,
          'target': exercise.target.toJson(),
          'note': exercise.note,
        },
    ],
    'workouts': [
      for (final workout in exampleWorkouts())
        {
          'name': workout.name,
          'weekdays': [workout.weekday],
          'exercises': [
            for (final MapEntry(:key, :value) in workout.exercises.entries)
              {'exercise': keys.indexOf(key), 'target': value?.toJson()},
          ],
          ..._partsFor([
            for (final key in workout.exercises.keys)
              ...exercises[key]!.muscles,
          ]),
        },
    ],
  };
}
