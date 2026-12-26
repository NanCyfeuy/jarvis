import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/shared/widgets/app_ui.dart';
import 'package:jarvis_mobile/features/tasks/tasks_controller.dart';
import 'package:jarvis_mobile/features/tasks/tasks_format.dart';
import 'package:jarvis_mobile/features/tasks/tasks_screen.dart';

const _channel = MethodChannel('dexterous.com/flutter/local_notifications');
const _stamp = '2026-12-01T08:00:00Z';

class _FakeAndroid {
  final Map<int, Map<Object?, Object?>> alarms = {};

  Future<Object?> handle(MethodCall call) async {
    switch (call.method) {
      case 'initialize':
      case 'areNotificationsEnabled':
        return true;
      case 'canScheduleExactNotifications':
        return false;
      case 'zonedSchedule':
        final args = call.arguments as Map<Object?, Object?>;
        alarms[args['id']! as int] = args;
        return null;
      case 'pendingNotificationRequests':
        return [
          for (final alarm in alarms.values)
            {
              'id': alarm['id'],
              'title': alarm['title'],
              'body': alarm['body'],
              'payload': alarm['payload'],
            },
        ];
      case 'cancel':
        alarms.remove((call.arguments as Map<Object?, Object?>)['id']);
        return null;
      case 'cancelAll':
        alarms.clear();
        return null;
      default:
        return null;
    }
  }

  int countFor(String reminderId) =>
      alarms.values
          .where((alarm) => '${alarm['payload']}'.startsWith('$reminderId\n'))
          .length;
}

Map<String, dynamic> _json(
  String id, {
  required DateTime remindAt,
  List<DateTime>? next,
  String? rule,
  String status = 'scheduled',
}) => <String, dynamic>{
  'id': id,
  'user_id': 'u-1',
  'task_id': null,
  'title': 'Reminder $id',
  'remind_at': remindAt.toUtc().toIso8601String(),
  'status': status,
  'recurrence_rule': rule,
  if (next != null)
    'next_occurrences': [for (final t in next) t.toUtc().toIso8601String()],
  'created_at': _stamp,
  'updated_at': _stamp,
};

List<DateTime> _days(DateTime first, int count) => [
  for (var i = 0; i < count; i++) first.add(Duration(days: i)),
];

class _Server {
  final List<Map<String, dynamic>> reminders = [];
  final List<(String, Map<String, dynamic>)> writes = [];
  Map<String, dynamic>? patchResponse;

