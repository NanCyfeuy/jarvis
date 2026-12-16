import 'package:flutter/foundation.dart';

import '../../core/models/domain_models.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';
import '../../core/notifications/reminder_notification_service.dart';

enum TasksTabSegment { tasks, reminders }

enum TaskFilter { all, todo, overdue, done }

class TasksController extends ChangeNotifier {
  TasksController({
    required JarvisApiClient apiClient,
    ReminderNotificationScheduler? notificationScheduler,
    VoidCallback? onWorkspaceMutated,
  }) : _apiClient = apiClient,
       _notificationScheduler =
           notificationScheduler ?? LocalReminderNotificationService(),
       _onWorkspaceMutated = onWorkspaceMutated;

  final JarvisApiClient _apiClient;
  final ReminderNotificationScheduler _notificationScheduler;
  final VoidCallback? _onWorkspaceMutated;

  TasksTabSegment _segment = TasksTabSegment.tasks;
  TaskFilter _taskFilter = TaskFilter.all;
  List<TaskItem> _tasks = const <TaskItem>[];
  List<ReminderItem> _reminders = const <ReminderItem>[];
  bool _isLoading = false;
  bool _hasLoaded = false;
  bool _isSubmitting = false;
  String? _errorMessage;
  final Set<String> _busyTaskIds = <String>{};
  final Set<String> _busyReminderIds = <String>{};
  bool _disposed = false;

  TasksTabSegment get segment => _segment;
  TaskFilter get taskFilter => _taskFilter;
  List<TaskItem> get tasks => List<TaskItem>.unmodifiable(_tasks);
  List<ReminderItem> get reminders => List<ReminderItem>.unmodifiable(_reminders);

  List<TaskItem> get filteredTasks {
    return switch (_taskFilter) {
      TaskFilter.all => tasks,
      TaskFilter.todo =>
        _tasks.where((task) => !task.isDone).toList(growable: false),
      TaskFilter.overdue =>
        _tasks.where((task) => task.isOverdue).toList(growable: false),
      TaskFilter.done =>
        _tasks.where((task) => task.isDone).toList(growable: false),
    };
  }

  int get overdueCount => _tasks.where((task) => task.isOverdue).length;
  int get syncedAlarmsCount => _notificationScheduler.syncedCount;
  ReminderNotificationPermissionStatus get notificationPermissionStatus =>
      _notificationScheduler.permissionStatus;
  int get upcomingRemindersCount {
    final nowUtc = DateTime.now().toUtc();
    return _reminders
        .where(
          (reminder) =>
              reminder.status == 'scheduled' &&
              reminder.remindAt.toUtc().isAfter(nowUtc),
        )
        .length;
  }

  bool get showNotificationPermissionWarning =>
      notificationPermissionStatus ==
          ReminderNotificationPermissionStatus.denied &&
      upcomingRemindersCount > 0;
  bool get isLoading => _isLoading;
  bool get hasLoaded => _hasLoaded;
  bool get isSubmitting => _isSubmitting;
  String? get errorMessage => _errorMessage;
  Set<String> get busyTaskIds => Set<String>.unmodifiable(_busyTaskIds);
  Set<String> get busyReminderIds => Set<String>.unmodifiable(_busyReminderIds);

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void setSegment(TasksTabSegment value) {
    if (_segment == value) {
      return;
    }
    _segment = value;
    _safeNotify();
  }

  void setTaskFilter(TaskFilter value) {
    if (_taskFilter == value) {
      return;
    }
    _taskFilter = value;
    _safeNotify();
  }

  List<TaskItem> _parseTaskList(dynamic decoded) {
    if (decoded is! Map<String, dynamic>) {
      return const <TaskItem>[];
    }
    final rawItems = decoded['items'];
    if (rawItems is! List) {
      return const <TaskItem>[];
    }
    return rawItems
        .whereType<Map>()
        .map(
          (item) => TaskItem.fromJson(
            item.map((k, v) => MapEntry(k.toString(), v)),
          ),
        )
        .toList();
  }

  List<ReminderItem> _parseReminderList(dynamic decoded) {
    if (decoded is! Map<String, dynamic>) {
      return const <ReminderItem>[];
    }
    final rawItems = decoded['items'];
    if (rawItems is! List) {
      return const <ReminderItem>[];
    }
    return rawItems
        .whereType<Map>()
        .map(
          (item) => ReminderItem.fromJson(
            item.map((k, v) => MapEntry(k.toString(), v)),
          ),
        )
        .toList();
  }

