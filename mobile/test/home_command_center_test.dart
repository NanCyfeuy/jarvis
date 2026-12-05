import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/api_models.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/home/home_controller.dart';
import 'package:jarvis_mobile/features/home/home_screen.dart';

void main() {
  Future<void> setViewport(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  test('JarvisApiClient enforces requestTimeout and throws REQUEST_TIMEOUT', () async {
    final storage = MemoryTokenStorage();
    final slowClient = MockClient((request) async {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      return http.Response(jsonEncode({'status': 'ok', 'version': '0.1.0', 'db': 'sqlite'}), 200);
    });

    final api = JarvisApiClient(
      storage: storage,
      httpClient: slowClient,
      requestTimeout: const Duration(milliseconds: 30),
    );

    await expectLater(
      api.checkHealth('https://jarvis.home.lan:8000'),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 'REQUEST_TIMEOUT')),
    );
  });

  testWidgets('HomeScreen renders dashboard, approves Level 3 card, and undoes Level 4 action', (
    WidgetTester tester,
  ) async {
    await setViewport(tester, const Size(390, 844));
    final storage = MemoryTokenStorage(
      initialServerUrl: 'https://jarvis.home.lan:8000',
      initialAccessToken: 'tok-1',
      initialRefreshToken: 'ref-1',
    );
    var approvedId = '';
    var undoneId = '';
    var pendingCount = 1;

    final client = MockClient((request) async {
      if (request.url.path == '/api/v1/dashboard/summary') {
        return http.Response(
          jsonEncode({
            'today_tasks': [
              {
                'id': 't-1',
                'user_id': 'u-1',
                'title': 'Finalize Flutter SSE client contract',
                'description': null,
                'status': 'todo',
                'priority': 'high',
                'due_at': '2026-12-05T14:00:00Z',
                'project_tag': 'jarvis',
                'parent_task_id': null,
                'created_at': '2026-12-05T08:00:00Z',
                'updated_at': '2026-12-05T08:00:00Z',
              },
              {
                'id': 't-2',
                'user_id': 'u-1',
                'title': 'Rotate staging Fernet key',
                'description': null,
                'status': 'todo',
                'priority': 'urgent',
                'due_at': '2026-12-04T09:00:00Z',
                'project_tag': 'ops',
                'parent_task_id': null,
                'created_at': '2026-12-04T08:00:00Z',
                'updated_at': '2026-12-04T08:00:00Z',
              },
            ],
            'overdue_count': 1,
            'upcoming_reminders': [
              {
                'id': 'r-1',
                'user_id': 'u-1',
                'task_id': null,
                'title': 'Team standup & sprint triage',
                'remind_at': '2026-12-05T10:00:00Z',
                'status': 'scheduled',
                'recurrence_rule': null,
                'created_at': '2026-12-05T08:00:00Z',
                'updated_at': '2026-12-05T08:00:00Z',
              },
            ],
            'pending_approvals_count': pendingCount,
            'active_memories_count': 4,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (request.url.path == '/api/v1/actions' && request.url.queryParameters['status'] == 'pending') {
        final items = pendingCount > 0
            ? [
                {
                  'id': 'prop-del-1',
                  'user_id': 'u-1',
                  'conversation_id': 'c-1',
                  'action_type': 'delete_task',
                  'risk_level': '3',
                  'payload': {
                    'task_id': 't-old',
                    'title': 'Old Q3 server backup script',
                    'reason': 'Replaced by automated nightly snapshot.',
                  },
                  'status': 'pending',
                  'result': null,
                  'can_undo': false,
                  'created_at': '2026-12-05T09:39:00Z',
                  'updated_at': '2026-12-05T09:39:00Z',
                },
              ]
            : <Map<String, dynamic>>[];
        return http.Response(
          jsonEncode({'items': items, 'total': items.length}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (request.url.path == '/api/v1/actions' && request.url.queryParameters['status'] == 'executed') {
        return http.Response(
          jsonEncode({
            'items': [
              {
                'id': 'prop-exec-1',
                'user_id': 'u-1',
                'conversation_id': 'c-1',
                'action_type': 'create_reminder',
                'risk_level': '4',
                'payload': {'title': 'Standup 10:00'},
                'status': undoneId == 'prop-exec-1' ? 'undone' : 'executed',
                'result': {'id': 'r-1'},
                'can_undo': undoneId != 'prop-exec-1',
                'created_at': '2026-12-05T09:35:00Z',
                'updated_at': '2026-12-05T09:35:00Z',
              },
            ],
            'total': 1,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (request.url.path == '/api/v1/actions/prop-del-1/approve') {
        approvedId = 'prop-del-1';
        pendingCount = 0;
        return http.Response(
          jsonEncode({
            'id': 'prop-del-1',
            'user_id': 'u-1',
            'conversation_id': 'c-1',
            'action_type': 'delete_task',
            'risk_level': '3',
            'payload': {'task_id': 't-old'},
            'status': 'executed',
            'result': {'deleted': true},
            'can_undo': false,
            'created_at': '2026-12-05T09:39:00Z',
            'updated_at': '2026-12-05T09:40:00Z',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (request.url.path == '/api/v1/actions/prop-exec-1/undo') {
        undoneId = 'prop-exec-1';
        return http.Response(
          jsonEncode({
            'id': 'prop-exec-1',
            'user_id': 'u-1',
            'conversation_id': 'c-1',
            'action_type': 'create_reminder',
            'risk_level': '4',
            'payload': {'title': 'Standup 10:00'},
            'status': 'undone',
            'result': {'undone': true},
            'can_undo': false,
            'created_at': '2026-12-05T09:35:00Z',
            'updated_at': '2026-12-05T09:41:00Z',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      return http.Response('Not Found', 404);
    });

    final api = JarvisApiClient(storage: storage, httpClient: client);
    final controller = HomeController(apiClient: api);

    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        darkTheme: JarvisTheme.dark(),
        themeMode: ThemeMode.dark,
        home: Scaffold(body: HomeScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining("Today's Tasks"), findsOneWidget);
    expect(find.textContaining('1 Overdue'), findsOneWidget);
    expect(find.text('Finalize Flutter SSE client contract'), findsOneWidget);
    expect(find.text('Team standup & sprint triage'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('action_approve_prop-del-1')));
    await tester.tap(find.byKey(const Key('action_approve_prop-del-1')));
    await tester.pumpAndSettle();
    expect(approvedId, 'prop-del-1');

    await tester.ensureVisible(find.byKey(const Key('action_undo_prop-exec-1')));
    await tester.tap(find.byKey(const Key('action_undo_prop-exec-1')));
    await tester.pumpAndSettle();
    expect(undoneId, 'prop-exec-1');
    expect(tester.takeException(), isNull);
  });

  testWidgets('HomeScreen rejects proposal and toggles task completion via PATCH', (
    WidgetTester tester,
  ) async {
    await setViewport(tester, const Size(360, 800));
    final storage = MemoryTokenStorage(
      initialServerUrl: 'https://jarvis.home.lan:8000',
      initialAccessToken: 'tok-1',
      initialRefreshToken: 'ref-1',
    );
    var rejectedId = '';
    var patchedStatus = '';

    final client = MockClient((request) async {
      if (request.url.path == '/api/v1/dashboard/summary') {
        return http.Response(
          jsonEncode({
            'today_tasks': [
              {
                'id': 't-1',
                'user_id': 'u-1',
                'title': 'Ship mobile home tab',
                'description': null,
                'status': patchedStatus.isEmpty ? 'todo' : patchedStatus,
                'priority': 'medium',
                'due_at': null,
                'project_tag': 'mobile',
                'parent_task_id': null,
                'created_at': '2026-12-05T08:00:00Z',
                'updated_at': '2026-12-05T08:00:00Z',
              },
            ],
            'overdue_count': 0,
            'upcoming_reminders': <Map<String, dynamic>>[],
            'pending_approvals_count': rejectedId.isEmpty ? 1 : 0,
            'active_memories_count': 1,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (request.url.path == '/api/v1/actions' && request.url.queryParameters['status'] == 'pending') {
        final items = rejectedId.isEmpty
            ? [
                {
                  'id': 'prop-rej-1',
                  'user_id': 'u-1',
                  'conversation_id': null,
                  'action_type': 'save_memory',
                  'risk_level': '3',
                  'payload': {
                    'category': 'persistent',
                    'content': 'Prefers morning standup at 10:00',
                  },
                  'status': 'pending',
                  'result': null,
                  'can_undo': false,
                  'created_at': '2026-12-05T09:00:00Z',
                  'updated_at': '2026-12-05T09:00:00Z',
                },
              ]
            : <Map<String, dynamic>>[];
        return http.Response(jsonEncode({'items': items, 'total': items.length}), 200);
      }

      if (request.url.path == '/api/v1/actions' && request.url.queryParameters['status'] == 'executed') {
        return http.Response(jsonEncode({'items': <Map<String, dynamic>>[], 'total': 0}), 200);
      }

      if (request.url.path == '/api/v1/actions/prop-rej-1/reject') {
        rejectedId = 'prop-rej-1';
        return http.Response(
          jsonEncode({
            'id': 'prop-rej-1',
            'user_id': 'u-1',
            'conversation_id': null,
            'action_type': 'save_memory',
            'risk_level': '3',
            'payload': {'content': 'Prefers morning standup at 10:00'},
            'status': 'rejected',
            'result': null,
            'can_undo': false,
            'created_at': '2026-12-05T09:00:00Z',
            'updated_at': '2026-12-05T09:01:00Z',
          }),
          200,
        );
      }

      if (request.method == 'PATCH' && request.url.path == '/api/v1/tasks/t-1') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        patchedStatus = body['status'] as String;
        return http.Response(
          jsonEncode({
            'id': 't-1',
            'user_id': 'u-1',
            'title': 'Ship mobile home tab',
            'description': null,
            'status': patchedStatus,
            'priority': 'medium',
            'due_at': null,
            'project_tag': 'mobile',
            'parent_task_id': null,
            'created_at': '2026-12-05T08:00:00Z',
            'updated_at': '2026-12-05T09:05:00Z',
          }),
          200,
        );
      }

      return http.Response('Not Found', 404);
    });

    final api = JarvisApiClient(storage: storage, httpClient: client);
    final controller = HomeController(apiClient: api);

    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        darkTheme: JarvisTheme.dark(),
        themeMode: ThemeMode.light,
        home: Scaffold(body: HomeScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const Key('action_reject_prop-rej-1')));
    await tester.tap(find.byKey(const Key('action_reject_prop-rej-1')));
    await tester.pumpAndSettle();
    expect(rejectedId, 'prop-rej-1');

    await tester.ensureVisible(find.byKey(const Key('home_task_checkbox_t-1')));
    await tester.tap(find.byKey(const Key('home_task_checkbox_t-1')));
    await tester.pumpAndSettle();
    expect(patchedStatus, 'done');
    expect(tester.takeException(), isNull);
  });

  testWidgets('HomeScreen quick capture invokes callback cleanly in 360x800 light mode', (
    WidgetTester tester,
  ) async {
    await setViewport(tester, const Size(360, 800));
    final storage = MemoryTokenStorage(
      initialServerUrl: 'https://jarvis.home.lan:8000',
      initialAccessToken: 'tok-1',
      initialRefreshToken: 'ref-1',
    );
    final client = MockClient((request) async {
      if (request.url.path == '/api/v1/dashboard/summary') {
        return http.Response(
          jsonEncode({
            'today_tasks': <Map<String, dynamic>>[],
            'overdue_count': 0,
            'upcoming_reminders': <Map<String, dynamic>>[],
            'pending_approvals_count': 0,
            'active_memories_count': 0,
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'items': <Map<String, dynamic>>[], 'total': 0}), 200);
    });

    String? capturedPrompt;
    final controller = HomeController(
      apiClient: JarvisApiClient(storage: storage, httpClient: client),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        darkTheme: JarvisTheme.dark(),
        themeMode: ThemeMode.light,
        home: Scaffold(
          body: HomeScreen(
            controller: controller,
            onQuickChatSubmit: (text) => capturedPrompt = text,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('home_quick_chat_field')),
      'Remind me standup at 10:00',
    );
    await tester.tap(find.byKey(const Key('home_quick_chat_send_button')));
    await tester.pumpAndSettle();

    expect(capturedPrompt, 'Remind me standup at 10:00');
    expect(tester.takeException(), isNull);
  });
}
