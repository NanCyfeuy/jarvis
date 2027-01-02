import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/l10n.dart';
import '../../core/models/workout_models.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';
import '../../core/notifications/focus_status.dart';
import '../../core/notifications/reminder_notification_service.dart';
import '../../core/notifications/routine_alerts.dart';
import '../../core/storage/token_storage.dart';
import 'session_draft.dart';
import 'training_runner.dart';

class WorkoutsController extends ChangeNotifier {
  WorkoutsController({
    required JarvisApiClient apiClient,
    required ReminderNotificationScheduler notificationScheduler,
    DateTime Function()? clock,
  }) : _apiClient = apiClient,
       _notificationScheduler = notificationScheduler,
       _clock = clock ?? DateTime.now;

  static const _workoutsPath = '/api/v1/workouts';
  static const _exercisesPath = '/api/v1/exercises';
  static const _sessionsPath = '/api/v1/workout-sessions';
  static const _sessionsPerPage = 100;

  final JarvisApiClient _apiClient;
  final ReminderNotificationScheduler _notificationScheduler;
  final DateTime Function() _clock;

  List<Workout> _workouts = const <Workout>[];
  List<Exercise> _exercises = const <Exercise>[];
  List<WorkoutSession> _sessions = const <WorkoutSession>[];
  int _sessionLimit = _sessionsPerPage;
  int _sessionCount = 0;
  String _timezone = 'UTC';
  bool _hasLoaded = false;
  bool _isKnown = false;
  bool _isLoading = false;
  bool _isSaving = false;
  String? _errorMessage;
  String? _writeError;
  // An answer to an earlier request must not undo a later change.
  int _changes = 0;
  int _latestLoad = 0;
  bool _disposed = false;

  /// Trainings that were not saved yet. Null until they are read.
  Map<String, Map<String, dynamic>>? _drafts;
  Future<void>? _draftWork;
  bool _draftsChanged = false;

  List<Workout> get workouts => _workouts;

  /// By name.
  List<Exercise> get exercises => _exercises;

  /// The newest ones, starting with the last day.
  List<WorkoutSession> get sessions => _sessions;
  bool get hasOlderSessions => _sessions.length < _sessionCount;
  bool get hasLoaded => _hasLoaded;

  /// Whether the server sent the workouts once.
  bool get isKnown => _isKnown;
  bool get isLoading => _isLoading;
  bool get isSaving => _isSaving;

  /// Why the last load failed.
  String? get errorMessage => _errorMessage;

  /// Why the last change was not stored.
  String? get writeError => _writeError;
  DateTime get today => dayOf(_clock());

  /// Where the choices of this phone are kept.
  TokenStorage get storage => _apiClient.storage;

  /// Runs the timer of a training.
  TrainingRunner get runner => _runner ??= TrainingRunner(this);
  TrainingRunner? _runner;

  SessionDraft freshDraft(Workout workout, DateTime day) => SessionDraft.of(
    workoutById(workout.id) ?? workout,
    day,
    exercise: exerciseById,
    lastResult: (exercise) => lastResult(exercise, day),
    stored: sessionOf(workout.id, day),
  );

  /// The draft of [workout] on [day]: the one whose timer runs, the one that
  /// was kept, or a fresh one.
  SessionDraft openDraft(Workout workout, DateTime day) {
    final live = _runner?.draft;
    if (live != null && live.workoutId == workout.id && live.origin == day) {
      return live;
    }
    final fresh = freshDraft(workout, day);
    final kept = draftOf(workout.id, day);
    return kept == null ? fresh : SessionDraft.restore(kept, fresh);
  }

  /// The kept trainings that have a timer.
  List<({Workout workout, DateTime origin})> get timedDrafts => [
    for (final draft in [...?_drafts?.values])
      if (draft['timer'] != null)
        if (workoutById('${draft['workout_id']}') case final workout?)
          (workout: workout, origin: DateTime.parse('${draft['origin']}')),
  ];

