import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../assistant_name.dart';
import '../l10n.dart';
import '../models/domain_models.dart';
import '../storage/token_storage.dart';
import 'alarm_plan.dart';
import 'focus_status.dart';
import 'notification_privacy.dart';
import 'notification_sounds.dart';
import 'notification_target.dart';
import 'reminder_actions.dart';
import 'routine_alerts.dart';

enum ReminderNotificationPermissionStatus {
  unknown,
  granted,
  denied,
  unsupported,
}

const int kDailyBriefingNotificationId = 200001;

/// Starts the group key of a stack, one for each kind of notification. Android
/// code of the app posts the summaries and knows this name.
const String kNotificationGroupPrefix = 'jarvis_group_';

/// The tag of those summaries.
const String kNotificationSummaryTag = 'jarvis_group';

/// How long a notification stays that tells about one day.
const Duration _dayLife = Duration(hours: 24);

int reminderNotificationId(String reminderId) {
  var hash = 0x811C9DC5;
  for (final unit in reminderId.codeUnits) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  final id = hash & 0x7FFFFFFF;
  return id == 0 ? 1 : id;
}

/// Most alarms one reminder can hold, one per coming time.
const int kMaxAlarmsPerReminder = 7;

/// Most alarms a sync sets, to stay under the Android limit.
const int kMaxReminderAlarms = 300;

/// Stable id of the alarm for the [index]th coming time of a reminder.
int reminderAlarmId(String reminderId, int index) =>
    reminderNotificationId(index == 0 ? reminderId : '$reminderId#$index');

/// Stable id of the alarm for a reminder the user postponed.
int reminderSnoozeId(String reminderId) =>
    reminderNotificationId('$reminderId#snooze');

/// Runs without the app when the user taps a button of a notification.
@pragma('vm:entry-point')
Future<void> onReminderAction(NotificationResponse response) async {
  DartPluginRegistrant.ensureInitialized();
  final storage = SecureTokenStorage();
  await loadAppLanguage(storage);
  await loadAssistantName(storage);
  await loadNotificationPrivacy(storage);
  await loadNotificationSounds(storage);
  await handleReminderAction(
    response,
    LocalReminderNotificationService(),
    storage,
    DateTime.now(),
  );
}

@visibleForTesting
Future<void> handleReminderAction(
  NotificationResponse response,
  LocalReminderNotificationService notifications,
  TokenStorage storage,
  DateTime now,
) async {
  final reminder = ReminderPayload.parse(response.payload);
  if (reminder == null) {
    return;
  }
  switch (response.actionId) {
    case kReminderDoneActionId:
      await storage.addFinishedReminder(reminder.reminderId, now);
    case kReminderSnoozeActionId:
      await notifications.snooze(reminder, now);
  }
  await notifications.dropEmptyStacks();
}

/// What the notification is about that the user touched, also when that started
/// the app. Who opens it sets this back.
final ValueNotifier<NotificationTarget?> wantedTarget =
    ValueNotifier<NotificationTarget?>(null);

/// Whether the user touched the notification for the summary of the week, also
/// when that started the app. Who opens the page sets it back.
final ValueNotifier<bool> weeklySummaryIsWanted = ValueNotifier<bool>(false);

/// Whether the user touched the notification for the end of a focus session.
/// Works like [weeklySummaryIsWanted].
final ValueNotifier<bool> focusIsWanted = ValueNotifier<bool>(false);

/// Whether the user touched the notification for flash cards that wait. Works
/// like [weeklySummaryIsWanted].
final ValueNotifier<bool> cardsAreWanted = ValueNotifier<bool>(false);

void onNotificationOpened(NotificationResponse response) {
  if (response.payload?.startsWith(kWeeklyAlertPayloadPrefix) ?? false) {
    weeklySummaryIsWanted.value = true;
  } else if (response.payload?.startsWith(kFocusAlertPayloadPrefix) ?? false) {
    focusIsWanted.value = true;
  } else if (response.payload?.startsWith(kCardAlertPayloadPrefix) ?? false) {
    cardsAreWanted.value = true;
  } else {
    wantedTarget.value = NotificationTarget.of(
      response.payload,
      DateTime.now(),
    );
  }
}