  Future<void> requestNotificationPermission() async {
    if (_disposed) {
      return;
    }
    final startEpoch = _notificationScheduler.lifecycleEpoch;
    final granted = await _notificationScheduler
        .requestPermissionOrOpenSettings();
    if (_disposed || _notificationScheduler.lifecycleEpoch != startEpoch) {
      return;
    }
    if (granted) {
      await _notificationScheduler.syncReminders(
        _reminders,
        allowPermissionPrompt: false,
      );
    }
    _safeNotify();
  }

  Future<void> refreshNotificationSync() async {
    if (_disposed || !_hasLoaded) {
      return;
    }
    final startEpoch = _notificationScheduler.lifecycleEpoch;
    await _notificationScheduler.syncReminders(
      _reminders,
      allowPermissionPrompt: false,
    );
    if (_disposed || _notificationScheduler.lifecycleEpoch != startEpoch) {
      return;
    }
    _safeNotify();
  }

  Future<void> load() async {
    if (_disposed) {
      return;
    }
    final startEpoch = _notificationScheduler.lifecycleEpoch;
    _isLoading = true;
    _errorMessage = null;
    _safeNotify();

    try {
      final results = await Future.wait<dynamic>([
        _apiClient.getJson('/api/v1/tasks'),
        _apiClient.getJson('/api/v1/reminders'),
      ]);
      if (_disposed || _notificationScheduler.lifecycleEpoch != startEpoch) {
        return;
      }

      _tasks = _parseTaskList(results[0]);
      _reminders = _parseReminderList(results[1]);
      await _notificationScheduler.syncReminders(_reminders);
      if (_disposed || _notificationScheduler.lifecycleEpoch != startEpoch) {
        return;
      }
      _errorMessage = null;
    } on ApiException catch (e) {
      _errorMessage = e.message;
    } catch (e) {
      _errorMessage = e.toString();
    } finally {
      _isLoading = false;
      _hasLoaded = true;
      _safeNotify();
    }
  }

  Future<TaskItem?> createTask({
    required String title,
    String? description,
    String priority = 'medium',
    DateTime? dueAt,
    String? projectTag,
  }) async {
    final trimmedTitle = title.trim();
    if (trimmedTitle.isEmpty) {
      return null;
    }

    _isSubmitting = true;
    _errorMessage = null;
    _safeNotify();

    try {
      final body = <String, dynamic>{
        'title': trimmedTitle,
        'priority': priority,
        if (description != null && description.trim().isNotEmpty)
          'description': description.trim(),
        if (dueAt != null) 'due_at': dueAt.toUtc().toIso8601String(),
        if (projectTag != null && projectTag.trim().isNotEmpty)
          'project_tag': projectTag.trim(),
      };
      final decoded = await _apiClient.postJson('/api/v1/tasks', body: body);
      if (decoded is! Map<String, dynamic>) {
        return null;
      }
      final created = TaskItem.fromJson(decoded);
      _tasks = <TaskItem>[created, ..._tasks];
      _errorMessage = null;
      _onWorkspaceMutated?.call();
      return created;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return null;
    } catch (e) {
      _errorMessage = e.toString();
      return null;
    } finally {
      _isSubmitting = false;
      _safeNotify();
    }
  }

  Future<void> toggleTaskDone(TaskItem task) async {
    if (_busyTaskIds.contains(task.id)) {
      return;
    }
    _busyTaskIds.add(task.id);
    _errorMessage = null;
    _safeNotify();

    try {
      final nextStatus = task.isDone ? 'todo' : 'done';
      final decoded = await _apiClient.patchJson(
        '/api/v1/tasks/${task.id}',
        body: <String, dynamic>{'status': nextStatus},
      );
      final updated = decoded is Map<String, dynamic>
          ? TaskItem.fromJson(decoded)
          : task.copyWith(status: nextStatus);
      _tasks = _tasks
          .map((item) => item.id == task.id ? updated : item)
          .toList();
      _onWorkspaceMutated?.call();
    } on ApiException catch (e) {
      _errorMessage = e.message;
    } catch (e) {
      _errorMessage = e.toString();
    } finally {
      _busyTaskIds.remove(task.id);
      _safeNotify();
    }
  }