  /// By which a training is timed.
  DateTime now() => _clock();

  /// The quiet notification of a running rest. Null takes it away.
  Future<void> showRest(FocusStatus? status) =>
      _notificationScheduler.setRestStatus(status);

  /// The alarm at the end of a rest while the app is not in front.
  Future<void> setRestAlert(
    ({String workoutId, DateTime endsAt, String body})? rest, {
    String? title,
  }) => _notificationScheduler.setRestAlerts(
    planRestAlerts(rest, _clock(), title: title),
  );

  bool get remindersAreBlocked =>
      _notificationScheduler.permissionStatus ==
          ReminderNotificationPermissionStatus.denied &&
      _workouts.any(
        (workout) => workout.remindTime != null && workout.weekdays.isNotEmpty,
      );

  Workout? workoutById(String? id) =>
      _workouts.where((workout) => workout.id == id).firstOrNull;

  Exercise? exerciseById(String? id) =>
      _exercises.where((exercise) => exercise.id == id).firstOrNull;

  List<Workout> plannedOn(DateTime day) => _workouts
      .where((workout) => workout.isPlannedOn(day))
      .toList(growable: false);

  List<WorkoutSession> sessionsOn(DateTime day) =>
      _sessions.where((session) => session.day == day).toList(growable: false);

  WorkoutSession? sessionOf(String workoutId, DateTime day) => _sessions
      .where((session) => session.workoutId == workoutId && session.day == day)
      .firstOrNull;

  /// Planned for today and not done yet.
  List<Workout> get openToday => plannedOn(
    today,
  ).where((workout) => sessionOf(workout.id, today) == null).toList();

  /// The first planned workout after today.
  ({Workout workout, DateTime day})? get next {
    for (var ahead = 1; ahead <= 7; ahead++) {
      final day = DateTime(today.year, today.month, today.day + ahead);
      if (plannedOn(day).firstOrNull case final workout?) {
        return (workout: workout, day: day);
      }
    }
    return null;
  }

  /// What was done of [exercise] the last time before [day].
  ExerciseResult? lastResult(Exercise exercise, DateTime day) {
    for (final session in _sessions) {
      if (!session.day.isBefore(day)) {
        continue;
      }
      for (final entry in session.entries) {
        if (entry.exerciseId == exercise.id) {
          return ExerciseResult(
            day: session.day,
            workoutName: session.workoutName,
            unit: entry.unit,
            perSide: entry.perSide,
            sets: entry.sets,
            amount: entry.amount,
            note: entry.note,
            setResults: entry.setResults,
          );
        }
      }
    }
    // It can be older than the sessions that were loaded.
    final last = exercise.lastResult;
    return last != null && last.day.isBefore(day) ? last : null;
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _runner?.dispose();
    _disposed = true;
    super.dispose();
  }

  Future<void> load() async {
    final loadNumber = ++_latestLoad;
    final changes = _changes;
    _isLoading = true;
    _notify();
    try {
      await _readDrafts();
      final [workouts, exercises, sessions] = await Future.wait([
        _apiClient.getJson(_workoutsPath),
        _apiClient.getJson(_exercisesPath),
        _apiClient.getJson(
          _sessionsPath,
          queryParameters: {'limit': '$_sessionLimit'},
        ),
      ]);
      if (loadNumber != _latestLoad || changes != _changes || _disposed) {
        return;
      }
      _workouts = _items(workouts, Workout.fromJson);
      _exercises = _items(exercises, Exercise.fromJson);
      _sessions = _items(sessions, WorkoutSession.fromJson);
      final total = (sessions as Map)['total'];
      _sessionCount = total is int ? total : _sessions.length;
      _timezone = '${(workouts as Map)['timezone'] ?? _timezone}';
      _errorMessage = null;
      _isKnown = true;
      await _setAlerts();
    } catch (error) {
      if (loadNumber == _latestLoad) {
        _errorMessage = _messageOf(error);
      }
    } finally {
      if (loadNumber == _latestLoad) {
        _isLoading = false;
        _hasLoaded = true;
      }
      _notify();
    }
  }

