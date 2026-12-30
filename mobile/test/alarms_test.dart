import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/assistant_name.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/models/card_item.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/models/habit_item.dart';
import 'package:jarvis_mobile/core/notifications/alarm_plan.dart';
import 'package:jarvis_mobile/core/notifications/notification_privacy.dart';
import 'package:jarvis_mobile/core/notifications/reminder_actions.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/notifications/routine_alerts.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/alarms/alarm_series.dart';
import 'package:jarvis_mobile/features/all_features/all_features_screen.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/cards/decks_screen.dart';
import 'package:jarvis_mobile/features/classes/class_form_screen.dart';
import 'package:jarvis_mobile/features/debts/debt_detail_screen.dart';
import 'package:jarvis_mobile/features/habits/habit_detail_screen.dart';
import 'package:jarvis_mobile/features/profile/suggestions_page.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';
import 'package:jarvis_mobile/features/subscriptions/subscriptions_screen.dart';
import 'package:jarvis_mobile/features/tasks/reminder_form_sheet.dart';
import 'package:timezone/timezone.dart' as tz;

import 'support/fake_server.dart';

const _channel = MethodChannel('dexterous.com/flutter/local_notifications');

ReminderItem _reminder(String id, List<DateTime> times, {String? rule}) =>
    ReminderItem.fromJson(_reminderJson(id, times, rule: rule));

Map<String, dynamic> _reminderJson(
  String id,
  List<DateTime> times, {
  String? rule,
  String? task,
  String? debt,
  String? subscription,
}) => {
  'id': id,
  'title': 'Reminder $id',
  'task_id': task,
  'debt_id': debt,
  'recurring_id': subscription,
  'remind_at': times.first.toUtc().toIso8601String(),
  'status': 'scheduled',
  'recurrence_rule': rule,
  'next_occurrences': [
    for (final time in times) time.toUtc().toIso8601String(),
  ],
  'created_at': '2026-12-01T00:00:00Z',
  'updated_at': '2026-12-01T00:00:00Z',
};

/// Says that some alarms could not be set.
class _LimitedPhone extends InMemoryReminderNotificationScheduler {
  Set<String> refused = {};
  bool isExact = true;
  int exactRequests = 0;

  @override
  Future<void> requestExactAlarms() async {
    exactRequests++;
    isExact = true;
  }

  @override
  Future<AlarmPlan> readPlan({DateTime? now}) async {
    final plan = await super.readPlan(now: now);
    return AlarmPlan(
      isAllowed: plan.isAllowed,
      isExact: isExact,
      alarms: [
        for (final alarm in plan.alarms)
          PlannedAlarm(
            payload: alarm.payload,
            name: alarm.name,
            time: alarm.time,
            repeat: alarm.repeat,
            isSet: alarm.isSet && !refused.contains(alarm.name),
          ),
      ],
    );
  }
}

class _BlockedPhone extends InMemoryReminderNotificationScheduler {
  bool isAllowed = false;

  @override
  ReminderNotificationPermissionStatus get permissionStatus => isAllowed
      ? ReminderNotificationPermissionStatus.granted
      : ReminderNotificationPermissionStatus.denied;

  @override
  Future<bool> requestPermissionOrOpenSettings() async => isAllowed = true;

  @override
  Future<AlarmPlan> readPlan({DateTime? now}) async {
    final plan = await super.readPlan(now: now);
    return AlarmPlan(
      isAllowed: isAllowed,
      alarms: [
        for (final alarm in plan.alarms)
          PlannedAlarm(
            payload: alarm.payload,
            name: alarm.name,
            time: alarm.time,
            repeat: alarm.repeat,
            isSet: isAllowed,
          ),
      ],
    );
  }
}

