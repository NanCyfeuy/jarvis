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

/// Grams as kilograms, such as `40` or `37.5`.
String formatKg(int grams) {
  final kg = grams / 1000;
  final text = kg == kg.roundToDouble()
      ? '${kg.round()}'
      : kg.toStringAsFixed(1);
  return text.replaceFirst('.', tr('.', ','));
}

/// Such as `40 kg`, or `+5 kg` for weight on top of the body.
String formatLoad(int grams, ExerciseLoad load) =>
    '${load == ExerciseLoad.added ? '+' : ''}${formatKg(grams)} kg';

/// One set, such as `10` or `10 × 40 kg`. No kg without [load].
String formatSet(
  SetResult set, {
  required ExerciseUnit unit,
  ExerciseLoad load = ExerciseLoad.body,
}) {
  final amount = unit == ExerciseUnit.seconds
      ? '${set.amount} ${tr('sec', 'detik')}'
      : '${set.amount}';
  final grams = set.loadG;
  return load == ExerciseLoad.body || grams == null
      ? amount
      : '$amount × ${formatLoad(grams, load)}';
}

/// All sets of an exercise, such as `3 × 10`, `3 × 10 · 40 kg`,
/// `10, 8, 8 · 40 kg` or `10 × 40 kg, 8 × 35 kg`.
String formatSets(
  List<SetResult> sets, {
  required ExerciseUnit unit,
  required bool perSide,
  ExerciseLoad load = ExerciseLoad.body,
}) {
  final shown = load == ExerciseLoad.body
      ? [for (final set in sets) SetResult(set.amount)]
      : sets;
  final loads = {for (final set in shown) set.loadG};
  if (loads.length > 1) {
    return [
      for (final set in shown) formatSet(set, unit: unit, load: load),
    ].join(', ');
  }
  final amounts = [for (final set in shown) set.amount];
  final isEqual = amounts.toSet().length == 1;
  final text = isEqual
      ? formatDoneSets(
          amounts.length,
          amounts.first,
          unit: unit,
          perSide: perSide,
        )
      : [
          amounts.join(', '),
          if (unit == ExerciseUnit.seconds) tr('sec', 'detik'),
          if (perSide) tr('per side', 'per sisi'),
        ].join(' ');
  final grams = loads.firstOrNull;
  return grams == null ? text : '$text · ${formatLoad(grams, load)}';
}

String formatResult(
  ExerciseResult result, {
  ExerciseLoad load = ExerciseLoad.body,
}) => result.setResults.isEmpty
    ? formatDoneSets(
        result.sets,
        result.amount,
        unit: result.unit,
        perSide: result.perSide,
      )
    : formatSets(
        result.setResults,
        unit: result.unit,
        perSide: result.perSide,
        load: load,
      );

/// The kind of load an entry is shown with: that of its exercise, else, once
/// that was deleted, what its sets tell.
ExerciseLoad loadOfEntry(WorkoutEntry entry, Exercise? exercise) =>
    exercise?.load ??
    (entry.setResults.any((set) => set.loadG != null)
        ? ExerciseLoad.weight
        : ExerciseLoad.body);

String loadName(ExerciseLoad load) => switch (load) {
  ExerciseLoad.body => tr('Body weight', 'Beban tubuh'),
  ExerciseLoad.weight => tr('Weight', 'Beban'),
  ExerciseLoad.added => tr('Added weight', 'Beban tambahan'),
};

/// Such as `45 min`.
String formatDuration(int seconds) {
  final minutes = (seconds / 60).round();
  if (minutes < 1) {
    return tr('under 1 min', 'kurang dari 1 menit');
  }
  final hours = minutes ~/ 60;
  return [
    if (hours > 0) tr('$hours h', '$hours jam'),
    if (minutes % 60 > 0) tr('${minutes % 60} min', '${minutes % 60} menit'),
  ].join(' ');
}

/// How an entry differs from the training before: by the heaviest load, else
/// by the most repetitions. Null when the two cannot be compared.
String? formatChange(WorkoutEntry entry, ExerciseLoad load) {
  final before = entry.previous;
  if (before == null || before.unit != entry.unit) {
    return null;
  }
  (int, int) best(List<SetResult> sets) {
    var top = (0, 0);
    for (final set in sets) {
      final grams = load == ExerciseLoad.body ? 0 : set.loadG ?? 0;
      if (grams > top.$1 || (grams == top.$1 && set.amount > top.$2)) {
        top = (grams, set.amount);
      }
    }
    return top;
  }

  final now = best(entry.setResults);
  final old = best(before.setResults);
  String sign(int value) => value > 0 ? '+' : '−';
  final grams = now.$1 - old.$1;
  if (grams != 0) {
    return '${sign(grams)}${formatKg(grams.abs())} kg';
  }
  final more = now.$2 - old.$2;
  if (more == 0) {
    return tr('same', 'sama');
  }
  final count = more.abs();
  return '${sign(more)}$count ${entry.unit == ExerciseUnit.seconds
      ? tr('sec', 'detik')
      : tr(count == 1 ? 'rep' : 'reps', 'repetisi')}';
}

String formatExerciseCount(int count) =>
    tr(count == 1 ? '1 exercise' : '$count exercises', '$count gerakan');

String formatSetCount(int count) =>
    tr(count == 1 ? '1 set' : '$count sets', '$count set');

/// Such as `6 exercises, 18 sets`.
String formatSessionResult(WorkoutSession session) =>
    '${formatExerciseCount(session.entries.length)}, '
    '${formatSetCount(session.sets)}';
