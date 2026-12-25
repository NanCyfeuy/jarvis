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
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';

const _stamp = '2026-12-01T00:00:00Z';

Map<String, dynamic> _task(String id, String title, [Map<String, dynamic>? more]) => {
  'id': id,
  'user_id': 'u-1',
  'title': title,
  'description': null,
  'status': 'todo',
  'priority': 'medium',
  'due_at': null,
  'project_tag': null,
  'parent_task_id': null,
  'created_at': _stamp,
  'updated_at': _stamp,
  ...?more,
};

Map<String, dynamic> _reminder(String id, String title, String at) => {
  'id': id,
  'user_id': 'u-1',
  'task_id': null,
  'title': title,
  'remind_at': at,
  'status': 'scheduled',
  'recurrence_rule': null,
  'next_occurrences': [at],
  'created_at': _stamp,
  'updated_at': _stamp,
};

class _Server {
  final Map<String, Map<String, dynamic>> tasks = {};
  final Map<String, Map<String, dynamic>> reminders = {};
  final List<Map<String, dynamic>> executed = [];
  final List<({String method, String path, Object? body})> calls = [];

  /// Events sent for the next chat message, or null to fail with [chatError].
  List<(String, Map<String, dynamic>)>? events;
  String chatError = 'Busy';
  String? readError;
  Completer<void>? readGate;

  List<Object?> bodies(String method, String path) => [
    for (final call in calls)
      if (call.method == method && call.path == path) call.body,
  ];

  http.StreamedResponse _json(Object body, [int status = 200]) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(body))),
        status,
        headers: {'content-type': 'application/json'},
      );

  http.StreamedResponse _error(int status, String code, String message) =>
      _json({
        'error': {'code': code, 'message': message, 'details': {}},
      }, status);

  http.StreamedResponse _list(Iterable<Object> items) =>
      _json({'items': items.toList(), 'total': items.length});

  Future<http.StreamedResponse> handle(
    http.BaseRequest request,
    http.ByteStream stream,
  ) async {
    final text = await stream.bytesToString();
    final body = text.isEmpty ? null : jsonDecode(text);
    final path = request.url.path.replaceFirst('/api/v1', '');
    final method = request.method;
    calls.add((method: method, path: path, body: body));

    if (path == '/dashboard/summary') {
      return _json({
        'today_tasks': tasks.values.toList(),
        'overdue_count': 0,
        'upcoming_reminders': reminders.values.toList(),
        'pending_approvals_count': 0,
        'active_memories_count': 0,
      });
    }
    if (path == '/actions') {
      final wanted = request.url.queryParameters['status'];
      if (wanted == 'pending') {
        return _list(const []);
      }
      // The server names the created task by its present title.
      return _list([
        for (final item in executed)
          {
            ...item,
            'result': {
              ...item['result'] as Map,
              'task': tasks[(item['result'] as Map)['task_id']],
            },
          },
      ]);
    }
    if (path.startsWith('/actions/')) {
      final id = path.split('/')[2];
      final undone = path.endsWith('/undo');
      return _json({
        'id': id,
        'action_type': 'create_task',
        'risk_level': '3',
        'payload': {'title': 'Buy milk'},
        'status': undone ? 'undone' : 'executed',
        'result': {'task_id': 't-1', 'task': tasks['t-1']},
        'can_undo': !undone,
        'created_at': _stamp,
        'updated_at': _stamp,
      });
    }
    for (final (root, store) in [('/tasks', tasks), ('/reminders', reminders)]) {
      if (path == root) {
        return _list(store.values);
      }
      if (path.startsWith('$root/')) {
        final id = path.substring(root.length + 1);
        if (method == 'GET') {
          await readGate?.future;
          if (readError != null) {
            return _error(500, 'SERVER_ERROR', readError!);
          }
        }
        final item = store[id];
        if (item == null) {
          return _error(404, 'NOT_FOUND', 'Not found');
        }
        if (method == 'PATCH') {
          item.addAll((body as Map).cast<String, dynamic>());
          if (item.containsKey('remind_at')) {
            item['next_occurrences'] = [item['remind_at']];
          }
        }
        return _json(
          method == 'GET' && root == '/tasks'
              ? {...item, 'subtasks': <Object>[], 'reminders': <Object>[]}
              : item,
        );
      }
    }
    if (path == '/conversations' && method == 'GET') {
      return _list(const []);
    }
    if (path == '/conversations') {
      return _json({
        'id': 'conv-1',
        'user_id': 'u-1',
        'title': 'Chat',
        'last_message_at': null,
        'created_at': _stamp,
        'updated_at': _stamp,
      }, 201);
    }
    if (path == '/conversations/conv-1/messages') {
      final list = events;
      if (list == null) {
        return _error(500, 'LLM_ERROR', chatError);
      }
      final all = <(String, Map<String, dynamic>)>[
        (
          'message_start',
          {
            'conversation_id': 'conv-1',
            'user_message_id': 'u1',
            'assistant_message_id': 'a1',
          },
        ),
        ...list,
        ('token', {'delta': 'Done.'}),
        ('done', {'message_id': 'a1', 'usage': <String, dynamic>{}}),
      ];
      return http.StreamedResponse(
        Stream.value(
          utf8.encode(
            all
                .map((e) => 'event: ${e.$1}\ndata: ${jsonEncode(e.$2)}\n\n')
                .join(),
          ),
        ),
        200,
        headers: {'content-type': 'text/event-stream'},
      );
    }
    if (path == '/briefings/today') {
      return _json({'summary_text': '', 'highlights': [], 'insights': []});
    }
    if (path == '/calendar/events') {
      return _json({'connected': false, 'items': [], 'total': 0});
    }
    if (path == '/finance/summary') {
      return _json(<String, Object>{});
    }
    if (path == '/finance/categories' ||
        path == '/routines' ||
        path == '/routines/presets') {
      return _list(const []);
    }
    return _error(404, 'NOT_FOUND', 'Not found');
  }
}

