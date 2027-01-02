import 'dart:convert';

import '../../core/l10n.dart';
import '../../core/models/workout_models.dart';
import 'workout_timer.dart';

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
    bool isDone = false,
  }) {
    this.isDone = isDone;
  }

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

  /// The sets that were marked, counted from 0. Only these are stored.
  final Set<int> doneSets = {};

  /// Seconds of the sets that were held with the timer.
  final Map<int, int> held = {};

  String get key => exerciseId ?? name;

  bool get isDone => doneSets.length >= sets;

  /// Marks or clears all sets.
  set isDone(bool value) {
    if (value) {
      doneSets.addAll([for (var set = 0; set < sets; set++) set]);
      doneSets.removeWhere((set) => set >= sets);
    } else {
      doneSets.clear();
      held.clear();
    }
  }

  /// The first set from [after] that is not marked, else the first of all.
  int? openSet([int after = -1]) {
    final open = [
      for (var set = 0; set < sets; set++)
        if (!doneSets.contains(set)) set,
    ];
    return open.where((set) => set > after).firstOrNull ?? open.firstOrNull;
  }

  /// What is stored as the amount: the shortest set held with the timer, else
  /// the number that was entered.
  int get doneAmount {
    final times = [
      for (final MapEntry(:key, :value) in held.entries)
        if (doneSets.contains(key)) value,
    ]..sort();
    return times.firstOrNull ?? amount;
  }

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
    'done_sets': doneSets.toList()..sort(),
    if (held.isNotEmpty)
      'held': {
        for (final MapEntry(:key, :value) in held.entries) '$key': value,
      },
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
          // A hold starts from its target, which is how long the timer runs.
          amount: isAlike && known.unit == ExerciseUnit.reps
              ? last.amount
              : target.min,
        ),
      );
    }
    return SessionDraft(
      workoutId: workout.id,
      origin: day,
      note: stored?.note ?? '',
      // What is no longer in the workout was done all the same.
      rows: [...rows, ...entries.map(DraftRow.done)],
    )..partsDone.addAll(stored?.partsDone ?? const {});
  }

  final String workoutId;

  /// The day this was started for, which the user can change to [day].
  final DateTime origin;
  DateTime day;
  String note;
  final List<DraftRow> rows;

  /// The rest, hold or move that runs.
  SetTimer? timer;

  /// The warm-up and cool-down that were done, and those that were skipped.
  final Set<WorkoutPart> partsDone = {};
  final Set<WorkoutPart> skipped = {};

  /// Exercises of which all sets are done.
  int get doneCount => rows.where((row) => row.isDone).length;
  int get setCount => rows.fold(0, (sum, row) => sum + row.sets);
  int get doneSetCount =>
      rows.fold(0, (sum, row) => sum + row.doneSets.length);

  DraftRow? rowOf(String? key) =>
      rows.where((row) => row.key == key).firstOrNull;

  /// The set to do after the set [set] of [row]: of the same exercise, else of
  /// the next one with an open set. Without [row] the first of the training.
  ({DraftRow row, int set})? nextOpen([DraftRow? row, int set = -1]) {
    final start = row == null ? 0 : rows.indexOf(row);
    for (var ahead = 0; ahead < rows.length; ahead++) {
      final other = rows[(start + ahead) % rows.length];
      final open = other.openSet(identical(other, row) ? set : -1);
      if (open != null) {
        return (row: other, set: open);
      }
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
    'workout_id': workoutId,
    'origin': dateOnly(origin),
    'day': dateOnly(day),
    'note': note,
    'rows': [for (final row in rows) row.toJson()],
    if (partsDone.isNotEmpty) 'parts_done': _stored(partsDone),
    if (skipped.isNotEmpty) 'skipped': _stored(skipped),
    if (timer != null) 'timer': timer!.toJson(),
  };

  static List<String> _stored(Set<WorkoutPart> parts) => [
    for (final part in WorkoutPart.values)
      if (parts.contains(part)) part.stored,
  ];

  static Iterable<WorkoutPart> _read(Object? parts) => [
    if (parts is List)
      for (final part in parts) ?WorkoutPart.of('$part'),
  ];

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
      // A draft of before the set marks only tells the whole exercise.
      final marked = switch (item['done_sets']) {
        final List<dynamic> sets => sets.whereType<int>(),
        _ => [
          if (item['done'] == true)
            for (var set = 0; set < entry.sets; set++) set,
        ],
      }.where((set) => set >= 0 && set < entry.sets).toList();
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
          ..doneSets.clear()
          ..held.clear();
        _mark(row, marked, item['held']);
      } else if (marked.isNotEmpty) {
        final added = DraftRow.done(entry)..doneSets.clear();
        _mark(added, marked, item['held']);
        rows.add(added);
      }
    }
    return SessionDraft(
      workoutId: base.workoutId,
      origin: base.origin,
      day: DateTime.parse('${json['day']}'),
      note: '${json['note'] ?? ''}',
        rows: rows,
      )
      ..partsDone.addAll(_read(json['parts_done']))
      ..skipped.addAll(_read(json['skipped']))
      ..timer = SetTimer.fromJson(json['timer']);
  }

  static void _mark(DraftRow row, List<int> sets, Object? held) {
    row.doneSets.addAll(sets);
    if (held is Map) {
      for (final MapEntry(:key, :value) in held.entries) {
        final set = int.tryParse('$key');
        if (set != null && value is int) {
          row.held[set] = value;
        }
      }
    }
  }

  /// What the server stores. An exercise that does not exist any more is told
  /// by its name.
  Map<String, dynamic> toRequest(bool Function(String id) exists) => {
    'workout_id': workoutId,
    'day': dateOnly(day),
    if (origin != day) 'moved_from': dateOnly(origin),
    'note': note.trim().isEmpty ? null : note.trim(),
    for (final part in WorkoutPart.values)
      '${part.stored}_done': partsDone.contains(part),
    'entries': [
      for (final row in rows)
        if (row.doneSets.isNotEmpty)
          {
            ...row.toEntry().toJson(),
            'sets': row.doneSets.length,
            'amount': row.doneAmount,
            'exercise_id': switch (row.exerciseId) {
              final id? when exists(id) => id,
              _ => null,
            },
          },
    ],
  };
}
