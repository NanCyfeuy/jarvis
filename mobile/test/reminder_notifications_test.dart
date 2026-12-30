import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/notification_privacy.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/notifications/routine_alerts.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/tasks/tasks_controller.dart';
import 'package:jarvis_mobile/features/tasks/tasks_screen.dart';

import 'package:timezone/timezone.dart' as tz;

const _channel = MethodChannel('dexterous.com/flutter/local_notifications');

/// Stands in for Android: tracks permission state and scheduled alarms.
class _FakeAndroid {
  bool enabled = true;
  bool grantOnRequest = false;
  bool exactAllowed = false;
  final Set<int> failingIds = <int>{};
  final Map<int, Map<Object?, Object?>> alarms = {};
  final List<String> calls = <String>[];
  final List<Object?> shown = [];

  int count(String method) => calls.where((call) => call == method).length;

  Future<Object?> handle(MethodCall call) async {
    calls.add(call.method);
    switch (call.method) {
      case 'initialize':
        return true;
      case 'areNotificationsEnabled':
        return enabled;
      case 'requestNotificationsPermission':
        enabled = enabled || grantOnRequest;
        return enabled;
      case 'canScheduleExactNotifications':
        return exactAllowed;
      case 'zonedSchedule':
        final args = call.arguments as Map<Object?, Object?>;
        final id = args['id']! as int;
        if (failingIds.contains(id)) {
          throw PlatformException(code: 'schedule_failed');
        }
        alarms[id] = args;
        return null;
      case 'show':
        shown.add(call.arguments);
        return null;
      case 'cancel':
        alarms.remove((call.arguments as Map<Object?, Object?>)['id']);
        return null;
      default:
        return null;
    }
  }
}

