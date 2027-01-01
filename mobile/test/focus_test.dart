import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/models/focus_models.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/notifications/routine_alerts.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/focus/focus_controller.dart';
import 'package:jarvis_mobile/features/focus/focus_labels.dart';
import 'package:jarvis_mobile/features/focus/focus_screen.dart';
import 'package:jarvis_mobile/features/focus/study_time_screen.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';
import 'package:timezone/data/latest.dart' as tz_data;

import 'support/fake_server.dart';

Map<String, dynamic> statsJson({
  String period = 'week',
  int minutes = 85,
  bool hasStart = true,
}) => {
  'period': period,
  'start': hasStart ? '2026-12-28' : null,
  'end': hasStart ? '2027-01-03' : null,
  'semester': period == 'semester' && hasStart ? 'Semester 5' : null,
  'minutes': minutes,
  'buckets': [
    if (hasStart)
      for (var i = 0; i < 7; i++)
        {
          'start': isoDay(DateTime(2026, 12, 28 + i)),
          'end': isoDay(DateTime(2026, 12, 28 + i)),
          'minutes': i == 2 ? minutes : 0,
        },
  ],
  'courses': [
    if (minutes > 0) ...[
      {'course': 'Statistics', 'minutes': 60},
      {'course': null, 'minutes': 25},
    ],
  ],
  'recent': [
    if (minutes > 0)
      {
        'day': '2026-12-01',
        'title': 'Report',
        'course': 'Statistics',
        'sessions': [
          for (final (id, hour) in [('f2', 14), ('f1', 9)])
            {
              'id': id,
              'started_at': DateTime(
                2026,
                12,
                1,
                hour,
                5,
              ).toUtc().toIso8601String(),
              'minutes': 30,
            },
        ],
        'minutes': 60,
      },
  ],
};

