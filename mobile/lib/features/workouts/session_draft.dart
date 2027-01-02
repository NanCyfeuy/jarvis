import 'dart:convert';
import 'dart:math' as math;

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
    Map<int, SetResult>? values,
  }) {
    this.values.addAll(values ?? const {});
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
    values: entry.setResults.asMap(),
  );

  /// What stands under the marks, where it differs from [amount] without load.
  /// A set without its own has that of the set before it.
  final Map<int, SetResult> values = {};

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

  /// The numbers of the set [set] as they stand.
  SetResult valueOf(int set) {
    for (var at = set; at >= 0; at--) {
      if (values[at] case final value?) {
        return value;
      }
    }
    return SetResult(amount);
  }

  /// What was done in the set [set]: the time of the timer counts.
  SetResult resultOf(int set) {
    final value = valueOf(set);
    return SetResult(held[set] ?? value.amount, value.loadG);
  }

  /// The same numbers for all sets, as a page without set marks shows them.
  void flatten() {
    if (held.isEmpty && values.isNotEmpty) {
      final loadG = valueOf(0).loadG;
      values
        ..clear()
        ..[0] = SetResult(amount, loadG);
    }
  }

  bool get hasLoad => values.values.any((value) => value.loadG != null);

  /// One number for all sets.
  void setAmount(int value) {
    amount = value;
    held.clear();
    values.updateAll((_, set) => SetResult(value, set.loadG));
  }

  /// One load for all sets.
  void setLoad(int? loadG) {
    final amounts = [for (var set = 0; set < sets; set++) valueOf(set).amount];
    values
      ..clear()
      ..addAll({
        for (final (set, amount) in amounts.indexed)
          set: SetResult(amount, loadG),
      });
  }

  /// Changes the numbers of the set [set], and of those after it with
  /// [andAfter]. A time of the timer stays with its set.
  void setValue(int set, SetResult value, {required bool andAfter}) {
    final all = [for (var at = 0; at < sets; at++) valueOf(at)];
    if (value.amount != resultOf(set).amount) {
      held.remove(set);
    }
    for (var at = set; at < (andAfter ? sets : set + 1); at++) {
      all[at] = value;
    }
    values
      ..clear()
      ..addAll(all.asMap());
  }

  /// Leaves only the marked sets, counted from 0 again.
  void keepDoneSets() {
    final done = doneSets.toList()..sort();
    final kept = [for (final set in done) valueOf(set)];
    final times = {
      for (final (at, set) in done.indexed) at: ?held[set],
    };
    values
      ..clear()
      ..addAll(kept.asMap());
    held
      ..clear()
      ..addAll(times);
    sets = done.length;
    doneSets
      ..clear()
      ..addAll([for (var at = 0; at < sets; at++) at]);
  }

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
    if (values.isNotEmpty)
      'values': {
        for (final MapEntry(:key, :value) in values.entries)
          '$key': value.toJson(),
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
      rows.add(rowFor(known, planned.target, lastResult(known)));
    }
    return SessionDraft(
      workoutId: workout.id,
      origin: day,
      note: stored?.note ?? '',
      // What is no longer in the workout was done all the same.
      rows: [...rows, ...entries.map(DraftRow.done)],
    )..partsDone.addAll(stored?.partsDone ?? const {});
  }

  /// An exercise that has nothing entered yet, filled with what [last] tells,
  /// else with [planned] or its own target.
  static DraftRow rowFor(
    Exercise exercise,
    WorkoutTarget? planned,
    ExerciseResult? last,
  ) {
    final target = planned ?? exercise.target;
    final isAlike = last != null && last.unit == exercise.unit;
    return DraftRow(
      exerciseId: exercise.id,
      name: exercise.name,
      unit: exercise.unit,
      perSide: exercise.perSide,
      sets: isAlike ? last.sets : target.sets,
      // A hold starts from its target, which is how long the timer runs.
      amount: isAlike && exercise.unit == ExerciseUnit.reps
          ? last.amount
          : target.min,
      values: isAlike ? _valuesOf(exercise, last, target) : null,
    );
  }

  /// The sets of the last time, with the load only for an exercise with one.
  static Map<int, SetResult> _valuesOf(
    Exercise exercise,
    ExerciseResult last,
    WorkoutTarget target,
  ) {
    final hasLoad = exercise.load != ExerciseLoad.body;
    final isHold = exercise.unit == ExerciseUnit.seconds;
    // A hold without load has only its target.
    if (isHold && !hasLoad) {
      return const {};
    }
    return {
      for (final (set, value) in last.setResults.indexed)
        set: SetResult(
          isHold ? target.min : value.amount,
          hasLoad ? value.loadG : null,
        ),
    };
  }

  /// What the swap for today took out and put in, by exercise.
  final Set<String> swappedOut = {};
  final Set<String> swappedIn = {};

  /// When the first set was marked or the first timer started, of a training
  /// that is done as it is written down.
  DateTime? startedAt;

  /// Puts [next] in the place of [row]. What was marked of [row] stays.
  void swap(DraftRow row, DraftRow next) {
    final at = rows.indexOf(row);
    if (row.doneSets.isEmpty) {
      rows[at] = next;
      swappedOut.add(row.key);
    } else {
      final left = row.sets - row.doneSets.length;
      if (left > 0) {
        next.sets = left;
        row.keepDoneSets();
      }
      rows.insert(at + 1, next);
    }
    swappedOut.remove(next.key);
    swappedIn.add(next.key);
    if (timer?.row == row.key) {
      timer = null;
    }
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
    if (startedAt != null) 'started_at': startedAt!.toIso8601String(),
    if (swappedOut.isNotEmpty) 'swapped_out': swappedOut.toList(),
    if (swappedIn.isNotEmpty) 'swapped_in': swappedIn.toList(),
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
    List<String> ids(String name) => [
      if (json[name] case final List<dynamic> stored)
        ...stored.whereType<String>(),
    ];
    final swappedOut = ids('swapped_out');
    final swappedIn = ids('swapped_in');
    // The order of the draft, which a swap changed.
    final order = <String>[];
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
      order.add(entry.exerciseId ?? entry.name);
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
          ..held.clear()
          ..values.clear();
        _mark(row, marked, item['held']);
        _fill(row, item['values']);
      } else if (marked.isNotEmpty || swappedIn.contains(entry.exerciseId)) {
        final added = DraftRow.done(entry)
          ..doneSets.clear()
          ..values.clear();
        _mark(added, marked, item['held']);
        _fill(added, item['values']);
        rows.add(added);
      }
    }
    if (swappedOut.isNotEmpty || swappedIn.isNotEmpty) {
      rows.removeWhere(
        (row) => swappedOut.contains(row.key) && !order.contains(row.key),
      );
      int place(DraftRow row) {
        final at = order.indexOf(row.key);
        return at < 0 ? order.length : at;
      }

      rows.sort((a, b) => place(a).compareTo(place(b)));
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
      ..swappedOut.addAll(swappedOut)
      ..swappedIn.addAll(swappedIn)
      ..startedAt = DateTime.tryParse('${json['started_at']}')
      ..timer = SetTimer.fromJson(json['timer']);
  }

  static void _fill(DraftRow row, Object? values) {
    if (values is Map) {
      for (final MapEntry(:key, :value) in values.entries) {
        final set = int.tryParse('$key');
        if (set != null && value is Map) {
          row.values[set] = SetResult.fromJson(value);
        }
      }
    }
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
  Map<String, dynamic> toRequest(
    bool Function(String id) exists, {
    int? durationSeconds,
  }) => {
    'workout_id': workoutId,
    'duration_seconds': ?durationSeconds,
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
            ..._done(row),
            'exercise_id': switch (row.exerciseId) {
              final id? when exists(id) => id,
              _ => null,
            },
          },
    ],
  };

  static Map<String, dynamic> _done(DraftRow row) {
    final results = [
      for (final set in row.doneSets.toList()..sort()) row.resultOf(set),
    ];
    return {
      'sets': results.length,
      'amount': results.map((set) => set.amount).reduce(math.min),
      'set_results': [for (final set in results) set.toJson()],
    };
  }
}