  static List<T> _items<T>(
    Object? decoded,
    T Function(Map<String, dynamic>) read,
  ) {
    final items = decoded is Map ? decoded['items'] : null;
    if (items is! List) {
      throw const FormatException('Unexpected workouts response');
    }
    return [for (final item in items.whereType<Map>()) read(item.cast())];
  }

  static String _messageOf(Object error) =>
      error is ApiException ? error.message : error.toString();

  Future<void> loadOlderSessions() {
    _sessionLimit += _sessionsPerPage;
    return load();
  }

  Future<void> _setAlerts() async {
    final epoch = _notificationScheduler.lifecycleEpoch;
    await _notificationScheduler.initialize();
    if (_disposed || _notificationScheduler.lifecycleEpoch != epoch) {
      return;
    }
    await _notificationScheduler.setWorkoutAlerts(
      planWorkoutAlerts(
        _workouts,
        {for (final session in _sessions) session.day},
        _timezone,
        _clock(),
      ),
    );
  }

  /// Lets the user allow notifications, then sets the reminders.
  Future<void> allowReminders() async {
    if (await _notificationScheduler.requestPermissionOrOpenSettings()) {
      await _setAlerts();
    }
    _notify();
  }

  /// Everything that was done of an exercise, newest first.
  Future<List<ExerciseResult>> fetchResults(String exerciseId) async => _items(
    await _apiClient.getJson('$_exercisesPath/$exerciseId/results'),
    ExerciseResult.fromJson,
  );

  /// Stores a new workout, or the changes of the one with [id]. False with
  /// [writeError] when that failed, as for every change below.
  Future<bool> saveWorkout(Map<String, dynamic> fields, {String? id}) async =>
      await _write(
        () => id == null
            ? _apiClient.postJson(_workoutsPath, body: fields)
            : _apiClient.patchJson('$_workoutsPath/$id', body: fields),
      ) !=
      null;

  Future<bool> removeWorkout(String id) async {
    final isRemoved = await _write(
      () => _apiClient.delete('$_workoutsPath/$id'),
    );
    if (isRemoved == null) {
      return false;
    }
    _drafts?.removeWhere((_, draft) => draft['workout_id'] == id);
    await _writeDrafts();
    return true;
  }

  Future<bool> addPlan(Map<String, dynamic> plan) async =>
      await _write(
        () => _apiClient.postJson('$_workoutsPath/plan', body: plan),
      ) !=
      null;

  /// Puts the workout at [from] in the place [to] of the others.
  Future<bool> moveWorkout(int from, int to) async {
    final moved = [..._workouts];
    moved.insert(to, moved.removeAt(from));
    _workouts = moved;
    _changes++;
    _notify();
    final isStored =
        await _write(
          () => _apiClient.putJson(
            '$_workoutsPath/order',
            body: {
              'ids': [for (final workout in moved) workout.id],
            },
          ),
        ) !=
        null;
    if (!isStored) {
      await load();
    }
    return isStored;
  }

  /// The stored exercise, or null.
  Future<Exercise?> saveExercise(
    Map<String, dynamic> fields, {
    String? id,
  }) async {
    final stored = await _write(
      () => id == null
          ? _apiClient.postJson(_exercisesPath, body: fields)
          : _apiClient.patchJson('$_exercisesPath/$id', body: fields),
    );
    return stored is Map ? Exercise.fromJson(stored.cast()) : null;
  }

  Future<bool> removeExercise(String id) async =>
      await _write(
        () => _apiClient.delete('$_exercisesPath/$id'),
      ) !=
      null;

