import 'package:flutter/foundation.dart';

import '../../core/l10n.dart';
import '../../core/models/weekly_summary.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';
import '../../core/notifications/reminder_notification_service.dart';
import '../../core/notifications/routine_alerts.dart';

/// Whether [day] is one of the two on which the last week is looked back at.
bool isWeekReviewDay(DateTime day) =>
    day.weekday == DateTime.sunday || day.weekday == DateTime.monday;

class WeeklySummaryController extends ChangeNotifier {
  WeeklySummaryController({
    required JarvisApiClient apiClient,
    required ReminderNotificationScheduler notificationScheduler,
    DateTime Function()? clock,
  }) : _apiClient = apiClient,
       _notificationScheduler = notificationScheduler,
       _clock = clock ?? DateTime.now;

  final JarvisApiClient _apiClient;
  final ReminderNotificationScheduler _notificationScheduler;
  final DateTime Function() _clock;

  WeeklySummary? _summary;
  DateTime? _week;
  String? _errorMessage;
  String? _timezone;
  bool _isNoticeOn = false;
  int _latestLoad = 0;
  bool _disposed = false;

  /// Null while the first answer for the chosen week is awaited.
  WeeklySummary? get summary => _summary;
  String? get errorMessage => _errorMessage;

  /// The Monday of the chosen week, or null until the server told the present
  /// one.
  DateTime? get start => _summary?.start ?? _week;

  bool get hasLaterWeek => !(_summary?.isPresent ?? _week == null);

  /// Whether a notification tells about the summary on Sunday.
  bool get isNoticeOn => _isNoticeOn;

  bool get noticeIsBlocked =>
      _isNoticeOn &&
      _notificationScheduler.permissionStatus ==
          ReminderNotificationPermissionStatus.denied;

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

  Future<void> showPresentWeek() => _show(null);

  /// The week that ended with the last Sunday, or ends today.
  Future<void> showLastWeek() {
    final today = _clock();
    return showWeekOf(
      DateTime(today.year, today.month, today.day - today.weekday % 7),
    );
  }

  Future<void> showWeekOf(DateTime day) =>
      _show(DateTime(day.year, day.month, day.day - day.weekday + 1));

  /// Shows the week [weeks] after the chosen one, or before it.
  Future<void> move(int weeks) {
    final start = this.start ?? _clock();
    return showWeekOf(
      DateTime(start.year, start.month, start.day + 7 * weeks),
    );
  }

  Future<void> _show(DateTime? week) {
    _week = week;
    _summary = null;
    return load();
  }

  Future<void> load() async {
    final loadNumber = ++_latestLoad;
    final week = _week;
    _errorMessage = null;
    _notify();
    try {
      final decoded = await _apiClient.getJson(
        '/api/v1/weekly-summary',
        queryParameters: week == null ? null : {'week': dateOnly(week)},
      );
      final summary = WeeklySummary.fromJson(decoded as Map<String, dynamic>);
      if (loadNumber != _latestLoad || _disposed) {
        return;
      }
      _summary = summary;
      await useTimezone(summary.timezone);
    } catch (error) {
      if (loadNumber == _latestLoad) {
        _errorMessage = error is ApiException
            ? error.message
            : error.toString();
      }
    }
    _notify();
  }

  /// Reads the choice of the user and sets the notification for this zone.
  Future<void> useTimezone(String timezone) async {
    if (timezone == _timezone) {
      return;
    }
    _timezone = timezone;
    _isNoticeOn = await _apiClient.storage.readWeeklyNotice();
    _notify();
    if (_isNoticeOn) {
      await _setAlert();
    }
  }

  /// Sets the notification again, such as after the user allowed them.
  Future<void> refreshAlert() async {
    if (_timezone != null && _isNoticeOn) {
      await _setAlert();
    }
  }

  Future<void> setNotice(bool isOn) async {
    _isNoticeOn = isOn;
    _notify();
    await _apiClient.storage.writeWeeklyNotice(isOn);
    if (isOn) {
      await _notificationScheduler.requestPermissionOrOpenSettings();
    }
    await _setAlert();
    _notify();
  }

  Future<void> _setAlert() async {
    final epoch = _notificationScheduler.lifecycleEpoch;
    await _notificationScheduler.initialize();
    if (_disposed || _notificationScheduler.lifecycleEpoch != epoch) {
      return;
    }
    await _notificationScheduler.setWeeklyAlerts([
      if (_isNoticeOn) planWeeklyAlert(_timezone ?? 'UTC', _clock()),
    ]);
  }
}
