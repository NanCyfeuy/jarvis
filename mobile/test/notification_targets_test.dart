import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/background/proactive_sync_service.dart';
import 'package:jarvis_mobile/core/device/lock_device.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/alarm_plan.dart';
import 'package:jarvis_mobile/core/notifications/notification_target.dart';
import 'package:jarvis_mobile/core/notifications/reminder_actions.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/features/app_lock/app_lock.dart';
import 'package:jarvis_mobile/features/app_lock/lock_screen.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/auth/auth_gate_screen.dart';
import 'package:jarvis_mobile/features/calendar/calendar_week_screen.dart';
import 'package:jarvis_mobile/features/debts/debt_detail_screen.dart';
import 'package:jarvis_mobile/features/debts/debts_screen.dart';
import 'package:jarvis_mobile/features/notes/note_screen.dart';
import 'package:jarvis_mobile/features/notes/notes_screen.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';
import 'package:jarvis_mobile/features/subscriptions/subscriptions_screen.dart';
import 'package:jarvis_mobile/features/tasks/task_detail_screen.dart';
import 'package:jarvis_mobile/features/tasks/task_form_screen.dart';
import 'package:jarvis_mobile/features/tasks/tasks_controller.dart';
import 'package:jarvis_mobile/features/tasks/tasks_screen.dart';
import 'package:jarvis_mobile/features/workouts/session_screen.dart';
import 'package:jarvis_mobile/main.dart';

import 'support/fake_server.dart';

const _channel = MethodChannel('dexterous.com/flutter/local_notifications');
const _gone = 'This no longer exists.';

Map<String, dynamic> _reminderJson(
  String id, {
  String? task,
  String? note,
  String? debt,
  String? subscription,
  String? event,
}) => {
  'id': id,
  'title': 'Pay\nrent',
  'task_id': task,
  'note_id': note,
  'debt_id': debt,
  'recurring_id': subscription,
  'event_id': event,
  'remind_at': '2099-12-06T10:00:00Z',
  'status': 'scheduled',
  'recurrence_rule': null,
  'created_at': '2026-12-05T08:00:00Z',
  'updated_at': '2026-12-05T08:00:00Z',
};

String _payload(
  String id, {
  NotificationTarget? target,
  bool snoozed = false,
}) => markAlarmTime(
  ReminderPayload(
    reminderId: id,
    title: 'Pay\nrent',
    target: target,
    isSnoozed: snoozed,
  ).encode(),
  DateTime(2026, 12, 29, 8),
  AlarmRepeat.once,
);

NotificationResponse _touch(String payload) => NotificationResponse(
  notificationResponseType: NotificationResponseType.selectedNotification,
  payload: payload,
);

class _Phone extends LockDevice {
  PhoneAnswer answer = PhoneAnswer.refused;

  @override
  Future<Duration?> timeSinceStart() async => const Duration(hours: 3);
  @override
  Future<void> hidePreview(bool isHidden) async {}
  @override
  Future<bool> hasPhoneLock() async => true;
  @override
  Future<bool> hasFingerprint() async => true;
  @override
  Future<PhoneAnswer> ask(
    String reason, {
    required bool fingerprintOnly,
  }) async => answer;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// The payload of the notification that started the app.
  String? startedBy;
  int launchReads = 0;
  final alarms = <Map<Object?, Object?>>[];

