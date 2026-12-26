import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';
import 'package:jarvis_mobile/features/tasks/tasks_controller.dart';
import 'package:jarvis_mobile/features/tasks/tasks_screen.dart';

void main() {
  Future<void> setViewport(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  test('reminderNotificationId is deterministic and scheduler reconciles active/dismissed/removed alarms', () async {
    final idA1 = reminderNotificationId('rem-abc-123');
    final idA2 = reminderNotificationId('rem-abc-123');
    final idB = reminderNotificationId('rem-xyz-999');

    expect(idA1, idA2);
    expect(idA1, greaterThan(0));
    expect(idA1, lessThanOrEqualTo(0x7FFFFFFF));
    expect(idA1, isNot(idB));

    final now = DateTime.utc(2026, 12, 5, 10, 0);
    final scheduler = InMemoryReminderNotificationScheduler();

    final activeFuture = ReminderItem(
      id: 'r-1',
      taskId: null,
      title: 'Team standup',
      remindAt: now.add(const Duration(hours: 2)),
      status: 'scheduled',
      recurrenceRule: null,
      createdAt: now,
      updatedAt: now,
    );
    final secondFuture = ReminderItem(
      id: 'r-2',
      taskId: null,
      title: 'Check backup log',
      remindAt: now.add(const Duration(hours: 5)),
      status: 'scheduled',
      recurrenceRule: null,
      createdAt: now,
      updatedAt: now,
    );
    final dismissed = ReminderItem(
      id: 'r-3',
      taskId: null,
      title: 'Old alert',
      remindAt: now.add(const Duration(hours: 1)),
      status: 'dismissed',
      recurrenceRule: null,
      createdAt: now,
      updatedAt: now,
    );

    await scheduler.syncReminders([activeFuture, secondFuture, dismissed], now: now);
    expect(scheduler.syncedCount, 2);
    expect(scheduler.scheduled.keys, containsAll(['r-1', 'r-2']));
    expect(scheduler.scheduled.containsKey('r-3'), isFalse);

    // Next sync: r-2 removed, r-1 dismissed -> both must be cancelled.
    final r1Dismissed = ReminderItem(
      id: 'r-1',
      taskId: null,
      title: 'Team standup',
      remindAt: now.add(const Duration(hours: 2)),
      status: 'dismissed',
      recurrenceRule: null,
      createdAt: now,
      updatedAt: now,
    );
    await scheduler.syncReminders([r1Dismissed], now: now);
    expect(scheduler.syncedCount, 0);
    expect(scheduler.cancelledIds, containsAll(['r-1', 'r-2']));
  });

  testWidgets('TasksScreen filters tasks, creates task, toggles done, and deletes task at 390x844 dark', (
    WidgetTester tester,
  ) async {
    await setViewport(tester, const Size(390, 844));
    final storage = MemoryTokenStorage(
      initialServerUrl: 'https://jarvis.home.lan:8000',
      initialAccessToken: 'tok-1',
      initialRefreshToken: 'ref-1',
    );
    final scheduler = InMemoryReminderNotificationScheduler();

    final taskRecords = <Map<String, dynamic>>[
      {
        'id': 't-over',
        'user_id': 'u-1',
        'title': 'Rotate staging Fernet key',
        'description': null,
        'status': 'todo',
        'priority': 'urgent',
        'due_at': '2020-01-01T10:00:00Z',
        'project_tag': 'ops',
        'parent_task_id': null,
        'created_at': '2026-12-01T08:00:00Z',
        'updated_at': '2026-12-01T08:00:00Z',
      },
      {
        'id': 't-todo',
        'user_id': 'u-1',
        'title': 'Finalize Flutter SSE client',
        'description': null,
        'status': 'todo',
        'priority': 'high',
        'due_at': '2099-12-05T14:00:00Z',
        'project_tag': 'jarvis',
        'parent_task_id': null,
        'created_at': '2026-12-05T08:00:00Z',
        'updated_at': '2026-12-05T08:00:00Z',
      },
      {
        'id': 't-done',
        'user_id': 'u-1',
        'title': 'Verify backend tests',
        'description': null,
        'status': 'done',
        'priority': 'medium',
        'due_at': null,
        'project_tag': 'backend',
        'parent_task_id': null,
        'created_at': '2026-12-04T08:00:00Z',
        'updated_at': '2026-12-04T08:00:00Z',
      },
    ];

    var createdTitle = '';
    var deletedId = '';

    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/api/v1/tasks') {
        return http.Response(
          jsonEncode({'items': taskRecords, 'total': taskRecords.length}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'GET' && request.url.path == '/api/v1/reminders') {
        return http.Response(
          jsonEncode({
            'items': [
              {
                'id': 'r-sync-1',
                'user_id': 'u-1',
                'task_id': null,
                'title': 'Standup alarm',
                'remind_at': '2099-12-06T10:00:00Z',
                'status': 'scheduled',
                'recurrence_rule': null,
                'created_at': '2026-12-05T08:00:00Z',
                'updated_at': '2026-12-05T08:00:00Z',
              },
            ],
            'total': 1,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'POST' && request.url.path == '/api/v1/tasks') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        createdTitle = body['title'] as String;
        final created = {
          'id': 't-new',
          'user_id': 'u-1',
          'title': createdTitle,
          'description': null,
          'status': 'todo',
          'priority': body['priority'] ?? 'medium',
          'due_at': body['due_at'],
          'project_tag': body['project_tag'],
          'parent_task_id': null,
          'created_at': '2026-12-05T09:00:00Z',
          'updated_at': '2026-12-05T09:00:00Z',
        };
        taskRecords.add(created);
        return http.Response(jsonEncode(created), 201);
      }
      if (request.method == 'PATCH' && request.url.path == '/api/v1/tasks/t-todo') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final idx = taskRecords.indexWhere((t) => t['id'] == 't-todo');
        taskRecords[idx]['status'] = body['status'];
        return http.Response(jsonEncode(taskRecords[idx]), 200);
      }
      if (request.method == 'DELETE' && request.url.path == '/api/v1/tasks/t-over') {
        deletedId = 't-over';
        taskRecords.removeWhere((t) => t['id'] == 't-over');
        return http.Response('', 204);
      }
      return http.Response('Not Found', 404);
    });

    final controller = TasksController(
      apiClient: JarvisApiClient(storage: storage, httpClient: client),
      notificationScheduler: scheduler,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        darkTheme: JarvisTheme.dark(),
        themeMode: ThemeMode.dark,
        home: Scaffold(body: TasksScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Tasks & Reminders'), findsOneWidget);
    expect(find.text('Rotate staging Fernet key'), findsOneWidget);
    expect(find.text('Finalize Flutter SSE client'), findsOneWidget);
    expect(scheduler.syncedCount, 1);

    // Filter Done
    await tester.tap(find.byKey(const Key('tasks_filter_done')));
    await tester.pumpAndSettle();
    expect(find.text('Verify backend tests'), findsOneWidget);
    expect(find.text('Finalize Flutter SSE client'), findsNothing);

    // Filter All
    await tester.tap(find.byKey(const Key('tasks_filter_all')));
    await tester.pumpAndSettle();

    // Toggle task completion
    await tester.ensureVisible(find.byKey(const Key('tasks_checkbox_t-todo')));
    await tester.tap(find.byKey(const Key('tasks_checkbox_t-todo')));
    await tester.pumpAndSettle();

    // Delete overdue task
    await tester.ensureVisible(find.byKey(const Key('tasks_delete_t-over')));
    await tester.tap(find.byKey(const Key('tasks_delete_t-over')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm_delete_button')));
    await tester.pumpAndSettle();
    expect(deletedId, 't-over');

    // Create task via + New modal
    await tester.tap(find.byKey(const Key('tasks_new_button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('create_task_title_field')),
      'Ship local notification sync',
    );
    await tester.ensureVisible(find.byKey(const Key('create_task_submit_button')));
    await tester.tap(find.byKey(const Key('create_task_submit_button')));
    await tester.pumpAndSettle();

    expect(createdTitle, 'Ship local notification sync');
    expect(find.text('Ship local notification sync'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TasksScreen manages Reminders segment, creates, dismisses, and deletes with alarm cancellation at 360x800 light', (
    WidgetTester tester,
  ) async {
    await setViewport(tester, const Size(360, 800));
    final storage = MemoryTokenStorage(
      initialServerUrl: 'https://jarvis.home.lan:8000',
      initialAccessToken: 'tok-1',
      initialRefreshToken: 'ref-1',
    );
    final scheduler = InMemoryReminderNotificationScheduler();

    final reminderRecords = <Map<String, dynamic>>[
      {
        'id': 'r-1',
        'user_id': 'u-1',
        'task_id': null,
        'title': 'Daily backup review',
        'remind_at': '2099-12-06T08:30:00Z',
        'status': 'scheduled',
        'recurrence_rule': null,
        'created_at': '2026-12-05T08:00:00Z',
        'updated_at': '2026-12-05T08:00:00Z',
      },
    ];

    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/api/v1/tasks') {
        return http.Response(jsonEncode({'items': <Map<String, dynamic>>[], 'total': 0}), 200);
      }
      if (request.method == 'GET' && request.url.path == '/api/v1/reminders') {
        return http.Response(
          jsonEncode({'items': reminderRecords, 'total': reminderRecords.length}),
          200,
        );
      }
      if (request.method == 'POST' && request.url.path == '/api/v1/reminders') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final created = {
          'id': 'r-new',
          'user_id': 'u-1',
          'task_id': null,
          'title': body['title'],
          'remind_at': body['remind_at'],
          'status': 'scheduled',
          'recurrence_rule': null,
          'created_at': '2026-12-05T09:00:00Z',
          'updated_at': '2026-12-05T09:00:00Z',
        };
        reminderRecords.add(created);
        return http.Response(jsonEncode(created), 201);
      }
      if (request.method == 'PATCH' && request.url.path == '/api/v1/reminders/r-1') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        reminderRecords[0]['status'] = body['status'];
        return http.Response(jsonEncode(reminderRecords[0]), 200);
      }
      if (request.method == 'DELETE' && request.url.path == '/api/v1/reminders/r-new') {
        reminderRecords.removeWhere((r) => r['id'] == 'r-new');
        return http.Response('', 204);
      }
      return http.Response('Not Found', 404);
    });

    final controller = TasksController(
      apiClient: JarvisApiClient(storage: storage, httpClient: client),
      notificationScheduler: scheduler,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        darkTheme: JarvisTheme.dark(),
        themeMode: ThemeMode.light,
        home: Scaffold(body: TasksScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('tasks_segment_reminders')));
    await tester.pumpAndSettle();
    expect(find.text('Daily backup review'), findsOneWidget);
    expect(scheduler.syncedCount, 1);

    // Create reminder via + New modal
    await tester.tap(find.byKey(const Key('tasks_new_button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('create_reminder_title_field')),
      'Evening stretch',
    );
    await tester.ensureVisible(find.byKey(const Key('create_reminder_submit_button')));
    await tester.tap(find.byKey(const Key('create_reminder_submit_button')));
    await tester.pumpAndSettle();

    expect(find.text('Evening stretch'), findsOneWidget);
    expect(scheduler.scheduled.containsKey('r-new'), isTrue);

    // Dismiss r-1 -> cancels local alarm for r-1
    await tester.ensureVisible(find.byKey(const Key('reminder_dismiss_r-1')));
    await tester.tap(find.byKey(const Key('reminder_dismiss_r-1')));
    await tester.pumpAndSettle();
    expect(scheduler.cancelledIds, contains('r-1'));

    // Delete r-new -> cancels local alarm for r-new
    await tester.ensureVisible(find.byKey(const Key('reminder_delete_r-new')));
    await tester.tap(find.byKey(const Key('reminder_delete_r-new')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm_delete_button')));
    await tester.pumpAndSettle();
    expect(scheduler.cancelledIds, contains('r-new'));
    expect(scheduler.syncedCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('JarvisShell reconciles local alarms when Chat executes create_reminder', (
    WidgetTester tester,
  ) async {
    await setViewport(tester, const Size(390, 844));
    final storage = MemoryTokenStorage(
      initialServerUrl: 'https://jarvis.home.lan:8000',
      initialAccessToken: 'tok-1',
      initialRefreshToken: 'ref-1',
    );
    final scheduler = InMemoryReminderNotificationScheduler();
    var reminderCreatedByChat = false;

    final client = MockClient.streaming((request, bodyStream) async {
      final path = request.url.path;
      if (path == '/api/v1/dashboard/summary') {
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({
                'today_tasks': <Map<String, dynamic>>[],
                'overdue_count': 0,
                'upcoming_reminders': <Map<String, dynamic>>[],
                'pending_approvals_count': 0,
                'active_memories_count': 0,
              }),
            ),
          ),
          200,
        );
      }
      if (path == '/api/v1/actions' || path == '/api/v1/tasks') {
        return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({'items': <Map<String, dynamic>>[], 'total': 0}))),
          200,
        );
      }
      if (path == '/api/v1/reminders') {
        final items = reminderCreatedByChat
            ? [
                {
                  'id': 'r-chat-1',
                  'user_id': 'u-1',
                  'task_id': null,
                  'title': 'Take medication',
                  'remind_at': '2099-12-06T20:00:00Z',
                  'status': 'scheduled',
                  'recurrence_rule': null,
                  'created_at': '2026-12-05T09:00:00Z',
                  'updated_at': '2026-12-05T09:00:00Z',
                },
              ]
            : <Map<String, dynamic>>[];
        return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({'items': items, 'total': items.length}))),
          200,
        );
      }
      if (request.method == 'GET' && path == '/api/v1/conversations') {
        return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({'items': <Map<String, dynamic>>[], 'total': 0}))),
          200,
        );
      }
      if (request.method == 'POST' && path == '/api/v1/conversations') {
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({
                'id': 'conv-1',
                'user_id': 'u-1',
                'title': 'Reminders',
                'last_message_at': null,
                'created_at': '2026-12-05T09:00:00Z',
                'updated_at': '2026-12-05T09:00:00Z',
              }),
            ),
          ),
          201,
        );
      }
      if (request.method == 'POST' && path == '/api/v1/conversations/conv-1/messages') {
        await bodyStream.bytesToString();
        reminderCreatedByChat = true;
        const sse =
            'event: message_start\n'
            'data: {"conversation_id":"conv-1","user_message_id":"u1","assistant_message_id":"a1"}\n\n'
            'event: action_executed\n'
            'data: {"proposal_id":"p1","action_type":"create_reminder","summary":"Take medication","can_undo":true}\n\n'
            'event: token\n'
            'data: {"delta":"Reminder scheduled."}\n\n'
            'event: done\n'
            'data: {"message_id":"a1","usage":{"model":"gemini","prompt_tokens":5,"completion_tokens":3}}\n\n';
        return http.StreamedResponse(
          Stream.value(utf8.encode(sse)),
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      }
      return http.StreamedResponse(Stream.value(utf8.encode('Not Found')), 404);
    });

    final api = JarvisApiClient(storage: storage, httpClient: client);
    final auth = AuthController(apiClient: api, storage: storage);

    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        darkTheme: JarvisTheme.dark(),
        themeMode: ThemeMode.dark,
        home: JarvisShell(authController: auth, notificationScheduler: scheduler),
      ),
    );
    await tester.pumpAndSettle();

    expect(scheduler.syncedCount, 0);

    await tester.tap(find.byKey(const Key('nav_chat')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('chat_input_field')),
      'Remind me to take medication',
    );
    await tester.tap(find.byKey(const Key('chat_send_button')));
    await tester.pumpAndSettle();

    expect(scheduler.scheduled.containsKey('r-chat-1'), isTrue);
    expect(scheduler.syncedCount, 1);
    expect(tester.takeException(), isNull);
  });
}