/// Drops what the user touched before the sign-in, as it may belong to someone
/// else.
void forgetOpenedNotifications() {
  wantedTarget.value = null;
  weeklySummaryIsWanted.value = false;
  focusIsWanted.value = false;
  cardsAreWanted.value = false;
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

  /// Replaces the alarms of all routines. It never asks for permission.
  Future<void> setRoutineAlerts(List<RepeatingAlert> alerts);

  /// Replaces the alarms of all habits, and asks for permission to ring.
  Future<void> setHabitAlerts(List<RepeatingAlert> alerts);

  /// Replaces the alarms of all classes, and asks for permission to ring.
  Future<void> setClassAlerts(List<RepeatingAlert> alerts);

  /// Replaces the alarms of all workouts, and asks for permission to ring.
  Future<void> setWorkoutAlerts(List<RepeatingAlert> alerts);

  /// Replaces the alarm for the summary of the week, and asks for permission to
  /// ring.
  Future<void> setWeeklyAlerts(List<RepeatingAlert> alerts);

  /// Replaces the alarm for the end of a focus session, and asks for permission
  /// to ring.
  Future<void> setFocusAlerts(List<RepeatingAlert> alerts);

  /// Shows the session or the break that runs or is paused, without a sound.
  /// Null takes it away. It never asks for permission.
  Future<void> setFocusStatus(FocusStatus? status);

  /// Shows the rest of a training that runs, without a sound. Null takes it
  /// away. It never asks for permission.
  Future<void> setRestStatus(FocusStatus? status);

  /// Replaces the alarm for the end of a rest. It never asks for permission.
  Future<void> setRestAlerts(List<RepeatingAlert> alerts);

  /// Replaces the alarms for flash cards that wait, and asks for permission to
  /// ring.
  Future<void> setCardAlerts(List<RepeatingAlert> alerts);

  Future<ReminderNotificationPermissionStatus> refreshPermissionStatus();

  Future<bool> requestPermissionOrOpenSettings();

  /// Asks for the permission to ring on the minute. The alarms that are set
  /// have to be set again afterwards.
  Future<void> requestExactAlarms();

  /// What this phone will ring, compared with what the app asked for.
  Future<AlarmPlan> readPlan({DateTime? now});

  int get syncedCount;

  int get lifecycleEpoch;

  ReminderNotificationPermissionStatus get permissionStatus;
}

List<DateTime> _alarmTimes(ReminderItem reminder, DateTime referenceNow) {
  if (reminder.status != 'scheduled') {
    return const <DateTime>[];
  }
  return reminder
      .upcomingTimes(referenceNow)
      .take(kMaxAlarmsPerReminder)
      .toList(growable: false);
}

/// [life] ends when the next time of the same reminder comes.
typedef _Alarm = ({
  ReminderItem reminder,
  int index,
  DateTime time,
  Duration? life,
});

List<_Alarm> _alarmsOf(ReminderItem reminder, DateTime referenceNow) {
  if (reminder.status != 'scheduled') {
    return const <_Alarm>[];
  }
  final times = reminder.upcomingTimes(referenceNow);
  return [
    for (var i = 0; i < times.length && i < kMaxAlarmsPerReminder; i++)
      (
        reminder: reminder,
        index: i,
        time: times[i],
        life: i + 1 < times.length ? times[i + 1].difference(times[i]) : null,
      ),
  ];
}

