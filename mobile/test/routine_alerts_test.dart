import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/background/proactive_sync_service.dart';
import 'package:jarvis_mobile/core/models/class_item.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/models/focus_models.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/notifications/routine_alerts.dart';
import 'package:jarvis_mobile/core/on_device/on_device_server.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;

const _channel = MethodChannel('dexterous.com/flutter/local_notifications');

class _FakeServer implements OnDeviceServer {
  @override
  bool get isSupported => true;

  @override
  Future<OnDeviceAddress> start() async =>
      const OnDeviceAddress(url: 'http://127.0.0.1:4000', appKey: 'k1');

  @override
  Future<void> restartApp() async {}
}

Map<String, dynamic> _routine(
  String id, {
  String? time = '07:30',
  List<int>? days,
  bool enabled = true,
  String trigger = 'schedule',
}) => {
  'id': id,
  'name': 'Routine $id',
  'trigger_type': trigger,
  'schedule_time': time,
  'schedule_days': days,
  'is_enabled': enabled,
};

UserPreferences _preferences({
  String zone = 'Asia/Makassar',
  Map<String, dynamic>? quiet,
}) => UserPreferences.fromJson({'timezone': zone, 'quiet_hours': quiet});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tz_data.initializeTimeZones();
  // Saturday 01:00 in Makassar, still Friday in UTC.
  final now = DateTime.utc(2026, 12, 25, 17);

  List<RepeatingAlert> plan(
    List<Map<String, dynamic>> routines, {
    UserPreferences? preferences,
  }) => planRoutineAlerts(
    routines.map(RoutineItem.fromJson).toList(),
    preferences ?? _preferences(),
    now,
  );

  group('plan', () {
    test('follows the clock and the weekdays of the account', () {
      final daily = plan([_routine('a')]).single;
      expect(daily.weekday, isNull);
      expect(daily.firstTime.toUtc(), DateTime.utc(2026, 12, 25, 23, 30));

      final passed = plan([_routine('a', time: '00:30')]).single;
      expect(passed.firstTime.toUtc(), DateTime.utc(2026, 12, 26, 16, 30));

      // Monday and Saturday, counted from Monday as 0.
      final weekly = plan([
        _routine('a', days: [0, 5]),
      ]);
      expect(weekly.map((alert) => alert.weekday), [1, 6]);
      expect(weekly.map((alert) => alert.firstTime.day), [28, 26]);

      final nextWeek = plan([
        _routine('a', time: '00:30', days: [5]),
      ]).single;
      expect(nextWeek.firstTime.month, 1);
      expect(nextWeek.firstTime.day, 2);
    });

    test('leaves out what does not run on time', () {
      expect(
        plan([
          _routine('a', enabled: false),
          _routine('b', trigger: 'manual'),
          _routine('c', time: null),
        ]),
        isEmpty,
      );
      final quiet = _preferences(quiet: {'start': '22:00', 'end': '07:00'});
      expect(
        plan([
          _routine('night', time: '06:59'),
          _routine('late', time: '22:00'),
          _routine('morning', time: '07:00'),
        ], preferences: quiet).map((alert) => alert.payload),
        ['routine:morning'],
      );
      final off = _preferences(
        quiet: {'enabled': false, 'start': '22:00', 'end': '07:00'},
      );
      expect(
        plan([_routine('night', time: '06:59')], preferences: off),
        hasLength(1),
      );
    });

    test('falls back to UTC as the server does', () {
      final alert = plan([
        _routine('a'),
      ], preferences: _preferences(zone: 'No/Where')).single;
      expect(alert.firstTime.toUtc(), DateTime.utc(2026, 12, 26, 7, 30));
    });
  });

  group('alarms', () {
    late Map<int, Map<Object?, Object?>> pending;
    late bool allowed;

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      pending = {};
      allowed = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, (call) async {
            switch (call.method) {
              case 'areNotificationsEnabled':
                return allowed;
              case 'canScheduleExactNotifications' || 'initialize':
                return true;
              case 'pendingNotificationRequests':
                return pending.values.toList();
              case 'zonedSchedule':
                final arguments = call.arguments as Map<Object?, Object?>;
                pending[arguments['id']! as int] = arguments;
              case 'cancel':
                pending.remove((call.arguments as Map)['id']);
              case 'cancelAll':
                pending.clear();
            }
            return null;
          });
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, null);
    });

    test('are replaced, and a reminder sync keeps them', () async {
      final service = LocalReminderNotificationService();
      await service.setRoutineAlerts(
        plan([
          _routine('a', days: [0, 5]),
          _routine('b'),
        ]),
      );
      expect(pending, hasLength(3));
      expect(
        pending.values.map((alarm) => alarm['matchDateTimeComponents']).toSet(),
        {
          DateTimeComponents.time.index,
          DateTimeComponents.dayOfWeekAndTime.index,
        },
      );

      await service.syncReminders(const []);
      expect(pending, hasLength(3), reason: 'no reminders at all');
      final reminder = ReminderItem.fromJson({
        'id': 'r1',
        'title': 'Call',
        // The plugin compares it with the real clock.
        'remind_at': DateTime.now()
            .add(const Duration(hours: 1))
            .toUtc()
            .toIso8601String(),
        'status': 'scheduled',
      });
      await service.syncReminders([reminder]);
      expect(pending, hasLength(4));

      await service.setRoutineAlerts(plan([_routine('b')]));
      expect(pending.values
          .map((alarm) => '${alarm['payload']}'.split('\n').first)
          .toSet(), {
        'routine:b',
        'r1',
      });
      unawaited(service.setRoutineAlerts(plan([_routine('a')])));
      await service.setRoutineAlerts(const []);
      expect(pending.values.single['payload'], startsWith('r1\n'));

      await service.setRoutineAlerts(plan([_routine('b')]));
      await service.cancelAllReminders();
      expect(pending, isEmpty, reason: 'signing out removes every alarm');
    });

    test('of a class with a last day ring once and are replaced', () async {
      final service = LocalReminderNotificationService();
      // The plugin compares the alarms with the real clock.
      final today = DateTime.now().toUtc();
      List<RepeatingAlert> planClass(DateTime? until) => planClassAlerts(
        [
          ClassItem(
            id: 'c1',
            course: 'Physics',
            weekday: today.weekday,
            start: 8 * 60,
            end: 9 * 60,
            place: 'Lab 2',
            remindMinutes: 15,
            until: until,
          ),
        ],
        'UTC',
        today,
      );
      await service.setClassAlerts(
        planClass(DateTime(today.year, today.month, today.day + 21)),
      );
      expect(pending.length, inInclusiveRange(3, 4));
      for (final alarm in pending.values) {
        expect(alarm['matchDateTimeComponents'], isNull);
        expect(alarm['title'], 'Physics');
        expect(alarm['body'], 'Starts at 08:00 · Lab 2');
      }

      await service.syncReminders(const []);
      await service.setHabitAlerts(const []);
      expect(pending, isNotEmpty, reason: 'only a new plan replaces them');

      await service.setClassAlerts(planClass(null));
      expect(
        pending.values.single['matchDateTimeComponents'],
        DateTimeComponents.dayOfWeekAndTime.index,
      );
    });

    test('of a focus session ring exactly once at its end', () async {
      final service = LocalReminderNotificationService();
      final now = DateTime.now();
      final end = now.add(const Duration(minutes: 25));
      await service.setRoutineAlerts(plan([_routine('b')]));
      await service.setFocusAlerts(
        planFocusAlert(
          FocusSession(
            id: 'f1',
            isBreak: false,
            round: 1,
            plannedMinutes: 25,
            minutes: 25,
            endsAt: end,
          ),
          const FocusStep(isBreak: true, round: 1, minutes: 5),
          end,
          now,
        ),
      );
      Map<Object?, Object?> focus() => pending.values.singleWhere(
        (alarm) => '${alarm['payload']}'.startsWith('focus:f1\n'),
      );
      expect(focus()['matchDateTimeComponents'], isNull);
      expect(
        (focus()['platformSpecifics']! as Map)['scheduleMode'],
        AndroidScheduleMode.alarmClock.name,
      );
      await service.syncReminders(const []);
      await service.setHabitAlerts(const []);
      expect(focus(), isNotEmpty, reason: 'only the session replaces it');
      await service.setFocusAlerts(const []);
      expect(pending.values.single['payload'], startsWith('routine:b\n'));
    });

    test('need the permission', () async {
      allowed = false;
      await LocalReminderNotificationService().setRoutineAlerts(
        plan([_routine('a')]),
      );
      expect(pending, isEmpty);
    });
  });

  test('exist only while the app is closed', () async {
    final alarms = InMemoryReminderNotificationScheduler();
    final storage = MemoryTokenStorage(initialServerMode: ServerMode.onDevice);
    Completer<void>? hold;
    final auth = AuthController(
      apiClient: JarvisApiClient(
        storage: storage,
        httpClient: MockClient((request) async {
          http.Response json(Object body) =>
              http.Response(jsonEncode(body), 200);
          switch (request.url.path) {
            case '/api/v1/auth/status':
              return json({'needs_setup': false, 'allow_signup': false});
            case '/api/v1/auth/on-device':
              return json({
                'access_token': 'a',
                'refresh_token': 'r',
                'user': {
                  'id': 'u1',
                  'email': 'owner@jarvis.local',
                  'username': 'Ayu',
                  'role': 'owner',
                  'is_active': true,
                  'created_at': '2026-12-05T00:00:00Z',
                },
              });
            case '/api/v1/routines':
              await hold?.future;
              return json({
                'items': [_routine('a')],
              });
            case '/api/v1/preferences':
              return json({'timezone': 'Asia/Makassar'});
          }
          return http.Response('{}', 404);
        }),
      ),
      storage: storage,
      notificationScheduler: alarms,
      backgroundSyncScheduler: InMemoryBackgroundSyncScheduler(),
      defaultServerUrl: '',
      onDeviceServer: _FakeServer(),
    );
    addTearDown(auth.dispose);
    await auth.prepareForBackground();
    expect(alarms.routineAlerts, isEmpty, reason: 'not signed in yet');

    await auth.bootstrap();
    await auth.prepareForBackground();
    expect(alarms.routineAlerts.single.payload, 'routine:a');
    await auth.clearRoutineAlerts();
    expect(alarms.routineAlerts, isEmpty);

    // The user comes back while the routines are still being read.
    hold = Completer<void>();
    final leaving = auth.prepareForBackground();
    await auth.clearRoutineAlerts();
    hold.complete();
    await leaving;
    expect(alarms.routineAlerts, isEmpty);
  });
}
