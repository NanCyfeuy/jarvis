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
import 'package:jarvis_mobile/features/home/home_controller.dart';
import 'package:jarvis_mobile/features/home/home_screen.dart';
import 'package:jarvis_mobile/features/tasks/tasks_controller.dart';
import 'package:jarvis_mobile/features/tasks/tasks_screen.dart';
import 'package:jarvis_mobile/shared/widgets/action_cards.dart';

const _channel = MethodChannel('dexterous.com/flutter/local_notifications');

Map<String, dynamic> _reminder(
  String id, {
  required DateTime remindAt,
  required List<DateTime> next,
  String? rule,
}) => <String, dynamic>{
  'id': id,
  'title': 'Reminder $id with a fairly long title that has to wrap',
  'remind_at': remindAt.toUtc().toIso8601String(),
  'status': 'scheduled',
  'recurrence_rule': rule,
  'next_occurrences': [for (final t in next) t.toUtc().toIso8601String()],
  'created_at': '2026-12-01T08:00:00Z',
  'updated_at': '2026-12-01T08:00:00Z',
};

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

JarvisApiClient _api(Future<http.Response> Function(http.Request) handler) =>
    JarvisApiClient(
      storage: MemoryTokenStorage(
        initialServerUrl: 'https://jarvis.home.lan:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      ),
      httpClient: MockClient(handler),
    );

void _viewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<void> _openReminders(
  WidgetTester tester,
  Future<http.Response> Function(http.Request) handler, {
  double textScale = 1.0,
}) async {
  final controller = TasksController(
    apiClient: _api(handler),
    notificationScheduler: InMemoryReminderNotificationScheduler(),
  );
  addTearDown(controller.dispose);
  controller.setSegment(TasksTabSegment.reminders);
  await tester.pumpWidget(
    MaterialApp(
      theme: JarvisTheme.dark(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(body: TasksScreen(controller: controller)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final past = DateTime.now().toUtc().subtract(const Duration(days: 3));
  final ahead = DateTime.now().toUtc().add(const Duration(days: 5));

  testWidgets('Home shows the next time of a missed repeat', (tester) async {
    _viewport(tester, const Size(390, 844));
    final missedAt = DateTime(2020, 1, 1, 6, 11);
    final nextAt = DateTime(2099, 3, 1, 17, 42);
    final controller = HomeController(
      apiClient: _api((request) async {
        if (request.url.path == '/api/v1/dashboard/summary') {
          return _json({
            'upcoming_reminders': [
              _reminder('a', remindAt: missedAt, next: [nextAt], rule: 'FREQ=DAILY'),
            ],
          });
        }
        return _json({'items': <Object>[], 'total': 0});
      }),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: Scaffold(body: HomeScreen(controller: controller)),
      ),
    );
    await controller.load();
    await tester.pumpAndSettle();

    expect(find.text('2099-03-01 17:42'), findsOneWidget);
    expect(find.text('06:11'), findsNothing);
  });

  testWidgets('a failed Skip next shows the error and no success message', (
    tester,
  ) async {
    _viewport(tester, const Size(390, 844));
    await _openReminders(tester, (request) async {
      if (request.method == 'PATCH') {
        return _json({
          'error': {'code': 'SERVER_ERROR', 'message': 'Skip was refused'},
        }, 500);
      }
      final rows = request.url.path.endsWith('/reminders')
          ? [
              _reminder('a', remindAt: ahead, next: [ahead], rule: 'FREQ=DAILY'),
            ]
          : <Object>[];
      return _json({'items': rows, 'total': rows.length});
    });

    await tester.tap(find.text('Skip next'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Skip was refused'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('Skip next'), findsOneWidget);
  });

  testWidgets('repeating reminders fit a small screen with large text', (
    tester,
  ) async {
    _viewport(tester, const Size(320, 640));
    await _openReminders(tester, (request) async {
      final rows = request.url.path.endsWith('/reminders')
          ? [
              _reminder('a', remindAt: past, next: [ahead], rule: 'FREQ=DAILY;INTERVAL=3'),
              _reminder('b', remindAt: ahead, next: [ahead], rule: 'FREQ=WEEKLY;INTERVAL=2'),
              _reminder('c', remindAt: ahead, next: [ahead]),
            ]
          : <Object>[];
      return _json({'items': rows, 'total': rows.length});
    }, textScale: 2.0);

    expect(find.textContaining('Every 3 days'), findsOneWidget);
    expect(tester.takeException(), isNull);

    final row = find.byKey(const Key('reminder_row_b'));
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ChoiceChip, 'Every 2 weeks'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('a rule is read the way the server reads it', () {
    expect(ReminderItem.parseRepeat(' rrule:freq=weekly;interval=2 '), (
      frequency: 'weekly',
      interval: 2,
    ));
    expect(ReminderItem.parseRepeat('BYMONTHDAY=31;FREQ=MONTHLY'), (
      frequency: 'monthly',
      interval: 1,
    ));
    for (final rule in [
      null,
      '',
      'every day',
      'FREQ=YEARLY',
      'FREQ=DAILY;COUNT=3',
      'FREQ=WEEKLY;BYDAY=MO',
      'FREQ=DAILY;INTERVAL=0',
      'FREQ=DAILY;INTERVAL=367',
    ]) {
      expect(ReminderItem.parseRepeat(rule), isNull, reason: '$rule');
    }
  });

  group('action card', () {
    Future<List<Map<String, dynamic>>> openEditor(WidgetTester tester) async {
      _viewport(tester, const Size(390, 844));
      final approved = <Map<String, dynamic>>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: ApprovalActionCard(
                proposalId: 'p1',
                actionType: 'create_reminder',
                title: 'Create reminder',
                riskLevel: '2',
                payload: const {
                  'title': 'Stretch',
                  'remind_at': '2099-03-01T09:00:00Z',
                  'recurrence_rule': 'FREQ=WEEKLY',
                },
                status: 'pending',
                onApprove: () async {},
                onEditApprove: (payload) async => approved.add(payload),
                onReject: () async {},
              ),
            ),
          ),
        ),
      );
      expect(find.text('Repeats: Weekly'), findsOneWidget);
      await tester.tap(find.byKey(const Key('action_edit_p1')));
      await tester.pumpAndSettle();
      return approved;
    }

    Future<void> setRule(WidgetTester tester, String value) async {
      final field = find.byKey(const Key('action_edit_field_recurrence_rule_p1'));
      await tester.ensureVisible(field);
      await tester.enterText(field, value);
      await tester.tap(find.byKey(const Key('action_edit_confirm_p1')));
      await tester.pumpAndSettle();
    }

    testWidgets('sends an edited rule', (tester) async {
      final approved = await openEditor(tester);
      await setRule(tester, 'FREQ=DAILY');
      expect(approved.single['recurrence_rule'], 'FREQ=DAILY');
    });

    testWidgets('sends null for an emptied rule', (tester) async {
      final approved = await openEditor(tester);
      await setRule(tester, '');
      expect(approved.single.containsKey('recurrence_rule'), isTrue);
      expect(approved.single['recurrence_rule'], isNull);
    });
  });

  group('cancelling while alarms are being set', () {
    final alarms = <int, String>{};
    Future<void> Function()? duringThirdAlarm;
    var scheduled = 0;

    setUp(() {
      alarms.clear();
      scheduled = 0;
      duringThirdAlarm = null;
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, (call) async {
            final args = call.arguments;
            switch (call.method) {
              case 'initialize':
              case 'areNotificationsEnabled':
                return true;
              case 'canScheduleExactNotifications':
                return false;
              case 'zonedSchedule':
                alarms[(args as Map)['id'] as int] = (args['payload'] as String)
                    .split('\n')
                    .first;
                if (++scheduled == 3) {
                  // Not awaited: its platform calls queue behind this one.
                  duringThirdAlarm?.call();
                }
                return null;
              case 'pendingNotificationRequests':
                return [
                  for (final alarm in alarms.entries)
                    {'id': alarm.key, 'payload': alarm.value},
                ];
              case 'cancel':
                alarms.remove((args as Map)['id']);
                return null;
              case 'cancelAll':
                alarms.clear();
                return null;
              default:
                return null;
            }
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, null);
    });

    ReminderItem daily(String id) => ReminderItem.fromJson(
      _reminder(
        id,
        remindAt: DateTime.utc(2099, 3, 1, 9),
        next: [for (var i = 0; i < 7; i++) DateTime.utc(2099, 3, 1 + i, 9)],
        rule: 'FREQ=DAILY',
      ),
    );

    test('signing out leaves no alarm', () async {
      final service = LocalReminderNotificationService();
      duringThirdAlarm = service.cancelAllReminders;
      await service.syncReminders([daily('a'), daily('b')]);
      await pumpEventQueue();
      expect(alarms, isEmpty);
      expect(service.syncedCount, 0);
    });

    test('a reminder saved during a sync keeps only its new alarm', () async {
      final service = LocalReminderNotificationService();
      final single = ReminderItem.fromJson(
        _reminder(
          'a',
          remindAt: DateTime.utc(2099, 5, 1, 9),
          next: [DateTime.utc(2099, 5, 1, 9)],
        ),
      );
      duringThirdAlarm = () => service.scheduleReminder(single);
      await service.syncReminders([daily('a'), daily('b')]);
      await pumpEventQueue();
      expect(alarms.values.where((id) => id == 'a'), hasLength(1));
      expect(alarms.values.where((id) => id == 'b'), hasLength(7));
      expect(service.syncedCount, 2);
    });

    test('saving twice in a row keeps only the last alarms', () async {
      final service = LocalReminderNotificationService();
      final single = ReminderItem.fromJson(
        _reminder(
          'a',
          remindAt: DateTime.utc(2099, 5, 1, 9),
          next: [DateTime.utc(2099, 5, 1, 9)],
        ),
      );
      await Future.wait([
        service.scheduleReminder(daily('a')),
        service.scheduleReminder(single),
      ]);
      await pumpEventQueue();
      expect(alarms, hasLength(1));
      expect(service.syncedCount, 1);
    });

    test('removing one reminder leaves only the alarms of the others', () async {
      final service = LocalReminderNotificationService();
      duringThirdAlarm = () => service.cancelReminder('a');
      await service.syncReminders([daily('a'), daily('b')]);
      await pumpEventQueue();
      expect(alarms.values.toSet(), {'b'});
      expect(alarms, hasLength(7));
      expect(service.syncedCount, 1);
    });
  });
}
