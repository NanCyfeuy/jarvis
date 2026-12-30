import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/background/proactive_sync_service.dart';
import 'package:jarvis_mobile/core/device/home_widgets.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/models/class_item.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/models/workout_models.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/classes/classes_screen.dart';
import 'package:jarvis_mobile/features/home_widgets/home_widget_snapshot.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';
import 'package:jarvis_mobile/features/tasks/task_detail_screen.dart';
import 'package:jarvis_mobile/features/tasks/tasks_controller.dart';

import 'support/fake_server.dart';

typedef Json = Map<String, dynamic>;

void main() {
  group('the snapshot', () {
    // A Saturday.
    final now = DateTime(2026, 12, 26, 9, 30);

    Json build({
      List<Json> classes = const [],
      Json? task,
      List<Json> workouts = const [],
      bool trainedToday = false,
      List<Json> todos = const [],
    }) {
      final plan = workouts.map(Workout.fromJson).toList();
      return jsonDecode(
        homeWidgetSnapshot(
          now: now,
          classes: classes.map(ClassItem.fromJson).toList(),
          nearestTask: task == null ? null : TaskItem.fromJson(task),
          workoutsOn: (day) => trainedToday && day == dayOf(now)
              ? const []
              : plan.where((workout) => workout.isPlannedOn(day)).toList(),
          todos: todos.map(TaskItem.fromJson).toList(),
          accent: JarvisAccent.blue,
        ),
      );
    }

    /// Chosen as the widgets do it.
    Json frameAt(Json snapshot, DateTime time) => (snapshot['frames'] as List)
        .cast<Json>()
        .lastWhere((frame) => !DateTime.parse(frame['from']).isAfter(time));

    List<String> rowsAt(Json snapshot, DateTime time) => [
      for (final row in frameAt(snapshot, time)['rows'] as List)
        '${row['title']}: ${row['subtitle']}',
    ];

    test('moves on when a class starts, ends, and at midnight', () {
      final snapshot = build(
        classes: [
          classJson('a', 'Physics', 6, place: 'Room 301'),
          classJson('b', 'Algebra', 6, start: '13:00', end: '15:30'),
          classJson('c', 'Ethics', 1, start: '10:00', end: '11:00'),
        ],
      );
      String at(int day, int hour, [int minute = 0]) =>
          rowsAt(snapshot, DateTime(2026, 12, day, hour, minute)).single;
      expect(at(26, 7, 59), 'Physics: 08:00 · Room 301');
      expect(at(26, 8), 'Physics: Until 09:40 · Room 301');
      expect(at(26, 9, 39), 'Physics: Until 09:40 · Room 301');
      expect(at(26, 9, 40), 'Algebra: 13:00');
      expect(at(26, 15, 30), 'Ethics: Mon 28 Dec 10:00');
      expect(at(27, 0), 'Ethics: Tomorrow 10:00');
      expect(at(28, 0), 'Ethics: 10:00');
      expect(
        frameAt(snapshot, DateTime(2026, 12, 27, 0))['day'],
        'Sunday, 27 December',
      );
      final running = frameAt(snapshot, DateTime(2026, 12, 26, 8))['class'];
      expect(running, {
        'heading': 'Now',
        'name': 'Physics',
        'time': 'Until 09:40',
        'place': 'Room 301',
      });
    });

    test('keeps to the last day of a class', () {
      final snapshot = build(
        classes: [
          classJson('a', 'Physics', 6, until: DateTime(2026, 12, 26)),
        ],
      );
      expect(rowsAt(snapshot, now), ['Physics: Until 09:40']);
      expect(rowsAt(snapshot, DateTime(2026, 12, 26, 10)), isEmpty);
      expect(rowsAt(snapshot, DateTime(2027, 1, 2)), isEmpty);
    });

    test('goes from one semester to the next', () {
      final snapshot = build(
        classes: [
          classJson('a', 'Physics', 1, until: DateTime(2026, 12, 28)),
          classJson('b', 'Algebra', 1, since: DateTime(2027, 1, 4)),
        ],
      );
      expect(rowsAt(snapshot, now), ['Physics: Mon 28 Dec 08:00']);
      expect(rowsAt(snapshot, DateTime(2026, 12, 28, 9, 40)), [
        'Algebra: Mon 4 Jan 08:00',
      ]);
      expect(rowsAt(snapshot, DateTime(2027, 1, 4, 8)), [
        'Algebra: Until 09:40',
      ]);
    });

    test('counts the days to a deadline from the day that is shown', () {
      final snapshot = build(
        task: taskJson('t', 'Lab report', due: DateTime(2026, 12, 27, 23, 59)),
      );
      expect(rowsAt(snapshot, now), ['Lab report: Tomorrow']);
      expect(rowsAt(snapshot, DateTime(2026, 12, 27)), ['Lab report: Today']);
      expect(rowsAt(snapshot, DateTime(2026, 12, 28)), [
        'Lab report: Yesterday',
      ]);
      expect(rowsAt(build(task: taskJson('t', 'Portfolio')), now), [
        'Portfolio: No deadline',
      ]);
    });

    test('shows the workout of each day while it is not done', () {
      final workouts = [
        workoutJson('w', 'Legs', weekdays: [6], exercises: {'e': null}),
      ];
      final open = build(workouts: workouts);
      expect(rowsAt(open, now), ['Legs: 1 exercise']);
      expect(rowsAt(open, DateTime(2026, 12, 27)), isEmpty);
      final done = build(workouts: workouts, trainedToday: true);
      expect(rowsAt(done, now), isEmpty);
      expect(rowsAt(done, DateTime(2027, 1, 2)), ['Legs: 1 exercise']);
    });

    test('says when it is too old', () {
      final snapshot = build();
      expect(frameAt(snapshot, DateTime(2027, 1, 8, 23, 59)).keys, [
        'from',
        'day',
        'rows',
      ]);
      expect(
        frameAt(snapshot, DateTime(2027, 1, 9))['message'],
        'Open JARVIS to see your day',
      );
    });

    test('is in the language of the app and holds no notes', () {
      appLanguage.value = AppLanguage.id;
      addTearDown(() => appLanguage.value = AppLanguage.en);
      final snapshot = build(
        classes: [
          classJson('a', 'Fisika', 7, place: 'Ruang 301')..['note'] = 'secret',
        ],
        task: taskJson('t', 'Laporan', note: 'secret'),
        todos: [taskJson('d', 'Beli susu', kind: 'todo', note: 'secret')],
      );
      expect(rowsAt(snapshot, now), [
        'Fisika: Besok 08.00 · Ruang 301',
        'Laporan: Tanpa tenggat',
      ]);
      expect(snapshot['todos'], [
        {'id': 'd', 'title': 'Beli susu'},
      ]);
      expect(jsonEncode(snapshot), isNot(contains('secret')));
    });
  });

  test('the colours of the widgets are those of the app', () {
    for (final (folder, tokens) in [
      ('values', JarvisTokens.light),
      ('values-night', JarvisTokens.dark),
    ]) {
      final file = File('android/app/src/main/res/$folder/colors.xml');
      final colors = {
        for (final match in RegExp(
          r'name="(\w+)">#(\w+)<',
        ).allMatches(file.readAsStringSync()))
          match[1]: Color(int.parse(match[2]!, radix: 16)),
      };
      expect(colors, {
        'widget_surface': tokens.bgSurface,
        'widget_text': tokens.textPrimary,
        'widget_text_secondary': tokens.textSecondary,
        'widget_ring': tokens.borderStrong,
      });
    }
  });

  group('ticked to-dos', () {
    late FakeServer server;
    late InMemoryHomeWidgets widgets;
    late TasksController tasks;

    setUp(() {
      server = FakeServer();
      widgets = InMemoryHomeWidgets()..ticks = {'d'};
      server.bodies['/tasks/d'] = taskJson('d', 'Buy milk', kind: 'todo');
      tasks = TasksController(
        apiClient: server.client(),
        notificationScheduler: InMemoryReminderNotificationScheduler(),
        homeWidgets: widgets,
      );
    });

    List<String> sent() => [
      for (final change in server.changes)
        '${change.call} ${(change.body as Map)['status']}',
    ];

    test('are sent once', () async {
      await Future.wait([tasks.load(), tasks.load()]);
      expect(sent(), ['PATCH /tasks/d done']);
      expect(widgets.ticks, isEmpty);
      await tasks.load();
      expect(sent(), hasLength(1));
    });

    test('wait while the server does not answer', () async {
      server.failures['/tasks/d'] = 'Down';
      await tasks.load();
      expect(widgets.ticks, {'d'});
      server.failures.clear();
      await tasks.load();
      expect(sent().last, 'PATCH /tasks/d done');
      expect(widgets.ticks, isEmpty);
    });

    test('are not sent again after a crash before they were forgotten', () async {
      server.bodies['/tasks/d'] = taskJson(
        'd',
        'Buy milk',
        kind: 'todo',
        status: 'done',
      );
      await tasks.load();
      expect(sent(), isEmpty);
      expect(widgets.ticks, isEmpty);
    });

    test('do not undo a later change in the app', () async {
      server.failures['/tasks/d'] = 'Down';
      await tasks.load();
      server.failures.clear();
      await tasks.updateTask('d', {'status': 'todo'});
      await tasks.load();
      expect(sent(), ['PATCH /tasks/d todo']);
    });
  });

  group('the app', () {
    late FakeServer server;
    late InMemoryHomeWidgets widgets;
    late AuthController auth;

    Future<void> open(WidgetTester tester) async {
      server = FakeServer();
      widgets = InMemoryHomeWidgets();
      server.bodies['/tasks'] = {
        'total': 2,
        'items': [
          taskJson('t', 'Lab report'),
          taskJson('d', 'Buy milk', kind: 'todo'),
        ],
      };
      server.bodies['/classes'] = {
        'timezone': 'UTC',
        'items': [classJson('c', 'Physics', DateTime.now().weekday)],
      };
      server.bodies['/auth/me'] = {'id': 'u', 'username': 'owner'};
      final client = server.client();
      auth = AuthController(
        apiClient: client,
        storage: client.storage,
        notificationScheduler: InMemoryReminderNotificationScheduler(),
        backgroundSyncScheduler: InMemoryBackgroundSyncScheduler(),
        homeWidgets: widgets,
      );
    }

    Future<void> start(WidgetTester tester) async {
      await auth.bootstrap();
      expect(auth.phase, AuthPhase.authenticated);
      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          home: JarvisShell(authController: auth),
        ),
      );
      await tester.pumpAndSettle();
    }

    int tab(WidgetTester tester) =>
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;

    testWidgets('writes a snapshot once everything was loaded', (tester) async {
      await open(tester);
      server.failures['/workouts'] = 'Down';
      await start(tester);
      expect(widgets.snapshot, isNull);

      server.failures.clear();
      await tester.fling(
        find.byType(Scrollable).first,
        const Offset(0, 500),
        1000,
      );
      await tester.pumpAndSettle();
      expect(widgets.snapshot, allOf(contains('Physics'), contains('Buy milk')));

      appLanguage.value = AppLanguage.id;
      addTearDown(() => appLanguage.value = AppLanguage.en);
      await tester.pumpAndSettle();
      expect(widgets.snapshot, contains('Kuliah berikutnya'));
    });

    testWidgets('leaves nothing on the home screen after signing out', (
      tester,
    ) async {
      await open(tester);
      await start(tester);
      expect(widgets.snapshot, contains('Physics'));
      widgets.ticks = {'d'};
      await auth.logout();
      await tester.pump();
      expect(widgets.snapshot, isNot(contains('Physics')));
      expect(widgets.snapshot, contains('Open JARVIS to sign in'));
      expect(widgets.ticks, isEmpty);
    });

    testWidgets('opens what was touched, also when that started it', (
      tester,
    ) async {
      await open(tester);
      widgets.page = 'task/t';
      await start(tester);
      expect(find.byType(TaskDetailScreen), findsOneWidget);

      Future<void> touch(String page) async {
        widgets
          ..page = page
          ..onTouch!();
        await tester.pumpAndSettle();
      }

      await touch('classes');
      expect(find.byType(TaskDetailScreen), findsNothing);
      expect(find.byType(ClassesScreen), findsOneWidget);
      await touch('todos');
      expect(find.byType(ClassesScreen), findsNothing);
      expect(tab(tester), 1);
      expect(find.text('Buy milk'), findsOneWidget);
      await touch('workouts');
      expect(tab(tester), 3);
      await touch('today');
      expect(tab(tester), 0);
      // It was deleted since the widget was drawn.
      await touch('task/gone');
      expect(tab(tester), 1);
      expect(find.byType(TaskDetailScreen), findsNothing);
    });

    testWidgets('finishes a to-do that is ticked while it runs', (
      tester,
    ) async {
      await open(tester);
      server.bodies['/tasks/d'] = taskJson('d', 'Buy milk', kind: 'todo');
      await start(tester);
      widgets
        ..ticks = {'d'}
        ..onTouch!();
      await tester.pumpAndSettle();
      expect(server.changes.map((change) => change.call), ['PATCH /tasks/d']);
      expect(widgets.ticks, isEmpty);
    });
  });
}
