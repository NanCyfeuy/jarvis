import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../models/domain_models.dart';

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

  Future<void> syncReminders(List<ReminderItem> reminders, {DateTime? now});

  int get syncedCount;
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

  @override
  int get syncedCount => _scheduledIds.length;

  @override
  Future<void> initialize() async {
    if (_initialized) {
      return;
    }
    if (!_tzInitialized) {
      tz_data.initializeTimeZones();
      _tzInitialized = true;
    }
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        ),
      );
    } catch (_) {
      // Ignore native channel failures in headless or non-Android environments.
    }
    _initialized = true;
  }

  @override
  Future<void> scheduleReminder(ReminderItem reminder, {DateTime? now}) async {
    await initialize();
    final referenceNow = (now ?? DateTime.now()).toUtc();
    if (!_isActiveFutureReminder(reminder, referenceNow)) {
      await cancelReminder(reminder.id);
      return;
    }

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
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        title: 'JARVIS Reminder',
        body: reminder.title,
        payload: reminder.id,
      );
    } catch (_) {
      // Keep local tracking consistent even if native channel is unavailable.
    }
    _scheduledIds.add(reminder.id);
  }

  @override
  Future<void> cancelReminder(String reminderId) async {
    try {
      await _plugin.cancel(id: reminderNotificationId(reminderId));
    } catch (_) {
      // Ignore native channel failures in headless or non-Android environments.
    }
    _scheduledIds.remove(reminderId);
  }

  @override
  Future<void> syncReminders(
    List<ReminderItem> reminders, {
    DateTime? now,
  }) async {
    await initialize();
    final referenceNow = (now ?? DateTime.now()).toUtc();
    final activeIds = <String>{};

    for (final reminder in reminders) {
      if (_isActiveFutureReminder(reminder, referenceNow)) {
        activeIds.add(reminder.id);
        await scheduleReminder(reminder, now: referenceNow);
      } else {
        await cancelReminder(reminder.id);
      }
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

  Map<String, DateTime> get scheduled =>
      Map<String, DateTime>.unmodifiable(_scheduled);

  List<String> get cancelledIds => List<String>.unmodifiable(_cancelledIds);

  @override
  int get syncedCount => _scheduled.length;

  @override
  Future<void> initialize() async {}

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
