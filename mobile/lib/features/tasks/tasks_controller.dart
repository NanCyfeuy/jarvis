import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../core/device/home_widgets.dart';
import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';
import '../../core/notifications/reminder_actions.dart';
import '../../core/notifications/reminder_notification_service.dart';
import 'task_filters.dart';
import 'task_labels.dart';

enum TasksTab { tasks, todos, reminders }

const int kTasksListLimit = 500;

class TasksController extends ChangeNotifier {
  TasksController({
    required JarvisApiClient apiClient,
    ReminderNotificationScheduler? notificationScheduler,
    VoidCallback? onWorkspaceMutated,
    List<String> Function()? classCourses,
    HomeWidgets homeWidgets = const DeviceHomeWidgets(),
  }) : _apiClient = apiClient,
       _classCourses = classCourses,
       _homeWidgets = homeWidgets,
       _notificationScheduler =
           notificationScheduler ?? LocalReminderNotificationService(),
       _onWorkspaceMutated = onWorkspaceMutated;

  final JarvisApiClient _apiClient;
  final ReminderNotificationScheduler _notificationScheduler;
  final VoidCallback? _onWorkspaceMutated;
  final List<String> Function()? _classCourses;
  final HomeWidgets _homeWidgets;
  Future<bool>? _applyingActions;
  Future<bool>? _applyingTicks;

  TasksTab _tab = TasksTab.tasks;
  TaskFilters? _filters;
  List<TaskItem> _tasks = const <TaskItem>[];
  List<ReminderItem> _reminders = const <ReminderItem>[];
  bool _isLoading = false;
  bool _hasLoaded = false;
  bool _isKnown = false;
  bool _isSubmitting = false;
  String? _errorMessage;
  final Set<String> _busyTaskIds = <String>{};
  final Set<String> _busyReminderIds = <String>{};
  bool _disposed = false;
  int _taskTotal = 0;
  int _reminderTotal = 0;

  TasksTab get tab => _tab;
  TaskFilters get filters => _filters ?? const TaskFilters();
  List<TaskItem> get tasks => List<TaskItem>.unmodifiable(_tasks);
  List<ReminderItem> get reminders =>
      List<ReminderItem>.unmodifiable(_reminders);