ReminderItem _reminder(String id, {String status = 'scheduled'}) {
  final created = DateTime.utc(2026, 12, 5);
  return ReminderItem(
    id: id,
    taskId: null,
    title: 'Reminder $id',
    remindAt: DateTime.utc(2099, 12, 6, 10),
    status: status,
    recurrenceRule: null,
    createdAt: created,
    updatedAt: created,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakeAndroid android;

  setUp(() {
    android = _FakeAndroid();
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, android.handle);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  test('permission is requested once when a reminder needs it, then alarms are set', () async {
    android
      ..enabled = false
      ..grantOnRequest = true;
    final service = LocalReminderNotificationService();

    await service.syncReminders([_reminder('a')]);
    await service.syncReminders([_reminder('a')]);

    expect(android.count('requestNotificationsPermission'), 1);
    expect(android.alarms, hasLength(1));
    expect(service.syncedCount, 1);
  });

  test('a denied permission is not reported as synced and does not prompt again', () async {
    android.enabled = false;
    final service = LocalReminderNotificationService();

    await service.syncReminders([_reminder('a')]);
    await service.syncReminders([_reminder('a')]);

    expect(android.count('requestNotificationsPermission'), 1);
    expect(service.syncedCount, 0);
  });

  test('hidden contents leave only what kind it is', () async {
    hidesNotificationContents.value = true;
    addTearDown(() => hidesNotificationContents.value = false);
    final service = LocalReminderNotificationService();

    await service.syncReminders([_reminder('a')]);
    await service.setHabitAlerts([
      RepeatingAlert(
        payload: '${kHabitAlertPayloadPrefix}h',
        name: 'Take the pills',
        weekday: null,
        firstTime: tz.TZDateTime.utc(2099, 12, 6),
        body: 'Two of them',
      ),
    ]);
    expect(
      [
        for (final alarm in android.alarms.values)
          (alarm['title'], alarm['body']),
      ],
      [('JARVIS', 'Open JARVIS to see it'), ('JARVIS', 'Time for your habit')],
    );
    await service.showBriefingNotification(title: 'Your day', body: 'Pay Dina');
    expect('${android.shown}', isNot(contains('Dina')));
    expect('${android.shown}', contains('Open JARVIS'));

    // The alarm is set again with its text once that is allowed.
    hidesNotificationContents.value = false;
    await service.syncReminders([_reminder('a')]);
    expect(
      [for (final alarm in android.alarms.values) alarm['title']],
      contains('Reminder a'),
    );
  });

  test('permission is not requested without an upcoming reminder', () async {
    android.enabled = false;
    final service = LocalReminderNotificationService();

    await service.syncReminders([]);
    await service.syncReminders([_reminder('a', status: 'dismissed')]);

    expect(android.count('requestNotificationsPermission'), 0);
  });

  test('a reminder that fails to schedule is not counted and does not stop the others', () async {
    android.failingIds.add(reminderNotificationId('bad'));
    final service = LocalReminderNotificationService();

    await service.syncReminders([_reminder('bad'), _reminder('good')]);

    expect(android.alarms.keys, [reminderNotificationId('good')]);
    expect(service.syncedCount, 1);
  });

  for (final exactAllowed in [true, false]) {
    test('alarms are exact only when Android allows it (allowed: $exactAllowed)', () async {
      android.exactAllowed = exactAllowed;
      final service = LocalReminderNotificationService();

      await service.syncReminders([_reminder('a')]);

      final specifics =
          android.alarms.values.single['platformSpecifics']! as Map<Object?, Object?>;
      expect(
        specifics['scheduleMode'],
        exactAllowed ? 'alarmClock' : 'inexactAllowWhileIdle',
      );
    });
  }

  Future<void> pumpTasks(WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final client = MockClient((request) async {
      final items = request.url.path == '/api/v1/reminders'
          ? [
              {
                'id': 'a',
                'user_id': 'u-1',
                'task_id': null,
                'title': 'Take medicine',
                'remind_at': '2099-12-06T10:00:00Z',
                'status': 'scheduled',
                'recurrence_rule': null,
                'created_at': '2026-12-05T08:00:00Z',
                'updated_at': '2026-12-05T08:00:00Z',
              },
            ]
          : <Map<String, dynamic>>[];
      return http.Response(jsonEncode({'items': items, 'total': items.length}), 200);
    });
    final controller = TasksController(
      apiClient: JarvisApiClient(
        storage: MemoryTokenStorage(
          initialServerUrl: 'https://jarvis.home.lan:8000',
          initialAccessToken: 'tok-1',
          initialRefreshToken: 'ref-1',
        ),
        httpClient: client,
      ),
      notificationScheduler: LocalReminderNotificationService(),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        home: Scaffold(body: TasksScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tasks_tab_reminders')));
    await tester.pumpAndSettle();
  }

  final blockedBanner = find.byKey(const Key('reminder_permission_banner'));
  final enableButton = find.byKey(const Key('reminder_permission_enable_button'));
  final incomplete = find.text('Not every reminder is set');

  testWidgets('blocked notifications show a warning that can be resolved in place', (tester) async {
    android.enabled = false;
    await pumpTasks(tester);

    expect(blockedBanner, findsOneWidget);
    expect(incomplete, findsNothing);

    android.grantOnRequest = true;
    await tester.ensureVisible(enableButton);
    await tester.tap(enableButton);
    await tester.pumpAndSettle();

    expect(blockedBanner, findsNothing);
    expect(incomplete, findsNothing);
    expect(android.alarms, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a permanent denial opens system settings and is rechecked on return', (tester) async {
    android.enabled = false;
    await pumpTasks(tester);

    await tester.ensureVisible(enableButton);
    await tester.tap(enableButton);
    await tester.pumpAndSettle();
    expect(android.calls, contains('openAppNotificationSettings'));
    expect(blockedBanner, findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    android.enabled = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(blockedBanner, findsNothing);
    expect(android.alarms, hasLength(1));
  });

  testWidgets('revoking permission while away cancels alarms and shows the warning', (tester) async {
    await pumpTasks(tester);
    expect(android.alarms, hasLength(1));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    android.enabled = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(blockedBanner, findsOneWidget);
    expect(android.alarms, isEmpty);
  });

  testWidgets('alarms that could not be scheduled are reported', (tester) async {
    android.failingIds.add(reminderNotificationId('a'));
    await pumpTasks(tester);

    expect(incomplete, findsOneWidget);
    expect(find.textContaining('0 of 1 reminders'), findsOneWidget);
  });

  testWidgets('granted notifications show no warning', (tester) async {
    await pumpTasks(tester);

    expect(blockedBanner, findsNothing);
    expect(incomplete, findsNothing);
  });
}