void main() {
  tz_data.initializeTimeZones();
  late FakeServer server;
  late InMemoryReminderNotificationScheduler alarms;
  var now = DateTime(2026, 12, 30, 9);

  setUp(() {
    server = FakeServer();
    alarms = InMemoryReminderNotificationScheduler();
    now = DateTime(2026, 12, 30, 9);
  });
  tearDown(() {
    appLanguage.value = AppLanguage.en;
    focusIsWanted.value = false;
  });

  FocusController build() {
    final controller = FocusController(
      apiClient: server.client(),
      notificationScheduler: alarms,
      clock: () => now,
    );
    addTearDown(controller.dispose);
    return controller;
  }

  List<TaskItem> tasks() => [
    TaskItem.fromJson(taskJson('t1', 'Report', course: 'Statistics')),
    TaskItem.fromJson(taskJson('t2', 'Groceries')),
  ];

  Future<void> pump(WidgetTester tester, Widget page) async {
    await tester.pumpWidget(
      MaterialApp(theme: JarvisTheme.light(), home: page),
    );
    await tester.pumpAndSettle();
  }

  Future<FocusController> pumpFocus(WidgetTester tester) async {
    final controller = build();
    await pump(
      tester,
      FocusScreen(
        controller: controller,
        tasks: tasks,
        courses: () => const ['Databases', 'Statistics'],
      ),
    );
    return controller;
  }

  String time(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('focus_time'))).data!;

  Future<void> tap(WidgetTester tester, String key) async {
    final target = find.byKey(Key(key));
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  group('the time left', () {
    test('follows from the end, also after the app was closed', () async {
      server.bodies['/focus'] = focusJson(now: now, session: 'focus');
      final controller = build();
      await controller.load();
      expect(controller.left, const Duration(minutes: 25));
      now = now.add(const Duration(minutes: 24, seconds: 59));
      expect(controller.left, const Duration(seconds: 1));
      expect(controller.isOpen, isTrue);
      now = now.add(const Duration(hours: 5));
      expect(controller.left, Duration.zero);
      expect(controller.isOpen, isFalse);
    });

    test('stands still during a pause', () async {
      server.bodies['/focus'] = focusJson(
        now: now,
        session: 'focus',
        left: const Duration(minutes: 7),
        isPaused: true,
      );
      final controller = build();
      await controller.load();
      now = now.add(const Duration(hours: 9));
      expect(controller.left, const Duration(minutes: 7));
      expect(controller.isOpen, isTrue);
      expect(alarms.focusAlerts, isEmpty);
    });

    test('is right on a phone with a wrong clock', () async {
      server.bodies['/focus'] = focusJson(
        now: now.add(const Duration(hours: 2)),
        session: 'focus',
      );
      final controller = build();
      await controller.load();
      expect(controller.left, const Duration(minutes: 25));
      // The phone rings by its own clock.
      expect(
        alarms.focusAlerts.single.firstTime.isAtSameMomentAs(
          now.add(const Duration(minutes: 25)),
        ),
        isTrue,
      );
    });

    test('is written with whole seconds', () {
      expect(
        formatCountdown(const Duration(minutes: 15, seconds: 30)),
        '15:30',
      );
      expect(formatCountdown(const Duration(milliseconds: 200)), '00:01');
      expect(formatCountdown(const Duration(minutes: 180)), '180:00');
      expect(formatMinutes(0), '0 m');
      expect(formatMinutes(60), '1 h');
      expect(formatMinutes(375), '6 h 15 m');
    });
  });

  group('the alarm', () {
    test('rings at the end and is taken away when that changes', () async {
      server.bodies['/focus/start'] = focusJson(
        now: now,
        session: 'focus',
        next: ('break', 1, 5),
      );
      server.bodies['/focus/pause'] = focusJson(
        now: now,
        session: 'focus',
        isPaused: true,
      );
      server.bodies['/focus/stop'] = focusJson(
        now: now,
        session: 'focus',
        left: Duration.zero,
        minutes: 3,
      );
      final controller = build();
      expect(await controller.startFocus(), isTrue);
      final alarm = alarms.focusAlerts.single;
      expect(alarm.payload, '${kFocusAlertPayloadPrefix}f1');
      expect(alarm.repeats, isFalse);
      expect(alarm.name, 'Focus session done');
      expect(alarm.body, 'Take a break of 5 minutes.');
      await controller.pause();
      expect(alarms.focusAlerts, isEmpty);
      await controller.startFocus();
      expect(alarms.focusAlerts, hasLength(1));
      await controller.stop();
      expect(alarms.focusAlerts, isEmpty);
    });

    test('stays when the session ended by itself', () async {
      server.bodies['/focus'] = focusJson(now: now, session: 'focus');
      final controller = build();
      await controller.load();
      expect(alarms.focusAlerts, hasLength(1));
      now = now.add(const Duration(minutes: 25));
      server.bodies['/focus'] = focusJson(
        now: now,
        session: 'focus',
        left: Duration.zero,
        next: ('break', 1, 5),
      );
      await controller.load();
      expect(alarms.focusAlerts, hasLength(1));
    });

    test('is for the break as well', () {
      final session = FocusSession.fromJson(
        focusJson(now: now, session: 'break')['session']
            as Map<String, dynamic>,
      );
      const next = FocusStep(isBreak: false, round: 2, minutes: 25);
      final alarm = planFocusAlert(
        session,
        next,
        now.add(const Duration(minutes: 5)),
        now,
      ).single;
      expect(alarm.name, 'The break is over');
      expect(alarm.body, 'Session 2 can start.');
      expect(planFocusAlert(session, next, now, now), isEmpty);
      expect(planFocusAlert(null, next, now, now), isEmpty);
    });
  });

  group('the page', () {
    testWidgets('starts a session for a task and its course', (tester) async {
      server.bodies['/focus'] = focusJson(now: now);
      server.bodies['/focus/start'] = focusJson(
        now: now,
        session: 'focus',
        taskId: 't1',
        title: 'Report',
        course: 'Statistics',
        next: ('break', 1, 5),
      );
      await pumpFocus(tester);
      expect(time(tester), '25:00');
      await tap(tester, 'focus_task');
      await tap(tester, 'focus_task_t1');
      expect(find.text('Statistics'), findsOneWidget);
      await tap(tester, 'focus_start');
      expect(server.changes.single.call, 'POST /focus/start');
      expect(server.changes.single.body, {
        'kind': 'focus',
        'task_id': 't1',
        'course': 'Statistics',
      });
      expect(find.text('Report'), findsOneWidget);
      expect(
        find.text('Session 1 of 4, then a break of 5 minutes'),
        findsOneWidget,
      );
      now = now.add(const Duration(minutes: 9, seconds: 30));
      await tester.pump(const Duration(seconds: 1));
      expect(time(tester), '15:30');
    });

    testWidgets('needs neither a task nor a course', (tester) async {
      server.bodies['/focus'] = focusJson(
        now: now,
        session: 'focus',
        left: Duration.zero,
        minutes: 10,
        title: 'Report',
        course: 'Statistics',
      );
      server.bodies['/focus/start'] = focusJson(now: now, session: 'focus');
      await pumpFocus(tester);
      // What was worked on last is offered again.
      expect(find.text('Report'), findsOneWidget);
      await tester.tap(find.byTooltip('Clear Task'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Clear Category'));
      await tester.pumpAndSettle();
      await tap(tester, 'focus_start');
      expect(server.changes.single.body, {
        'kind': 'focus',
        'task_id': null,
        'course': null,
      });
    });

    testWidgets('offers the break once the time is up', (tester) async {
      server.bodies['/focus'] = focusJson(
        now: now,
        session: 'focus',
        round: 4,
        next: ('break', 4, 15),
      );
      server.bodies['/focus/start'] = focusJson(
        now: now,
        session: 'break',
        round: 4,
        left: const Duration(minutes: 15),
      );
      await pumpFocus(tester);
      expect(find.byKey(const Key('focus_pause')), findsOneWidget);
      now = now.add(const Duration(minutes: 25));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Session 4 is done'), findsOneWidget);
      expect(find.byKey(const Key('focus_skip_break')), findsOneWidget);
      expect(time(tester), '15:00');
      await tap(tester, 'focus_start');
      expect(server.changes.single.body, {'kind': 'break'});
    });

    testWidgets('says how much an early end counts', (tester) async {
      server.bodies['/focus'] = focusJson(now: now, session: 'focus');
      server.bodies['/focus/stop'] = focusJson(
        now: now,
        session: 'focus',
        left: Duration.zero,
        minutes: 12,
      );
      await pumpFocus(tester);
      await tap(tester, 'focus_stop');
      expect(find.text('12 m counted.'), findsOneWidget);

      server.bodies['/focus'] = focusJson(now: now, session: 'focus');
      server.bodies['/focus/stop'] = focusJson(now: now);
      await tester.pumpWidget(const SizedBox());
      await pumpFocus(tester);
      await tap(tester, 'focus_stop');
      expect(
        find.text('Less than a minute, so nothing was counted.'),
        findsOneWidget,
      );
    });

    testWidgets('changes the lengths', (tester) async {
      server.bodies['/focus'] = focusJson(now: now);
      server.bodies['/focus/lengths'] = focusJson(now: now);
      await pumpFocus(tester);
      await tap(tester, 'focus_lengths');
      await tester.tap(find.byTooltip('More: Focus'));
      await tester.tap(find.byTooltip('Less: Break'));
      await tap(tester, 'focus_lengths_save');
      expect(server.changes.single.call, 'PUT /focus/lengths');
      expect(server.changes.single.body, {
        'focus_minutes': 30,
        'break_minutes': 4,
        'long_break_minutes': 15,
      });
      expect(find.byKey(const Key('focus_lengths_save')), findsNothing);
    });

    testWidgets('says what failed and tries again', (tester) async {
      server.failures['/focus'] = 'Down for a moment';
      await pumpFocus(tester);
      expect(find.text('Down for a moment'), findsOneWidget);
      server.failures.clear();
      server.bodies['/focus'] = focusJson(now: now);
      await tap(tester, 'focus_retry');
      server.failures['/focus/start'] = 'Not now';
      await tap(tester, 'focus_start');
      expect(find.text('Not now'), findsOneWidget);
      expect(find.byKey(const Key('focus_start')), findsOneWidget);
    });
  });

  group('the study time', () {
    Future<void> pumpStats(WidgetTester tester) =>
        pump(tester, StudyTimeScreen(controller: build()));

    testWidgets('adds up by course and session', (tester) async {
      server.bodies['/focus/stats'] = statsJson();
      await pumpStats(tester);
      for (final text in [
        'This week',
        'Statistics',
        'Without a category',
        'Report',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(
        tester.widget<Text>(find.byKey(const Key('study_total'))).data,
        '1 h 25 m',
      );
      expect(find.byTooltip('Wednesday: 1 h 25 m'), findsOneWidget);
      expect(find.textContaining('2 sessions'), findsOneWidget);
      server.bodies['/focus/stats'] = statsJson(period: 'semester');
      await tap(tester, 'study_semester');
      expect(find.text('Semester 5'), findsOneWidget);
      expect(server.reads.last.queryParameters, {'period': 'semester'});
    });

    testWidgets('deletes a session after a question', (tester) async {
      server.bodies['/focus/stats'] = statsJson();
      server.bodies['/focus/sessions/f1'] = focusJson(now: now);
      await pumpStats(tester);
      await tap(tester, 'study_work_f2');
      expect(find.text('14:05'), findsOneWidget);
      expect(find.text('09:05'), findsOneWidget);
      await tap(tester, 'study_delete_f1');
      expect(find.textContaining('Report, 09:05, 30 m'), findsOneWidget);
      await tap(tester, 'confirm_delete_cancel');
      expect(server.changes, isEmpty);

      await tap(tester, 'study_work_f2');
      await tap(tester, 'study_delete_f1');
      server.bodies['/focus/stats'] = statsJson(minutes: 30);
      await tap(tester, 'confirm_delete_button');
      expect(server.changes.single.call, 'DELETE /focus/sessions/f1');
      expect(
        tester.widget<Text>(find.byKey(const Key('study_total'))).data,
        '30 m',
      );
    });

    testWidgets('says why a session was not deleted', (tester) async {
      server.bodies['/focus'] = focusJson(now: now);
      server.bodies['/focus/stats'] = statsJson();
      server.failures['/focus/sessions/f2'] = 'Not now';
      await pumpStats(tester);
      await tap(tester, 'study_work_f2');
      await tap(tester, 'study_delete_f2');
      await tap(tester, 'confirm_delete_button');
      expect(find.text('Not now'), findsOneWidget);
      expect(find.byKey(const Key('study_work_f2')), findsOneWidget);
    });

    testWidgets('has nothing to show at first', (tester) async {
      server.bodies['/focus/stats'] = statsJson(minutes: 0);
      await pumpStats(tester);
      expect(find.textContaining('Finish a focus session'), findsOneWidget);
      server.bodies['/focus/stats'] = statsJson(
        period: 'semester',
        minutes: 0,
        hasStart: false,
      );
      await tap(tester, 'study_semester');
      expect(find.textContaining('No semester has started'), findsOneWidget);
    });
  });

  for (final language in AppLanguage.values) {
    testWidgets('fits a small phone with large text in ${language.name}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      appLanguage.value = language;
      const title = 'A very long title of a report about linear regression';
      for (final body in [
        focusJson(now: now, title: title),
        focusJson(now: now, session: 'focus', title: title, course: title),
        focusJson(now: now, session: 'break'),
        focusJson(
          now: now,
          session: 'focus',
          left: Duration.zero,
          title: title,
          next: ('break', 1, 5),
        ),
      ]) {
        server.bodies['/focus'] = body;
        await pumpFocus(tester);
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -900));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
      server.bodies['/focus/stats'] = statsJson();
      await pump(tester, StudyTimeScreen(controller: build()));
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -900));
      await tester.pumpAndSettle();
      await tap(tester, 'study_work_f2');
      expect(find.byKey(const Key('study_delete_f1')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the notification opens the page', (tester) async {
    now = DateTime.now();
    server.bodies['/focus'] = focusJson(now: now, session: 'focus');
    final client = server.client();
    final auth = AuthController(
      apiClient: client,
      storage: client.storage,
      notificationScheduler: alarms,
    );
    addTearDown(auth.dispose);
    await pump(tester, JarvisShell(authController: auth));
    // The alarm is set although the page was never open.
    expect(alarms.focusAlerts, hasLength(1));
    focusIsWanted.value = true;
    await tester.pumpAndSettle();
    expect(find.byType(FocusScreen), findsOneWidget);
    expect(focusIsWanted.value, isFalse);
    await tester.pumpWidget(const SizedBox());
  });
}
