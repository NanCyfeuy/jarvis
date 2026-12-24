import 'dart:async';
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

class _Server {
  final List<Map<String, dynamic>> tasks = [];
  final List<Map<String, dynamic>> reminders = [];
  final List<String> writes = [];
  bool failSubtaskLoad = false;
  bool failWrites = false;

  /// While set, writes wait for it before answering.
  Completer<void>? gate;

  void addTask(String id, [Map<String, dynamic> fields = const {}]) {
    tasks.add({
      'id': id,
      'title': id,
      'status': 'todo',
      'priority': 'medium',
      'created_at': _stamp,
      'updated_at': _stamp,
      ...fields,
    });
  }

  void addReminder(String id) {
    reminders.add({
      'id': id,
      'title': id,
      'remind_at': '2099-12-06T10:00:00Z',
      'status': 'scheduled',
      'created_at': _stamp,
      'updated_at': _stamp,
    });
  }

  http.Response _json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  http.Response _busy() => _json({
    'error': {'code': 'SERVER_BUSY', 'message': 'Server is busy'},
  }, 503);

  Future<http.Response> handle(http.Request request) async {
    final segments = request.url.pathSegments.skip(2).toList();
    final rows = segments.first == 'tasks' ? tasks : reminders;
    if (request.method == 'GET') {
      if (segments.length == 1) {
        return _json({'items': rows, 'total': rows.length});
      }
      if (failSubtaskLoad) {
        return _busy();
      }
      final row = rows.firstWhere((r) => r['id'] == segments[1]);
      return _json({
        ...row,
        'subtasks': tasks
            .where((t) => t['parent_task_id'] == segments[1])
            .toList(),
      });
    }
    writes.add('${request.method} ${request.url.path}');
    await gate?.future;
    if (failWrites) {
      return _busy();
    }
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    if (request.method == 'POST') {
      final row = {'id': 'new-1', 'created_at': _stamp, ...body};
      rows.add(row);
      return _json(row, 201);
    }
    final row = rows.firstWhere((r) => r['id'] == segments[1]);
    row.addAll(body);
    return _json(row);
  }
}

void main() {
  late _Server server;
  late InMemoryReminderNotificationScheduler alarms;
  late TasksController controller;

  setUp(() {
    server = _Server();
    alarms = InMemoryReminderNotificationScheduler();
  });

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    controller = TasksController(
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
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final finder = find.byKey(Key(key));
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('a double tap on Save sends one request', (tester) async {
    server.addTask('t-1');
    await open(tester);
    await tapKey(tester, 'tasks_row_t-1');
    await tester.enterText(
      find.byKey(const Key('edit_task_title_field')),
      'Renamed',
    );
    server.gate = Completer<void>();
    final save = find.byKey(const Key('edit_task_submit_button'));
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.tap(save);
    await tester.pump();
    server.gate!.complete();
    await tester.pumpAndSettle();

    expect(server.writes, ['PATCH /api/v1/tasks/t-1']);
  });

  testWidgets('closing the sheet during a request does not throw', (
    tester,
  ) async {
    server.addTask('t-1', {'title': 'Alpha'});
    await open(tester);
    await tapKey(tester, 'tasks_row_t-1');
    await tester.enterText(
      find.byKey(const Key('edit_task_title_field')),
      'Renamed',
    );
    server.gate = Completer<void>();
    final save = find.byKey(const Key('edit_task_submit_button'));
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 50));
    server.gate!.complete();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(TasksScreen), findsOneWidget);
    expect(find.text('Renamed'), findsOneWidget);
  });

  testWidgets('a past reminder time is refused with a message', (tester) async {
    await open(tester);
    await tapKey(tester, 'tasks_segment_reminders');
    await tapKey(tester, 'tasks_new_button');
    await tester.enterText(
      find.byKey(const Key('create_reminder_title_field')),
      'Too late',
    );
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

  testWidgets('a failed subtask load offers a retry and keeps the fields', (
    tester,
  ) async {
    server.addTask('t-1', {'title': 'Alpha'});
    server.failSubtaskLoad = true;
    await open(tester);
    await tapKey(tester, 'tasks_row_t-1');

    expect(find.byKey(const Key('subtasks_retry_button')), findsOneWidget);
    expect(find.textContaining('Server is busy'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('edit_task_title_field')),
      'Still editable',
    );
    expect(find.text('Still editable'), findsOneWidget);

    server.failSubtaskLoad = false;
    await tapKey(tester, 'subtasks_retry_button');
    expect(find.byKey(const Key('subtask_new_field')), findsOneWidget);
    expect(find.text('Still editable'), findsOneWidget);
  });

  testWidgets('a failed subtask add keeps the typed text', (tester) async {
    server.addTask('t-1');
    await open(tester);
    await tapKey(tester, 'tasks_row_t-1');
    await tester.enterText(
      find.byKey(const Key('subtask_new_field')),
      'Rent a van',
    );
    server.failWrites = true;
    await tapKey(tester, 'subtask_add_button');

    expect(find.widgetWithText(TextField, 'Rent a van'), findsOneWidget);
    expect(find.text('Server is busy'), findsWidgets);
  });

  testWidgets('a filter on a vanished project tag shows a hint', (
    tester,
  ) async {
    server.addTask('t-1', {'title': 'Alpha', 'project_tag': 'work'});
    await open(tester);
    await tapKey(tester, 'tasks_filter_more');
    await tapKey(tester, 'tasks_filter_project_work');
    await tapKey(tester, 'tasks_filter_apply');

    server.tasks.single['project_tag'] = 'home';
    await controller.load();
    await tester.pumpAndSettle();

    expect(find.text('No task uses project work anymore.'), findsOneWidget);
    await tapKey(tester, 'tasks_filter_reset');
    expect(find.text('Alpha'), findsOneWidget);
  });

  testWidgets('a logout during a reminder save leaves no alarm', (
    tester,
  ) async {
    server.addReminder('r-1');
    await open(tester);
    await tapKey(tester, 'tasks_segment_reminders');
    await tapKey(tester, 'reminder_row_r-1');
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

    expect(server.writes, ['PATCH /api/v1/reminders/r-1']);
    expect(alarms.scheduled, isEmpty);
  });

  testWidgets('restoring the last archived task returns to all tasks', (
    tester,
  ) async {
    server.addTask('t-1', {'title': 'Old one', 'status': 'archived'});
    server.addTask('t-2', {'title': 'Current one'});
    await open(tester);
    await tapKey(tester, 'tasks_filter_archived');
    expect(find.text('Current one'), findsNothing);
    await tapKey(tester, 'tasks_row_t-1');
    await tapKey(tester, 'edit_task_status_todo');
    await tapKey(tester, 'edit_task_submit_button');

    expect(find.byKey(const Key('tasks_filter_archived')), findsNothing);
    expect(find.text('Old one'), findsOneWidget);
    expect(find.text('Current one'), findsOneWidget);
  });

  testWidgets('a new time for a completed reminder schedules it again', (
    tester,
  ) async {
    server.addReminder('r-1');
    server.reminders.single['status'] = 'completed';
    await open(tester);
    expect(alarms.syncedCount, 0);
    await tapKey(tester, 'tasks_segment_reminders');
    await tapKey(tester, 'reminder_row_r-1');
    await tapKey(tester, 'edit_reminder_preset_1h');
    await tapKey(tester, 'edit_reminder_submit_button');

    expect(server.reminders.single['status'], 'scheduled');
    expect(alarms.syncedCount, 1);
    expect(find.byKey(const Key('reminder_complete_r-1')), findsOneWidget);
  });
}
