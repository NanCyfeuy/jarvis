import 'package:flutter/foundation.dart';

import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';
import '../../core/notifications/reminder_actions.dart';
import '../../core/notifications/reminder_notification_service.dart';
import 'task_labels.dart';

enum TasksTabSegment { tasks, reminders }

enum TaskFilter { all, todo, inProgress, overdue, done, archived }

const int kTasksListLimit = 500;

/// Overdue for display and counting: an archived task is never overdue.
bool isTaskOverdue(TaskItem task) =>
    task.status != 'archived' && task.isOverdue;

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
  Future<bool>? _applyingActions;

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
  String? _priorityFilter;
  String? _projectFilter;
  int _taskTotal = 0;
  int _reminderTotal = 0;

  TasksTabSegment get segment => _segment;
  TaskFilter get taskFilter => _taskFilter;
  List<TaskItem> get tasks => List<TaskItem>.unmodifiable(_tasks);
  List<ReminderItem> get reminders =>
      List<ReminderItem>.unmodifiable(_reminders);

  String? get priorityFilter => _priorityFilter;
  String? get projectFilter => _projectFilter;
  int get activePropertyFilterCount =>
      (_priorityFilter == null ? 0 : 1) + (_projectFilter == null ? 0 : 1);
  int get taskTotal => _taskTotal;
  int get reminderTotal => _reminderTotal;
  bool get hasArchivedTasks => _tasks.any((task) => task.status == 'archived');
  int get unarchivedCount =>
      _tasks.where((task) => task.status != 'archived').length;

  /// Project tags carried by the loaded tasks, sorted.
  List<String> get projectTags {
    final tags = <String>{
      for (final task in _tasks)
        if ((task.projectTag?.trim() ?? '').isNotEmpty) task.projectTag!.trim(),
    };
    return tags.toList()..sort();
  }

  TaskItem? taskById(String id) {
    for (final task in _tasks) {
      if (task.id == id) {
        return task;
      }
    }
    return null;
  }

  Iterable<TaskItem> get _ownTasks =>
      _tasks.where((task) => task.parentTaskId == null);

  /// Open tasks for the start page: by deadline, then those without one.
  List<TaskItem> get nearestTasks {
    final open = _ownTasks.where(
      (task) => task.kind == 'task' && isOpen(task),
    );
    return [
      ...open.where((task) => task.dueAt != null).toList()
        ..sort((a, b) => a.dueAt!.compareTo(b.dueAt!)),
      ...open.where((task) => task.dueAt == null),
    ];
  }

  /// To-dos of today, open ones first, with those finished today.
  List<TaskItem> get todosOfToday {
    final today = dayOf(DateTime.now());
    final todos = _ownTasks.where((task) => task.kind == 'todo').toList();
    return [
      ...todos.where(isOpen).toList().reversed,
      ...todos.where((task) {
        final finished = task.completedAt?.toLocal();
        return task.isDone && finished != null && dayOf(finished) == today;
      }),
    ];
  }

  /// How many steps a task has, and how many of them are done.
  ({int done, int total}) stepsOf(String taskId) {
    final steps = _tasks.where((task) => task.parentTaskId == taskId);
    return (
      done: steps.where((step) => step.isDone).length,
      total: steps.length,
    );
  }

  /// The next time a reminder of the task rings.
  DateTime? nextReminderOf(String taskId) {
    final now = DateTime.now();
    final times = [
      for (final reminder in _reminders)
        if (reminder.taskId == taskId && reminder.status == 'scheduled')
          reminder.nextTime,
    ].where((time) => time.isAfter(now)).toList()..sort();
    return times.firstOrNull;
  }

  List<TaskItem> get filteredTasks {
    bool matchesStatus(TaskItem task) {
      final archived = task.status == 'archived';
      return switch (_taskFilter) {
        TaskFilter.all => !archived,
        TaskFilter.todo => !archived && !task.isDone,
        TaskFilter.inProgress => task.status == 'in_progress',
        TaskFilter.overdue => isTaskOverdue(task),
        TaskFilter.done => task.isDone,
        TaskFilter.archived => archived,
      };
    }

    return _tasks
        .where(
          (task) =>
              matchesStatus(task) &&
              (_priorityFilter == null || task.priority == _priorityFilter) &&
              (_projectFilter == null ||
                  task.projectTag?.trim() == _projectFilter),
        )
        .toList(growable: false);
  }

  int get overdueCount => _tasks.where(isTaskOverdue).length;
  int get syncedAlarmsCount => _notificationScheduler.syncedCount;
  ReminderNotificationPermissionStatus get notificationPermissionStatus =>
      _notificationScheduler.permissionStatus;
  int get upcomingRemindersCount {
    final nowUtc = DateTime.now().toUtc();
    return _reminders
        .where(
          (reminder) =>
              reminder.status == 'scheduled' &&
              (reminder.isRepeating || reminder.remindAt.toUtc().isAfter(nowUtc)),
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

  void setPropertyFilters({String? priority, String? projectTag}) {
    _priorityFilter = priority;
    _projectFilter = projectTag;
    _safeNotify();
  }

  /// The archived filter has no pill once nothing is archived.
  void _leaveEmptyArchive() {
    if (_taskFilter == TaskFilter.archived && !hasArchivedTasks) {
      _taskFilter = TaskFilter.all;
    }
  }

  /// Same order as the server: open before closed, then by due date.
  void _sortTasks() {
    int closed(TaskItem t) => t.isDone || t.status == 'archived' ? 1 : 0;
    _tasks = List<TaskItem>.of(_tasks)
      ..sort((a, b) {
        final byState = closed(a).compareTo(closed(b));
        if (byState != 0) {
          return byState;
        }
        final aDue = a.dueAt;
        final bDue = b.dueAt;
        if (aDue != null && bDue != null) {
          final byDue = aDue.compareTo(bDue);
          if (byDue != 0) {
            return byDue;
          }
        } else if (aDue != null || bDue != null) {
          return aDue != null ? -1 : 1;
        }
        return b.createdAt.compareTo(a.createdAt);
      });
    _leaveEmptyArchive();
  }

  /// Same order as the server: upcoming first (soonest first), then the rest
  /// with the latest first.
  void _sortReminders() {
    final now = DateTime.now().toUtc();
    bool upcoming(ReminderItem r) =>
        r.status == 'scheduled' &&
        (r.isRepeating || !r.remindAt.toUtc().isBefore(now));
    _reminders = List<ReminderItem>.of(_reminders)
      ..sort((a, b) {
        final aUpcoming = upcoming(a);
        if (aUpcoming != upcoming(b)) {
          return aUpcoming ? -1 : 1;
        }
        return aUpcoming
            ? a.nextTime.compareTo(b.nextTime)
            : b.remindAt.compareTo(a.remindAt);
      });
  }

  int _parseTotal(dynamic decoded, int loaded) {
    final total = decoded is Map<String, dynamic> ? decoded['total'] : null;
    return total is int ? total : loaded;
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
          (item) =>
              TaskItem.fromJson(item.map((k, v) => MapEntry(k.toString(), v))),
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

  /// Finishes the reminders the user marked as done in a notification.
  Future<bool> _applyReminderActions() =>
      _applyingActions ??= applyFinishedReminders(
        _apiClient.storage,
        _apiClient,
      ).whenComplete(() => _applyingActions = null);

  Future<void> refreshNotificationSync() async {
    if (_disposed || !_hasLoaded) {
      return;
    }
    final startEpoch = _notificationScheduler.lifecycleEpoch;
    final changed = await _applyReminderActions();
    if (_disposed || _notificationScheduler.lifecycleEpoch != startEpoch) {
      return;
    }
    if (changed) {
      _onWorkspaceMutated?.call();
      await load();
      return;
    }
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
      final finishedReminders = await _applyReminderActions();
      final results = await Future.wait<dynamic>([
        _apiClient.getJson(
          '/api/v1/tasks',
          queryParameters: const {'limit': '$kTasksListLimit'},
        ),
        _apiClient.getJson(
          '/api/v1/reminders',
          queryParameters: const {'limit': '$kTasksListLimit'},
        ),
      ]);
      if (_disposed || _notificationScheduler.lifecycleEpoch != startEpoch) {
        return;
      }

      _tasks = _parseTaskList(results[0]);
      _reminders = _parseReminderList(results[1]);
      _taskTotal = _parseTotal(results[0], _tasks.length);
      _reminderTotal = _parseTotal(results[1], _reminders.length);
      _leaveEmptyArchive();
      await _notificationScheduler.syncReminders(_reminders);
      if (_disposed || _notificationScheduler.lifecycleEpoch != startEpoch) {
        return;
      }
      _errorMessage = null;
      if (finishedReminders) {
        _onWorkspaceMutated?.call();
      }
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
    String? parentTaskId,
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
        'parent_task_id': ?parentTaskId,
      };
      final decoded = await _apiClient.postJson('/api/v1/tasks', body: body);
      if (decoded is! Map<String, dynamic>) {
        return null;
      }
      final created = TaskItem.fromJson(decoded);
      _tasks = <TaskItem>[created, ..._tasks];
      _taskTotal++;
      _sortTasks();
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

  /// Returns the task from the reply, or null when the change failed.
  Future<TaskItem?> toggleTaskDone(TaskItem task) {
    return updateTask(task.id, <String, dynamic>{
      'status': task.isDone ? 'todo' : 'done',
    });
  }

  /// Sends only the given fields; a null value clears the field.
  Future<TaskItem?> updateTask(
    String taskId,
    Map<String, dynamic> changes,
  ) async {
    if (_busyTaskIds.contains(taskId)) {
      return null;
    }
    _busyTaskIds.add(taskId);
    _errorMessage = null;
    _safeNotify();

    try {
      final decoded = await _apiClient.patchJson(
        '/api/v1/tasks/$taskId',
        body: changes,
      );
      if (decoded is! Map<String, dynamic>) {
        _errorMessage = 'Unexpected task response';
        return null;
      }
      final updated = TaskItem.fromJson(decoded);
      _tasks = _tasks
          .map((item) => item.id == taskId ? updated : item)
          .toList();
      _sortTasks();
      _onWorkspaceMutated?.call();
      return updated;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return null;
    } catch (e) {
      _errorMessage = e.toString();
      return null;
    } finally {
      _busyTaskIds.remove(taskId);
      _safeNotify();
    }
  }

  /// The newest version on the server. Throws when the request fails.
  Future<TaskItem> fetchTask(String taskId) async =>
      TaskItem.fromJson(await _fetchObject('/api/v1/tasks/$taskId'));

  /// The newest version on the server. Throws when the request fails.
  Future<ReminderItem> fetchReminder(String reminderId) async =>
      ReminderItem.fromJson(
        await _fetchObject('/api/v1/reminders/$reminderId'),
      );

  Future<Map<String, dynamic>> _fetchObject(String path) async {
    final decoded = await _apiClient.getJson(path);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Unexpected server response');
    }
    return decoded;
  }

  /// Throws when the request fails, so the caller can offer a retry.
  Future<List<TaskItem>> fetchSubtasks(String taskId) async {
    final decoded = await _apiClient.getJson('/api/v1/tasks/$taskId');
    final rawItems = decoded is Map<String, dynamic>
        ? decoded['subtasks']
        : null;
    if (rawItems is! List) {
      throw const FormatException('Unexpected task response');
    }
    return _parseTaskList(<String, dynamic>{'items': rawItems});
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
      _tasks = <TaskItem>[
        for (final item in _tasks)
          if (item.id != taskId)
            item.parentTaskId == taskId ? _detached(item) : item,
      ];
      if (_taskTotal > 0) {
        _taskTotal--;
      }
      _leaveEmptyArchive();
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

  /// The server keeps the subtasks of a deleted task, without a parent.
  TaskItem _detached(TaskItem task) => TaskItem(
    id: task.id,
    title: task.title,
    description: task.description,
    status: task.status,
    priority: task.priority,
    dueAt: task.dueAt,
    projectTag: task.projectTag,
    parentTaskId: null,
    createdAt: task.createdAt,
    updatedAt: task.updatedAt,
    kind: task.kind,
    givenOn: task.givenOn,
    completedAt: task.completedAt,
  );

  Future<ReminderItem?> createReminder({
    required String title,
    required DateTime remindAt,
    String? taskId,
    String? recurrenceRule,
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
        'recurrence_rule': ?recurrenceRule,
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
      _reminderTotal++;
      _sortReminders();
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

  /// Sends only the given fields and reschedules the local alarm from the reply.
  Future<ReminderItem?> updateReminder(
    String reminderId,
    Map<String, dynamic> changes,
  ) async {
    if (_busyReminderIds.contains(reminderId)) {
      return null;
    }
    final startEpoch = _notificationScheduler.lifecycleEpoch;
    bool isStale() =>
        _disposed || _notificationScheduler.lifecycleEpoch != startEpoch;
    _busyReminderIds.add(reminderId);
    _errorMessage = null;
    _safeNotify();

    try {
      final decoded = await _apiClient.patchJson(
        '/api/v1/reminders/$reminderId',
        body: changes,
      );
      if (isStale()) {
        return null;
      }
      if (decoded is! Map<String, dynamic>) {
        _errorMessage = 'Unexpected reminder response';
        return null;
      }
      final updated = ReminderItem.fromJson(decoded);
      _reminders = _reminders
          .map((item) => item.id == reminderId ? updated : item)
          .toList();
      _sortReminders();
      await _notificationScheduler.scheduleReminder(updated);
      if (isStale()) {
        return null;
      }
      _onWorkspaceMutated?.call();
      return updated;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return null;
    } catch (e) {
      _errorMessage = e.toString();
      return null;
    } finally {
      _busyReminderIds.remove(reminderId);
      _safeNotify();
    }
  }

  /// Skips one occurrence of a repeating reminder. Returns the reminder from
  /// the reply, or null when the change failed.
  Future<ReminderItem?> dismissReminder(ReminderItem reminder) {
    return updateReminder(reminder.id, const <String, dynamic>{
      'status': 'dismissed',
    });
  }

  Future<ReminderItem?> completeReminder(ReminderItem reminder) {
    return updateReminder(reminder.id, const <String, dynamic>{
      'status': 'completed',
    });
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
      if (_reminderTotal > 0) {
        _reminderTotal--;
      }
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