(String, Map<String, dynamic>) _executed(
  String type, [
  Map<String, dynamic>? result,
]) => (
  'action_executed',
  {
    'proposal_id': 'p-1',
    'action_type': type,
    'summary': 'Executed $type',
    'can_undo': true,
    'result': ?result,
  },
);

void main() {
  late _Server server;
  late InMemoryReminderNotificationScheduler alarms;
  const editKey = Key('action_edit_result_p-1');

  setUp(() {
    server = _Server();
    alarms = InMemoryReminderNotificationScheduler();
  });

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double scale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final storage = MemoryTokenStorage(
      initialServerUrl: 'http://192.168.1.5:8000',
      initialAccessToken: 'tok-1',
      initialRefreshToken: 'ref-1',
    );
    final api = JarvisApiClient(
      storage: storage,
      httpClient: MockClient.streaming(server.handle),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: JarvisShell(
          authController: AuthController(apiClient: api, storage: storage),
          notificationScheduler: alarms,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openTab(WidgetTester tester, IconData icon) async {
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.byIcon(icon),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapKey(WidgetTester tester, Key key) async {
    await tester.ensureVisible(find.byKey(key));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(key));
    await tester.pumpAndSettle();
  }

  Future<void> chat(WidgetTester tester) async {
    await openTab(tester, Icons.chat_bubble_outline);
    await tester.enterText(find.byKey(const Key('chat_input_field')), 'Go');
    await tester.tap(find.byKey(const Key('chat_send_button')));
    await tester.pumpAndSettle();
  }

  void createdTask() {
    server.tasks['t-1'] = _task('t-1', 'Buy milk');
    server.events = [
      _executed('create_task', {
        'task_id': 't-1',
        'task': _task('t-1', 'Buy milk'),
      }),
    ];
  }

  testWidgets('a task created in chat is edited from its newest version', (
    tester,
  ) async {
    createdTask();
    await open(tester);
    await chat(tester);
    expect(find.text('Added task "Buy milk"'), findsOneWidget);

    server.tasks['t-1']!['title'] = 'Buy milk today';
    await tapKey(tester, editKey);
    const field = Key('edit_task_title_field');
    expect(
      tester.widget<TextField>(find.byKey(field)).controller!.text,
      'Buy milk today',
    );
    await tester.enterText(find.byKey(field), 'Buy oat milk');
    await tapKey(tester, const Key('edit_task_submit_button'));

    expect(server.bodies('PATCH', '/tasks/t-1'), [
      {'title': 'Buy oat milk'},
    ]);
    expect(find.byKey(field), findsNothing);
    expect(find.text('Added task "Buy oat milk"'), findsOneWidget);
    expect(find.text('Added task "Buy milk"'), findsNothing);

    await tapKey(tester, const Key('action_undo_p-1'));
    expect(server.bodies('POST', '/actions/p-1/undo'), hasLength(1));
    expect(find.byKey(editKey), findsNothing);
  });

  testWidgets('a reminder edited from chat moves its alarm', (tester) async {
    const at = '2099-01-02T03:04:00Z';
    server.reminders['r-1'] = _reminder('r-1', 'Call mom', at);
    server.events = [
      _executed('create_reminder', {
        'reminder_id': 'r-1',
        'reminder': _reminder('r-1', 'Call mom', at),
      }),
    ];
    await open(tester);
    await chat(tester);
    expect(find.text('Added reminder "Call mom"'), findsOneWidget);
    await tapKey(tester, editKey);
    await tester.enterText(
      find.byKey(const Key('edit_reminder_title_field')),
      'Call dad',
    );
    await tapKey(tester, const Key('edit_reminder_submit_button'));
    expect(server.bodies('PATCH', '/reminders/r-1'), [
      {'title': 'Call dad'},
    ]);
    expect(find.text('Added reminder "Call dad"'), findsOneWidget);
    expect(alarms.scheduled, contains('r-1'));
  });

  testWidgets('closing the form without saving keeps the text', (tester) async {
    createdTask();
    await open(tester);
    await chat(tester);
    await tapKey(tester, editKey);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Added task "Buy milk"'), findsOneWidget);
    expect(server.bodies('PATCH', '/tasks/t-1'), isEmpty);
  });

  testWidgets('a deleted task says so instead of opening a form', (
    tester,
  ) async {
    createdTask();
    await open(tester);
    await chat(tester);
    server.tasks.clear();
    await tapKey(tester, editKey);
    expect(find.text('This task no longer exists.'), findsOneWidget);
    expect(find.byKey(const Key('edit_task_title_field')), findsNothing);
  });

  testWidgets('a failed read shows the reason and can be tried again', (
    tester,
  ) async {
    createdTask();
    await open(tester);
    await chat(tester);
    server.readError = 'Database is locked';
    await tapKey(tester, editKey);
    expect(find.text('Database is locked'), findsOneWidget);
    server.readError = null;
    await tapKey(tester, editKey);
    expect(find.byKey(const Key('edit_task_title_field')), findsOneWidget);
  });

  testWidgets('tapping twice while loading opens one form', (tester) async {
    createdTask();
    await open(tester);
    await chat(tester);
    server.readGate = Completer<void>();
    await tester.tap(find.byKey(editKey));
    await tester.pump();
    await tester.tap(find.byKey(editKey), warnIfMissed: false);
    await tester.pump();
    server.readGate!.complete();
    server.readGate = null;
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('edit_task_title_field')), findsOneWidget);
    expect(server.bodies('GET', '/tasks/t-1'), isNotEmpty);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('edit_task_title_field')), findsNothing);
  });

  for (final (name, event) in [
    (
      'an updated task',
      _executed('update_task', {'task_id': 't-1', 'task': _task('t-1', 'A')}),
    ),
    ('a saved memory', _executed('save_memory', {'memory_id': 'm-1'})),
    ('a reply without a result', _executed('create_task')),
  ]) {
    testWidgets('Edit is not offered for $name', (tester) async {
      server.events = [event];
      await open(tester);
      await chat(tester);
      expect(find.byKey(const Key('action_undo_p-1')), findsOneWidget);
      expect(find.byKey(editKey), findsNothing);
    });
  }

  testWidgets('an approved proposal in chat can be edited', (tester) async {
    server.tasks['t-1'] = _task('t-1', 'Buy milk');
    server.events = [
      (
        'action_proposal',
        {
          'proposal_id': 'p-1',
          'action_type': 'create_task',
          'risk_level': '3',
          'summary': 'Proposed create_task',
          'payload': {'title': 'Buy milk'},
        },
      ),
    ];
    await open(tester);
    await chat(tester);
    expect(find.byKey(editKey), findsNothing);
    await tapKey(tester, const Key('action_approve_p-1'));
    await tapKey(tester, editKey);
    expect(find.byKey(const Key('edit_task_title_field')), findsOneWidget);
  });

  testWidgets('an executed action on Home is edited and keeps the new title', (
    tester,
  ) async {
    server.tasks['t-1'] = _task('t-1', 'Buy milk');
    server.executed.add({
      'id': 'p-1',
      'conversation_id': null,
      'action_type': 'create_task',
      'risk_level': '4',
      'payload': {'title': 'Buy milk'},
      'status': 'executed',
      'result': {'task_id': 't-1', 'task': _task('t-1', 'Buy milk')},
      'can_undo': true,
      'created_at': _stamp,
      'updated_at': _stamp,
    });
    await open(tester);
    await tapKey(tester, editKey);
    await tester.enterText(
      find.byKey(const Key('edit_task_title_field')),
      'Buy oat milk',
    );
    await tapKey(tester, const Key('edit_task_submit_button'));
    expect(find.text('Added task "Buy oat milk"'), findsOneWidget);
    expect(find.text('Added task "Buy milk"'), findsNothing);
  });

  testWidgets('a rename made elsewhere later replaces the title on Home', (
    tester,
  ) async {
    server.tasks['t-1'] = _task('t-1', 'Buy milk');
    server.executed.add({
      'id': 'p-1',
      'conversation_id': null,
      'action_type': 'create_task',
      'risk_level': '4',
      'payload': {'title': 'Buy milk'},
      'status': 'executed',
      'result': {'task_id': 't-1', 'task': _task('t-1', 'Buy milk')},
      'can_undo': true,
      'created_at': _stamp,
      'updated_at': _stamp,
    });
    await open(tester);
    await tapKey(tester, editKey);
    await tester.enterText(
      find.byKey(const Key('edit_task_title_field')),
      'Buy oat milk',
    );
    await tapKey(tester, const Key('edit_task_submit_button'));
    server.tasks['t-1']!['title'] = 'Buy soy milk';
    await tester.fling(
      find.text('JARVIS Command Center'),
      const Offset(0, 400),
      1000,
    );
    await tester.pumpAndSettle();
    expect(find.text('Added task "Buy soy milk"'), findsOneWidget);
  });

  group('at 320x640 with text scale 2.0', () {
    const small = Size(320, 640);

    testWidgets('an empty chat fits, also with the keyboard open', (
      tester,
    ) async {
      await open(tester, size: small, scale: 2);
      await openTab(tester, Icons.chat_bubble_outline);
      expect(tester.takeException(), isNull);
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester.getRect(find.byKey(const Key('chat_send_button'))).bottom,
        lessThanOrEqualTo(380),
      );
    });

    testWidgets('a long error fits and the message field stays usable', (
      tester,
    ) async {
      server.chatError = 'The model provider did not answer in time. ' * 8;
      await open(tester, size: small, scale: 2);
      await chat(tester);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('chat_error_banner')), findsOneWidget);
      expect(
        find.byKey(const Key('chat_send_button')).hitTestable(),
        findsOneWidget,
      );
    });

    testWidgets('an executed action shows both buttons', (tester) async {
      createdTask();
      await open(tester, size: small, scale: 2);
      await chat(tester);
      expect(tester.takeException(), isNull);
      for (final key in const [editKey, Key('action_undo_p-1')]) {
        await tester.ensureVisible(find.byKey(key));
        await tester.pumpAndSettle();
        final rect = tester.getRect(find.byKey(key));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(320));
        expect(rect.height, greaterThanOrEqualTo(48));
      }
    });

    testWidgets('the task filters fit', (tester) async {
      server.tasks['t-1'] = _task('t-1', 'Late', {
        'due_at': '2026-01-01T00:00:00Z',
        'project_tag': 'household',
      });
      server.tasks['t-2'] = _task('t-2', 'Old', {'status': 'archived'});
      await open(tester, size: small, scale: 2);
      await openTab(tester, Icons.check_circle_outline);
      expect(tester.takeException(), isNull);
    });
  });
}
