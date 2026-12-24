import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/tasks/tasks_controller.dart';
import 'package:jarvis_mobile/features/tasks/tasks_screen.dart';

const _stamp = '2026-12-01T08:00:00Z';

class FakeTaskServer {
  final List<Map<String, dynamic>> tasks = [];
  final List<Map<String, dynamic>> reminders = [];
  final List<(String, String, Map<String, dynamic>)> writes = [];
  final List<Uri> listCalls = [];
  int? totalTasks;
  bool failWrites = false;
  int _next = 1;

  Map<String, dynamic> addTask(String id, Map<String, dynamic> fields) {
    final row = <String, dynamic>{
      'id': id,
      'user_id': 'u-1',
      'title': id,
      'description': null,
      'status': 'todo',
      'priority': 'medium',
      'due_at': null,
      'project_tag': null,
      'parent_task_id': null,
      'created_at': _stamp,
      'updated_at': _stamp,
      ...fields,
    };
    tasks.add(row);
    return row;
  }

  Map<String, dynamic> addReminder(String id, Map<String, dynamic> fields) {
    final row = <String, dynamic>{
      'id': id,
      'user_id': 'u-1',
      'task_id': null,
      'title': id,
      'remind_at': '2099-12-06T10:00:00Z',
      'status': 'scheduled',
      'recurrence_rule': null,
      'created_at': _stamp,
      'updated_at': _stamp,
      ...fields,
    };
    reminders.add(row);
    return row;
  }

  Iterable<Map<String, dynamic>> writesOf(String method, String path) =>
      writes.where((w) => w.$1 == method && w.$2 == path).map((w) => w.$3);

  http.Response _json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  Future<http.Response> handle(http.Request request) async {
    final segments = request.url.pathSegments.skip(2).toList();
    final kind = segments.first;
    final rows = kind == 'tasks' ? tasks : reminders;
    if (request.method == 'GET' && segments.length == 1) {
      listCalls.add(request.url);
      final total = kind == 'tasks' ? totalTasks ?? rows.length : rows.length;
      return _json({'items': rows, 'total': total});
    }
    final body = request.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(request.body) as Map<String, dynamic>;
    if (request.method != 'GET') {
      writes.add((request.method, request.url.path, body));
      if (failWrites) {
        return _json({
          'error': {'code': 'SERVER_BUSY', 'message': 'Server is busy'},
        }, 503);
      }
    }
    if (request.method == 'POST') {
      final id = 'new-${_next++}';
      return _json(
        kind == 'tasks' ? addTask(id, body) : addReminder(id, body),
        201,
      );
    }
    final id = segments[1];
    final row = rows.firstWhere((r) => r['id'] == id);
    if (request.method == 'DELETE') {
      rows.remove(row);
      return http.Response('', 204);
    }
    if (request.method == 'PATCH') {
      row.addAll(body);
      return _json(row);
    }
    return _json({
      ...row,
      'subtasks': tasks.where((t) => t['parent_task_id'] == id).toList(),
      'reminders': reminders.where((r) => r['task_id'] == id).toList(),
    });
  }
}

