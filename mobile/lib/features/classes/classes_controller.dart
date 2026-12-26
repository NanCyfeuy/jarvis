import 'package:flutter/foundation.dart';

import '../../core/l10n.dart';
import '../../core/models/class_item.dart';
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

  final JarvisApiClient _apiClient;
  final ReminderNotificationScheduler _notificationScheduler;
  final List<String> Function()? _taskCourses;
  final DateTime Function() _clock;

  List<ClassItem> _classes = const <ClassItem>[];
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

  List<String> get courses =>
      distinctCourses(_classes.map((item) => item.course));

  /// The courses to choose from: those of classes and of tasks.
  List<String> get courseChoices =>
      distinctCourses([...courses, ...?_taskCourses?.call()]);

  bool get remindersAreBlocked =>
      _notificationScheduler.permissionStatus ==
          ReminderNotificationPermissionStatus.denied &&
      current.any((item) => item.remindMinutes != null);

  /// The current classes on [weekdays] that share time with [start] to [end].
  List<ClassItem> overlapping(
    Set<int> weekdays,
    int start,
    int end, {
    String? exceptId,
  }) => [
    for (final item in current)
      if (item.id != exceptId &&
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