  int get taskTotal => _taskTotal;
  int get reminderTotal => _reminderTotal;
  /// Courses of the loaded tasks, sorted.
  List<String> get courses {
    final names = <String>{
      for (final task in _tasks)
        if ((task.projectTag?.trim() ?? '').isNotEmpty) task.projectTag!.trim(),
    };
    return names.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  /// The courses to choose from: those of tasks and of classes.
  List<String> get courseChoices =>
      distinctCourses([...courses, ...?_classCourses?.call()]);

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

  /// Tasks that are not a step of another one.
  Iterable<TaskItem> get _properTasks =>
      _ownTasks.where((task) => task.kind == 'task');

  /// Open tasks for the start page: by deadline, then those without one.
  List<TaskItem> get nearestTasks => [
    for (final group in groupTasks(_properTasks.where(isOpen), TaskSort.due))
      ...group.tasks,
  ];

  /// The task list as filtered by the user.
  List<TaskGroup> get taskGroups =>
      groupTasks(_properTasks.where(filters.matches), filters.sort);

  /// Tasks with [text] in the title, note or course, whatever the filters.
  List<TaskItem> searchTasks(String text) {
    final words = text.toLowerCase().split(RegExp(r'\s+'));
    return _properTasks.where((task) {
      final content =
          '${task.title} ${task.description ?? ''} ${task.projectTag ?? ''}'
              .toLowerCase();
      return words.every(content.contains);
    }).toList();
  }

  bool _wasFinishedToday(TaskItem task) {
    final finished = task.completedAt?.toLocal();
    return task.isDone &&
        finished != null &&
        dayOf(finished) == dayOf(DateTime.now());
  }

  /// The to-dos of now, the newest first.
  List<TaskItem> get openTodos => todosOf('todo').where(isOpen).toList();

  /// To-dos of [kind], open ones first, with those finished today.
  List<TaskItem> todosOf(String kind) {
    final todos = _ownTasks.where((task) => task.kind == kind).toList();
    return [
      ...todos.where(isOpen).toList().reversed,
      ...todos.where(_wasFinishedToday),
    ];
  }

  /// The tasks due today, and those that are late and still open or done today.
  List<TaskItem> get tasksOfToday {
    final now = DateTime.now();
    return _properTasks.where((task) {
      final dueAt = task.dueAt;
      if (dueAt == null || task.status == 'archived') {
        return false;
      }
      final days = daysBetween(now, dueAt.toLocal());
      return days == 0 ||
          (days < 0 && (isOpen(task) || _wasFinishedToday(task)));
    }).toList()..sort((a, b) => a.dueAt!.compareTo(b.dueAt!));
  }

  /// What is due today or late, and how much of that is done today: tasks, and
  /// to-dos without those whose reminder is for a later day.
  ({int done, int total}) get dueToday {
    final now = DateTime.now();
    int daysTo(DateTime time) => daysBetween(now, time.toLocal());
    final due = [
      ...tasksOfToday,
      ...todosOf('todo').where((todo) {
        final at = nextReminderOf(todo.id) ?? todo.dueAt;
        return todo.isDone || at == null || daysTo(at) <= 0;
      }),
    ];
    return (done: due.where((task) => task.isDone).length, total: due.length);
  }

  /// To-dos that were finished before today, the latest first.
  List<TaskItem> get finishedTodos {
    DateTime finished(TaskItem task) => task.completedAt ?? task.updatedAt;
    return _ownTasks
        .where(
          (task) =>
              task.kind != 'task' && !isOpen(task) && !_wasFinishedToday(task),
        )
        .toList()
      ..sort((a, b) => finished(b).compareTo(finished(a)));
  }

  List<TaskItem> stepListOf(String taskId) =>
      _tasks.where((task) => task.parentTaskId == taskId).toList()
        ..sort(TaskItem.compareSteps);

  /// How many steps a task has, and how many of them are done.
  ({int done, int total}) stepsOf(String taskId) {
    final steps = _tasks.where((task) => task.parentTaskId == taskId);
    return (
      done: steps.where((step) => step.isDone).length,
      total: steps.length,
    );
  }

  /// Whether a reminder no longer asks for anything: it is closed, or it rang
  /// before yesterday.
  bool _isPast(ReminderItem reminder) =>
      reminder.status != 'scheduled' ||
      (!reminder.isRepeating &&
          daysBetween(reminder.remindAt.toLocal(), DateTime.now()) > 1);

  List<ReminderItem> get currentReminders => [
    for (final reminder in _reminders)
      if (!_isPast(reminder)) reminder,
  ];

  List<ReminderItem> get pastReminders => [
    for (final reminder in _reminders)
      if (_isPast(reminder)) reminder,
  ];

  /// The reminder that rings next for the task.
  ReminderItem? reminderOf(String taskId) =>
      _nextReminder((reminder) => reminder.taskId == taskId);

  /// The reminder that rings next for the note.
  ReminderItem? reminderOfNote(String noteId) =>
      _nextReminder((reminder) => reminder.noteId == noteId);

  /// The reminder that rings next for the debt.
  ReminderItem? reminderOfDebt(String debtId) =>
      _nextReminder((reminder) => reminder.debtId == debtId);

  ReminderItem? _nextReminder(bool Function(ReminderItem reminder) isOfIt) {
    final now = DateTime.now();
    final reminders = _reminders.where(
      (reminder) =>
          isOfIt(reminder) &&
          reminder.status == 'scheduled' &&
          reminder.nextTime.isAfter(now),
    ).toList()..sort((a, b) => a.nextTime.compareTo(b.nextTime));
    return reminders.firstOrNull;
  }

  DateTime? nextReminderOf(String taskId) => reminderOf(taskId)?.nextTime;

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

  /// Whether the server sent the tasks once.
  bool get isKnown => _isKnown;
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

  void setTab(TasksTab value) {
    if (_tab != value) {
      _tab = value;
      _safeNotify();
    }
  }

  /// Applies the filters and keeps them for the next time.
  Future<void> setFilters(TaskFilters value) {
    _filters = value;
    _safeNotify();
    return _apiClient.storage.writeTaskFilters(value.encode());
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

  /// Finishes the to-dos the user ticked on the home screen. Returns whether
  /// any task changed. What fails is tried again on the next load.
  Future<bool> _applyTicks() => _applyingTicks ??= () async {
    var changed = false;
    for (final id in await _homeWidgets.readTicks()) {
      try {
        final before = await fetchTask(id);
        final path = '/api/v1/tasks/$id';
        if (isOpen(before)) {
          await _apiClient.patchJson(path, body: const {'status': 'done'});
          changed = true;
        }
        if (!await _homeWidgets.takeTick(id) && isOpen(before)) {
          // The user took the tick back in the meantime.
          await _apiClient.patchJson(path, body: {'status': before.status});
        }
      } on ApiException catch (error) {
        if (error.statusCode == 404) {
          await _homeWidgets.takeTick(id);
        }
      } catch (error) {
        debugPrint('Unable to finish a ticked to-do: $error');
      }
    }
    return changed;
  }().whenComplete(() => _applyingTicks = null);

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

  Future<dynamic> _fetchReminders() => _apiClient.getJson(
    '/api/v1/reminders',
    queryParameters: const {'limit': '$kTasksListLimit'},
  );

  Future<void> load() async {
    if (_disposed) {
      return;
    }
    final startEpoch = _notificationScheduler.lifecycleEpoch;
    _isLoading = true;
    _errorMessage = null;
    _safeNotify();

    try {
      _filters ??= TaskFilters.decode(
        await _apiClient.storage.readTaskFilters(),
      );
      final finishedReminders = await _applyReminderActions();
      final finishedTodos = await _applyTicks();
      final results = await Future.wait<dynamic>([
        _apiClient.getJson(
          '/api/v1/tasks',
          queryParameters: const {'limit': '$kTasksListLimit'},
        ),
        _fetchReminders(),
      ]);
      if (_disposed || _notificationScheduler.lifecycleEpoch != startEpoch) {
        return;
      }

      _tasks = _parseTaskList(results[0]);
      _reminders = _parseReminderList(results[1]);
      _taskTotal = _parseTotal(results[0], _tasks.length);
      _reminderTotal = _parseTotal(results[1], _reminders.length);
      await _notificationScheduler.syncReminders(_reminders);
      if (_disposed || _notificationScheduler.lifecycleEpoch != startEpoch) {
        return;
      }
      _errorMessage = null;
      _isKnown = true;
      if (finishedReminders || finishedTodos) {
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

  static const _maxTitle = 255;

  /// Keeps what was said. Returns null when it is saved, or what went wrong.
  Future<String?> createSpokenTask(String text) async {
    final fits = text.length <= _maxTitle;
    final task = await createTask(
      title: fits ? text : '${text.substring(0, _maxTitle - 1)}…',
      description: fits ? null : text,
    );
    return task == null
        ? errorMessage ??
              tr('The task was not saved.', 'Tugas belum tersimpan.')
        : null;
  }

  Future<TaskItem?> createTask({
    required String title,
    String? description,
    String priority = 'medium',
    DateTime? dueAt,
    String? projectTag,
    String? parentTaskId,
    String kind = 'task',
    DateTime? givenOn,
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
        if (kind != 'task') 'kind': kind,
        if (givenOn != null) 'given_on': dateOnly(givenOn),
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
        _errorMessage = tr('Unexpected answer', 'Jawaban tidak dikenal');
        return null;
      }
      final updated = TaskItem.fromJson(decoded);
      if (changes.containsKey('status')) {
        // An older tick must not change it again.
        await _homeWidgets.takeTick(taskId);
      }
      final wasDone = taskById(taskId)?.isDone;
      _tasks = _tasks
          .map((item) => item.id == taskId ? updated : item)
          .toList();
      _sortTasks();
      if (wasDone != updated.isDone &&
          _reminders.any((reminder) => reminder.taskId == taskId)) {
        await _reloadReminders();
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
      _busyTaskIds.remove(taskId);
      _safeNotify();
    }
  }

  /// Finishing a task also finishes its reminders on the server.
  Future<void> _reloadReminders() async {
    final startEpoch = _notificationScheduler.lifecycleEpoch;
    final decoded = await _fetchReminders();
    if (_disposed || _notificationScheduler.lifecycleEpoch != startEpoch) {
      return;
    }
    _reminders = _parseReminderList(decoded);
    _reminderTotal = _parseTotal(decoded, _reminders.length);
    await _notificationScheduler.syncReminders(
      _reminders,
      allowPermissionPrompt: false,
    );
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

  /// Whether the task is gone.
  /// Deletes a task. Its steps become tasks of their own unless [withSteps].
  Future<bool> deleteTask(String taskId, {bool withSteps = false}) async {
    if (_busyTaskIds.contains(taskId)) {
      return false;
    }
    _busyTaskIds.add(taskId);
    _errorMessage = null;
    _safeNotify();

    try {
      await _apiClient.delete(
        '/api/v1/tasks/$taskId',
        queryParameters: withSteps ? {'with_steps': 'true'} : null,
      );
      final before = _tasks.length;
      _tasks = <TaskItem>[
        for (final item in _tasks)
          if (item.id != taskId &&
              !(withSteps && item.parentTaskId == taskId))
            item.parentTaskId == taskId ? _detached(item) : item,
      ];
      _taskTotal = max(0, _taskTotal - (before - _tasks.length));
      _onWorkspaceMutated?.call();
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _busyTaskIds.remove(taskId);
      _safeNotify();
    }
  }

  /// A kept step of a deleted task, which the server leaves without a parent.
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
    String? noteId,
    String? debtId,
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
        'note_id': ?noteId,
        'debt_id': ?debtId,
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
        _errorMessage = tr('Unexpected answer', 'Jawaban tidak dikenal');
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

  /// Whether the reminder is gone.
  Future<bool> deleteReminder(String reminderId) async {
    if (_busyReminderIds.contains(reminderId)) {
      return false;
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
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      return false;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _busyReminderIds.remove(reminderId);
      _safeNotify();
    }
  }
}