void main() {
  test('the time of an alarm survives in its payload', () {
    final time = DateTime(2027, 1, 5, 6, 30);
    for (final repeat in AlarmRepeat.values) {
      final read = readAlarmTime(markAlarmTime('r1\nPay\nrent', time, repeat));
      expect(read, (payload: 'r1\nPay\nrent', time: time, repeat: repeat));
    }
    expect(readAlarmTime('habit:a').time, isNull);
    final parsed = ReminderPayload.parse(
      markAlarmTime('snooze:r1\nPay', time, AlarmRepeat.once),
    )!;
    expect(
      (parsed.reminderId, parsed.title, parsed.isSnoozed),
      ('r1', 'Pay', true),
    );
  });

  test('a repeating alarm goes on by the calendar', () {
    final first = DateTime(2026, 12, 30, 7);
    DateTime? next(AlarmRepeat repeat, DateTime now) =>
        nextAlarmTime(first, repeat, now);
    expect(next(AlarmRepeat.daily, DateTime(2026, 12, 30, 6, 59)), first);
    expect(next(AlarmRepeat.daily, first), DateTime(2026, 12, 31, 7));
    expect(
      next(AlarmRepeat.daily, DateTime(2026, 12, 31, 23, 59)),
      DateTime(2027, 1, 1, 7),
    );
    expect(
      next(AlarmRepeat.weekly, DateTime(2027, 1, 6, 7)),
      DateTime(2027, 1, 13, 7),
    );
    expect(next(AlarmRepeat.once, first), isNull);
  });

  test('weeks of one class are one line', () {
    final start = DateTime(2026, 12, 28, 8);
    PlannedAlarm week(int number, {bool isSet = true}) => PlannedAlarm(
      payload: 'class:c',
      name: 'Physics',
      time: DateTime(2026, 12, 28 + 7 * number, 8),
      isSet: isSet,
    );
    final series = alarmSeriesOf([
      week(0),
      PlannedAlarm(
        payload: 'habit:h',
        name: 'Read',
        time: start,
        repeat: AlarmRepeat.weekly,
        isSet: true,
      ),
      week(1),
      PlannedAlarm(
        payload: 'habit:h',
        name: 'Read',
        time: start.add(const Duration(days: 1)),
        repeat: AlarmRepeat.weekly,
        isSet: true,
      ),
      week(2, isSet: false),
    ]);
    expect(series, hasLength(3));
    expect(series.first.repeatLabel, 'Every Monday until 11 Jan');
    expect(series.first.isPartlySet, isTrue);
    expect(series.last.repeatLabel, 'Every Tuesday');
  });

  group('the plan of the phone', () {
    late Map<int, Map<Object?, Object?>> pending;
    late bool allowed;
    late bool exact;
    late bool pendingFails;
    late DateTime soon;

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      pending = {};
      allowed = true;
      exact = true;
      pendingFails = false;
      soon = DateTime.now().add(const Duration(hours: 1));
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, (call) async {
            switch (call.method) {
              case 'areNotificationsEnabled' ||
                  'requestNotificationsPermission':
                return allowed;
              case 'canScheduleExactNotifications':
                return exact;
              case 'initialize':
                return true;
              case 'pendingNotificationRequests':
                if (pendingFails) {
                  throw PlatformException(code: 'failed');
                }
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

    List<RepeatingAlert> habitAlerts() => planHabitAlerts(
      [HabitItem.fromJson(habitJson('h', 'Read', remind: '06:30'))],
      'Asia/Jakarta',
      DateTime.now(),
    );

    test('is what is set, also after a restart without the server', () async {
      final service = LocalReminderNotificationService();
      await service.syncReminders([
        _reminder('a', [soon]),
      ]);
      await service.setHabitAlerts(habitAlerts());
      for (final reader in [service, LocalReminderNotificationService()]) {
        final plan = await reader.readPlan();
        expect(
          (plan.isAllowed, plan.isExact, plan.isReadable),
          (true, true, true),
        );
        final alarms = {for (final alarm in plan.alarms) alarm.name: alarm};
        expect(alarms.keys, unorderedEquals(['Reminder a', 'Read']));
        expect(alarms.values.every((alarm) => alarm.isSet), isTrue);
        expect(
          alarms['Reminder a']!.time!.millisecondsSinceEpoch,
          soon.millisecondsSinceEpoch,
        );
        expect(alarms['Read']!.repeat, AlarmRepeat.daily);
        expect(alarms['Read']!.payload, 'habit:h');
      }
    });

    test('names what the phone does not have', () async {
      final service = LocalReminderNotificationService();
      await service.syncReminders([
        _reminder('a', [soon]),
        _reminder('b', [soon]),
      ]);
      pending.remove(reminderAlarmId('b', 0));
      final plan = await service.readPlan();
      expect(
        {for (final alarm in plan.alarms) alarm.name: alarm.isSet},
        {'Reminder a': true, 'Reminder b': false},
      );

      await service.cancelReminder('b');
      expect((await service.readPlan()).alarms.single.name, 'Reminder a');
      await service.cancelAllReminders();
      expect((await service.readPlan()).alarms, isEmpty);
    });

    test('keeps what was not set without the permission', () async {
      allowed = false;
      exact = false;
      final service = LocalReminderNotificationService();
      await service.syncReminders([
        _reminder('a', [soon]),
      ]);
      await service.setHabitAlerts(habitAlerts());
      var plan = await service.readPlan();
      expect(plan.isAllowed, isFalse);
      expect(plan.isExact, isFalse);
      expect(plan.alarms.map((alarm) => alarm.isSet), [false, false]);

      // Set before the user took the permission away: they stay silent.
      allowed = true;
      await service.setHabitAlerts(habitAlerts());
      allowed = false;
      plan = await service.readPlan();
      expect(plan.alarms.any((alarm) => alarm.isSet), isFalse);
    });

    test('tells what is beyond the limit', () async {
      final service = LocalReminderNotificationService();
      await service.syncReminders([
        for (var i = 0; i <= kMaxReminderAlarms; i++)
          _reminder('$i', [soon.add(Duration(minutes: i))]),
      ]);
      final plan = await service.readPlan();
      expect(plan.isFull, isTrue);
      expect(plan.alarms.where((alarm) => !alarm.isSet).map((a) => a.name), [
        'Reminder $kMaxReminderAlarms',
      ]);
    });

    test('has a snoozed reminder with its time', () async {
      final service = LocalReminderNotificationService();
      final now = DateTime.now();
      await service.snooze(
        const ReminderPayload(reminderId: 'a', title: 'Call'),
        now,
      );
      final alarm = (await service.readPlan()).alarms.single;
      expect(ReminderPayload.parse(alarm.payload)!.isSnoozed, isTrue);
      expect(
        alarm.time!.millisecondsSinceEpoch,
        now.add(kReminderSnooze).millisecondsSinceEpoch,
      );
    });

    test('hidden contents are read by the user, not on the phone', () async {
      hidesNotificationContents.value = true;
      chosenAssistantName.value = 'Friday';
      addTearDown(() {
        hidesNotificationContents.value = false;
        chosenAssistantName.value = kAppName;
      });
      final now = DateTime.now();
      final service = LocalReminderNotificationService();
      await service.syncReminders([
        _reminder('a', [soon]),
      ]);
      final day = DateTime(now.year, now.month, now.day + 1);
      await service.setCardAlerts(
        planCardAlerts(
          CardOverview.fromJson({
            'timezone': 'UTC',
            'remind_time': '19:30',
            'due': 3,
            'days': [
              {'day': isoDay(day), 'due': 3},
            ],
            'items': <Object>[],
          }),
          now,
        ),
      );
      await service.setWeeklyAlerts([
        RepeatingAlert(
          payload: '${kWeeklyAlertPayloadPrefix}w',
          name: 'Your week: 3 tasks',
          weekday: null,
          firstTime: tz.TZDateTime.utc(2099, 12, 6),
          repeats: false,
          body: 'Rent paid',
        ),
      ]);
      expect(pending, hasLength(3));
      for (final alarm in pending.values) {
        expect(alarm['title'], 'Friday');
        expect('${alarm['body']}', isNot(matches('3 cards|Rent')));
      }
      final names = [
        for (final alarm in (await service.readPlan()).alarms) alarm.name,
      ];
      expect(names, containsAll(['Reminder a', '3 cards to review']));
      // After a restart without the server, the reminder still has its name.
      final later = await LocalReminderNotificationService().readPlan();
      expect(later.alarms.map((alarm) => alarm.name), contains('Reminder a'));
    });

    test('says when the phone does not tell', () async {
      final service = LocalReminderNotificationService();
      await service.syncReminders([
        _reminder('a', [soon]),
      ]);
      pendingFails = true;
      final plan = await service.readPlan();
      expect(plan.isReadable, isFalse);
      expect(plan.alarms.single.name, 'Reminder a');
    });
  });

  group('page', () {
    late FakeServer server;
    final now = DateTime.now();
    DateTime at(int days, int hour, [int minute = 0]) =>
        DateTime(now.year, now.month, now.day + days, hour, minute);

    setUp(() {
      server = FakeServer()
        ..bodies['/focus'] = focusJson(now: now)
        ..bodies['/preferences'] = {
          'timezone': 'UTC',
          'proactivity_level': 'balanced',
        };
    });
    tearDown(() => appLanguage.value = AppLanguage.en);

    void fill() {
      server
        ..bodies['/tasks'] = {
          'items': [taskJson('t', 'Lab report', course: 'Physics')],
          'total': 1,
        }
        ..bodies['/reminders'] = {
          'items': [
            _reminderJson('r', [at(1, 9)], task: 't'),
            _reminderJson('d', [
              for (var i = 1; i <= 7; i++) at(i, 10),
            ], rule: 'FREQ=DAILY'),
          ],
          'total': 2,
        }
        ..bodies['/habits'] = {
          'timezone': 'UTC',
          'items': [habitJson('h', 'Read', remind: '06:30')],
        }
        ..bodies['/classes'] = {
          'timezone': 'UTC',
          'semesters': <Object>[],
          'items': [classJson('c', 'Physics', at(2, 0).weekday, remind: 15)],
        };
    }

    Future<void> open(
      WidgetTester tester,
      ReminderNotificationScheduler phone,
    ) async {
      final client = server.client();
      final auth = AuthController(
        apiClient: client,
        storage: client.storage,
        notificationScheduler: phone,
      );
      addTearDown(auth.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          home: JarvisShell(authController: auth),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('home_open_features')));
      await tester.pumpAndSettle();
      final tile = find.byKey(const Key('feature_alarms'));
      await tester.scrollUntilVisible(
        tile,
        200,
        scrollable: find
            .descendant(
              of: find.byType(AllFeaturesScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
    }

    Future<void> close(WidgetTester tester) =>
        tester.pumpWidget(const SizedBox());

    void useTallView(WidgetTester tester) {
      tester.view.physicalSize = const Size(400, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    Finder row(String payload) => find.byKey(Key('alarm_$payload'));
    Finder switchOf(String payload) => find.byKey(Key('alarm_switch_$payload'));

    testWidgets('lists every kind and opens it', (tester) async {
      useTallView(tester);
      fill();
      await open(tester, InMemoryReminderNotificationScheduler());
      expect(find.text('Task · Physics'), findsOneWidget);
      expect(find.text('Reminder · Every day'), findsOneWidget);
      expect(find.text('Habit · Every day'), findsOneWidget);
      expect(find.textContaining('starts at 08:00 · Every'), findsOneWidget);
      expect(find.byKey(const Key('alarms_missing')), findsNothing);
      for (final (payload, page) in [
        ('r', ReminderFormSheet),
        ('habit:h', HabitDetailScreen),
        ('class:c', ClassFormScreen),
        ('daily_summary', SuggestionsPage),
      ]) {
        await tester.tap(row(payload));
        await tester.pumpAndSettle();
        expect(find.byType(page), findsOneWidget, reason: payload);
        Navigator.of(tester.element(find.byType(page))).pop();
        await tester.pumpAndSettle();
      }
      await close(tester);
    });

    testWidgets('knows the reminders of debts and subscriptions', (
      tester,
    ) async {
      useTallView(tester);
      Map<String, dynamic> subscription(int? days) => {
        'id': 's1',
        'name': 'Music',
        'amount': 55000,
        'currency': 'IDR',
        'wallet_id': 'w',
        'frequency': 'monthly',
        'next_due_on': isoDay(at(3, 0)),
        'remind_days': days,
      };
      final debtReminder = _reminderJson('rd', [at(1, 9)], debt: 'd1');
      server
        ..bodies['/reminders'] = {
          'items': [
            debtReminder,
            _reminderJson('rs', [at(2, 9)], subscription: 's1'),
          ],
          'total': 2,
        }
        ..bodies['/debts'] = {
          'today': isoDay(now),
          'items': [
            {
              'id': 'd1',
              'person': 'Dina',
              'direction': 'lent',
              'amount': 120000,
              'paid': 0,
              'remaining': 120000,
              'currency': 'IDR',
              'occurred_on': isoDay(at(-2, 0)),
              'payments': <Object>[],
            },
          ],
          'bills': <Object>[],
          'totals': <Object>[],
        }
        ..bodies['/subscriptions'] = {
          'today': isoDay(now),
          'items': [subscription(1)],
          'totals': <Object>[],
          'candidates': <Object>[],
        };
      final phone = InMemoryReminderNotificationScheduler();
      await open(tester, phone);
      expect(find.text('Debt'), findsOneWidget);
      expect(find.text('Subscription · 1 day before'), findsOneWidget);
      for (final (payload, page) in [
        ('rd', DebtDetailScreen),
        ('rs', SubscriptionScreen),
      ]) {
        await tester.tap(row(payload));
        await tester.pumpAndSettle();
        expect(find.byType(page), findsOneWidget, reason: payload);
        Navigator.of(tester.element(find.byType(page))).pop();
        await tester.pumpAndSettle();
      }

      // The subscription holds its days, from which the server makes the
      // reminder of every period.
      server.bodies['/subscriptions'] = {
        'today': isoDay(now),
        'items': [subscription(null)],
        'totals': <Object>[],
        'candidates': <Object>[],
      };
      server.bodies['PATCH /subscriptions/s1'] = subscription(null);
      server.bodies['/reminders'] = {
        'items': [debtReminder],
        'total': 1,
      };
      await tester.tap(switchOf('rs'));
      await tester.pumpAndSettle();
      expect(server.changes.last.call, 'PATCH /subscriptions/s1');
      expect(server.changes.last.body, {'remind_days': null});
      expect(row('rs'), findsNothing);
      expect(phone.scheduled.keys, ['rd']);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(server.changes.last.body, {'remind_days': 1});

      server.bodies['PATCH /reminders/rd'] = {
        ...debtReminder,
        'status': 'dismissed',
      };
      await tester.tap(switchOf('rd'));
      await tester.pumpAndSettle();
      expect(server.changes.last.call, 'PATCH /reminders/rd');
      expect(server.changes.last.body, {'status': 'dismissed'});
      expect(phone.scheduled, isEmpty);
      await close(tester);
    });

    testWidgets('shows the reminder of flash cards once', (tester) async {
      useTallView(tester);
      Map<String, Object?> overview(String? time) => {
        'timezone': 'UTC',
        'remind_time': time,
        'due': 3,
        'days': [
          for (var i = 1; i < 7; i++)
            {
              'day': isoDay(DateTime(now.year, now.month, now.day + i)),
              'due': 3,
            },
        ],
        'items': <Object>[],
      };
      server
        ..bodies['/cards/decks'] = overview('19:30')
        ..bodies['PUT /cards/settings'] = overview(null);
      final phone = InMemoryReminderNotificationScheduler();
      await open(tester, phone);
      expect(phone.cardAlerts, hasLength(6));
      expect(find.text('3 cards to review'), findsOneWidget);
      expect(
        find.text('Flash cards · Every day on which cards wait'),
        findsOneWidget,
      );
      await tester.tap(row('cards:due'));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(DecksScreen))).pop();
      await tester.pumpAndSettle();
      await tester.tap(switchOf('cards:due'));
      await tester.pumpAndSettle();
      expect(server.changes.last.body, {'remind_time': null});
      expect(phone.cardAlerts, isEmpty);
      expect(row('cards:due'), findsNothing);
      await close(tester);
    });

    testWidgets('switches a habit off in the habit, and on again', (
      tester,
    ) async {
      useTallView(tester);
      fill();
      final phone = InMemoryReminderNotificationScheduler();
      await open(tester, phone);
      server.bodies['/habits'] = {
        'timezone': 'UTC',
        'items': [habitJson('h', 'Read')],
      };
      await tester.tap(switchOf('habit:h'));
      await tester.pumpAndSettle();
      expect(server.changes.last.call, 'PATCH /habits/h');
      expect(server.changes.last.body, {'remind_time': null});
      expect(phone.habitAlerts, isEmpty);
      expect(row('habit:h'), findsNothing);

      server.bodies['/habits'] = {
        'timezone': 'UTC',
        'items': [habitJson('h', 'Read', remind: '06:30')],
      };
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(server.changes.last.body, {'remind_time': '06:30'});
      expect(row('habit:h'), findsOneWidget);
      await close(tester);
    });

    testWidgets('switches a repeating reminder off for good', (tester) async {
      useTallView(tester);
      fill();
      final phone = InMemoryReminderNotificationScheduler();
      await open(tester, phone);
      server.bodies['PATCH /reminders/d'] = {
        ..._reminderJson('d', [at(1, 10)]),
        'status': 'dismissed',
      };
      await tester.tap(switchOf('d'));
      await tester.pumpAndSettle();
      expect(server.changes.last.body, {
        'status': 'dismissed',
        'recurrence_rule': null,
      });
      expect(phone.scheduled.keys, ['r']);
      expect(row('d'), findsNothing);
      await close(tester);
    });

    testWidgets('keeps the line and says why when that fails', (tester) async {
      useTallView(tester);
      fill();
      await open(tester, InMemoryReminderNotificationScheduler());
      server.failures['PATCH /classes/c'] = 'Server is busy';
      await tester.tap(switchOf('class:c'));
      await tester.pumpAndSettle();
      expect(find.text('Server is busy'), findsOneWidget);
      expect(tester.widget<Switch>(switchOf('class:c')).value, isTrue);
      await close(tester);
    });

    testWidgets('says that nothing rings without the permission', (
      tester,
    ) async {
      useTallView(tester);
      fill();
      await open(tester, _BlockedPhone());
      expect(find.byKey(const Key('alarms_blocked')), findsOneWidget);
      expect(find.text('Will not ring'), findsNWidgets(4));
      await tester.tap(find.byKey(const Key('alarms_allow')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('alarms_blocked')), findsNothing);
      expect(find.text('Will not ring'), findsNothing);
      await close(tester);
    });

    testWidgets('marks what is not set and what may be late', (tester) async {
      useTallView(tester);
      fill();
      final phone = _LimitedPhone()
        ..refused = {'Read'}
        ..isExact = false;
      await open(tester, phone);
      expect(find.text('1 not set'), findsOneWidget);
      expect(
        find.descendant(
          of: row('habit:h'),
          matching: find.text('Not set on this phone'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('alarms_allow_exact')));
      await tester.pumpAndSettle();
      expect(phone.exactRequests, 1);
      expect(find.byKey(const Key('alarms_inexact')), findsNothing);
      phone.refused = {};
      await tester.tap(find.byKey(const Key('alarms_set_again')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('alarms_missing')), findsNothing);
      await close(tester);
    });

    testWidgets('is empty without reminders', (tester) async {
      server.bodies['/preferences'] = {
        'timezone': 'UTC',
        'proactivity_level': 'quiet',
      };
      await open(tester, InMemoryReminderNotificationScheduler());
      expect(find.text('Nothing will ring'), findsOneWidget);
      expect(row('daily_summary'), findsNothing);
      await close(tester);
    });

    for (final language in AppLanguage.values) {
      testWidgets('fits a small phone with large text in ${language.name}', (
        tester,
      ) async {
        appLanguage.value = language;
        fill();
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await open(
          tester,
          _LimitedPhone()
            ..refused = {'Read'}
            ..isExact = false,
        );
        expect(tester.takeException(), isNull);
        await close(tester);
      });
    }
  });
}
