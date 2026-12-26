import '../../core/l10n.dart';
import '../../core/models/workout_models.dart';

String muscleName(Muscle muscle) => switch (muscle) {
  Muscle.chest => tr('Chest', 'Dada'),
  Muscle.back => tr('Back', 'Punggung'),
  Muscle.shoulders => tr('Shoulders', 'Bahu'),
  Muscle.arms => tr('Arms', 'Lengan'),
  Muscle.core => tr('Core', 'Perut'),
  Muscle.legs => tr('Legs', 'Kaki'),
  Muscle.fullBody => tr('Full body', 'Seluruh tubuh'),
};

/// Such as `Reps`, or `Seconds per side`.
String unitName(ExerciseUnit unit, {bool perSide = false}) {
  final name = unit == ExerciseUnit.reps
      ? tr('Reps', 'Repetisi')
      : tr('Seconds', 'Detik');
  return perSide ? '$name ${tr('per side', 'per sisi')}' : name;
}

/// Such as `8–12`, `45–60 sec` or `10 per side`.
String formatAmount(
  int min, {
  int? max,
  required ExerciseUnit unit,
  required bool perSide,
}) => [
  max == null || max == min ? '$min' : '$min–$max',
  if (unit == ExerciseUnit.seconds) tr('sec', 'detik'),
  if (perSide) tr('per side', 'per sisi'),
].join(' ');

/// Such as `3 × 8–12`.
String formatTarget(
  WorkoutTarget target, {
  required ExerciseUnit unit,
  required bool perSide,
}) =>
    '${target.sets} × '
    '${formatAmount(target.min, max: target.max, unit: unit, perSide: perSide)}';

/// Such as `3 × 10`.
String formatDoneSets(
  int sets,
  int amount, {
  required ExerciseUnit unit,
  required bool perSide,
}) => '$sets × ${formatAmount(amount, unit: unit, perSide: perSide)}';

String formatResult(ExerciseResult result) => formatDoneSets(
  result.sets,
  result.amount,
  unit: result.unit,
  perSide: result.perSide,
);

String formatExerciseCount(int count) =>
    tr(count == 1 ? '1 exercise' : '$count exercises', '$count gerakan');

String formatSetCount(int count) =>
    tr(count == 1 ? '1 set' : '$count sets', '$count set');

/// Such as `6 exercises, 18 sets`.
String formatSessionResult(WorkoutSession session) =>
    '${formatExerciseCount(session.entries.length)}, '
    '${formatSetCount(session.sets)}';