  /// False when it was not stored. [saved] gets the stored training, if the
  /// server told it.
  Future<bool> saveSession(
    SessionDraft draft, {
    void Function(WorkoutSession session)? saved,
  }) async {
    final answer = await _write(
      () => _apiClient.putJson(
        _sessionsPath,
        body: draft.toRequest(
          (id) => exerciseById(id) != null,
          durationSeconds: _durationOf(draft),
        ),
      ),
    );
    if (answer == null) {
      return false;
    }
    await dropDraft(draft.workoutId, draft.origin);
    if (answer is Map && answer['id'] != null && answer['entries'] is List) {
      saved?.call(WorkoutSession.fromJson(answer.cast()));
    }
    return true;
  }

  /// A training that took longer was not written down as it was done.
  static const _longest = Duration(hours: 6);

  int? _durationOf(SessionDraft draft) {
    final start = draft.startedAt;
    if (start == null || dayOf(start) != draft.day) {
      return null;
    }
    final took = now().difference(start);
    return took.isNegative || took > _longest ? null : took.inSeconds;
  }

  Future<bool> removeSession(String id) async =>
      await _write(
        () => _apiClient.delete('$_sessionsPath/$id'),
      ) !=
      null;

  /// The answer to [request], or null with [writeError].
  Future<Object?> _write(Future<Object?> Function() request) async {
    if (_isSaving) {
      return null;
    }
    _isSaving = true;
    _writeError = null;
    _notify();
    try {
      final answer = await request();
      _changes++;
      await load();
      return answer ?? true;
    } catch (error) {
      _writeError = _messageOf(error);
      return null;
    } finally {
      _isSaving = false;
      _notify();
    }
  }

  static String _draftKey(String workoutId, DateTime origin) =>
      '$workoutId ${dateOnly(origin)}';

  /// What was entered and not saved for a workout that was started for the day
  /// [origin].
  Map<String, dynamic>? draftOf(String workoutId, DateTime origin) =>
      _drafts?[_draftKey(workoutId, origin)];

  /// Everything that was not saved.
  List<({Workout workout, DateTime origin})> get unfinished => [
    for (final value in [...?_drafts?.values])
      if (workoutById('${value['workout_id']}') case final workout?)
        (workout: workout, origin: DateTime.parse('${value['origin']}')),
  ];

  Future<void> _readDrafts() async {
    if (_drafts != null) {
      return;
    }
    final drafts = <String, Map<String, dynamic>>{};
    try {
      final stored = jsonDecode(
        await _apiClient.storage.readWorkoutDrafts() ?? '{}',
      );
      if (stored is Map) {
        for (final MapEntry(:key, :value) in stored.entries) {
          if (SessionDraft.isUsable(value)) {
            drafts['$key'] = (value as Map).cast();
          }
        }
      }
    } catch (_) {
      // Unreadable drafts are left out.
    }
    _drafts ??= drafts;
  }

  /// Keeps [draft] on this device, also when the app is closed.
  Future<void> keepDraft(SessionDraft draft) {
    final drafts = _drafts ??= {};
    final key = _draftKey(draft.workoutId, draft.origin);
    final isNew = !drafts.containsKey(key);
    drafts[key] = draft.toJson();
    if (isNew) {
      _notify();
    }
    return _writeDrafts();
  }

  Future<void> dropDraft(String workoutId, DateTime origin) async {
    _runner?.release(workoutId, origin);
    if (_drafts?.remove(_draftKey(workoutId, origin)) != null) {
      _notify();
      await _writeDrafts();
    }
  }

  /// One write at a time; the last one holds the newest state.
  Future<void> _writeDrafts() {
    _draftsChanged = true;
    return _draftWork ??= () async {
      try {
        while (_draftsChanged) {
          _draftsChanged = false;
          final drafts = _drafts;
          await _apiClient.storage.writeWorkoutDrafts(
            drafts == null || drafts.isEmpty ? null : jsonEncode(drafts),
          );
        }
      } catch (_) {
        // The entries on the screen stay as they are.
      } finally {
        _draftWork = null;
      }
    }();
  }
}
