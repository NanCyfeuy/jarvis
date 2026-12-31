import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/chat/chat_controller.dart';
import 'package:jarvis_mobile/features/chat/chat_screen.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';

void main() {
  Future<void> setViewport(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  testWidgets('ChatScreen streams SSE events and handles inline Approve and Undo', (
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

    final client = MockClient.streaming((request, bodyStream) async {
      final path = request.url.path;
      if (request.method == 'GET' && path == '/api/v1/conversations') {
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({
                'items': [
                  {
                    'id': 'conv-1',
                    'user_id': 'u-1',
                    'title': 'Morning Planning',
                    'last_message_at': '2026-12-05T09:00:00Z',
                    'created_at': '2026-12-05T09:00:00Z',
                    'updated_at': '2026-12-05T09:00:00Z',
                  },
                ],
                'total': 1,
              }),
            ),
          ),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (request.method == 'GET' && path == '/api/v1/conversations/conv-1') {
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({
                'id': 'conv-1',
                'user_id': 'u-1',
                'title': 'Morning Planning',
                'last_message_at': '2026-12-05T09:00:00Z',
                'created_at': '2026-12-05T09:00:00Z',
                'updated_at': '2026-12-05T09:00:00Z',
                'messages': <Map<String, dynamic>>[],
                'total_messages': 0,
              }),
            ),
          ),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (request.method == 'POST' && path == '/api/v1/conversations/conv-1/messages') {
        await bodyStream.bytesToString();
        const ssePayload =
            'event: message_start\n'
            'data: {"conversation_id":"conv-1","user_message_id":"u-msg","assistant_message_id":"a-msg"}\n\n'
            'event: tool_status\n'
            'data: {"tool":"create_reminder","state":"completed","summary":"Scheduled reminder"}\n\n'
            'event: action_executed\n'
            'data: {"proposal_id":"p-exec","action_type":"create_reminder","summary":"Team standup · Today 10:00","can_undo":true}\n\n'
            'event: action_proposal\n'
            'data: {"proposal_id":"p-batch","action_type":"propose_task_breakdown","risk_level":"3","summary":"Flutter v0.1 Release Breakdown","payload":{"project_title":"Flutter v0.1 Release Breakdown","tasks":[{"title":"Auth gate & secure JWT token storage"},{"title":"Streaming SSE chat with inline action cards"},{"title":"Local Android reminder notification sync"}]}}\n\n'
            'event: token\n'
            'data: {"delta":"Done — I scheduled your 10:00 standup alarm "}\n\n'
            'event: token\n'
            'data: {"delta":"and prepared a 3-step milestone breakdown."}\n\n'
            'event: done\n'
            'data: {"message_id":"a-msg","usage":{"model":"gemini-2.5","prompt_tokens":42,"completion_tokens":20}}\n\n';
        return http.StreamedResponse(
          Stream.value(utf8.encode(ssePayload)),
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      }

      if (request.method == 'POST' && path == '/api/v1/actions/p-batch/approve') {
        approvedId = 'p-batch';
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({
                'id': 'p-batch',
                'user_id': 'u-1',
                'conversation_id': 'conv-1',
                'action_type': 'propose_task_breakdown',
                'risk_level': '3',
                'payload': <String, dynamic>{},
                'status': 'executed',
                'result': {'created': 3},
                'can_undo': false,
                'created_at': '2026-12-05T09:00:00Z',
                'updated_at': '2026-12-05T09:01:00Z',
              }),
            ),
          ),
          200,
        );
      }

      if (request.method == 'POST' && path == '/api/v1/actions/p-exec/undo') {
        undoneId = 'p-exec';
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({
                'id': 'p-exec',
                'user_id': 'u-1',
                'conversation_id': 'conv-1',
                'action_type': 'create_reminder',
                'risk_level': '4',
                'payload': <String, dynamic>{},
                'status': 'undone',
                'result': {'undone': true},
                'can_undo': false,
                'created_at': '2026-12-05T09:00:00Z',
                'updated_at': '2026-12-05T09:01:00Z',
              }),
            ),
          ),
          200,
        );
      }

      return http.StreamedResponse(Stream.value(utf8.encode('Not Found')), 404);
    });

    final controller = ChatController(
      apiClient: JarvisApiClient(storage: storage, httpClient: client),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        darkTheme: JarvisTheme.dark(),
        themeMode: ThemeMode.dark,
        home: Scaffold(body: ChatScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Morning Planning'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('chat_input_field')),
      'Remind me to standup at 10:00',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('chat_send_button')));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Done — I scheduled your 10:00 standup alarm and prepared a 3-step milestone breakdown.'),
      findsOneWidget,
    );
    expect(find.textContaining('create_reminder'), findsNothing);
    expect(find.text('Set a reminder'), findsOneWidget);
    expect(find.textContaining('Flutter v0.1 Release Breakdown'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('action_approve_p-batch')));
    await tester.tap(find.byKey(const Key('action_approve_p-batch')));
    await tester.pumpAndSettle();
    expect(approvedId, 'p-batch');

    await tester.ensureVisible(find.byKey(const Key('action_undo_p-exec')));
    await tester.tap(find.byKey(const Key('action_undo_p-exec')));
    await tester.pumpAndSettle();
    expect(undoneId, 'p-exec');
    expect(tester.takeException(), isNull);
  });

  testWidgets('ChatScreen preserves input on LLM_NOT_CONFIGURED and offers AI settings action', (
    WidgetTester tester,
  ) async {
    await setViewport(tester, const Size(390, 844));
    final storage = MemoryTokenStorage(
      initialServerUrl: 'https://jarvis.home.lan:8000',
      initialAccessToken: 'tok-1',
      initialRefreshToken: 'ref-1',
    );
    var openedSettings = false;

    final client = MockClient.streaming((request, bodyStream) async {
      final path = request.url.path;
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
                'id': 'conv-new',
                'user_id': 'u-1',
                'title': 'New Conversation',
                'last_message_at': null,
                'created_at': '2026-12-05T09:00:00Z',
                'updated_at': '2026-12-05T09:00:00Z',
              }),
            ),
          ),
          201,
        );
      }
      if (request.method == 'POST' && path == '/api/v1/conversations/conv-new/messages') {
        await bodyStream.bytesToString();
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({
                'error': {
                  'code': 'LLM_NOT_CONFIGURED',
                  'message': 'No smart LLM provider configured',
                  'details': {'slot': 'smart'},
                },
              }),
            ),
          ),
          400,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.StreamedResponse(Stream.value(utf8.encode('Not Found')), 404);
    });

    final controller = ChatController(
      apiClient: JarvisApiClient(storage: storage, httpClient: client),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        darkTheme: JarvisTheme.dark(),
        themeMode: ThemeMode.light,
        home: Scaffold(
          body: ChatScreen(
            controller: controller,
            onOpenAiSettings: () => openedSettings = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('chat_input_field')),
      'Keep my draft message',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('chat_send_button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('chat_error_banner')), findsOneWidget);
    expect(find.byKey(const Key('chat_open_ai_settings_button')), findsOneWidget);
    // Unsent input must remain intact in composer on error.
    expect(find.text('Keep my draft message'), findsOneWidget);

    await tester.tap(find.byKey(const Key('chat_open_ai_settings_button')));
    await tester.pumpAndSettle();
    expect(openedSettings, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('JarvisShell routes a request from Today into Chat tab and streams response', (
    WidgetTester tester,
  ) async {
    await setViewport(tester, const Size(390, 844));
    final storage = MemoryTokenStorage(
      initialServerUrl: 'https://jarvis.home.lan:8000',
      initialAccessToken: 'tok-1',
      initialRefreshToken: 'ref-1',
    );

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
      if (path == '/api/v1/actions') {
        return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({'items': <Map<String, dynamic>>[], 'total': 0}))),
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
                'id': 'conv-quick',
                'user_id': 'u-1',
                'title': 'Quick Capture',
                'last_message_at': null,
                'created_at': '2026-12-05T09:00:00Z',
                'updated_at': '2026-12-05T09:00:00Z',
              }),
            ),
          ),
          201,
        );
      }
      if (request.method == 'POST' && path == '/api/v1/conversations/conv-quick/messages') {
        await bodyStream.bytesToString();
        const sse =
            'event: message_start\n'
            'data: {"conversation_id":"conv-quick","user_message_id":"u1","assistant_message_id":"a1"}\n\n'
            'event: token\n'
            'data: {"delta":"Captured from Home!"}\n\n'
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
    final authController = AuthController(apiClient: api, storage: storage);

    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        darkTheme: JarvisTheme.dark(),
        themeMode: ThemeMode.dark,
        home: JarvisShell(authController: authController),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('home_quick_chat_field')),
      'Plan my afternoon',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('home_quick_chat_send')));
    await tester.pumpAndSettle();

    expect(find.text('Captured from Home!'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ChatScreen creates new conversation and opens switcher cleanly at 360x800 light', (
    WidgetTester tester,
  ) async {
    await setViewport(tester, const Size(360, 800));
    final storage = MemoryTokenStorage(
      initialServerUrl: 'https://jarvis.home.lan:8000',
      initialAccessToken: 'tok-1',
      initialRefreshToken: 'ref-1',
    );
    var createdCount = 0;

    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == '/api/v1/conversations') {
        return http.Response(
          jsonEncode({
            'items': [
              {
                'id': 'conv-1',
                'user_id': 'u-1',
                'title': 'Existing Chat',
                'last_message_at': '2026-12-05T09:00:00Z',
                'created_at': '2026-12-05T09:00:00Z',
                'updated_at': '2026-12-05T09:00:00Z',
              },
            ],
            'total': 1,
          }),
          200,
        );
      }
      if (request.method == 'GET' && request.url.path == '/api/v1/conversations/conv-1') {
        return http.Response(
          jsonEncode({
            'id': 'conv-1',
            'user_id': 'u-1',
            'title': 'Existing Chat',
            'last_message_at': '2026-12-05T09:00:00Z',
            'created_at': '2026-12-05T09:00:00Z',
            'updated_at': '2026-12-05T09:00:00Z',
            'messages': <Map<String, dynamic>>[],
            'total_messages': 0,
          }),
          200,
        );
      }
      if (request.method == 'POST' && request.url.path == '/api/v1/conversations') {
        createdCount++;
        return http.Response(
          jsonEncode({
            'id': 'conv-2',
            'user_id': 'u-1',
            'title': 'New Conversation',
            'last_message_at': null,
            'created_at': '2026-12-05T09:05:00Z',
            'updated_at': '2026-12-05T09:05:00Z',
          }),
          201,
        );
      }
      return http.Response('Not Found', 404);
    });

    final controller = ChatController(
      apiClient: JarvisApiClient(storage: storage, httpClient: client),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        darkTheme: JarvisTheme.dark(),
        themeMode: ThemeMode.light,
        home: Scaffold(body: ChatScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('chat_new_button')));
    await tester.pumpAndSettle();
    expect(createdCount, 1);

    await tester.tap(find.byKey(const Key('chat_drawer_button')));
    await tester.pumpAndSettle();
    expect(find.text('Existing Chat'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