class LocalReminderNotificationService
    implements ReminderNotificationScheduler {
  LocalReminderNotificationService({FlutterLocalNotificationsPlugin? plugin})
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  /// Behind the small icon and on the buttons.
  static const _brand = Color(0xFF2456E6);

  /// The name, the sound and the rest of [channel] with the sound of [choice].
  static AndroidNotificationDetails _detailsOf(
    AlertChannel channel,
    SoundChoice choice, {
    required String icon,
    String? subText,
    AndroidNotificationCategory? category,
    StyleInformation? style,
    List<AndroidNotificationAction>? actions,
    DateTime? when,
    Duration? life,
  }) {
    final id = choice.channelId(channel);
    final namesake = channel.namesakeOf(id);
    return AndroidNotificationDetails(
      id,
      namesake.label,
      channelDescription: namesake.description,
      icon: icon,
      color: _brand,
      subText: subText,
      category: category,
      styleInformation: style,
      // Used when the plugin has to make the channel, and before Android 8.
      playSound: choice.played.isAudible,
      sound: choice.played.source,
      importance: channel.importance,
      priority: channel.importance == Importance.high
          ? Priority.high
          : Priority.defaultPriority,
      actions: actions,
      groupKey: '$kNotificationGroupPrefix${channel.group.name}',
      // Without a time Android takes the one at which it rings.
      when: when?.millisecondsSinceEpoch,
      timeoutAfter: life?.inMilliseconds,
    );
  }

  static AndroidNotificationDetails _reminderDetails(
    AlertChannel channel,
    SoundChoice choice, {
    required DateTime when,
    Duration? life,
  }) => _detailsOf(
    channel,
    choice,
    when: when,
    life: life,
    icon: 'ic_notify_reminder',
    subText: tr('Reminder', 'Pengingat'),
    category: AndroidNotificationCategory.reminder,
    actions: <AndroidNotificationAction>[
      AndroidNotificationAction(kReminderDoneActionId, tr('Done', 'Selesai')),
      AndroidNotificationAction(
        kReminderSnoozeActionId,
        tr('Snooze 10 min', 'Tunda 10 menit'),
      ),
    ],
  );

  /// Hands a notification with the chosen sound to the plugin. The plugin
  /// refuses one whose sound is not in the app, so that gets the default.
  static Future<void> _withSound(
    AlertChannel channel,
    AndroidNotificationDetails Function(SoundChoice choice) detailsOf,
    Future<void> Function(NotificationDetails details) send,
  ) async {
    try {
      await send(
        NotificationDetails(android: detailsOf(soundOf(channel.group))),
      );
    } on PlatformException catch (error) {
      if (error.code != 'invalid_sound') {
        rethrow;
      }
      await send(NotificationDetails(android: detailsOf(const SoundChoice())));
    }
  }

  static String _shownTitle(String title) =>
      hidesNotificationContents.value ? assistantName : title;

  /// Stands for the contents that are hidden.
  static String? get _hint => hidesNotificationContents.value
      ? tr(
          'Open $assistantName to see it',
          'Buka $assistantName untuk melihatnya',
        )
      : null;

  static String _reminderBody(DateTime time) =>
      _hint ?? tr('At ', 'Pukul ') + formatTime(time);

  static bool _tzInitialized = false;
  static int _cancelEpoch = 0;

  final FlutterLocalNotificationsPlugin _plugin;
  final Set<String> _scheduledIds = <String>{};

  /// What was asked for: the alarms of reminders by reminder, all others by the
  /// prefix of their kind.
  final Map<String, List<PlannedAlarm>> _wantedReminders =
      <String, List<PlannedAlarm>>{};
  final Map<String, List<PlannedAlarm>> _wantedAlerts =
      <String, List<PlannedAlarm>>{};

  /// Counts cancellations per reminder, so that work started earlier stops.
  final Map<String, int> _generations = <String, int>{};
  Future<void> _alertWork = Future<void>.value();
  bool _initialized = false;
  Future<void>? _initializing;
  bool _hasPromptedPermission = false;
  ReminderNotificationPermissionStatus _permissionStatus =
      ReminderNotificationPermissionStatus.unknown;

  AndroidFlutterLocalNotificationsPlugin? get _androidPlugin {
    try {
      return _plugin
          .resolvePlatformSpecificImplementation<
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

  /// Shared by those who ask at the same time, as each run would open the
  /// notification that started the app.
  @override
  Future<void> initialize() => _initialized
      ? Future<void>.value()
      : _initializing ??= _initialize().whenComplete(
          () => _initializing = null,
        );

  Future<void> _initialize() async {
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
    // Android can report the same touch as a message and as the start.
    var isReported = false;
    try {
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('ic_notify_jarvis'),
        ),
        onDidReceiveNotificationResponse: (response) {
          isReported = true;
          onNotificationOpened(response);
        },
        onDidReceiveBackgroundNotificationResponse: onReminderAction,
      );
      final launch = await _plugin.getNotificationAppLaunchDetails();
      final opened = launch?.notificationResponse;
      if ((launch?.didNotificationLaunchApp ?? false) &&
          opened != null &&
          !isReported) {
        onNotificationOpened(opened);
      }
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

  @override
  Future<void> requestExactAlarms() async {
    try {
      await _androidPlugin?.requestExactAlarmsPermission();
    } catch (_) {
      // The page goes on saying that alarms may be late.
    }
  }

  @override
  Future<AlarmPlan> readPlan({DateTime? now}) async {
    await _alertWork;
    final permission = await refreshPermissionStatus();
    final isAllowed =
        permission == ReminderNotificationPermissionStatus.granted;
    final wanted = <PlannedAlarm>[
      ..._wantedReminders.values.expand((alarms) => alarms),
      ..._wantedAlerts.values.expand((alarms) => alarms),
    ];
    Map<String, String>? pending;
    if (permission != ReminderNotificationPermissionStatus.unsupported) {
      try {
        pending = {
          for (final request in await _plugin.pendingNotificationRequests())
            request.payload ?? '': _nameOf(request),
        };
      } catch (_) {
        // Said by [AlarmPlan.isReadable].
      }
    }
    return AlarmPlan(
      alarms: comparePlan(
        wanted: wanted,
        pending: pending,
        isAllowed: isAllowed,
        now: now ?? DateTime.now(),
      ),
      isAllowed: isAllowed,
      isSupported:
          permission != ReminderNotificationPermissionStatus.unsupported,
      isExact: await _resolveScheduleMode() == AndroidScheduleMode.alarmClock,
      isReadable: pending != null,
      isFull:
          _wantedReminders.values.fold(
            0,
            (sum, alarms) => sum + alarms.length,
          ) >
          kMaxReminderAlarms,
    );
  }

  /// The title may stand for contents that are hidden from others.
  static String _nameOf(PendingNotificationRequest request) {
    final reminder = ReminderPayload.parse(request.payload);
    final name = reminder?.title ?? '';
    return name.isEmpty ? request.title ?? '' : name;
  }

  Future<AndroidScheduleMode> _resolveScheduleMode() async {
    final androidPlugin = _androidPlugin;
    if (androidPlugin == null) {
      return AndroidScheduleMode.inexactAllowWhileIdle;
    }
    try {
      final exactAllowed =
          await androidPlugin.canScheduleExactNotifications() ?? false;
      // Some phones freeze an app soon after the user leaves it and hold back
      // its exact alarms until it is opened again, but not its alarm clocks.
      return exactAllowed
          ? AndroidScheduleMode.alarmClock
          : AndroidScheduleMode.inexactAllowWhileIdle;
    } catch (_) {
      return AndroidScheduleMode.inexactAllowWhileIdle;
    }
  }

  /// Rings again after [kReminderSnooze], also when the server is off.
  Future<void> snooze(ReminderPayload reminder, DateTime now) async {
    await initialize();
    final time = now.add(kReminderSnooze);
    final scheduleMode = await _resolveScheduleMode();
    final channel = _reminderChannel(isMoney: reminder.isMoney);
    await _withSound(
      channel,
      (choice) => _reminderDetails(channel, choice, when: time),
      (details) => _plugin.zonedSchedule(
        id: reminderSnoozeId(reminder.reminderId),
        scheduledDate: tz.TZDateTime.from(time, tz.UTC),
        notificationDetails: details,
        androidScheduleMode: scheduleMode,
        title: _shownTitle(reminder.title),
        body: _reminderBody(time),
        payload: markAlarmTime(
          ReminderPayload(
            reminderId: reminder.reminderId,
            title: reminder.title,
            isSnoozed: true,
            isMoney: reminder.isMoney,
            target: reminder.target,
          ).encode(),
          time,
          AlarmRepeat.once,
        ),
      ),
    );
  }

  static AlertChannel _reminderChannel({required bool isMoney}) =>
      isMoney ? AlertChannel.money : AlertChannel.reminders;

  /// What [reminder] belongs to, or null.
  static NotificationTarget? targetOf(ReminderItem reminder) {
    for (final (kind, id) in [
      (TargetKind.task, reminder.taskId),
      (TargetKind.note, reminder.noteId),
      (TargetKind.debt, reminder.debtId),
      (TargetKind.subscription, reminder.recurringId),
      (TargetKind.event, reminder.eventId),
    ]) {
      if (id != null) {
        return NotificationTarget(kind, id);
      }
    }
    return null;
  }

  static bool _isMoney(ReminderItem reminder) =>
      reminder.debtId != null || reminder.recurringId != null;

  static String _payloadOf(ReminderItem reminder) => ReminderPayload(
    reminderId: reminder.id,
    title: reminder.title,
    isMoney: _isMoney(reminder),
    target: targetOf(reminder),
  ).encode();

  static PlannedAlarm _planned(_Alarm alarm) => PlannedAlarm(
    payload: _payloadOf(alarm.reminder),
    name: alarm.reminder.title,
    time: alarm.time,
    isSet: false,
  );

  /// Returns false when the platform refused the alarm.
  Future<bool> _scheduleAlarm(
    _Alarm alarm,
    AndroidScheduleMode scheduleMode,
  ) async {
    try {
      final channel = _reminderChannel(isMoney: _isMoney(alarm.reminder));
      await _withSound(
        channel,
        (choice) => _reminderDetails(
          channel,
          choice,
          when: alarm.time,
          life: alarm.life,
        ),
        (details) => _plugin.zonedSchedule(
          id: reminderAlarmId(alarm.reminder.id, alarm.index),
          scheduledDate: tz.TZDateTime.from(alarm.time, tz.UTC),
          notificationDetails: details,
          androidScheduleMode: scheduleMode,
          title: _shownTitle(alarm.reminder.title),
          body: _reminderBody(alarm.time),
          payload: markAlarmTime(
            _payloadOf(alarm.reminder),
            alarm.time,
            AlarmRepeat.once,
          ),
        ),
      );
      return true;
    } catch (error) {
      // The reminder drops out of the synced count, which the app reports.
      debugPrint('Unable to schedule a reminder alarm: $error');
      return false;
    }
  }

  /// Sets [alarms] in order. A reminder counts as synced when all of its alarms
  /// were set.
  Future<void> _scheduleAlarms(
    List<_Alarm> alarms,
    AndroidScheduleMode scheduleMode, {
    required int expectedEpoch,
    required bool Function(String reminderId) isCancelled,
  }) async {
    final failed = <String>{};
    for (final alarm in alarms) {
      if (_cancelEpoch != expectedEpoch) {
        return;
      }
      final reminderId = alarm.reminder.id;
      if (isCancelled(reminderId)) {
        continue;
      }
      final scheduled = await _scheduleAlarm(alarm, scheduleMode);
      if (_cancelEpoch != expectedEpoch) {
        await _cancelNotificationId(reminderAlarmId(reminderId, alarm.index));
        _scheduledIds.remove(reminderId);
        return;
      }
      // A cancellation made meanwhile reaches the platform after this alarm.
      if (isCancelled(reminderId)) {
        continue;
      }
      if (!scheduled) {
        failed.add(reminderId);
        _scheduledIds.remove(reminderId);
      } else if (!failed.contains(reminderId)) {
        _scheduledIds.add(reminderId);
      }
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

  /// Removes every alarm and every notification on the screen.
  Future<void> _cancelEverything() async {
    final ids = <int>{
      for (final id in _scheduledIds)
        for (var i = 0; i < kMaxAlarmsPerReminder; i++) reminderAlarmId(id, i),
      for (final request in await _pendingRequests()) request.id,
    };
    for (final id in ids) {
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

  /// Removes the coming alarms of the reminders. Notifications on the screen
  /// stay, because a sync can run right after a reminder rang.
  Future<void> _cancelPlannedAlarms() async {
    final ids = <int>{
      for (final id in _scheduledIds)
        for (var i = 0; i < kMaxAlarmsPerReminder; i++) reminderAlarmId(id, i),
      for (final request in await _pendingRequests())
        if (!_isSetElsewhere(request)) request.id,
    };
    for (final id in ids) {
      await _cancelNotificationId(id);
    }
    _scheduledIds.clear();
  }

  static bool _belongsTo(PendingNotificationRequest request, String prefix) =>
      request.payload?.startsWith(prefix) ?? false;

  /// A sync of the reminders leaves these alarms alone.
  bool _isSetElsewhere(PendingNotificationRequest request) =>
      _belongsTo(request, kRoutineAlertPayloadPrefix) ||
      _belongsTo(request, kHabitAlertPayloadPrefix) ||
      _belongsTo(request, kClassAlertPayloadPrefix) ||
      _belongsTo(request, kWorkoutAlertPayloadPrefix) ||
      _belongsTo(request, kWeeklyAlertPayloadPrefix) ||
      _belongsTo(request, kFocusAlertPayloadPrefix) ||
      _belongsTo(request, kRestAlertPayloadPrefix) ||
      _belongsTo(request, kCardAlertPayloadPrefix) ||
      (ReminderPayload.parse(request.payload)?.isSnoozed ?? false);

  @override
  Future<void> setRoutineAlerts(List<RepeatingAlert> alerts) => _replaceAlerts(
    alerts,
    prefix: kRoutineAlertPayloadPrefix,
    body: tr(
      'This routine is due. Tap to open $assistantName and run it.',
      'Waktunya rutinitas ini. Ketuk untuk membuka $assistantName dan menjalankannya.',
    ),
    channel: AlertChannel.routines,
    icon: 'ic_notify_routine',
    life: _dayLife,
  );

  @override
  Future<void> setHabitAlerts(List<RepeatingAlert> alerts) => _replaceAlerts(
    alerts,
    prefix: kHabitAlertPayloadPrefix,
    body: tr('Time for your habit', 'Waktunya kebiasaan Anda'),
    channel: AlertChannel.habits,
    life: _dayLife,
    icon: 'ic_notify_habit',
    category: AndroidNotificationCategory.reminder,
    askPermission: true,
  );

  @override
  Future<void> setClassAlerts(List<RepeatingAlert> alerts) => _replaceAlerts(
    alerts,
    prefix: kClassAlertPayloadPrefix,
    body: tr('Your class starts soon', 'Kelas Anda segera mulai'),
    channel: AlertChannel.classes,
    life: _dayLife,
    icon: 'ic_class',
    category: AndroidNotificationCategory.event,
    askPermission: true,
  );

  @override
  Future<void> setWorkoutAlerts(List<RepeatingAlert> alerts) => _replaceAlerts(
    alerts,
    prefix: kWorkoutAlertPayloadPrefix,
    body: tr('Time for your workout', 'Waktunya olahraga'),
    channel: AlertChannel.workouts,
    life: _dayLife,
    icon: 'ic_workout',
    category: AndroidNotificationCategory.reminder,
    askPermission: true,
  );

  @override
  Future<void> setWeeklyAlerts(List<RepeatingAlert> alerts) => _replaceAlerts(
    alerts,
    prefix: kWeeklyAlertPayloadPrefix,
    body: tr(
      'See what you did this week and what comes next.',
      'Lihat hasil minggu ini dan yang menunggu minggu depan.',
    ),
    channel: AlertChannel.weekly,
    icon: 'ic_notify_summary',
    askPermission: true,
  );

  @override
  Future<void> setFocusAlerts(List<RepeatingAlert> alerts) => _replaceAlerts(
    alerts,
    prefix: kFocusAlertPayloadPrefix,
    body: tr('The time is up', 'Waktunya habis'),
    channel: AlertChannel.focus,
    icon: 'ic_notify_focus',
    category: AndroidNotificationCategory.alarm,
    askPermission: true,
  );

  @override
  Future<void> setRestAlerts(List<RepeatingAlert> alerts) => _replaceAlerts(
    alerts,
    prefix: kRestAlertPayloadPrefix,
    body: tr('Time for the next set', 'Waktunya set berikutnya'),
    channel: AlertChannel.rest,
    icon: 'ic_workout',
    category: AndroidNotificationCategory.alarm,
  );

  @override
  Future<void> setCardAlerts(List<RepeatingAlert> alerts) => _replaceAlerts(
    alerts,
    prefix: kCardAlertPayloadPrefix,
    body: tr(
      'A few minutes now keep them in mind.',
      'Beberapa menit sekarang membuatnya tetap ingat.',
    ),
    channel: AlertChannel.cards,
    life: _dayLife,
    icon: 'ic_notify_cards',
    category: AndroidNotificationCategory.reminder,
    askPermission: true,
  );

  Future<void> _replaceAlerts(
    List<RepeatingAlert> alerts, {
    required String prefix,
    required String body,
    required AlertChannel channel,
    required String icon,
    AndroidNotificationCategory? category,
    bool askPermission = false,
    Duration? life,
  }) =>
      // One at a time, so that an earlier call cannot add alarms after a later
      // one removed them.
      _alertWork = _alertWork
          .then(
            (_) => _setAlerts(
              alerts,
              prefix,
              body,
              channel,
              (choice, alert) => _detailsOf(
                channel,
                choice,
                icon: icon,
                category: category,
                // The stored time of a repeating alarm would stay the first.
                when: alert.repeats ? null : alert.firstTime,
                life: life,
              ),
              askPermission,
            ),
          )
          .catchError((_) {});

  Future<void> _setAlerts(
    List<RepeatingAlert> alerts,
    String prefix,
    String body,
    AlertChannel channel,
    AndroidNotificationDetails Function(
      SoundChoice choice,
      RepeatingAlert alert,
    )
    detailsOf,
    bool askPermission,
  ) async {
    final startEpoch = _cancelEpoch;
    _wantedAlerts[prefix] = [
      for (final alert in alerts)
        PlannedAlarm(
          payload: alert.payload,
          name: alert.name,
          time: alert.firstTime,
          repeat: alert.repeat,
          isSet: false,
        ),
    ];
    await initialize();
    final old = {
      for (final request in await _pendingRequests())
        if (_belongsTo(request, prefix)) request.id,
    };
    if (alerts.isNotEmpty &&
        await _ensurePermission(allowPrompt: askPermission)) {
      final scheduleMode = await _resolveScheduleMode();
      for (final alert in alerts) {
        if (_cancelEpoch != startEpoch) {
          return;
        }
        // The end of a session takes the place of the one before.
        final id = reminderNotificationId(
          prefix == kFocusAlertPayloadPrefix ||
                  prefix == kRestAlertPayloadPrefix
              ? prefix
              : '${alert.payload}:'
                    '${alert.repeats ? alert.weekday : alert.firstTime.toIso8601String()}',
        );
        // It takes the place of the old one, which stays when this fails.
        old.remove(id);
        try {
          await _withSound(
            channel,
            (choice) => detailsOf(choice, alert),
            (details) => _plugin.zonedSchedule(
              id: id,
              scheduledDate: alert.firstTime,
              notificationDetails: details,
              androidScheduleMode: scheduleMode,
              matchDateTimeComponents: !alert.repeats
                  ? null
                  : alert.weekday == null
                  ? DateTimeComponents.time
                  : DateTimeComponents.dayOfWeekAndTime,
              title: _shownTitle(alert.name),
              body: hidesNotificationContents.value ? body : alert.body ?? body,
              payload: markAlarmTime(
                alert.payload,
                alert.firstTime,
                alert.repeat,
              ),
            ),
          );
        } catch (error) {
          debugPrint('Unable to set an alarm: $error');
        }
      }
    }
    for (final id in old) {
      await _cancelNotificationId(id);
    }
  }

  @override
  Future<void> scheduleReminder(ReminderItem reminder, {DateTime? now}) async {
    final startEpoch = _cancelEpoch;
    await initialize();
    if (_cancelEpoch != startEpoch) {
      return;
    }
    final referenceNow = (now ?? DateTime.now()).toUtc();
    // Clears every alarm first, so none is left over from an earlier rule.
    final cleared = cancelReminder(reminder.id);
    final generation = _generations[reminder.id];
    bool isCancelled(String id) => _generations[id] != generation;
    await cleared;
    if (_cancelEpoch != startEpoch) {
      return;
    }
    final alarms = _alarmsOf(reminder, referenceNow);
    if (alarms.isEmpty) {
      return;
    }
    if (!isCancelled(reminder.id)) {
      _wantedReminders[reminder.id] = [
        for (final alarm in alarms) _planned(alarm),
      ];
    }

    final granted = await _ensurePermission(allowPrompt: true);
    if (_cancelEpoch != startEpoch || !granted) {
      return;
    }

    final scheduleMode = await _resolveScheduleMode();
    if (_cancelEpoch != startEpoch) {
      return;
    }
    await _scheduleAlarms(
      alarms,
      scheduleMode,
      expectedEpoch: startEpoch,
      isCancelled: isCancelled,
    );
  }

  @override
  Future<void> cancelReminder(String reminderId) async {
    _generations[reminderId] = (_generations[reminderId] ?? 0) + 1;
    _scheduledIds.remove(reminderId);
    _wantedReminders.remove(reminderId);
    for (var i = 0; i < kMaxAlarmsPerReminder; i++) {
      await _cancelNotificationId(reminderAlarmId(reminderId, i));
    }
    await _cancelNotificationId(reminderSnoozeId(reminderId));
    await dropEmptyStacks();
  }

  /// Android keeps the summary of a stack after the app removed the last
  /// notification in it.
  Future<void> dropEmptyStacks() async {
    final androidPlugin = _androidPlugin;
    if (androidPlugin == null ||
        _permissionStatus == ReminderNotificationPermissionStatus.unsupported) {
      return;
    }
    try {
      final shown = await androidPlugin.getActiveNotifications();
      final used = {
        for (final notification in shown)
          if (notification.tag != kNotificationSummaryTag) notification.groupKey,
      };
      for (final summary in shown) {
        if (summary.tag == kNotificationSummaryTag &&
            !used.contains(summary.groupKey)) {
          await androidPlugin.cancel(id: summary.id!, tag: summary.tag);
        }
      }
    } catch (_) {
      // The user can swipe it away.
    }
  }

  static const _focusStatusChannel = MethodChannel('jarvis/focus_status');

  @override
  Future<void> setFocusStatus(FocusStatus? status) async {
    final startEpoch = _cancelEpoch;
    await initialize();
    if (status != null &&
        (await refreshPermissionStatus() !=
                ReminderNotificationPermissionStatus.granted ||
            _cancelEpoch != startEpoch)) {
      return;
    }
    if (status == null) {
      await _hideFocusStatus();
      return;
    }
    final hidden = hidesNotificationContents.value;
    await _callFocusStatus('show', {
      'title': _shownTitle(status.title),
      'text': hidden ? _hint : status.text,
      'shortText': status.endsAt == null ? tr('Paused', 'Jeda') : null,
      'endsAt': status.endsAt?.millisecondsSinceEpoch,
      'payload': '$kFocusAlertPayloadPrefix${status.sessionId}',
      'channelName': tr('Running focus session', 'Sesi fokus berjalan'),
      'channelDescription': tr(
        'Shows the time left, without a sound',
        'Menampilkan sisa waktu, tanpa bunyi',
      ),
    });
  }

  Future<void> _hideFocusStatus() => _callFocusStatus('cancel');

  static const _restKind = {'kind': 'rest'};

  @override
  Future<void> setRestStatus(FocusStatus? status) async {
    final startEpoch = _cancelEpoch;
    await initialize();
    if (status == null) {
      await _callFocusStatus('cancel', _restKind);
      return;
    }
    if (await refreshPermissionStatus() !=
            ReminderNotificationPermissionStatus.granted ||
        _cancelEpoch != startEpoch) {
      return;
    }
    await _callFocusStatus('show', {
      ..._restKind,
      'title': _shownTitle(status.title),
      'text': hidesNotificationContents.value ? _hint : status.text,
      'endsAt': status.endsAt?.millisecondsSinceEpoch,
      'payload': '$kRestAlertPayloadPrefix${status.sessionId}',
      'channelName': tr('Running rest', 'Istirahat berjalan'),
      'channelDescription': tr(
        'Shows the time left, without a sound',
        'Menampilkan sisa waktu, tanpa bunyi',
      ),
    });
  }

  Future<void> _callFocusStatus(String method, [Object? arguments]) async {
    if (_androidPlugin == null) {
      return;
    }
    try {
      await _focusStatusChannel.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      // An engine without a window of the app cannot show it.
    } on PlatformException catch (error) {
      debugPrint('Unable to show the focus session: $error');
    }
  }

  @override
  Future<void> cancelAllReminders() async {
    _cancelEpoch++;
    _wantedReminders.clear();
    _wantedAlerts.clear();
    await initialize();
    await _cancelEverything();
    await _hideFocusStatus();
    await _callFocusStatus('cancel', _restKind);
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
    final shownBody = _hint ?? body;
    try {
      await _withSound(
        AlertChannel.briefings,
        (choice) => _detailsOf(
          AlertChannel.briefings,
          choice,
          icon: 'ic_notify_summary',
          life: _dayLife,
          // Opens to the whole text.
          style: BigTextStyleInformation(shownBody),
        ),
        (details) => _plugin.show(
          id: kDailyBriefingNotificationId,
          title: _shownTitle(title),
          body: shownBody,
          notificationDetails: details,
          payload: payload,
        ),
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
    final startGenerations = Map<String, int>.of(_generations);
    bool isCancelled(String id) => _generations[id] != startGenerations[id];
    await initialize();
    if (_cancelEpoch != startEpoch) {
      return;
    }
    final referenceNow = (now ?? DateTime.now()).toUtc();
    final alarms = <_Alarm>[];

    for (final reminder in reminders) {
      final coming = _alarmsOf(reminder, referenceNow);
      if (coming.isNotEmpty) {
        alarms.addAll(coming);
        continue;
      }
      if (reminder.isRepeating) {
        await cancelReminder(reminder.id);
      } else {
        // Its other alarms are found in the pending list below. One that is due
        // and still open may be on the screen right now.
        if (reminder.status != 'scheduled') {
          await _cancelNotificationId(reminderNotificationId(reminder.id));
          await _cancelNotificationId(reminderSnoozeId(reminder.id));
        }
        _scheduledIds.remove(reminder.id);
      }
      if (_cancelEpoch != startEpoch) {
        return;
      }
    }

    // A reminder that was changed meanwhile has its newer alarms already.
    _wantedReminders.removeWhere((id, _) => !isCancelled(id));
    for (final alarm in alarms) {
      if (!isCancelled(alarm.reminder.id)) {
        (_wantedReminders[alarm.reminder.id] ??= []).add(_planned(alarm));
      }
    }

    if (alarms.isEmpty) {
      await refreshPermissionStatus();
      if (_cancelEpoch != startEpoch) {
        return;
      }
      await _cancelPlannedAlarms();
      return;
    }

    final granted = await _ensurePermission(allowPrompt: allowPermissionPrompt);
    if (_cancelEpoch != startEpoch) {
      return;
    }
    if (!granted) {
      await _cancelPlannedAlarms();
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

    alarms.sort((a, b) => a.time.compareTo(b.time));
    final planned = alarms.take(kMaxReminderAlarms).toList(growable: false);
    final plannedIds = <String>{for (final alarm in planned) alarm.reminder.id};
    final plannedNotificationIds = <int>{
      for (final alarm in planned)
        reminderAlarmId(alarm.reminder.id, alarm.index),
    };

    await _scheduleAlarms(
      planned,
      scheduleMode,
      expectedEpoch: startEpoch,
      isCancelled: isCancelled,
    );
    if (_cancelEpoch != startEpoch) {
      return;
    }

    final staleNotificationIds = <int>{};
    final staleIds = _scheduledIds
        .where((id) => !plannedIds.contains(id) && !isCancelled(id))
        .toList(growable: false);
    for (final staleId in staleIds) {
      for (var i = 0; i < kMaxAlarmsPerReminder; i++) {
        staleNotificationIds.add(reminderAlarmId(staleId, i));
      }
      _scheduledIds.remove(staleId);
    }
    for (final request in pending) {
      final reminderId = ReminderPayload.parse(request.payload)?.reminderId;
      if (plannedNotificationIds.contains(request.id) ||
          _isSetElsewhere(request) ||
          (reminderId != null && isCancelled(reminderId))) {
        continue;
      }
      staleNotificationIds.add(request.id);
      if (!plannedIds.contains(reminderId)) {
        _scheduledIds.remove(reminderId);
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
  final Map<String, String> _titles = <String, String>{};
  final List<String> _cancelledIds = <String>[];
  final List<({String title, String body, String? payload})> _shownBriefings =
      <({String title, String body, String? payload})>[];
  List<RepeatingAlert> routineAlerts = const <RepeatingAlert>[];
  List<RepeatingAlert> habitAlerts = const <RepeatingAlert>[];
  List<RepeatingAlert> classAlerts = const <RepeatingAlert>[];
  List<RepeatingAlert> workoutAlerts = const <RepeatingAlert>[];
  List<RepeatingAlert> weeklyAlerts = const <RepeatingAlert>[];
  List<RepeatingAlert> focusAlerts = const <RepeatingAlert>[];
  List<RepeatingAlert> cardAlerts = const <RepeatingAlert>[];
  FocusStatus? focusStatus;
  FocusStatus? restStatus;
  List<RepeatingAlert> restAlerts = const <RepeatingAlert>[];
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
  Future<void> setRoutineAlerts(List<RepeatingAlert> alerts) async =>
      routineAlerts = alerts;

  @override
  Future<void> setHabitAlerts(List<RepeatingAlert> alerts) async =>
      habitAlerts = alerts;

  @override
  Future<void> setClassAlerts(List<RepeatingAlert> alerts) async =>
      classAlerts = alerts;

  @override
  Future<void> setWorkoutAlerts(List<RepeatingAlert> alerts) async =>
      workoutAlerts = alerts;

  @override
  Future<void> setWeeklyAlerts(List<RepeatingAlert> alerts) async =>
      weeklyAlerts = alerts;

  @override
  Future<void> setFocusAlerts(List<RepeatingAlert> alerts) async =>
      focusAlerts = alerts;

  @override
  Future<void> setFocusStatus(FocusStatus? status) async =>
      focusStatus = status;

  @override
  Future<void> setRestStatus(FocusStatus? status) async => restStatus = status;

  @override
  Future<void> setRestAlerts(List<RepeatingAlert> alerts) async =>
      restAlerts = alerts;

  @override
  Future<void> setCardAlerts(List<RepeatingAlert> alerts) async =>
      cardAlerts = alerts;

  @override
  Future<ReminderNotificationPermissionStatus>
  refreshPermissionStatus() async => _permissionStatus;

  @override
  Future<bool> requestPermissionOrOpenSettings() async {
    _permissionStatus = ReminderNotificationPermissionStatus.granted;
    return true;
  }

  @override
  Future<void> requestExactAlarms() async {}

  @override
  Future<AlarmPlan> readPlan({DateTime? now}) async {
    final isAllowed =
        _permissionStatus == ReminderNotificationPermissionStatus.granted;
    final wanted = [
      for (final MapEntry(key: id, value: time) in _scheduled.entries)
        PlannedAlarm(
          payload: ReminderPayload(
            reminderId: id,
            title: _titles[id]!,
          ).encode(),
          name: _titles[id]!,
          time: time,
          isSet: true,
        ),
      for (final alert in [
        ...routineAlerts,
        ...habitAlerts,
        ...classAlerts,
        ...workoutAlerts,
        ...weeklyAlerts,
        ...focusAlerts,
        ...restAlerts,
        ...cardAlerts,
      ])
        PlannedAlarm(
          payload: alert.payload,
          name: alert.name,
          time: alert.firstTime,
          repeat: alert.repeat,
          isSet: true,
        ),
    ];
    return AlarmPlan(
      alarms: comparePlan(
        wanted: wanted,
        pending: {
          for (final alarm in wanted)
            markAlarmTime(alarm.payload, alarm.time!, alarm.repeat): alarm.name,
        },
        isAllowed: isAllowed,
        now: now ?? DateTime.now(),
      ),
      isAllowed: isAllowed,
    );
  }

  @override
  Future<void> scheduleReminder(ReminderItem reminder, {DateTime? now}) async {
    _titles[reminder.id] = reminder.title;
    final referenceNow = (now ?? DateTime.now()).toUtc();
    final times = _alarmTimes(reminder, referenceNow);
    if (times.isNotEmpty) {
      _scheduled[reminder.id] = times.first;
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
    focusStatus = null;
    restStatus = null;
    restAlerts = const <RepeatingAlert>[];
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
      _titles[reminder.id] = reminder.title;
      final times = _alarmTimes(reminder, referenceNow);
      if (times.isNotEmpty) {
        activeIds.add(reminder.id);
        _scheduled[reminder.id] = times.first;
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
