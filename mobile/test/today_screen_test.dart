import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/home/home_controller.dart';
import 'package:jarvis_mobile/shared/widgets/app_ui.dart';

import 'support/fake_server.dart';
import 'support/today_page.dart';

class _DeniedScheduler extends InMemoryReminderNotificationScheduler {
  ReminderNotificationPermissionStatus status =
      ReminderNotificationPermissionStatus.denied;

  @override
  ReminderNotificationPermissionStatus get permissionStatus => status;

  @override
  Future<bool> requestPermissionOrOpenSettings() async {
    status = ReminderNotificationPermissionStatus.granted;
    return true;
  }
}

Map<String, dynamic> _proposal(String id) => {
  'id': id,
  'action_type': 'delete_task',
  'risk_level': '3',
  'payload': {'task_id': 't-9', 'title': 'Old notes'},
  'status': 'pending',
  'created_at': '2026-12-01T00:00:00Z',
  'updated_at': '2026-12-01T00:00:00Z',
};

void main() {
  late FakeServer server;
  final now = DateTime.now();
  DateTime day(int offset) => DateTime(now.year, now.month, now.day + offset);

  setUp(() {
    server = FakeServer();
    server.bodies['/tasks'] = {
      'items': [
        taskJson('none', 'Portfolio'),
        taskJson('late', 'Quiz', due: day(-1), course: 'Calculus'),
        taskJson('soon', 'Report', due: day(3), status: 'in_progress'),
        taskJson('far', 'Slides', due: day(13)),
        taskJson('old', 'Finished', due: day(1), status: 'done'),
        taskJson('step', 'Collect data', parent: 'soon'),
        taskJson('milk', 'Buy milk', kind: 'todo'),
        taskJson('idea', 'Find an idea', kind: 'someday'),
        taskJson(
          'water',
          'Fill the bottle',
          kind: 'todo',
          status: 'done',
          completed: now,
        ),
        taskJson(
          'gone',
          'Done before',
          kind: 'todo',
          status: 'done',
          completed: day(-2),
        ),
      ],
    };
    server.bodies['/habits'] = {
      'timezone': 'UTC',
      'items': [
        habitJson('run', 'Run', done: [day(0)]),
        habitJson('read', 'Read'),
        habitJson('rest', 'Rests today', weekdays: [now.weekday % 7 + 1]),
      ],
    };
  });

  Future<List<String>> open(
    WidgetTester tester, {
    Size size = const Size(390, 1500),
    double scale = 1,
    ReminderNotificationScheduler? scheduler,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final api = server.client();
    final home = HomeController(apiClient: api);
    addTearDown(home.dispose);
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        home: TodayPage(
          api: api,
          home: home,
          scheduler: scheduler,
          onAsk: (text) => opened.add('ask: $text'),
          onSpeak: () => opened.add('speak'),
          onOpen: opened.add,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return opened;
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  testWidgets('one sentence says what the day holds', (tester) async {
    await open(tester);
    final brief = tester.widget<Text>(find.byKey(const Key('home_brief')));
    final text = brief.textSpan!.toPlainText();
    expect(text, contains('nearly due or late'));
    expect(text, endsWith('1 habit still open.'));

    await tester.tap(find.byKey(const Key('home_habit_read')));
    await tester.pumpAndSettle();
    final after = tester.widget<Text>(find.byKey(const Key('home_brief')));
    expect(after.textSpan!.toPlainText(), isNot(contains('habit')));
  });

  testWidgets('shows the nearest tasks, the to-dos and the habits of today', (
    tester,
  ) async {
    await open(tester);
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('Quiz'), lessThan(top('Report')));
    expect(top('Report'), lessThan(top('Slides')));
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.text('3 days left'), findsOneWidget);
    expect(find.text('Calculus'), findsOneWidget);
    for (final hidden in [
      'Portfolio',
      'Finished',
      'Collect data',
      'Find an idea',
      'Done before',
      'Rests today',
    ]) {
      expect(find.text(hidden), findsNothing, reason: hidden);
    }
    expect(top('Buy milk'), lessThan(top('Fill the bottle')));
    expect(find.text('1 of 2 done'), findsOneWidget);
  });

  testWidgets('the circle moves a task on, and done can be undone', (
    tester,
  ) async {
    server.bodies['PATCH /tasks/late'] = taskJson(
      'late',
      'Quiz',
      due: day(-1),
      status: 'in_progress',
    );
    server.bodies['PATCH /tasks/soon'] = taskJson(
      'soon',
      'Report',
      due: day(3),
      status: 'done',
    );
    await open(tester);
    await tap(tester, 'task_status_late');
    expect(server.changes.single.body, {'status': 'in_progress'});
    expect(find.byType(SnackBar), findsNothing);

    server.changes.clear();
    await tap(tester, 'task_status_soon');
    expect(server.changes.single.body, {'status': 'done'});
    expect(find.text('Report'), findsNothing);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(server.changes.last.body, {'status': 'in_progress'});
  });

  testWidgets('the workout of today is shown until it is done', (
    tester,
  ) async {
    server.bodies['/workouts'] = {
      'items': [
        workoutJson('push', 'Push', weekdays: [now.weekday]),
        workoutJson('pull', 'Pull', weekdays: [now.weekday % 7 + 1]),
      ],
    };
    await open(tester);
    expect(find.text('Pull'), findsNothing);
    await tap(tester, 'home_workout_push');
    expect(find.text('No exercises yet'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();

    server.bodies['/workout-sessions'] = {
      'items': [sessionJson('s', 'push', 'Push', day(0), [])],
      'total': 1,
    };
    await tester.drag(find.byType(ListView), const Offset(0, 500));
    await tester.pumpAndSettle();
    expect(find.text('Push'), findsNothing);
  });

  testWidgets('a habit is marked, and the mark goes away when that fails', (
    tester,
  ) async {
    final path = '/habits/read/days/${isoDay(now)}';
    server.bodies['PUT $path'] = habitJson('read', 'Read', done: [day(0)]);
    await open(tester);
    await tap(tester, 'home_habit_read');
    expect(server.changes.single.call, 'PUT $path');
    expect(find.text('2 of 2 done'), findsOneWidget);

    server.failures['DELETE $path'] = 'Disk is full';
    await tap(tester, 'home_habit_read');
    expect(find.text('2 of 2 done'), findsOneWidget);
    expect(find.text('Disk is full'), findsWidgets);
  });

  testWidgets('actions that wait are reviewed in a sheet that closes itself', (
    tester,
  ) async {
    server.bodies['/actions?pending'] = {
      'items': [_proposal('p-1'), _proposal('p-2')],
    };
    await open(tester);
    expect(find.text('2 actions wait for you'), findsOneWidget);
    await tap(tester, 'home_review');

    server.bodies['/actions?pending'] = {
      'items': [_proposal('p-2')],
    };
    await tap(tester, 'action_approve_p-1');
    expect(server.changes.last.call, 'POST /actions/p-1/approve');
    expect(find.byKey(const Key('action_reject_p-2')), findsOneWidget);

    server.bodies.remove('/actions?pending');
    await tap(tester, 'action_reject_p-2');
    expect(server.changes.last.call, 'POST /actions/p-2/reject');
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byKey(const Key('home_approvals')), findsNothing);
  });

  testWidgets('a refused approval says why in the sheet', (tester) async {
    server.bodies['/actions?pending'] = {
      'items': [_proposal('p-1')],
    };
    server.failures['/actions/p-1/approve'] = 'Already handled';
    await open(tester);
    await tap(tester, 'home_review');
    await tap(tester, 'action_approve_p-1');
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Already handled'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the field asks with text and listens without it', (
    tester,
  ) async {
    final opened = await open(tester);
    await tap(tester, 'home_speak');
    await tester.enterText(
      find.byKey(const Key('home_quick_chat_field')),
      ' Plan my day ',
    );
    await tester.pump();
    expect(find.byKey(const Key('home_speak')), findsNothing);
    await tap(tester, 'home_quick_chat_send');
    expect(opened, ['speak', 'ask: Plan my day']);
    expect(find.byKey(const Key('home_speak')), findsOneWidget);
  });

  testWidgets('links open their pages', (tester) async {
    server.bodies['/calendar/events'] = {
      'connected': true,
      'items': <Object>[],
    };
    server.bodies['/llm-configs'] = {'items': <Object>[]};
    final opened = await open(tester);
    expect(find.text('Nothing planned today'), findsOneWidget);
    for (final key in [
      'home_open_settings',
      'home_setup_ai',
      'home_calendar_week',
      'home_task_late',
      'home_open_todos',
      'home_open_habits',
    ]) {
      await tap(tester, key);
    }
    expect(opened, ['settings', 'ai', 'calendar', 'late', 'todos', 'habits']);
  });

  testWidgets('offers to allow the reminders that cannot ring', (tester) async {
    server.bodies['/habits'] = {
      'timezone': 'UTC',
      'items': [habitJson('run', 'Run', remind: '06:00')],
    };
    await open(tester, scheduler: _DeniedScheduler());
    expect(find.text('Reminders are off'), findsOneWidget);
    await tap(tester, 'home_allow_reminders');
    expect(find.text('Reminders are off'), findsNothing);
  });

  testWidgets('an empty day tells how to start, a failure can be retried', (
    tester,
  ) async {
    server.bodies.clear();
    await open(tester);
    expect(find.text('Nothing to do yet'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    server.failures['/tasks'] = 'Database is down';
    await open(tester);
    expect(find.text('Nothing to do yet'), findsNothing);
    expect(find.text('Database is down'), findsOneWidget);
    server.failures.clear();
    await tap(tester, 'home_retry');
    expect(find.text('Database is down'), findsNothing);
  });

  testWidgets('fits 320x640 with text scale 2.0 and has large targets', (
    tester,
  ) async {
    server.bodies['/actions?pending'] = {
      'items': [_proposal('p-1')],
    };
    server.bodies['/llm-configs'] = {'items': <Object>[]};
    server.bodies['/calendar/events'] = {
      'connected': true,
      'items': [
        {
          'id': 'e',
          'summary': 'A meeting with a rather long name for this screen',
          'location': 'Library',
          'start': day(0).add(const Duration(hours: 9)).toIso8601String(),
          'end': day(0).add(const Duration(hours: 10)).toIso8601String(),
        },
      ],
    };
    await open(tester, size: const Size(320, 640), scale: 2);
    expect(tester.takeException(), isNull);
    final list = find.byType(Scrollable).first;
    for (final key in [
      'home_open_settings',
      'home_speak',
      'home_setup_ai',
      'home_review',
      'home_calendar_week',
      'task_status_late',
      'todo_check_milk',
      'home_open_todos',
      'home_open_habits',
      'home_habit_run',
    ]) {
      final target = find.byKey(Key(key));
      await tester.scrollUntilVisible(target, 100, scrollable: list);
      final size = tester.getSize(target);
      expect(size.height, greaterThanOrEqualTo(48), reason: key);
      expect(size.width, greaterThanOrEqualTo(48), reason: key);
      expect(tester.takeException(), isNull, reason: key);
    }
    expect(find.byType(AppCard), findsWidgets);
  });
}