  setUp(() {
    startedBy = null;
    launchReads = 0;
    alarms.clear();
    forgetOpenedNotifications();
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          switch (call.method) {
            case 'initialize' || 'areNotificationsEnabled':
              return true;
            case 'getNotificationAppLaunchDetails':
              launchReads++;
              return {
                'notificationLaunchedApp': startedBy != null,
                if (startedBy != null)
                  'notificationResponse': {
                    'notificationId': 1,
                    'notificationResponseType': 0,
                    'payload': startedBy,
                  },
              };
            case 'zonedSchedule':
              alarms.add(call.arguments as Map<Object?, Object?>);
            case 'pendingNotificationRequests':
              return <Object>[];
          }
          return null;
        });
  });
  tearDown(() {
    forgetOpenedNotifications();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  group('the payload', () {
    final now = DateTime(2026, 12, 30, 12);

    test('names what a reminder belongs to, and keeps the rest', () {
      const target = NotificationTarget(TargetKind.task, 't1');
      final text = _payload('r1', target: target, snoozed: true);
      final read = ReminderPayload.parse(text)!;
      expect(read.reminderId, 'r1');
      expect(read.title, 'Pay\nrent');
      expect(read.isSnoozed, isTrue);
      expect(read.target, target);
      expect(NotificationTarget.of(text, now), target);
    });

    test('of an older version is still understood', () {
      const reminder = NotificationTarget(TargetKind.reminder, 'r1');
      for (final old in [
        'r1',
        'r1\nPay rent now',
        'r1\nPay\nrent\n@1798300000000',
        'snooze:money:r1\nPay task/x\n@1798300000000',
      ]) {
        expect(ReminderPayload.parse(old)!.reminderId, 'r1', reason: old);
        expect(ReminderPayload.parse(old)!.target, isNull, reason: old);
        expect(NotificationTarget.of(old, now), reminder, reason: old);
      }
    });

    test('leads nowhere for what has its own page or none', () {
      for (final other in [
        null,
        '',
        'briefing:2026-12-30',
        'routine:x\n@1798300000000d',
        'week:summary',
        'focus:f',
        'cards:due',
      ]) {
        expect(NotificationTarget.of(other, now), isNull, reason: '$other');
      }
    });

    test('of a weekly alarm tells when it rang last', () {
      final first = DateTime(2026, 12, 8, 7, 45);
      final text = markAlarmTime('class:c', first, AlarmRepeat.weekly);
      expect(
        NotificationTarget.of(text, now)!.rangAt,
        DateTime(2026, 12, 29, 7, 45),
      );
      expect(lastAlarmTime(first, AlarmRepeat.once, now), first);
      final coming = DateTime(2026, 12, 31);
      expect(lastAlarmTime(coming, AlarmRepeat.daily, now), coming);
    });

    test('is set with each alarm and survives the snooze', () async {
      final service = LocalReminderNotificationService();
      await service.syncReminders([
        for (final json in [
          _reminderJson('a', task: 't'),
          _reminderJson('b', note: 'n'),
          _reminderJson('c', debt: 'd'),
          _reminderJson('d', subscription: 's'),
          _reminderJson('e'),
        ])
          ReminderItem.fromJson(json),
      ]);
      NotificationTarget? targetOf(Map<Object?, Object?> alarm) =>
          ReminderPayload.parse(alarm['payload']! as String)!.target;
      expect(alarms.map((alarm) => targetOf(alarm)?.encode()), [
        'task/t',
        'note/n',
        'debt/d',
        'subscription/s',
        null,
      ]);
      final first = alarms.first['payload']! as String;
      alarms.clear();
      await handleReminderAction(
        NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotificationAction,
          actionId: kReminderSnoozeActionId,
          payload: first,
        ),
        LocalReminderNotificationService(),
        MemoryTokenStorage(),
        DateTime.utc(2099, 12, 6, 10),
      );
      expect(targetOf(alarms.single)?.encode(), 'task/t');
    });
  });

  test('the notification that started the app is read once', () async {
    startedBy = _payload('r1');
    var changes = 0;
    void count() => changes++;
    wantedTarget.addListener(count);
    addTearDown(() => wantedTarget.removeListener(count));
    final service = LocalReminderNotificationService();
    await Future.wait([service.initialize(), service.initialize()]);
    await service.initialize();
    expect(launchReads, 1);
    expect(changes, 1);
  });

  test('Android does not open an old notification again', () {
    // Both name the action of a touch, and the start is only read by the plugin.
    final activity = File(
      'android/app/src/main/kotlin/io/github/nancyfeuy/jarvis/AppActivity.kt',
    ).readAsStringSync();
    final config =
        jsonDecode(File('.dart_tool/package_config.json').readAsStringSync())
            as Map<String, dynamic>;
    final root =
        (config['packages'] as List).cast<Map<String, dynamic>>().singleWhere(
              (item) => item['name'] == 'flutter_local_notifications',
            )['rootUri']
            as String;
    final plugin = File(
      '${Uri.parse(root.endsWith('/') ? root : '$root/').toFilePath()}'
      'android/src/main/java/com/dexterous/flutterlocalnotifications/'
      'FlutterLocalNotificationsPlugin.java',
    ).readAsStringSync();
    expect(plugin, contains('SELECT_NOTIFICATION = "SELECT_NOTIFICATION"'));
    expect(activity, contains('NOTIFICATION_ACTION = "SELECT_NOTIFICATION"'));
    // Before the engine starts and the plugin reads it.
    expect(
      activity.indexOf('intent.action == NOTIFICATION_ACTION'),
      lessThan(activity.indexOf('super.onCreate(')),
    );
  });

  group('a touch', () {
    late FakeServer server;
    late MemoryTokenStorage storage;
    late _Phone phone;
    bool isDown = false;
    final today = DateTime.now();

    setUp(() {
      isDown = false;
      phone = _Phone();
      storage = MemoryTokenStorage(
        initialServerMode: ServerMode.remote,
        initialServerUrl: 'http://localhost:8000',
        initialAccessToken: 'a',
        initialRefreshToken: 'r',
      );
      final note = {
        'id': 'n',
        'title': 'Cells',
        'body': 'Small',
        'course': null,
        'is_pinned': false,
        'photo_ids': <Object>[],
        'created_at': '2026-12-28T04:00:00Z',
        'updated_at': '2026-12-28T04:00:00Z',
      };
      final todo = taskJson('todo', 'Buy milk', kind: 'todo');
      server = FakeServer()
        ..bodies.addAll({
          '/tasks': {
            'items': [taskJson('t', 'Lab report'), todo],
            'total': 2,
          },
          '/tasks/t': taskJson('t', 'Lab report'),
          '/notes': {
            'items': [note],
            'total': 1,
          },
          '/notes/n': note,
          '/debts': {
            'items': [debtJson('d', 'Dina', 50000)],
            'bills': <Object>[],
            'totals': <Object>[],
            'today': isoDay(today),
          },
          '/subscriptions': {
            'items': [subscriptionJson('s', 'Music', 55000)],
            'totals': <Object>[],
            'suggestions': <Object>[],
            'today': isoDay(today),
          },
          '/workouts': {
            'items': [workoutJson('w', 'Push day')],
          },
          '/habits': {
            'items': [habitJson('h', 'Read')],
          },
          '/classes': {
            'items': [
              classJson('c', 'Calculus', today.weekday),
              classJson('late', 'Astronomy', DateTime.wednesday),
            ],
          },
        });
    });

    Future<http.Response> answer(http.Request request) async {
      final path = request.url.path.replaceFirst('/api/v1', '');
      http.Response json(Object body, [int status = 200]) => http.Response(
        jsonEncode(body),
        status,
        headers: {'content-type': 'application/json'},
      );
      final user = {
        'id': 'u1',
        'username': 'owner',
        'email': 'owner@example.com',
        'role': 'owner',
        'is_active': true,
        'created_at': '2026-12-05T00:00:00Z',
      };
      if (path == '/auth/me') {
        return json(user);
      }
      if (path == '/auth/status') {
        return json({'needs_setup': false, 'allow_signup': false});
      }
      if (path == '/auth/login') {
        return json({'access_token': 'a', 'refresh_token': 'r', 'user': user});
      }
      final isOne = RegExp(
        r'^/(tasks|notes|reminders|events)/[^/]+$',
      ).hasMatch(path);
      if (isDown || (isOne && !server.bodies.containsKey(path))) {
        return json({
          'error': {'code': 'X', 'message': 'No answer', 'details': {}},
        }, isDown ? 503 : 404);
      }
      return server.handle(request);
    }

    /// The app with the real service, as `main` starts it.
    Future<AuthController> start(WidgetTester tester, {AppLock? lock}) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final auth = AuthController(
        apiClient: JarvisApiClient(
          storage: storage,
          httpClient: MockClient(answer),
        ),
        storage: storage,
        appLock: lock,
        notificationScheduler: LocalReminderNotificationService(),
        backgroundSyncScheduler: InMemoryBackgroundSyncScheduler(),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(JarvisApp(authController: auth));
      await tester.pumpAndSettle();
      return auth;
    }

    Future<void> touch(WidgetTester tester, String payload) async {
      onNotificationOpened(_touch(payload));
      await tester.pumpAndSettle();
    }

    /// Ends the timers of pages that are still open.
    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    }

    int tab(WidgetTester tester) =>
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;

    NotificationTarget about(TargetKind kind, String id) =>
        NotificationTarget(kind, id);

    final items = <TargetKind, (String, Type)>{
      TargetKind.task: ('t', TaskDetailScreen),
      TargetKind.note: ('n', NoteScreen),
      TargetKind.debt: ('d', DebtDetailScreen),
      TargetKind.subscription: ('s', SubscriptionScreen),
    };

    for (final MapEntry(key: kind, value: (id, page)) in items.entries) {
      testWidgets('opens the ${kind.name}, and back leads to the app', (
        tester,
      ) async {
        await start(tester);
        await touch(tester, _payload('r', target: about(kind, id)));
        expect(find.byType(page), findsOneWidget);
        expect(find.text(_gone), findsNothing);
        // The same notification, or another one about the same thing.
        await touch(tester, _payload('r2', target: about(kind, id)));
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byType(page), findsNothing);
        expect(tab(tester), 0);
        await close(tester);
      });

      testWidgets('that started the app opens the ${kind.name} once', (
        tester,
      ) async {
        startedBy = _payload('r', target: about(kind, id), snoozed: true);
        await start(tester);
        expect(find.byType(page), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await tester.pumpAndSettle();
        expect(find.byType(page), findsNothing);
        await close(tester);
      });
    }

    testWidgets('finds the owner of an alarm that an older version set', (
      tester,
    ) async {
      server.bodies['/reminders'] = {
        'items': [_reminderJson('r', task: 't')],
        'total': 1,
      };
      // Not among the loaded ones.
      server.bodies['/reminders/far'] = _reminderJson('far', debt: 'd');
      await start(tester);
      await touch(tester, 'r\nLab report');
      expect(find.byType(TaskDetailScreen), findsOneWidget);
      await touch(tester, 'far');
      expect(find.byType(DebtDetailScreen), findsOneWidget);
      await close(tester);
    });

    testWidgets('opens the form of a to-do, which has no other page', (
      tester,
    ) async {
      await start(tester);
      await touch(
        tester,
        _payload('r', target: about(TargetKind.task, 'todo')),
      );
      expect(find.byType(TaskFormScreen), findsOneWidget);
      await close(tester);
    });

    testWidgets('opens the reminders for one without an owner', (tester) async {
      server.bodies['/reminders/r'] = _reminderJson('r');
      await start(tester);
      void expectReminders() {
        final screen = tester.widget<TasksScreen>(find.byType(TasksScreen));
        expect(screen.controller.tab, TasksTab.reminders);
      }

      await touch(tester, _payload('r'));
      expectReminders();
      expect(find.text(_gone), findsNothing);
      await touch(tester, _payload('deleted'));
      expectReminders();
      expect(find.text(_gone), findsOneWidget);
      await close(tester);
    });

    testWidgets('opens habits and the workout', (tester) async {
      await start(tester);
      await touch(tester, 'habit:h');
      expect(tab(tester), 3);
      expect(find.text('Read'), findsWidgets);
      await touch(tester, 'workout:w');
      expect(find.byType(SessionScreen), findsOneWidget);
      expect(find.text('Push day'), findsWidgets);
      await close(tester);
    });

    testWidgets('opens the schedule of the day of the class', (tester) async {
      await start(tester);
      // On a Tuesday evening, for a class after midnight, in another month.
      final rang = DateTime(2026, 6, 30, 23, 30);
      await touch(tester, markAlarmTime('class:late', rang, AlarmRepeat.once));
      expect(
        tester.widget<CalendarWeekScreen>(find.byType(CalendarWeekScreen)).day,
        DateTime(2026, 7),
      );
      expect(find.text('July 2026'), findsOneWidget);
      expect(find.text('Astronomy'), findsOneWidget);
      // Another day takes the place of this one.
      await touch(
        tester,
        markAlarmTime('class:c', DateTime(2026, 8, 3, 8), AlarmRepeat.once),
      );
      expect(find.text('August 2026'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(CalendarWeekScreen), findsNothing);
      await close(tester);
    });

    testWidgets('opens the calendar at the day of an activity', (tester) async {
      server.bodies['/events/e'] = eventJson('e', 'Trip', DateTime(2026, 8, 3));
      server.bodies['/events/w'] = eventJson(
        'w',
        'Futsal',
        DateTime(2026, 1, 5),
        start: '08:00',
        end: '09:00',
        remind: 1440,
        repeat: 'weekly',
      );
      DateTime? day() => tester
          .widget<CalendarWeekScreen>(find.byType(CalendarWeekScreen))
          .day;
      await start(tester);
      await touch(tester, _payload('r', target: about(TargetKind.event, 'e')));
      expect(day(), DateTime(2026, 8, 3));
      // One that repeats is shown where it was told, here a day before.
      await touch(tester, _payload('r', target: about(TargetKind.event, 'w')));
      expect(day(), DateTime(2026, 12, 30));
      await close(tester);
    });

    final lists = <TargetKind, Finder>{
      TargetKind.task: find.byKey(const Key('tasks_tab_reminders')),
      TargetKind.note: find.byType(NotesScreen),
      TargetKind.debt: find.byType(DebtsScreen),
      TargetKind.subscription: find.byType(SubscriptionsScreen),
      TargetKind.habit: find.text('Read'),
      TargetKind.workout: find.text('Push day'),
      TargetKind.lesson: find.byType(CalendarWeekScreen),
      TargetKind.event: find.byType(CalendarWeekScreen),
    };
    for (final MapEntry(key: kind, value: list) in lists.entries) {
      for (final language in AppLanguage.values) {
        testWidgets(
          'opens the list when the ${kind.name} is deleted, ${language.name}',
          (tester) async {
            appLanguage.value = language;
            addTearDown(() => appLanguage.value = AppLanguage.en);
            await start(tester);
            await touch(tester, switch (kind) {
              TargetKind.habit => 'habit:x',
              TargetKind.workout => 'workout:x',
              TargetKind.lesson => 'class:x',
              _ => _payload('r', target: about(kind, 'x')),
            });
            expect(list, findsWidgets);
            expect(
              find.text(tr(_gone, 'Ini sudah tidak ada.')),
              findsOneWidget,
            );
            expect(tester.takeException(), isNull);
            await close(tester);
          },
        );
      }
    }

    testWidgets('does not call deleted what it could not ask for', (
      tester,
    ) async {
      await start(tester);
      isDown = true;
      await touch(tester, _payload('r', target: about(TargetKind.debt, 'd')));
      expect(find.byType(DebtsScreen), findsOneWidget);
      await touch(tester, _payload('r', target: about(TargetKind.task, 'x')));
      expect(tab(tester), 1);
      expect(find.text(_gone), findsNothing);
      expect(tester.takeException(), isNull);
      await close(tester);
    });

    testWidgets('waits for the lock, and says there what is gone', (
      tester,
    ) async {
      AppLock create() => AppLock(storage: storage, device: phone);
      phone.answer = PhoneAnswer.accepted;
      await create().usePhone();
      phone.answer = PhoneAnswer.refused;
      final lock = create();
      await lock.load();
      startedBy = _payload('r', target: about(TargetKind.task, 'x'));
      await start(tester, lock: lock);
      expect(find.byType(LockScreen), findsOneWidget);
      // Longer than a message stays.
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(find.text(_gone, skipOffstage: false), findsNothing);
      phone.answer = PhoneAnswer.accepted;
      await tester.tap(find.byKey(const Key('lock_ask')));
      await tester.pumpAndSettle();
      expect(find.byType(LockScreen), findsNothing);
      expect(tab(tester), 1);
      expect(find.text(_gone), findsOneWidget);

      await touch(tester, _payload('r', target: about(TargetKind.task, 't')));
      expect(find.byType(TaskDetailScreen).hitTestable(), findsOneWidget);
      await close(tester);
    });

    testWidgets('opens nothing before the sign-in, nor after it', (
      tester,
    ) async {
      storage = MemoryTokenStorage(
        initialServerMode: ServerMode.remote,
        initialServerUrl: 'http://localhost:8000',
      );
      startedBy = _payload('r', target: about(TargetKind.task, 't'));
      final auth = await start(tester);
      expect(find.byType(AuthGateScreen), findsOneWidget);
      await touch(tester, _payload('r', target: about(TargetKind.note, 'n')));
      expect(find.byType(AuthGateScreen), findsOneWidget);
      await auth.checkServer('http://localhost:8000');
      expect(
        await auth.submitLogin(identifier: 'owner', password: 'secret'),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(find.byType(JarvisShell), findsOneWidget);
      expect(find.byType(TaskDetailScreen), findsNothing);
      expect(find.byType(NoteScreen), findsNothing);
      expect(launchReads, 1);
      // From now on it works.
      await touch(tester, _payload('r', target: about(TargetKind.task, 't')));
      expect(find.byType(TaskDetailScreen), findsOneWidget);
      await close(tester);
    });

    testWidgets('opens only the last of two', (tester) async {
      await start(tester);
      onNotificationOpened(
        _touch(_payload('r', target: about(TargetKind.debt, 'd'))),
      );
      await touch(tester, _payload('r', target: about(TargetKind.note, 'n')));
      expect(find.byType(NoteScreen), findsOneWidget);
      expect(find.byType(DebtDetailScreen, skipOffstage: false), findsNothing);
      await close(tester);
    });
  });
}
