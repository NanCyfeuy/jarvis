import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../models/domain_models.dart';

enum ReminderNotificationPermissionStatus {
  unknown,
  granted,
  denied,
  unsupported,
}

const int kDailyBriefingNotificationId = 200001;

int reminderNotificationId(String reminderId) {
  var hash = 0x811C9DC5;
  for (final unit in reminderId.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  final id = hash & 0x7FFFFFFF;
  return id == 0 ? 1 : id;
}

abstract class ReminderNotificationScheduler {
  Future<void> initialize();

  Future<void> scheduleReminder(ReminderItem reminder, {DateTime? now});

  Future<void> cancelReminder(String reminderId);

  Future<void> cancelAllReminders();

  Future<void> syncReminders(
    List<ReminderItem> reminders, {
    DateTime? now,
    bool allowPermissionPrompt = true,
  });

  Future<bool> showBriefingNotification({
    required String title,
    required String body,
    String? payload,
  });

  Future<ReminderNotificationPermissionStatus> refreshPermissionStatus();

  Future<bool> requestPermissionOrOpenSettings();

  int get syncedCount;

  int get lifecycleEpoch;

  ReminderNotificationPermissionStatus get permissionStatus;
}

bool _isActiveFutureReminder(ReminderItem reminder, DateTime referenceNow) {
  return reminder.status == 'scheduled' &&
      reminder.remindAt.toUtc().isAfter(referenceNow.toUtc());
}

class LocalReminderNotificationService
    implements ReminderNotificationScheduler {
  LocalReminderNotificationService({FlutterLocalNotificationsPlugin? plugin})
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  static const String _channelId = 'jarvis_reminders';
  static const String _channelName = 'JARVIS Reminders';
  static const String _channelDescription =
      'Scheduled local reminders synced from JARVIS';
  static const String _briefingChannelId = 'jarvis_briefings';
  static const String _briefingChannelName = 'JARVIS Daily Briefings';
  static const String _briefingChannelDescription =
      'Proactive daily briefing notifications from JARVIS';

  static bool _tzInitialized = false;
  static int _cancelEpoch = 0;

  final FlutterLocalNotificationsPlugin _plugin;
  final Set<String> _scheduledIds = <String>{};
  bool _initialized = false;
  bool _hasPromptedPermission = false;
  ReminderNotificationPermissionStatus _permissionStatus =
      ReminderNotificationPermissionStatus.unknown;

  AndroidFlutterLocalNotificationsPlugin? get _androidPlugin {
    try {
      return _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();
    } catch (_) {
      return null;
    }
  }

  @override
  int get syncedCount => _scheduledIds.length;

  @override
  int get lifecycleEpoch => _cancelEpoch;

  @override
  ReminderNotificationPermissionStatus get permissionStatus =>
      _permissionStatus;

  @override
  Future<void> initialize() async {
    if (_initialized) {
      return;
    }
    if (!_tzInitialized) {
      tz_data.initializeTimeZones();
      _tzInitialized = true;
    }
    final androidPlugin = _androidPlugin;
    if (androidPlugin == null) {
      _permissionStatus = ReminderNotificationPermissionStatus.unsupported;
      _initialized = true;
      return;
    }
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        ),
      );
    } on MissingPluginException {
      _permissionStatus = ReminderNotificationPermissionStatus.unsupported;
    } catch (_) {
      // Ignore native initialization failures in headless environments.
    }
    _initialized = true;
  }

  @override
  Future<ReminderNotificationPermissionStatus> refreshPermissionStatus() async {
    await initialize();
    final androidPlugin = _androidPlugin;
    if (androidPlugin == null ||
        _permissionStatus == ReminderNotificationPermissionStatus.unsupported) {
      _permissionStatus = ReminderNotificationPermissionStatus.unsupported;
      return _permissionStatus;
    }
    try {
      final enabled = await androidPlugin.areNotificationsEnabled();
      if (enabled == null) {
        _permissionStatus = ReminderNotificationPermissionStatus.unsupported;
      } else {
        _permissionStatus = enabled
            ? ReminderNotificationPermissionStatus.granted
            : ReminderNotificationPermissionStatus.denied;
      }
    } on MissingPluginException {
      _permissionStatus = ReminderNotificationPermissionStatus.unsupported;
    } catch (_) {
      _permissionStatus = ReminderNotificationPermissionStatus.denied;
    }
    return _permissionStatus;
  }

  Future<bool> _ensurePermission({required bool allowPrompt}) async {
    final status = await refreshPermissionStatus();
    if (status == ReminderNotificationPermissionStatus.granted) {
      return true;
    }
    if (status == ReminderNotificationPermissionStatus.unsupported) {
      return false;
    }
    if (!allowPrompt || _hasPromptedPermission) {
      return false;
    }
    _hasPromptedPermission = true;
    final androidPlugin = _androidPlugin;
    if (androidPlugin == null) {
      _permissionStatus = ReminderNotificationPermissionStatus.unsupported;
      return false;
    }
    try {
      final granted =
          await androidPlugin.requestNotificationsPermission() ?? false;
      _permissionStatus = granted
          ? ReminderNotificationPermissionStatus.granted
          : ReminderNotificationPermissionStatus.denied;
      return granted;
    } on MissingPluginException {
      _permissionStatus = ReminderNotificationPermissionStatus.unsupported;
      return false;
    } catch (_) {
      _permissionStatus = ReminderNotificationPermissionStatus.denied;
      return false;
    }
  }

  @override
  Future<bool> requestPermissionOrOpenSettings() async {
    await initialize();
    final androidPlugin = _androidPlugin;
    if (androidPlugin == null ||
        _permissionStatus == ReminderNotificationPermissionStatus.unsupported) {
      _permissionStatus = ReminderNotificationPermissionStatus.unsupported;
      return false;
    }
    _hasPromptedPermission = true;
    try {
      final granted =
          await androidPlugin.requestNotificationsPermission() ?? false;
      _permissionStatus = granted
          ? ReminderNotificationPermissionStatus.granted
          : ReminderNotificationPermissionStatus.denied;
      if (granted) {
        return true;
      }
    } on MissingPluginException {
      _permissionStatus = ReminderNotificationPermissionStatus.unsupported;
      return false;
    } catch (_) {
      _permissionStatus = ReminderNotificationPermissionStatus.denied;
    }

    try {
      await androidPlugin.openAppNotificationSettings();
    } catch (_) {
      // Ignore failures opening system notification settings.
    }
    return false;
  }

  Future<AndroidScheduleMode> _resolveScheduleMode() async {
    final androidPlugin = _androidPlugin;
    if (androidPlugin == null) {
      return AndroidScheduleMode.inexactAllowWhileIdle;
    }
    try {
      final exactAllowed =
          await androidPlugin.canScheduleExactNotifications() ?? false;
      return exactAllowed
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle;
    } catch (_) {
      return AndroidScheduleMode.inexactAllowWhileIdle;
    }
  }

  Future<void> _scheduleSingle(
    ReminderItem reminder,
    AndroidScheduleMode scheduleMode, {
    required int expectedEpoch,
  }) async {
    if (_cancelEpoch != expectedEpoch) {
      return;
    }
    final scheduledDate = tz.TZDateTime.from(
      reminder.remindAt.toUtc(),
      tz.UTC,
    );
    final notificationId = reminderNotificationId(reminder.id);
    try {
      await _plugin.zonedSchedule(
        id: notificationId,
        scheduledDate: scheduledDate,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            _channelId,
            _channelName,
            channelDescription: _channelDescription,
            importance: Importance.high,
            priority: Priority.high,
          ),
        ),
        androidScheduleMode: scheduleMode,
        title: 'JARVIS Reminder',
        body: reminder.title,
        payload: reminder.id,
      );
      if (_cancelEpoch != expectedEpoch) {
        await _cancelNotificationId(notificationId);
        _scheduledIds.remove(reminder.id);
        return;
      }
      _scheduledIds.add(reminder.id);
    } catch (_) {
      _scheduledIds.remove(reminder.id);
    }
  }

  Future<List<PendingNotificationRequest>> _pendingRequests() async {
    if (_androidPlugin == null ||
        _permissionStatus == ReminderNotificationPermissionStatus.unsupported) {
      return const <PendingNotificationRequest>[];
    }
    try {
      return await _plugin.pendingNotificationRequests();
    } catch (_) {
      return const <PendingNotificationRequest>[];
    }
  }

  Future<void> _cancelNotificationId(int id) async {
    if (_androidPlugin != null &&
        _permissionStatus != ReminderNotificationPermissionStatus.unsupported) {
      try {
        await _plugin.cancel(id: id);
      } catch (_) {
        // Ignore native channel failures in headless or non-Android environments.
      }
    }
  }

  Future<void> _cancelAllScheduled() async {
    final idsToCancel = <int>{
      for (final id in _scheduledIds) reminderNotificationId(id),
    };
    final pending = await _pendingRequests();
    for (final request in pending) {
      idsToCancel.add(request.id);
    }
    for (final id in idsToCancel) {
      await _cancelNotificationId(id);
    }
    if (_androidPlugin != null &&
        _permissionStatus != ReminderNotificationPermissionStatus.unsupported) {
      try {
        await _plugin.cancelAll();
      } catch (_) {
        // Ignore native channel failures in headless or non-Android environments.
      }
    }
    _scheduledIds.clear();
  }

  @override
  Future<void> scheduleReminder(ReminderItem reminder, {DateTime? now}) async {
    final startEpoch = _cancelEpoch;
    await initialize();
    if (_cancelEpoch != startEpoch) {
      return;
    }
    final referenceNow = (now ?? DateTime.now()).toUtc();
    if (!_isActiveFutureReminder(reminder, referenceNow)) {
      await cancelReminder(reminder.id);
      return;
    }

    final granted = await _ensurePermission(allowPrompt: true);
    if (_cancelEpoch != startEpoch) {
      return;
    }
    if (!granted) {
      await cancelReminder(reminder.id);
      return;
    }

    final scheduleMode = await _resolveScheduleMode();
    if (_cancelEpoch != startEpoch) {
      return;
    }
    await _scheduleSingle(reminder, scheduleMode, expectedEpoch: startEpoch);
  }

  @override
  Future<void> cancelReminder(String reminderId) async {
    await _cancelNotificationId(reminderNotificationId(reminderId));
    _scheduledIds.remove(reminderId);
  }

  @override
  Future<void> cancelAllReminders() async {
    _cancelEpoch++;
    await initialize();
    await _cancelAllScheduled();
  }

  @override
  Future<bool> showBriefingNotification({
    required String title,
    required String body,
    String? payload,
  }) async {
    if (_androidPlugin == null &&
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android) {
      try {
        AndroidFlutterLocalNotificationsPlugin.registerWith();
        _initialized = false;
        _permissionStatus = ReminderNotificationPermissionStatus.unknown;
      } catch (_) {
        return false;
      }
    }
    await initialize();
    final status = await refreshPermissionStatus();
    if (status != ReminderNotificationPermissionStatus.granted) {
      return false;
    }
    try {
      await _plugin.show(
        id: kDailyBriefingNotificationId,
        title: title,
        body: body,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            _briefingChannelId,
            _briefingChannelName,
            channelDescription: _briefingChannelDescription,
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
          ),
        ),
        payload: payload,
      );
      return true;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> syncReminders(
    List<ReminderItem> reminders, {
    DateTime? now,
    bool allowPermissionPrompt = true,
  }) async {
    final startEpoch = _cancelEpoch;
    await initialize();
    if (_cancelEpoch != startEpoch) {
      return;
    }
    final referenceNow = (now ?? DateTime.now()).toUtc();
    final activeReminders = <ReminderItem>[];
    final activeIds = <String>{};
    final activeNotificationIds = <int>{};

    for (final reminder in reminders) {
      if (_isActiveFutureReminder(reminder, referenceNow)) {
        activeReminders.add(reminder);
        activeIds.add(reminder.id);
        activeNotificationIds.add(reminderNotificationId(reminder.id));
      } else {
        await cancelReminder(reminder.id);
        if (_cancelEpoch != startEpoch) {
          return;
        }
      }
    }

    if (activeReminders.isEmpty) {
      await refreshPermissionStatus();
      if (_cancelEpoch != startEpoch) {
        return;
      }
      await _cancelAllScheduled();
      return;
    }

    final granted = await _ensurePermission(allowPrompt: allowPermissionPrompt);
    if (_cancelEpoch != startEpoch) {
      return;
    }
    if (!granted) {
      await _cancelAllScheduled();
      return;
    }

    final scheduleMode = await _resolveScheduleMode();
    if (_cancelEpoch != startEpoch) {
      return;
    }
    final pending = await _pendingRequests();
    if (_cancelEpoch != startEpoch) {
      return;
    }

    for (final reminder in activeReminders) {
      if (_cancelEpoch != startEpoch) {
        return;
      }
      await _scheduleSingle(reminder, scheduleMode, expectedEpoch: startEpoch);
      if (_cancelEpoch != startEpoch) {
        return;
      }
    }

    final staleNotificationIds = <int>{};
    final staleIds = _scheduledIds
        .where((id) => !activeIds.contains(id))
        .toList(growable: false);
    for (final staleId in staleIds) {
      staleNotificationIds.add(reminderNotificationId(staleId));
      _scheduledIds.remove(staleId);
    }
    for (final request in pending) {
      if (!activeNotificationIds.contains(request.id)) {
        staleNotificationIds.add(request.id);
        if (request.payload != null) {
          _scheduledIds.remove(request.payload);
        }
      }
    }
    for (final staleNotificationId in staleNotificationIds) {
      if (_cancelEpoch != startEpoch) {
        return;
      }
      await _cancelNotificationId(staleNotificationId);
    }
  }
}

