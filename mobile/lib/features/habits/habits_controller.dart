import 'package:flutter/foundation.dart';

import '../../core/l10n.dart';
import '../../core/models/habit_item.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';
import '../../core/notifications/reminder_notification_service.dart';
import '../../core/notifications/routine_alerts.dart';

/// Parts of the page.
enum HabitsTab { habits, workouts }

class HabitsController extends ChangeNotifier {
  HabitsController({
    required JarvisApiClient apiClient,
    required ReminderNotificationScheduler notificationScheduler,
    DateTime Function()? clock,
  }) : _apiClient = apiClient,
       _notificationScheduler = notificationScheduler,
       _clock = clock ?? DateTime.now;

  static const _path = '/api/v1/habits';

  // Earlier than any mark, so that the answer holds the whole history.
  static const _firstDay = '2000-01-01';

  final JarvisApiClient _apiClient;
  final ReminderNotificationScheduler _notificationScheduler;
  final DateTime Function() _clock;

  List<HabitItem> _habits = const <HabitItem>[];
  String _timezone = 'UTC';
  bool _hasLoaded = false;
  bool _isLoading = false;
  bool _isSaving = false;
  String? _errorMessage;
  final Set<(String, DateTime)> _busyDays = <(String, DateTime)>{};
  // An answer to an earlier request must not undo a later change.
  int _changes = 0;
  int _latestLoad = 0;
  bool _disposed = false;

  HabitsTab _tab = HabitsTab.habits;

  HabitsTab get tab => _tab;
  List<HabitItem> get habits => _habits;
  bool get hasLoaded => _hasLoaded;
  bool get isLoading => _isLoading;
  bool get isSaving => _isSaving;
  String? get errorMessage => _errorMessage;
  DateTime get today => dayOf(_clock());

  bool get remindersAreBlocked =>
      _notificationScheduler.permissionStatus ==
          ReminderNotificationPermissionStatus.denied &&
      _habits.any((habit) => habit.remindTime != null);

  List<HabitItem> dueOn(DateTime day) =>
      _habits.where((habit) => habit.isDueOn(day)).toList(growable: false);

  HabitItem? habitById(String id) =>
      _habits.where((habit) => habit.id == id).firstOrNull;

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void setTab(HabitsTab tab) {
    _tab = tab;
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> load() async {
    final loadNumber = ++_latestLoad;
    final changes = _changes;
    _isLoading = true;
    _notify();
    try {
      final decoded = await _apiClient.getJson(
        _path,
        queryParameters: const {'start': _firstDay},
      );
      final items = decoded is Map ? decoded['items'] : null;
      if (loadNumber != _latestLoad || changes != _changes || _disposed) {
        return;
      }
      if (items is! List) {
        throw const FormatException('Unexpected habits response');
      }
      _habits = [
        for (final item in items.whereType<Map>())
          HabitItem.fromJson(item.cast<String, dynamic>()),
      ];
      _timezone = '${decoded['timezone'] ?? _timezone}';
      _errorMessage = null;
      await _setAlerts();
    } catch (error) {
      _keepError(error);
    } finally {
      if (loadNumber == _latestLoad) {
        _isLoading = false;
        _hasLoaded = true;
      }
      _notify();
    }
  }

  void _keepError(Object error) {
    _errorMessage = error is ApiException ? error.message : error.toString();
  }

  Future<void> _setAlerts() async {
    final epoch = _notificationScheduler.lifecycleEpoch;
    await _notificationScheduler.initialize();
    if (_disposed || _notificationScheduler.lifecycleEpoch != epoch) {
      return;
    }
    await _notificationScheduler.setHabitAlerts(
      planHabitAlerts(_habits, _timezone, _clock()),
    );
  }

  /// Lets the user allow notifications, then sets the reminders.
  Future<void> allowReminders() async {
    if (await _notificationScheduler.requestPermissionOrOpenSettings()) {
      await _setAlerts();
    }
    _notify();
  }

  void _replace(HabitItem habit) {
    _changes++;
    _habits = [
      for (final item in _habits) item.id == habit.id ? habit : item,
    ];
  }

  /// Marks [day] as done or takes the mark away. Shown at once, and taken back
  /// with [errorMessage] when it could not be stored.
  Future<bool> toggleDay(String habitId, DateTime day) async {
    final date = dayOf(day);
    final habit = habitById(habitId);
    if (habit == null || !_busyDays.add((habitId, date))) {
      return true;
    }
    final wasDone = habit.isDoneOn(date);
    void show(bool done, {int? current, int? best}) {
      final present = habitById(habitId);
      if (present == null) {
        return;
      }
      final days = Set<DateTime>.of(present.doneDays);
      done ? days.add(date) : days.remove(date);
      _replace(present.withDays(days, current: current, best: best));
      _notify();
    }

    _errorMessage = null;
    show(!wasDone);
    final text = date.toIso8601String().substring(0, 10);
    final path = '$_path/$habitId/days/$text';
    try {
      final decoded = wasDone
          ? await _apiClient.delete(path)
          : await _apiClient.putJson(path);
      final stored = HabitItem.fromJson(
        (decoded as Map).cast<String, dynamic>(),
      );
      show(
        !wasDone,
        current: stored.currentStreak,
        best: stored.bestStreak,
      );
      await _setAlerts();
      return true;
    } catch (error) {
      show(wasDone);
      _keepError(error);
      return false;
    } finally {
      _busyDays.remove((habitId, date));
      _notify();
    }
  }

  /// Stores a new habit, or the changes of the one with [id]. False with
  /// [errorMessage] when that failed.
  Future<bool> save(Map<String, dynamic> fields, {String? id}) => _write(() {
    return id == null
        ? _apiClient.postJson(_path, body: fields)
        : _apiClient.patchJson('$_path/$id', body: fields);
  });

  List<HabitItem> get hiddenFromAi =>
      _habits.where((habit) => !habit.sharesWithAi).toList(growable: false);

  /// Lets the assistant see and mark every habit.
  Future<bool> shareAll() => _write(() async {
    for (final habit in hiddenFromAi) {
      await _apiClient.patchJson(
        '$_path/${habit.id}',
        body: const {'share_with_ai': true},
      );
    }
  });

  Future<bool> remove(String id) =>
      _write(() => _apiClient.delete('$_path/$id'));

  Future<bool> _write(Future<void> Function() request) async {
    if (_isSaving) {
      return false;
    }
    _isSaving = true;
    _errorMessage = null;
    _notify();
    try {
      await request();
      _changes++;
      await load();
      return true;
    } catch (error) {
      _keepError(error);
      return false;
    } finally {
      _isSaving = false;
      _notify();
    }
  }
}