  http.Response _reply(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  Future<http.Response> handle(http.Request request) async {
    if (request.method == 'GET') {
      final rows = request.url.path.endsWith('/reminders')
          ? reminders
          : const <Map<String, dynamic>>[];
      return _reply({'items': rows, 'total': rows.length});
    }
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    writes.add((request.method, body));
    if (request.method == 'POST') {
      final row = {
        ..._json('new', remindAt: DateTime.parse(body['remind_at'] as String)),
        ...body,
      };
      reminders.add(row);
      return _reply(row, 201);
    }
    return _reply(patchResponse ?? {...reminders.first, ...body});
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('alarms', () {
    late _FakeAndroid android;
    final first = DateTime.utc(2099, 3, 1, 9);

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

    ReminderItem daily(String id, {int count = 7, DateTime? from}) =>
        ReminderItem.fromJson(
          _json(
            id,
            remindAt: DateTime.utc(2020, 1, 1, 9),
            next: _days(from ?? first, count),
            rule: 'FREQ=DAILY',
          ),
        );

    test('each next time gets one alarm, the first with the known id', () async {
      final service = LocalReminderNotificationService();
      await service.syncReminders([daily('a')]);
      expect(android.countFor('a'), 7);
      expect(android.alarms.keys, contains(reminderNotificationId('a')));
      expect(service.syncedCount, 1);
    });

    test('syncing again removes only alarms that are no longer listed', () async {
      final service = LocalReminderNotificationService();
      await service.syncReminders([daily('a'), daily('b')]);
      await service.syncReminders([daily('a', count: 3)]);
      expect(android.countFor('a'), 3);
      expect(android.countFor('b'), 0);
      expect(service.syncedCount, 1);
      await service.cancelReminder('a');
      expect(android.alarms, isEmpty);
      expect(service.syncedCount, 0);
    });

    test('a new service instance can cancel every alarm of a reminder', () async {
      await LocalReminderNotificationService().syncReminders([daily('a')]);
      await LocalReminderNotificationService().cancelReminder('a');
      expect(android.alarms, isEmpty);
    });

    test('saving a reminder that stopped repeating leaves one alarm', () async {
      final service = LocalReminderNotificationService();
      await service.scheduleReminder(daily('a'));
      expect(android.countFor('a'), 7);
      await service.scheduleReminder(
        ReminderItem.fromJson(_json('a', remindAt: first, next: [first])),
      );
      expect(android.countFor('a'), 1);
    });

    test('at most 300 alarms are set and the nearest ones win', () async {
      final service = LocalReminderNotificationService();
      await service.syncReminders([
        for (var i = 0; i < 60; i++)
          daily('r$i', from: first.add(Duration(minutes: i))),
      ]);
      expect(android.alarms, hasLength(300));
      for (var i = 0; i < 60; i++) {
        expect(android.countFor('r$i'), 5);
      }
      expect(service.syncedCount, 60);
    });

    test('a server without next times still sets the single alarm', () async {
      final service = LocalReminderNotificationService();
      await service.syncReminders([
        ReminderItem.fromJson(_json('a', remindAt: first)),
      ]);
      expect(android.countFor('a'), 1);
    });
  });

  group('screen', () {
    late _Server server;
    late InMemoryReminderNotificationScheduler alarms;

    setUp(() {
      server = _Server();
      alarms = InMemoryReminderNotificationScheduler();
    });

    Future<void> open(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final controller = TasksController(
        apiClient: JarvisApiClient(
          storage: MemoryTokenStorage(
            initialServerUrl: 'https://jarvis.home.lan:8000',
            initialAccessToken: 'tok-1',
            initialRefreshToken: 'ref-1',
          ),
          httpClient: MockClient(server.handle),
        ),
        notificationScheduler: alarms,
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(body: TasksScreen(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tasks_tab_reminders')));
      await tester.pumpAndSettle();
    }

    Future<void> tapKey(WidgetTester tester, String key) async {
      final finder = find.byKey(Key(key));
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    final past = DateTime.now().toUtc().subtract(const Duration(days: 3));
    final ahead = DateTime.now().toUtc().add(const Duration(days: 5));

    testWidgets('a new reminder can repeat', (tester) async {
      await open(tester);
      await tapKey(tester, 'tasks_add');
      await tester.enterText(
        find.byKey(const Key('create_reminder_title_field')),
        'Stretch',
      );
      await tapKey(tester, 'create_reminder_repeat_weekly');
      await tapKey(tester, 'create_reminder_submit_button');
      expect(server.writes.single.$2['recurrence_rule'], 'FREQ=WEEKLY');
    });

    testWidgets('a rule the form cannot offer is shown and kept', (
      tester,
    ) async {
      server.reminders.add(
        _json(
          'a',
          remindAt: ahead,
          next: _days(ahead, 7),
          rule: 'FREQ=WEEKLY;INTERVAL=2',
        ),
      );
      await open(tester);
      expect(find.textContaining('Every 2 weeks'), findsOneWidget);
      await tapKey(tester, 'reminder_a');
      expect(find.widgetWithText(ChoicePill, 'Every 2 weeks'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('edit_reminder_title_field')),
        'Water plants',
      );
      await tapKey(tester, 'edit_reminder_submit_button');
      expect(server.writes.single.$2, {'title': 'Water plants'});
    });

    testWidgets('the repeat can be removed', (tester) async {
      server.reminders.add(
        _json(
          'a',
          remindAt: ahead,
          next: _days(ahead, 7),
          rule: 'FREQ=MONTHLY;BYMONTHDAY=${ahead.toLocal().day}',
        ),
      );
      await open(tester);
      expect(find.textContaining('Every month'), findsOneWidget);
      await tapKey(tester, 'reminder_a');
      await tapKey(tester, 'edit_reminder_repeat_none');
      await tapKey(tester, 'edit_reminder_submit_button');
      expect(server.writes.single.$2, {'recurrence_rule': null});
    });

    testWidgets('a missed repeat shows both times and can be completed', (
      tester,
    ) async {
      server.reminders.add(
        _json('a', remindAt: past, next: _days(ahead, 7), rule: 'FREQ=DAILY'),
      );
      server.patchResponse = _json(
        'a',
        remindAt: ahead,
        next: _days(ahead, 7),
        rule: 'FREQ=DAILY',
      );
      await open(tester);
      expect(find.textContaining('due since'), findsOneWidget);
      await tapKey(tester, 'reminder_a');
      expect(
        find.textContaining(formatRelativeDateTime(ahead)),
        findsOneWidget,
      );
      expect(find.text('Skip next'), findsNothing);
      await tester.tapAt(const Offset(10, 60));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('reminder_complete_a')));
      await tester.pumpAndSettle();
      expect(server.writes.single.$2, {'status': 'completed'});
      expect(find.textContaining('due since'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(SnackBar),
          matching: find.textContaining(formatRelativeDateTime(ahead)),
        ),
        findsOneWidget,
      );
      await tapKey(tester, 'reminder_a');
      expect(find.text('Skip next'), findsOneWidget);
    });

    testWidgets('a single reminder can be marked as done', (tester) async {
      server.reminders.add(_json('a', remindAt: ahead, next: [ahead]));
      await open(tester);
      await tapKey(tester, 'reminder_a');
      expect(find.byKey(const Key('reminder_finish_a')), findsOneWidget);
      expect(find.text('Skip next'), findsNothing);
    });
  });
}