  Future<void> deleteTask(String taskId) async {
    if (_busyTaskIds.contains(taskId)) {
      return;
    }
    _busyTaskIds.add(taskId);
    _errorMessage = null;
    _safeNotify();

    try {
      await _apiClient.delete('/api/v1/tasks/$taskId');
      _tasks = _tasks.where((item) => item.id != taskId).toList();
      _onWorkspaceMutated?.call();
    } on ApiException catch (e) {
      _errorMessage = e.message;
    } catch (e) {
      _errorMessage = e.toString();
    } finally {
      _busyTaskIds.remove(taskId);
      _safeNotify();
    }
  }

  Future<ReminderItem?> createReminder({
    required String title,
    required DateTime remindAt,
    String? taskId,
  }) async {
    final trimmedTitle = title.trim();
    if (trimmedTitle.isEmpty) {
      return null;
    }

    final startEpoch = _notificationScheduler.lifecycleEpoch;
    _isSubmitting = true;
    _errorMessage = null;
    _safeNotify();

    try {
      final body = <String, dynamic>{
        'title': trimmedTitle,
        'remind_at': remindAt.toUtc().toIso8601String(),
        if (taskId != null && taskId.trim().isNotEmpty)
          'task_id': taskId.trim(),
      };
      final decoded = await _apiClient.postJson(
        '/api/v1/reminders',
        body: body,
      );
      if (_disposed || _notificationScheduler.lifecycleEpoch != startEpoch) {
        return null;
      }
      if (decoded is! Map<String, dynamic>) {
        return null;
      }
      final created = ReminderItem.fromJson(decoded);
      _reminders = <ReminderItem>[created, ..._reminders];
      await _notificationScheduler.scheduleReminder(created);
      if (_disposed || _notificationScheduler.lifecycleEpoch != startEpoch) {
        return null;
      }
      _errorMessage = null;
      _onWorkspaceMutated?.call();
      return created;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return null;
    } catch (e) {
      _errorMessage = e.toString();
      return null;
    } finally {
      _isSubmitting = false;
      _safeNotify();
    }
  }

  Future<void> dismissReminder(ReminderItem reminder) async {
    if (_busyReminderIds.contains(reminder.id)) {
      return;
    }
    _busyReminderIds.add(reminder.id);
    _errorMessage = null;
    _safeNotify();

    try {
      final decoded = await _apiClient.patchJson(
        '/api/v1/reminders/${reminder.id}',
        body: const <String, dynamic>{'status': 'dismissed'},
      );
      final updated = decoded is Map<String, dynamic>
          ? ReminderItem.fromJson(decoded)
          : ReminderItem(
              id: reminder.id,
              taskId: reminder.taskId,
              title: reminder.title,
              remindAt: reminder.remindAt,
              status: 'dismissed',
              recurrenceRule: reminder.recurrenceRule,
              createdAt: reminder.createdAt,
              updatedAt: DateTime.now().toUtc(),
            );
      _reminders = _reminders
          .map((item) => item.id == reminder.id ? updated : item)
          .toList();
      await _notificationScheduler.cancelReminder(reminder.id);
      _onWorkspaceMutated?.call();
    } on ApiException catch (e) {
      _errorMessage = e.message;
    } catch (e) {
      _errorMessage = e.toString();
    } finally {
      _busyReminderIds.remove(reminder.id);
      _safeNotify();
    }
  }

  Future<void> deleteReminder(String reminderId) async {
    if (_busyReminderIds.contains(reminderId)) {
      return;
    }
    _busyReminderIds.add(reminderId);
    _errorMessage = null;
    _safeNotify();

    try {
      await _apiClient.delete('/api/v1/reminders/$reminderId');
      _reminders = _reminders.where((item) => item.id != reminderId).toList();
      await _notificationScheduler.cancelReminder(reminderId);
      _onWorkspaceMutated?.call();
    } on ApiException catch (e) {
      _errorMessage = e.message;
    } catch (e) {
      _errorMessage = e.toString();
    } finally {
      _busyReminderIds.remove(reminderId);
      _safeNotify();
    }
  }
}
