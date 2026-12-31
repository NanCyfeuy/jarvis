import 'package:flutter/foundation.dart';

import '../../core/l10n.dart';
import '../../core/models/class_item.dart';
import '../../core/models/semester.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';
import '../../core/notifications/reminder_notification_service.dart';
import '../../core/notifications/routine_alerts.dart';
import '../tasks/task_labels.dart';

class ClassesController extends ChangeNotifier {
  ClassesController({
    required JarvisApiClient apiClient,
    required ReminderNotificationScheduler notificationScheduler,
    List<String> Function()? taskCourses,
    DateTime Function()? clock,
  }) : _apiClient = apiClient,
       _notificationScheduler = notificationScheduler,
       _taskCourses = taskCourses,
       _clock = clock ?? DateTime.now;

  static const _path = '/api/v1/classes';
  static const _semestersPath = '/api/v1/semesters';

  final JarvisApiClient _apiClient;
  final ReminderNotificationScheduler _notificationScheduler;
  final List<String> Function()? _taskCourses;
  final DateTime Function() _clock;

  List<ClassItem> _classes = const <ClassItem>[];
  List<Semester> _semesters = const <Semester>[];
  String _timezone = 'UTC';
  bool _isKnown = false;
  bool _hasLoaded = false;
  bool _isLoading = false;
  bool _isSaving = false;
  String? _errorMessage;
  int _latestLoad = 0;
  bool _disposed = false;

  /// In the order of the week, with those of an earlier term.
  List<ClassItem> get classes => _classes;

  /// The latest first.
  List<Semester> get semesters => _semesters;

  /// The classes of a semester, or those without one.
  List<ClassItem> classesOf(String? semesterId) => [
    for (final item in _classes)
      if (item.semesterId == semesterId) item,
  ];

  Semester? semester(String? id) =>
      _semesters.where((semester) => semester.id == id).firstOrNull;

  /// The semester that matters now: the one that runs, or else the next. Null
  /// when all are over.
  Semester? get presentSemester {
    final open = _semesters.where((semester) => !semester.isEnded(today));
    return open.where((semester) => !semester.isComing(today)).firstOrNull ??
        open.lastOrNull;
  }

  /// Whether the server sent the classes once.
  bool get isKnown => _isKnown;
  bool get hasLoaded => _hasLoaded;
  bool get isLoading => _isLoading;
  bool get isSaving => _isSaving;
  String? get errorMessage => _errorMessage;
  DateTime get now => _clock();
  DateTime get today => dayOf(_clock());

  /// The classes whose term is not over.
  List<ClassItem> get current =>
      _classes.where((item) => !item.isEnded(today)).toList(growable: false);

  ClassItem? classById(String id) =>
      _classes.where((item) => item.id == id).firstOrNull;

  List<String> get courses =>
      distinctCourses(_classes.map((item) => item.course));

  /// The courses to choose from: those of classes and of tasks.
  List<String> get courseChoices =>
      distinctCourses([...courses, ...?_taskCourses?.call()]);

  bool get remindersAreBlocked =>
      _notificationScheduler.permissionStatus ==
          ReminderNotificationPermissionStatus.denied &&
      current.any((item) => item.remindMinutes != null);

  /// The current classes on [weekdays] that share time with [start] to [end]
  /// and can fall into the same weeks as [semesterId].
  List<ClassItem> overlapping(
    Set<int> weekdays,
    int start,
    int end, {
    String? semesterId,
    String? exceptId,
  }) => [
    for (final item in current)
      if (item.id != exceptId &&
          (item.semesterId == semesterId ||
              item.semesterId == null ||
              semesterId == null) &&
          weekdays.contains(item.weekday) &&
          item.start < end &&
          start < item.end)
        item,
  ];

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> load() async {
    final loadNumber = ++_latestLoad;
    _isLoading = true;
    _notify();
    try {
      final decoded = await _apiClient.getJson(_path);
      if (loadNumber != _latestLoad || _disposed) {
        return;
      }
      final items = decoded is Map ? decoded['items'] : null;
      if (items is! List) {
        throw const FormatException('Unexpected classes response');
      }
      _classes = [
        for (final item in items.whereType<Map>())
          ClassItem.fromJson(item.cast<String, dynamic>()),
      ];
      final semesters = decoded['semesters'];
      _semesters = [
        if (semesters is List)
          for (final semester in semesters.whereType<Map>())
            Semester.fromJson(semester.cast<String, dynamic>()),
      ];
      _timezone = '${decoded['timezone'] ?? _timezone}';
      _isKnown = true;
      _errorMessage = null;
      await _setAlerts();
    } catch (error) {
      if (loadNumber == _latestLoad) {
        _keepError(error);
      }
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
    await _notificationScheduler.setClassAlerts(
      planClassAlerts(_classes, _timezone, _clock()),
    );
  }

  /// Lets the user allow notifications, then sets the reminders.
  Future<void> allowReminders() async {
    if (await _notificationScheduler.requestPermissionOrOpenSettings()) {
      await _setAlerts();
    }
    _notify();
  }

  /// Stores new classes, or the changes of the one with [id]. False with
  /// [errorMessage] when that failed.
  Future<bool> save(Map<String, dynamic> fields, {String? id}) => _write(() {
    return id == null
        ? _apiClient.postJson(_path, body: fields)
        : _apiClient.patchJson('$_path/$id', body: fields);
  });

  Future<bool> remove(String id) =>
      _write(() => _apiClient.delete('$_path/$id'));

  /// Stores a new semester, or the changes of the one with [id]. The id, or
  /// null with [errorMessage] when that failed.
  Future<String?> saveSemester(
    Map<String, dynamic> fields, {
    String? id,
  }) async {
    var stored = id;
    final isSaved = await _write(() async {
      if (id != null) {
        await _apiClient.putJson('$_semestersPath/$id', body: fields);
      } else {
        final created = await _apiClient.postJson(_semestersPath, body: fields);
        stored = created is Map ? created['id']?.toString() : null;
      }
    });
    return isSaved ? stored : null;
  }

  /// Deletes a semester with its classes.
  Future<bool> removeSemester(String id) =>
      _write(() => _apiClient.delete('$_semestersPath/$id'));

  Future<bool> _write(Future<void> Function() request) async {
    if (_isSaving) {
      return false;
    }
    _isSaving = true;
    _errorMessage = null;
    _notify();
    try {
      await request();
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