class InMemoryReminderNotificationScheduler
    implements ReminderNotificationScheduler {
  final Map<String, DateTime> _scheduled = <String, DateTime>{};
  final List<String> _cancelledIds = <String>[];
  final List<({String title, String body, String? payload})> _shownBriefings =
      <({String title, String body, String? payload})>[];
  int _cancelEpoch = 0;
  ReminderNotificationPermissionStatus _permissionStatus =
      ReminderNotificationPermissionStatus.granted;

  Map<String, DateTime> get scheduled =>
      Map<String, DateTime>.unmodifiable(_scheduled);

  List<String> get cancelledIds => List<String>.unmodifiable(_cancelledIds);

  List<({String title, String body, String? payload})> get shownBriefings =>
      List<({String title, String body, String? payload})>.unmodifiable(
        _shownBriefings,
      );

  @override
  int get syncedCount => _scheduled.length;

  @override
  int get lifecycleEpoch => _cancelEpoch;

  @override
  ReminderNotificationPermissionStatus get permissionStatus =>
      _permissionStatus;

  @override
  Future<void> initialize() async {}

  @override
  Future<ReminderNotificationPermissionStatus> refreshPermissionStatus() async =>
      _permissionStatus;

  @override
  Future<bool> requestPermissionOrOpenSettings() async {
    _permissionStatus = ReminderNotificationPermissionStatus.granted;
    return true;
  }

  @override
  Future<void> scheduleReminder(ReminderItem reminder, {DateTime? now}) async {
    final referenceNow = (now ?? DateTime.now()).toUtc();
    if (_isActiveFutureReminder(reminder, referenceNow)) {
      _scheduled[reminder.id] = reminder.remindAt.toUtc();
    } else if (_scheduled.containsKey(reminder.id)) {
      await cancelReminder(reminder.id);
    }
  }

  @override
  Future<void> cancelReminder(String reminderId) async {
    _scheduled.remove(reminderId);
    _cancelledIds.add(reminderId);
  }

  @override
  Future<void> cancelAllReminders() async {
    _cancelEpoch++;
    final existingIds = _scheduled.keys.toList(growable: false);
    for (final id in existingIds) {
      await cancelReminder(id);
    }
  }

  @override
  Future<bool> showBriefingNotification({
    required String title,
    required String body,
    String? payload,
  }) async {
    if (_permissionStatus != ReminderNotificationPermissionStatus.granted) {
      return false;
    }
    _shownBriefings.add((title: title, body: body, payload: payload));
    return true;
  }

  @override
  Future<void> syncReminders(
    List<ReminderItem> reminders, {
    DateTime? now,
    bool allowPermissionPrompt = true,
  }) async {
    final referenceNow = (now ?? DateTime.now()).toUtc();
    final activeIds = <String>{};

    for (final reminder in reminders) {
      if (_isActiveFutureReminder(reminder, referenceNow)) {
        activeIds.add(reminder.id);
        _scheduled[reminder.id] = reminder.remindAt.toUtc();
      } else if (_scheduled.containsKey(reminder.id)) {
        await cancelReminder(reminder.id);
      }
    }

    final staleIds = _scheduled.keys
        .where((id) => !activeIds.contains(id))
        .toList(growable: false);
    for (final staleId in staleIds) {
      await cancelReminder(staleId);
    }
  }
}