void main() {
  late FakeTaskServer server;
  late InMemoryReminderNotificationScheduler alarms;

  setUp(() {
    server = FakeTaskServer();
    alarms = InMemoryReminderNotificationScheduler();
  });

  Future<void> open(
    WidgetTester tester, {
    bool reminders = false,
    Size size = const Size(390, 844),
  }) async {
    tester.view.physicalSize = size;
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
    if (reminders) {
      await tester.tap(find.byKey(const Key('tasks_segment_reminders')));
      await tester.pumpAndSettle();
    }
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final finder = find.byKey(Key(key));
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('editing a task sends only the changed fields', (tester) async {
    server.addTask('t-1', {
      'title': 'Write report',
      'description': 'First draft',
      'due_at': '2099-01-02T03:04:00Z',
      'project_tag': 'work',
      'priority': 'high',
    });
    await open(tester);
    await tapKey(tester, 'tasks_row_t-1');

    expect(find.widgetWithText(TextField, 'Write report'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'First draft'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'work'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('edit_task_title_field')),
      'Write final report',
    );
    await tapKey(tester, 'edit_task_submit_button');

    expect(server.writesOf('PATCH', '/api/v1/tasks/t-1').single, {
      'title': 'Write final report',
    });
    expect(find.byKey(const Key('edit_task_title_field')), findsNothing);
    expect(find.text('Write final report'), findsOneWidget);
  });

  testWidgets('cleared task fields are sent as null', (tester) async {
    server.addTask('t-1', {
      'description': 'First draft',
      'due_at': '2099-01-02T03:04:00Z',
      'project_tag': 'work',
    });
    await open(tester);
    await tapKey(tester, 'tasks_row_t-1');
    await tester.enterText(
      find.byKey(const Key('edit_task_description_field')),
      '',
    );
    await tester.enterText(
      find.byKey(const Key('edit_task_project_field')),
      ' ',
    );
    await tapKey(tester, 'edit_task_clear_due_button');
    await tapKey(tester, 'edit_task_submit_button');

    expect(server.writesOf('PATCH', '/api/v1/tasks/t-1').single, {
      'description': null,
      'project_tag': null,
      'due_at': null,
    });
  });

  testWidgets('priority and status change, in-progress filter shows it', (
    tester,
  ) async {
    server.addTask('t-1', {'title': 'Alpha'});
    server.addTask('t-2', {'title': 'Beta'});
    await open(tester);
    await tapKey(tester, 'tasks_row_t-1');
    await tapKey(tester, 'edit_task_priority_urgent');
    await tapKey(tester, 'edit_task_status_in_progress');
    await tapKey(tester, 'edit_task_submit_button');

    expect(server.writesOf('PATCH', '/api/v1/tasks/t-1').single, {
      'priority': 'urgent',
      'status': 'in_progress',
    });
    await tapKey(tester, 'tasks_filter_in_progress');
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsNothing);
  });

  testWidgets('a failed save keeps the sheet and the input', (tester) async {
    server.addTask('t-1', {'title': 'Alpha'});
    await open(tester);
    await tapKey(tester, 'tasks_row_t-1');
    await tester.enterText(
      find.byKey(const Key('edit_task_title_field')),
      'Alpha two',
    );
    server.failWrites = true;
    await tapKey(tester, 'edit_task_submit_button');

    expect(find.widgetWithText(TextField, 'Alpha two'), findsOneWidget);
    expect(find.textContaining('Server is busy'), findsWidgets);
  });

  testWidgets('a new task can have a description', (tester) async {
    await open(tester);
    await tapKey(tester, 'tasks_new_button');
    await tester.enterText(
      find.byKey(const Key('create_task_title_field')),
      'Gamma',
    );
    await tester.enterText(
      find.byKey(const Key('create_task_description_field')),
      'Some notes',
    );
    await tapKey(tester, 'create_task_submit_button');
    expect(
      server.writesOf('POST', '/api/v1/tasks').single['description'],
      'Some notes',
    );
  });

  testWidgets('subtasks are listed, added, and completed in the sheet', (
    tester,
  ) async {
    server.addTask('t-1', {'title': 'Move house'});
    server.addTask('t-2', {'title': 'Pack books', 'parent_task_id': 't-1'});
    await open(tester);
    expect(find.textContaining('Move house'), findsNWidgets(2));

    await tapKey(tester, 'tasks_row_t-1');
    await tapKey(tester, 'subtask_checkbox_t-2');
    expect(server.writesOf('PATCH', '/api/v1/tasks/t-2').single, {
      'status': 'done',
    });

    await tester.enterText(
      find.byKey(const Key('subtask_new_field')),
      'Rent a van',
    );
    await tapKey(tester, 'subtask_add_button');
    final created = server.writesOf('POST', '/api/v1/tasks').single;
    expect(created['title'], 'Rent a van');
    expect(created['parent_task_id'], 't-1');
    expect(find.byKey(const Key('subtask_checkbox_new-1')), findsOneWidget);
  });

  testWidgets('tasks can be filtered by priority and project', (tester) async {
    server.addTask('t-1', {
      'title': 'Alpha',
      'priority': 'high',
      'project_tag': 'work',
    });
    server.addTask('t-2', {
      'title': 'Beta',
      'priority': 'high',
      'project_tag': 'home',
    });
    server.addTask('t-3', {'title': 'Gamma', 'project_tag': 'work'});
    await open(tester);
    await tapKey(tester, 'tasks_filter_more');
    await tapKey(tester, 'tasks_filter_priority_high');
    await tapKey(tester, 'tasks_filter_project_work');
    await tapKey(tester, 'tasks_filter_apply');
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsNothing);
    expect(find.text('Gamma'), findsNothing);

    await tapKey(tester, 'tasks_filter_more');
    await tapKey(tester, 'tasks_filter_clear');
    expect(find.text('Beta'), findsOneWidget);
    expect(find.text('Gamma'), findsOneWidget);
  });

  testWidgets('archived tasks are only in the archived filter', (tester) async {
    server.addTask('t-1', {'title': 'Alpha'});
    server.addTask('t-2', {
      'title': 'Old one',
      'status': 'archived',
      'due_at': '2020-01-01T00:00:00Z',
    });
    await open(tester);
    expect(find.text('Old one'), findsNothing);
    await tapKey(tester, 'tasks_filter_archived');
    expect(find.text('Old one'), findsOneWidget);
    expect(find.text('Alpha'), findsNothing);
  });

  testWidgets('lists ask for 500 rows and say when more exist', (tester) async {
    server.addTask('t-1', {'title': 'Alpha'});
    server.totalTasks = 730;
    await open(tester);
    expect(
      server.listCalls.map((u) => u.queryParameters['limit']).toSet(),
      {'500'},
    );
    final note = find.byKey(const Key('tasks_truncated_note'));
    await tester.ensureVisible(note);
    expect(tester.widget<Text>(note).data, contains('730'));
  });

  testWidgets('deleting asks first', (tester) async {
    server.addTask('t-1', {'title': 'Alpha'});
    await open(tester);
    await tapKey(tester, 'tasks_delete_t-1');
    await tapKey(tester, 'confirm_delete_cancel');
    expect(server.writes, isEmpty);
    await tapKey(tester, 'tasks_delete_t-1');
    await tapKey(tester, 'confirm_delete_button');
    expect(server.writesOf('DELETE', '/api/v1/tasks/t-1'), hasLength(1));
    expect(find.text('Alpha'), findsNothing);
  });

  testWidgets('renaming a reminder keeps its time and status', (tester) async {
    server.addReminder('r-1', {'title': 'Call bank'});
    await open(tester, reminders: true);
    await tapKey(tester, 'reminder_row_r-1');
    await tester.enterText(
      find.byKey(const Key('edit_reminder_title_field')),
      'Call the bank',
    );
    await tapKey(tester, 'edit_reminder_submit_button');
    expect(server.writesOf('PATCH', '/api/v1/reminders/r-1').single, {
      'title': 'Call the bank',
    });
    expect(alarms.scheduled['r-1'], DateTime.utc(2099, 12, 6, 10));
  });

  testWidgets('moving a dismissed reminder schedules its alarm again', (
    tester,
  ) async {
    server.addReminder('r-1', {
      'status': 'dismissed',
      'remind_at': '2020-01-01T00:00:00Z',
    });
    await open(tester, reminders: true);
    expect(alarms.scheduled, isEmpty);
    await tapKey(tester, 'reminder_row_r-1');
    await tapKey(tester, 'edit_reminder_preset_1h');
    await tapKey(tester, 'edit_reminder_submit_button');

    final body = server.writesOf('PATCH', '/api/v1/reminders/r-1').single;
    expect(body.keys, unorderedEquals(['remind_at', 'status']));
    expect(body['status'], 'scheduled');
    final sent = DateTime.parse(body['remind_at'] as String);
    expect(sent.isUtc, isTrue);
    expect(sent.difference(DateTime.now()).inMinutes, inInclusiveRange(58, 60));
    expect(alarms.scheduled['r-1'], sent);
  });

  testWidgets('completing a reminder cancels its alarm', (tester) async {
    server.addReminder('r-1', {});
    await open(tester, reminders: true);
    expect(alarms.scheduled, contains('r-1'));
    await tapKey(tester, 'reminder_complete_r-1');
    expect(server.writesOf('PATCH', '/api/v1/reminders/r-1').single, {
      'status': 'completed',
    });
    expect(alarms.scheduled, isEmpty);
  });

  for (final size in const [Size(390, 844), Size(360, 800)]) {
    testWidgets('long content fits at ${size.width}x${size.height}', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final long = 'Prepare the quarterly household budget overview ' * 3;
      server.addTask('t-1', {
        'title': long,
        'description': long * 4,
        'project_tag': 'a-very-long-project-tag-for-the-household',
        'priority': 'urgent',
        'status': 'in_progress',
        'due_at': '2099-01-02T03:04:00Z',
      });
      server.addTask('t-2', {'title': long, 'parent_task_id': 't-1'});
      server.addReminder('r-1', {'title': long});
      await open(tester, size: size);
      await tapKey(tester, 'tasks_row_t-1');
      expect(tester.takeException(), isNull);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tapKey(tester, 'tasks_segment_reminders');
      await tapKey(tester, 'reminder_row_r-1');
      expect(tester.takeException(), isNull);
    });
  }
}
