import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/tasks/tasks_controller.dart';
import 'package:jarvis_mobile/features/tasks/tasks_screen.dart';

import 'support/task_server.dart';

void main() {
  late TaskServer server;
  late InMemoryReminderNotificationScheduler alarms;
  late MemoryTokenStorage storage;
  late TasksController controller;
  final now = DateTime.now();
  String at(int days, [int hour = 23]) => DateTime(
    now.year,
    now.month,
    now.day + days,
    hour,
    59,
  ).toUtc().toIso8601String();
  String day(int days) => dateOnly(DateTime(now.year, now.month, now.day + days));

  setUp(() {
    server = TaskServer();
    alarms = InMemoryReminderNotificationScheduler();
    storage = MemoryTokenStorage(
      initialServerUrl: 'https://jarvis.home.lan:8000',
      initialAccessToken: 'tok-1',
      initialRefreshToken: 'ref-1',
    );
  });

  Future<void> tapKey(WidgetTester tester, String key) async {
    final finder = find.byKey(Key(key));
    if (finder.evaluate().isEmpty) {
      // A long page builds what is below the screen only after scrolling.
      await tester.dragUntilVisible(
        finder,
        find.byType(ListView).last,
        const Offset(0, -200),
      );
    }
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String key, String text) async {
    await tester.enterText(find.byKey(Key(key)), text);
    await tester.pump();
  }

  Future<void> open(
    WidgetTester tester, {
    String? tab,
    Size size = const Size(390, 844),
    double scale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    controller = TasksController(
      apiClient: JarvisApiClient(
        storage: storage,
        httpClient: MockClient(server.handle),
      ),
      notificationScheduler: alarms,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        theme: JarvisTheme.light(),
        home: TasksScreen(controller: controller),
      ),
    );
    await tester.pumpAndSettle();
    if (tab != null) {
      await tapKey(tester, 'tasks_tab_$tab');
    }
  }

  double top(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(text)).dy;

  void expectOrder(WidgetTester tester, List<String> texts) {
    for (var i = 1; i < texts.length; i++) {
      expect(
        top(tester, texts[i - 1]),
        lessThan(top(tester, texts[i])),
        reason: '${texts[i - 1]} before ${texts[i]}',
      );
    }
  }

  Map<String, dynamic> change(String method, String path) =>
      server.writesOf(method, '/api/v1/$path').single;

  group('list', () {
    testWidgets('the add button leaves while the list is read', (tester) async {
      await open(tester, size: const Size(390, 420));
      final add = find.byKey(const Key('tasks_add'));
      expect(add.hitTestable(), findsOneWidget);
      await tester.drag(find.byType(ListView).last, const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(add.hitTestable(), findsNothing);
      await tester.drag(find.byType(ListView).last, const Offset(0, 60));
      await tester.pumpAndSettle();
      expect(add.hitTestable(), findsOneWidget);

      await tester.drag(find.byType(ListView).last, const Offset(0, -200));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView).last, const Offset(0, 400));
      await tester.pumpAndSettle();
      await tapKey(tester, 'tasks_tab_reminders');
      expect(add.hitTestable(), findsOneWidget);
    });

    setUp(() {
      server
        ..addTask('t-none', {'title': 'Portfolio'})
        ..addTask('t-late', {
          'title': 'Quiz',
          'due_at': at(-1),
          'project_tag': 'Calculus',
          'given_on': day(-3),
        })
        ..addTask('t-far', {
          'title': 'Slides',
          'due_at': at(20),
          'project_tag': 'Ethics',
          'given_on': day(-60),
        })
        ..addTask('t-soon', {
          'title': 'Lab report',
          'due_at': at(2),
          'status': 'in_progress',
          'description': 'Only the summary',
        })
        ..addTask('t-over', {'title': 'Essay', 'status': 'done'})
        ..addTask('t-old', {'title': 'Old plan', 'status': 'archived'})
        ..addTask('s-1', {'title': 'Collect data', 'parent_task_id': 't-far'})
        ..addTask('d-1', {'title': 'Buy milk', 'kind': 'todo'});
    });

    testWidgets('groups the open tasks by deadline', (tester) async {
      await open(tester);
      expectOrder(tester, [
        'Overdue',
        'Quiz',
        'Next 7 days',
        'Lab report',
        'Later',
        'Slides',
        'No deadline',
        'Portfolio',
      ]);
      expect(find.text('Only the summary'), findsOneWidget);
      expect(find.text('0 of 1 steps'), findsOneWidget);
      for (final hidden in ['Essay', 'Old plan', 'Collect data', 'Buy milk']) {
        expect(find.text(hidden), findsNothing, reason: hidden);
      }
    });

    testWidgets('the circle moves a task to its next status', (tester) async {
      await open(tester);
      await tapKey(tester, 'task_status_t-late');
      expect(change('PATCH', 'tasks/t-late'), {'status': 'in_progress'});
      await tapKey(tester, 'task_status_t-late');
      // Done, and still in its place.
      expect(find.text('Quiz'), findsOneWidget);
      expect(find.text('Overdue'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.text('Quiz'), findsOneWidget);
      expect(server.tasks[1]['status'], 'in_progress');
    });

    testWidgets('filters by status and course, and remembers them', (
      tester,
    ) async {
      await open(tester);
      await tapKey(tester, 'tasks_filter_status');
      await tapKey(tester, 'filter_status_done');
      await tapKey(tester, 'filter_status_todo');
      await tapKey(tester, 'filter_status_in_progress');
      await tapKey(tester, 'filter_apply');
      expect(find.text('Essay'), findsOneWidget);
      expect(find.text('Old plan'), findsOneWidget);
      expect(find.text('Quiz'), findsNothing);

      await tapKey(tester, 'tasks_filter_course');
      await tapKey(tester, 'filter_reset');
      await tapKey(tester, 'filter_course_Ethics');
      await tapKey(tester, 'filter_apply');
      expect(find.text('Slides'), findsOneWidget);
      expect(find.text('Quiz'), findsNothing);

      await open(tester);
      expect(find.text('Slides'), findsOneWidget);
      expect(find.text('Quiz'), findsNothing);
      expect(find.text('Ethics'), findsNWidgets(2));
    });

    testWidgets('filters by the day on which a task was given', (tester) async {
      await open(tester);
      await tapKey(tester, 'tasks_filter_given');
      await tapKey(tester, 'filter_given_last30Days');
      await tapKey(tester, 'filter_apply');
      expect(find.text('Quiz'), findsOneWidget);
      expect(find.text('Slides'), findsNothing);
      expect(find.text('Portfolio'), findsNothing);
    });

    testWidgets('sorts by the day given and by course', (tester) async {
      await open(tester);
      await tapKey(tester, 'tasks_filter_status');
      await tapKey(tester, 'filter_sort_given');
      await tapKey(tester, 'filter_apply');
      expectOrder(tester, ['Quiz', 'Slides', 'No date', 'Portfolio']);

      await tapKey(tester, 'tasks_filter_status');
      await tapKey(tester, 'filter_sort_course');
      await tapKey(tester, 'filter_apply');
      expectOrder(tester, ['Quiz', 'Slides', 'No category', 'Lab report']);
    });

    testWidgets('an empty result can be reset', (tester) async {
      await open(tester);
      await tapKey(tester, 'tasks_filter_course');
      await tapKey(tester, 'filter_course_Ethics');
      await tapKey(tester, 'filter_apply');
      for (final task in server.tasks) {
        task['project_tag'] = null;
      }
      await controller.load();
      await tester.pumpAndSettle();
      expect(find.text('No task fits the filter'), findsOneWidget);
      await tapKey(tester, 'tasks_filter_reset');
      expect(find.text('Quiz'), findsOneWidget);
    });

    testWidgets('search looks at finished tasks, notes and courses', (
      tester,
    ) async {
      await open(tester);
      await tapKey(tester, 'tasks_search');
      await type(tester, 'tasks_search_field', 'essay');
      expect(find.text('Essay'), findsOneWidget);
      expect(find.text('Quiz'), findsNothing);
      await type(tester, 'tasks_search_field', 'SUMMARY lab');
      expect(find.text('Lab report'), findsOneWidget);
      await type(tester, 'tasks_search_field', 'calcul');
      expect(find.text('Quiz'), findsOneWidget);
      await type(tester, 'tasks_search_field', 'nothing like this');
      expect(find.textContaining('No task with'), findsOneWidget);
      await tapKey(tester, 'tasks_search_close');
      expect(find.text('Overdue'), findsOneWidget);
    });

    testWidgets('asks for 500 rows and says when more exist', (tester) async {
      server.totalTasks = 612;
      await open(tester);
      expect(server.listCalls.map((uri) => uri.queryParameters['limit']), [
        '500',
        '500',
      ]);
      expect(find.byKey(const Key('tasks_truncated_note')), findsOneWidget);
      expect(find.textContaining('of 612 tasks'), findsOneWidget);
    });
  });

  testWidgets('a new task keeps everything that was written', (tester) async {
    server.addTask('t-1', {'title': 'Quiz', 'project_tag': 'Calculus'});
    await open(tester);
    await tapKey(tester, 'tasks_add');
    await tapKey(tester, 'task_save');
    expect(find.text('Write a title'), findsOneWidget);

    await type(tester, 'task_title', 'Lab report');
    await tapKey(tester, 'task_course');
    await type(tester, 'course_new', ' calculus ');
    await tapKey(tester, 'course_use');
    await tapKey(tester, 'task_priority');
    await tapKey(tester, 'option_high');
    await tester.ensureVisible(find.byKey(const Key('step_new_field')));
    await type(tester, 'step_new_field', 'Collect data');
    await tapKey(tester, 'step_add');
    await type(tester, 'step_new_field', 'Write it down');
    await tester.ensureVisible(find.byKey(const Key('task_note')));
    await type(tester, 'task_note', 'As a PDF');
    await tapKey(tester, 'task_save');

    final sent = server.writesOf('POST', '/api/v1/tasks').toList();
    expect(sent.first, {
      'title': 'Lab report',
      'priority': 'high',
      'description': 'As a PDF',
      'project_tag': 'Calculus',
      'given_on': day(0),
    });
    expect(sent.skip(1).map((step) => step['title']), [
      'Collect data',
      'Write it down',
    ]);
    expect(sent[1]['parent_task_id'], 'new-1');
    expect(find.text('Lab report'), findsOneWidget);
    expect(find.text('0 of 2 steps'), findsOneWidget);
  });

  testWidgets('a task can get a reminder, which follows its title', (
    tester,
  ) async {
    await open(tester);
    await tapKey(tester, 'tasks_add');
    await type(tester, 'task_title', 'Lab report');
    await tapKey(tester, 'task_reminder');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tapKey(tester, 'task_save');
    final reminder = change('POST', 'reminders');
    expect(reminder['title'], 'Lab report');
    expect(reminder['task_id'], 'new-1');
    expect(alarms.scheduled, hasLength(1));

    await tapKey(tester, 'task_new-1');
    await tapKey(tester, 'task_edit');
    await type(tester, 'task_title', 'Final report');
    await tapKey(tester, 'task_save');
    expect(change('PATCH', 'reminders/new-2'), {'title': 'Final report'});

    await tapKey(tester, 'task_edit');
    await tester.tap(find.byTooltip('Clear Reminder'));
    await tester.pumpAndSettle();
    await tapKey(tester, 'task_save');
    expect(server.reminders, isEmpty);
    expect(alarms.scheduled, isEmpty);
  });

  group('page of a task', () {
    setUp(() {
      server
        ..addTask('t-1', {
          'title': 'Lab report',
          'description': 'As a PDF',
          'project_tag': 'Physics',
          'priority': 'high',
          'given_on': day(-4),
          'due_at': at(2),
        })
        ..addTask('s-1', {
          'title': 'Collect data',
          'parent_task_id': 't-1',
          'status': 'done',
        })
        ..addTask('s-2', {'title': 'Write', 'parent_task_id': 't-1'});
    });

    testWidgets('shows it, sets the status and ticks steps', (tester) async {
      await open(tester);
      await tapKey(tester, 'task_t-1');
      expect(find.text('Physics'), findsOneWidget);
      expect(find.text('High'), findsOneWidget);
      expect(find.text('As a PDF'), findsOneWidget);
      expect(find.text('1 of 2 done'), findsOneWidget);

      await tapKey(tester, 'task_set_in_progress');
      expect(change('PATCH', 'tasks/t-1'), {'status': 'in_progress'});
      await tapKey(tester, 'step_check_s-2');
      expect(find.text('2 of 2 done'), findsOneWidget);
      await type(tester, 'step_new_field', 'Send it');
      await tapKey(tester, 'step_add');
      expect(change('POST', 'tasks')['parent_task_id'], 't-1');
      expect(find.text('2 of 3 done'), findsOneWidget);
    });

    testWidgets('steps stand in their order, then by their deadline', (
      tester,
    ) async {
      server
        ..addTask('s-3', {
          'title': 'Later',
          'parent_task_id': 't-1',
          'due_at': at(9),
        })
        ..addTask('s-4', {
          'title': 'Soon',
          'parent_task_id': 't-1',
          'due_at': at(3),
        })
        ..addTask('s-5', {
          'title': 'First',
          'parent_task_id': 't-1',
          'step_order': 0,
        });
      await open(tester);
      await tapKey(tester, 'task_t-1');
      double top(String title) => tester.getTopLeft(find.text(title)).dy;
      final tops = [
        for (final title in ['First', 'Soon', 'Later', 'Collect data', 'Write'])
          top(title),
      ];
      expect(tops, [...tops]..sort());
      await tapKey(tester, 'step_s-4');
      expect(find.byKey(const Key('task_due')), findsOneWidget);
      expect(find.byKey(const Key('task_course')), findsNothing);
    });

    testWidgets('a failed step keeps its text', (tester) async {
      await open(tester);
      await tapKey(tester, 'task_t-1');
      server.failWrites = true;
      await type(tester, 'step_new_field', 'Send it');
      await tapKey(tester, 'step_add');
      expect(find.widgetWithText(TextField, 'Send it'), findsOneWidget);
      expect(find.text('Server is busy'), findsOneWidget);
    });

    testWidgets('editing sends only what changed', (tester) async {
      await open(tester);
      await tapKey(tester, 'task_t-1');
      await tapKey(tester, 'task_edit');
      await tapKey(tester, 'task_save');
      expect(server.writes, isEmpty);
      expect(find.byKey(const Key('task_title')), findsNothing);

      await tapKey(tester, 'task_edit');
      await type(tester, 'task_title', 'Final report');
      await tapKey(tester, 'task_save');
      expect(change('PATCH', 'tasks/t-1'), {'title': 'Final report'});
      expect(find.text('Final report'), findsOneWidget);
    });

    testWidgets('emptied values are sent as null', (tester) async {
      await open(tester);
      await tapKey(tester, 'task_t-1');
      await tapKey(tester, 'task_edit');
      await tester.tap(find.byTooltip('Clear Category'));
      await tester.tap(find.byTooltip('Clear Deadline'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('task_note')));
      await type(tester, 'task_note', ' ');
      await tapKey(tester, 'task_save');
      expect(change('PATCH', 'tasks/t-1'), {
        'description': null,
        'project_tag': null,
        'due_at': null,
      });
    });

    testWidgets('a failed save keeps the page and the text', (tester) async {
      await open(tester);
      await tapKey(tester, 'task_t-1');
      await tapKey(tester, 'task_edit');
      await type(tester, 'task_title', 'Renamed');
      server.failWrites = true;
      await tapKey(tester, 'task_save');
      expect(find.text('Server is busy'), findsOneWidget);
      expect(find.text('Renamed'), findsOneWidget);
      server.failWrites = false;
      await tapKey(tester, 'task_save');
      expect(server.tasks.first['title'], 'Renamed');
    });

    testWidgets('a double tap saves once, and leaving meanwhile is safe', (
      tester,
    ) async {
      await open(tester);
      await tapKey(tester, 'task_t-1');
      await tapKey(tester, 'task_edit');
      await type(tester, 'task_title', 'Renamed');
      server.gate = Completer<void>();
      final save = find.byKey(const Key('task_save'));
      await tester.tap(save);
      await tester.tap(save);
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(seconds: 1));
      server.gate!.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(server.writes, hasLength(1));
      expect(find.byKey(const Key('task_edit')), findsOneWidget);
      expect(find.text('Renamed'), findsOneWidget);
    });

    testWidgets('deleting asks first and leaves the page', (tester) async {
      await open(tester);
      await tapKey(tester, 'task_t-1');
      await tapKey(tester, 'task_edit');
      await tapKey(tester, 'task_delete');
      await tapKey(tester, 'confirm_delete_cancel');
      expect(server.writes, isEmpty);
      await tapKey(tester, 'task_delete');
      expect(find.textContaining('has 2 steps'), findsOneWidget);
      await tapKey(tester, 'confirm_delete_with_steps');
      expect(server.writes.single.$1, 'DELETE');
      expect(find.byKey(const Key('tasks_add')), findsOneWidget);
      for (final title in ['Lab report', 'Write']) {
        expect(find.text(title), findsNothing);
      }
    });

    testWidgets('the steps of a deleted task can stay', (tester) async {
      await open(tester);
      await tapKey(tester, 'task_t-1');
      await tapKey(tester, 'task_edit');
      await tapKey(tester, 'task_delete');
      await tapKey(tester, 'confirm_delete_keep_steps');
      expect(server.writes.single.$1, 'DELETE');
      expect(find.text('Lab report'), findsNothing);
      expect(find.text('Write'), findsOneWidget);
    });

    testWidgets('a step is deleted after a plain question', (tester) async {
      await open(tester);
      await tapKey(tester, 'task_t-1');
      await tapKey(tester, 'step_s-2');
      await tapKey(tester, 'task_delete');
      await tapKey(tester, 'confirm_delete_button');
      expect(server.writes.single.$1, 'DELETE');
      expect(find.text('Write'), findsNothing);
    });

    testWidgets('a step can be renamed', (tester) async {
      await open(tester);
      await tapKey(tester, 'task_t-1');
      await tapKey(tester, 'step_s-2');
      expect(find.byKey(const Key('task_kind_todo')), findsNothing);
      await type(tester, 'task_title', 'Write the end');
      await tapKey(tester, 'task_save');
      expect(change('PATCH', 'tasks/s-2'), {'title': 'Write the end'});
      expect(find.text('Write the end'), findsOneWidget);
    });
  });

  group('to-dos', () {
    setUp(() {
      server
        ..addTask('d-1', {'title': 'Buy milk', 'kind': 'todo'})
        ..addTask('d-2', {'title': 'Tidy up', 'kind': 'someday'})
        ..addTask('d-3', {
          'title': 'Wash shoes',
          'kind': 'todo',
          'status': 'done',
          'completed_at': at(-2),
        })
        ..addTask('t-1', {'title': 'Lab report'});
    });

    testWidgets('are written in one line and ticked off', (tester) async {
      await open(tester, tab: 'todos');
      expectOrder(tester, ['Today', 'Buy milk', 'Someday', 'Tidy up']);
      expect(find.text('Lab report'), findsNothing);
      expect(find.text('Wash shoes'), findsNothing);
      expect(find.byKey(const Key('tasks_add')), findsNothing);

      await type(tester, 'todo_new_field', 'Call Raka');
      await tapKey(tester, 'todo_add');
      expect(change('POST', 'tasks'), {
        'title': 'Call Raka',
        'priority': 'medium',
        'kind': 'todo',
      });
      expect(find.text('0 of 2 done'), findsOneWidget);
      await tapKey(tester, 'todo_check_d-1');
      expect(change('PATCH', 'tasks/d-1'), {'status': 'done'});
    });

    testWidgets('move to another day, or become a task', (tester) async {
      await open(tester, tab: 'todos');
      await tapKey(tester, 'todo_d-1');
      await tapKey(tester, 'todo_when');
      await tapKey(tester, 'option_someday');
      await tapKey(tester, 'task_save');
      expect(change('PATCH', 'tasks/d-1'), {'kind': 'someday'});
      expect(top(tester, 'Someday'), lessThan(top(tester, 'Buy milk')));

      await tapKey(tester, 'todo_d-2');
      await tapKey(tester, 'task_kind_task');
      await tapKey(tester, 'task_save');
      expect(change('PATCH', 'tasks/d-2'), {'kind': 'task'});
      expect(find.text('Tidy up'), findsNothing);
      await tapKey(tester, 'tasks_tab_tasks');
      expect(find.text('Tidy up'), findsOneWidget);
    });

    testWidgets('finished ones are in the history', (tester) async {
      await open(tester, tab: 'todos');
      await tapKey(tester, 'tasks_history');
      expect(find.text('Wash shoes'), findsOneWidget);
      await tapKey(tester, 'todo_check_d-3');
      expect(change('PATCH', 'tasks/d-3'), {'status': 'todo'});
      expect(find.text('Wash shoes'), findsNothing);
    });

    testWidgets('finishing one reads its reminders again', (tester) async {
      server.addReminder('r-1', {'title': 'Buy milk', 'task_id': 'd-1'});
      await open(tester, tab: 'todos');
      expect(alarms.scheduled, contains('r-1'));
      server.reminders.single['status'] = 'completed';
      await tapKey(tester, 'todo_check_d-1');
      expect(alarms.scheduled, isEmpty);
    });
  });

  group('reminders', () {
    testWidgets('are grouped by when they ring', (tester) async {
      server
        ..addTask('t-1', {'title': 'Lab report', 'due_at': at(3)})
        ..addReminder('r-late', {
          'title': 'Fetch parcel',
          'remind_at': now
              .subtract(const Duration(minutes: 1))
              .toUtc()
              .toIso8601String(),
        })
        ..addReminder('r-old', {'title': 'Long ago', 'remind_at': at(-9)})
        ..addReminder('r-next', {
          'title': 'Write report',
          'remind_at': at(1, 9),
          'task_id': 't-1',
        })
        ..addReminder('r-far', {'title': 'Dentist', 'remind_at': at(9, 9)})
        ..addReminder('r-rent', {
          'title': 'Pay rent',
          'remind_at': at(6, 8),
          'recurrence_rule': 'FREQ=MONTHLY',
          'next_occurrences': [at(6, 8)],
        });
      await open(tester, tab: 'reminders');
      expectOrder(tester, [
        'Already rang',
        'Fetch parcel',
        'Tomorrow',
        'Write report',
        'Later',
        'Dentist',
        'Repeating',
        'Pay rent',
      ]);
      expect(find.text('09:59'), findsOneWidget);
      expect(find.textContaining('Task, due '), findsOneWidget);
      expect(find.text('Every month'), findsOneWidget);
      expect(find.text('Long ago'), findsNothing);

      await tapKey(tester, 'reminder_complete_r-late');
      expect(change('PATCH', 'reminders/r-late'), {'status': 'completed'});
      await tapKey(tester, 'tasks_history');
      expect(find.text('Long ago'), findsOneWidget);
      expect(find.text('Fetch parcel'), findsOneWidget);
    });

    testWidgets('renaming one keeps its time and status', (tester) async {
      server.addReminder('r-1', {'title': 'Call bank'});
      await open(tester, tab: 'reminders');
      await tapKey(tester, 'reminder_r-1');
      await type(tester, 'edit_reminder_title_field', 'Call the bank');
      await tapKey(tester, 'edit_reminder_submit_button');
      expect(change('PATCH', 'reminders/r-1'), {'title': 'Call the bank'});
    });

    testWidgets('a new time sets a closed one again', (tester) async {
      server.addReminder('r-1', {'title': 'Call bank', 'status': 'dismissed'});
      await open(tester, tab: 'reminders');
      expect(alarms.scheduled, isEmpty);
      await tapKey(tester, 'tasks_history');
      await tapKey(tester, 'reminder_r-1');
      await tapKey(tester, 'edit_reminder_preset_1h');
      await tapKey(tester, 'edit_reminder_submit_button');
      final sent = change('PATCH', 'reminders/r-1');
      expect(sent['status'], 'scheduled');
      final time = DateTime.parse(sent['remind_at'] as String);
      expect(time.isUtc, isTrue);
      expect(time.difference(now).inMinutes, inInclusiveRange(58, 60));
      expect(alarms.scheduled['r-1'], time);
    });

    testWidgets('a time in the past is refused', (tester) async {
      await open(tester, tab: 'reminders');
      await tapKey(tester, 'tasks_add');
      await type(tester, 'create_reminder_title_field', 'Too late');
      await tapKey(tester, 'create_reminder_custom_chip');
      // Keep the offered date (today) and enter midnight, which has passed.
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await tester.pumpAndSettle();
      final fields = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(fields.first, '12');
      await tester.enterText(fields.last, '00');
      await tester.tap(find.text('AM'));
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tapKey(tester, 'create_reminder_submit_button');
      expect(find.text('Choose a time in the future'), findsOneWidget);
      expect(server.writes, isEmpty);
    });

    testWidgets('signing out during a save leaves no alarm', (tester) async {
      server.addReminder('r-1', {});
      await open(tester, tab: 'reminders');
      await tapKey(tester, 'reminder_r-1');
      await tapKey(tester, 'edit_reminder_preset_1h');
      server.gate = Completer<void>();
      final save = find.byKey(const Key('edit_reminder_submit_button'));
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pump();
      await alarms.cancelAllReminders();
      server.gate!.complete();
      await tester.pumpAndSettle();
      expect(server.writes, hasLength(1));
      expect(alarms.scheduled, isEmpty);
    });
  });

  for (final language in AppLanguage.values) {
    testWidgets('long texts fit a small screen in ${language.name}', (
      tester,
    ) async {
      appLanguage.value = language;
      addTearDown(() => appLanguage.value = AppLanguage.en);
      final long = 'Prepare the quarterly household budget overview ' * 3;
      server
        ..addTask('t-1', {
          'title': long,
          'description': long * 4,
          'project_tag': 'a-very-long-course-name-for-the-household',
          'priority': 'urgent',
          'status': 'in_progress',
          'given_on': day(-400),
          'due_at': '2099-01-02T03:04:00Z',
        })
        ..addTask('s-1', {'title': long, 'parent_task_id': 't-1'})
        ..addTask('d-1', {'title': long, 'kind': 'todo'})
        ..addReminder('r-1', {'title': long, 'task_id': 't-1'});
      await open(tester, size: const Size(320, 640), scale: 2);
      expect(tester.takeException(), isNull);
      await tapKey(tester, 'tasks_filter_status');
      expect(tester.takeException(), isNull);
      await tapKey(tester, 'filter_apply');
      await tapKey(tester, 'task_t-1');
      expect(tester.takeException(), isNull);
      await tapKey(tester, 'task_edit');
      expect(tester.takeException(), isNull);
      await tapKey(tester, 'task_course');
      expect(tester.takeException(), isNull);
      for (var i = 0; i < 3; i++) {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      await tapKey(tester, 'tasks_tab_todos');
      expect(tester.takeException(), isNull);
      await tapKey(tester, 'tasks_tab_reminders');
      expect(tester.takeException(), isNull);
      await tapKey(tester, 'reminder_r-1');
      expect(tester.takeException(), isNull);
    });
  }
}
