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

  Future<void> syncReminders(
    List<ReminderItem> reminders, {
    DateTime? now,
    bool allowPermissionPrompt = true,
  });

  Future<ReminderNotificationPermissionStatus> refreshPermissionStatus();

  Future<bool> requestPermissionOrOpenSettings();

  int get syncedCount;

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

  static bool _tzInitialized = false;

  final FlutterLocalNotificationsPlugin _plugin;
  final Set<String> _scheduledIds = <String>{};
  bool _initialized = false;
  bool _hasPromptedPermission = false;
  ReminderNotificationPermissionStatus _permissionStatus =
      ReminderNotificationPermissionStatus.unknown;

  AndroidFlutterLocalNotificationsPlugin? get _androidPlugin =>
      _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  @override
  int get syncedCount => _scheduledIds.length;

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
    AndroidScheduleMode scheduleMode,
  ) async {
    final scheduledDate = tz.TZDateTime.from(
      reminder.remindAt.toUtc(),
      tz.UTC,
    );
    try {
      await _plugin.zonedSchedule(
        id: reminderNotificationId(reminder.id),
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
      _scheduledIds.add(reminder.id);
    } catch (_) {
      _scheduledIds.remove(reminder.id);
    }
  }

  Future<void> _cancelAllScheduled() async {
    final existingIds = _scheduledIds.toList(growable: false);
    for (final id in existingIds) {
      await cancelReminder(id);
    }
  }

  @override
  Future<void> scheduleReminder(ReminderItem reminder, {DateTime? now}) async {
    await initialize();
    final referenceNow = (now ?? DateTime.now()).toUtc();
    if (!_isActiveFutureReminder(reminder, referenceNow)) {
      await cancelReminder(reminder.id);
      return;
    }

    final granted = await _ensurePermission(allowPrompt: true);
    if (!granted) {
      await cancelReminder(reminder.id);
      return;
    }

    final scheduleMode = await _resolveScheduleMode();
    await _scheduleSingle(reminder, scheduleMode);
  }

  @override
  Future<void> cancelReminder(String reminderId) async {
    if (_androidPlugin != null &&
        _permissionStatus != ReminderNotificationPermissionStatus.unsupported) {
      try {
        await _plugin.cancel(id: reminderNotificationId(reminderId));
      } catch (_) {
        // Ignore native channel failures in headless or non-Android environments.
      }
    }
    _scheduledIds.remove(reminderId);
  }

  @override
  Future<void> syncReminders(
    List<ReminderItem> reminders, {
    DateTime? now,
    bool allowPermissionPrompt = true,
  }) async {
    await initialize();
    final referenceNow = (now ?? DateTime.now()).toUtc();
    final activeReminders = <ReminderItem>[];
    final activeIds = <String>{};

    for (final reminder in reminders) {
      if (_isActiveFutureReminder(reminder, referenceNow)) {
        activeReminders.add(reminder);
        activeIds.add(reminder.id);
      } else {
        await cancelReminder(reminder.id);
      }
    }

    if (activeReminders.isEmpty) {
      await refreshPermissionStatus();
      await _cancelAllScheduled();
      return;
    }

    final granted = await _ensurePermission(allowPrompt: allowPermissionPrompt);
    if (!granted) {
      await _cancelAllScheduled();
      return;
    }

    final scheduleMode = await _resolveScheduleMode();
    for (final reminder in activeReminders) {
      await _scheduleSingle(reminder, scheduleMode);
    }

    final staleIds = _scheduledIds
        .where((id) => !activeIds.contains(id))
        .toList(growable: false);
    for (final staleId in staleIds) {
      await cancelReminder(staleId);
    }
  }
}

class InMemoryReminderNotificationScheduler
    implements ReminderNotificationScheduler {
  final Map<String, DateTime> _scheduled = <String, DateTime>{};
  final List<String> _cancelledIds = <String>[];
  ReminderNotificationPermissionStatus _permissionStatus =
      ReminderNotificationPermissionStatus.granted;

  Map<String, DateTime> get scheduled =>
      Map<String, DateTime>.unmodifiable(_scheduled);

  List<String> get cancelledIds => List<String>.unmodifiable(_cancelledIds);

  @override
  int get syncedCount => _scheduled.length;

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
