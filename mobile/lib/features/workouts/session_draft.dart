import 'dart:convert';

import '../../core/l10n.dart';
import '../../core/models/workout_models.dart';

/// One exercise while a training is written down.
class DraftRow {
  DraftRow({
    required this.exerciseId,
    required this.name,
    required this.unit,
    required this.perSide,
    required this.sets,
    required this.amount,
    this.note = '',
    this.isDone = false,
  });

  factory DraftRow.done(WorkoutEntry entry) => DraftRow(
    exerciseId: entry.exerciseId,
    name: entry.name,
    unit: entry.unit,
    perSide: entry.perSide,
    sets: entry.sets,
    amount: entry.amount,
    note: entry.note ?? '',
    isDone: true,
  );

  /// Null for an exercise that was deleted.
  final String? exerciseId;
  final String name;
  final ExerciseUnit unit;
  final bool perSide;
  int sets;
  int amount;
  String note;

  /// Only these are stored.
  bool isDone;

  WorkoutEntry toEntry() => WorkoutEntry(
    exerciseId: exerciseId,
    name: name,
    unit: unit,
    perSide: perSide,
    sets: sets,
    amount: amount,
    note: note.trim().isEmpty ? null : note.trim(),
  );

  Map<String, dynamic> toJson() => {
    ...toEntry().toJson(),
    'note': note,
    'done': isDone,
  };
}

/// A training that is being written down, for one workout and one day.
class SessionDraft {
  SessionDraft({
    required this.workoutId,
    required this.origin,
    required this.rows,
    DateTime? day,
    this.note = '',
  }) : day = day ?? origin;

  /// All exercises of [workout], filled with what was done on [day], else with
  /// what [lastResult] tells, else with the target.
  factory SessionDraft.of(
    Workout workout,
    DateTime day, {
    required Exercise? Function(String id) exercise,
    required ExerciseResult? Function(Exercise exercise) lastResult,
    WorkoutSession? stored,
  }) {
    final entries = [...?stored?.entries];
    final rows = <DraftRow>[];
    for (final planned in workout.exercises) {
      final known = exercise(planned.exerciseId);
      if (known == null) {
        continue;
      }
      final index = entries.indexWhere((entry) => entry.exerciseId == known.id);
      if (index >= 0) {
        rows.add(DraftRow.done(entries.removeAt(index)));
        continue;
      }
      final target = planned.target ?? known.target;
      final last = lastResult(known);
      final isAlike = last != null && last.unit == known.unit;
      rows.add(
        DraftRow(
          exerciseId: known.id,
          name: known.name,
          unit: known.unit,
          perSide: known.perSide,
          sets: isAlike ? last.sets : target.sets,
          amount: isAlike ? last.amount : target.min,
        ),
      );
    }
    return SessionDraft(
      workoutId: workout.id,
      origin: day,
      note: stored?.note ?? '',
      // What is no longer in the workout was done all the same.
      rows: [...rows, ...entries.map(DraftRow.done)],
    );
  }

  final String workoutId;

  /// The day this was started for, which the user can change to [day].
  final DateTime origin;
  DateTime day;
  String note;
  final List<DraftRow> rows;

  int get doneCount => rows.where((row) => row.isDone).length;

  Map<String, dynamic> toJson() => {
    'workout_id': workoutId,
    'origin': dateOnly(origin),
    'day': dateOnly(day),
    'note': note,
    'rows': [for (final row in rows) row.toJson()],
  };

  String encode() => jsonEncode(toJson());

  /// Whether [json] was written by [toJson].
  static bool isUsable(Object? json) =>
      json is Map &&
      json['workout_id'] is String &&
      json['rows'] is List &&
      DateTime.tryParse('${json['origin']}') != null &&
      DateTime.tryParse('${json['day']}') != null;

  /// Puts what [json] holds into [base], the untouched one of that day. Rows of exercises that are no longer in the
  /// workout are added when they were done.
  static SessionDraft restore(Map<String, dynamic> json, SessionDraft base) {
    final rows = [...base.rows];
    for (final item in (json['rows'] as List).whereType<Map>()) {
      final entry = WorkoutEntry.fromJson(item.cast());
      final isDone = item['done'] == true;
      final row = rows
          .where(
            (row) => entry.exerciseId == null
                ? row.exerciseId == null && row.name == entry.name
                : row.exerciseId == entry.exerciseId,
          )
          .firstOrNull;
      if (row != null) {
        row
          ..sets = entry.sets
          ..amount = entry.amount
          ..note = '${item['note'] ?? ''}'
          ..isDone = isDone;
      } else if (isDone) {
        rows.add(DraftRow.done(entry));
      }
    }
    return SessionDraft(
      workoutId: base.workoutId,
      origin: base.origin,
      day: DateTime.parse('${json['day']}'),
      note: '${json['note'] ?? ''}',
      rows: rows,
    );
  }

  /// What the server stores. An exercise that does not exist any more is told
  /// by its name.
  Map<String, dynamic> toRequest(bool Function(String id) exists) => {
    'workout_id': workoutId,
    'day': dateOnly(day),
    if (origin != day) 'moved_from': dateOnly(origin),
    'note': note.trim().isEmpty ? null : note.trim(),
    'entries': [
      for (final row in rows)
        if (row.isDone)
          {
            ...row.toEntry().toJson(),
            'exercise_id': switch (row.exerciseId) {
              final id? when exists(id) => id,
              _ => null,
            },
          },
    ],
  };
}
