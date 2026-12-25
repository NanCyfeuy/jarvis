import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/chat/chat_controller.dart';
import 'package:jarvis_mobile/features/chat/chat_screen.dart';

Map<String, dynamic> _action(String id, String status, String title) => {
  'id': id,
  'conversation_id': 'c-1',
  'action_type': 'create_task',
  'risk_level': 'low',
  'payload': {'title': title},
  'status': status,
  'result': status == 'pending'
      ? null
      : {
          'task_id': 't-$id',
          'task': {'id': 't-$id', 'title': title},
        },
  'can_undo': status == 'executed',
  'created_at': '2026-12-25T04:12:00Z',
  'updated_at': '2026-12-25T04:12:00Z',
};

void main() {
  testWidgets('a reopened conversation shows its actions and can undo one', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final posts = <String>[];
    final conversation = {'id': 'c-1', 'title': 'Groceries'};
    final client = MockClient((request) async {
      if (request.method == 'POST') {
        posts.add(request.url.path);
        return http.Response('{}', 200);
      }
      if (request.url.path == '/api/v1/conversations') {
        return http.Response(
          jsonEncode({
            'items': [conversation],
            'total': 1,
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          ...conversation,
          'messages': [
            {'id': 'm-1', 'role': 'user', 'content': 'Please', 'actions': []},
            {
              'id': 'm-2',
              'role': 'assistant',
              'content': 'Done.',
              'actions': [
                _action('done', 'executed', 'Buy oat milk'),
                _action('undone', 'undone', 'Call mom'),
                _action('waiting', 'pending', 'Pay rent'),
              ],
            },
            {'id': 'm-3', 'role': 'assistant', 'content': 'Older server.'},
          ],
        }),
        200,
      );
    });
    final controller = ChatController(
      apiClient: JarvisApiClient(
        storage: MemoryTokenStorage(
          initialServerUrl: 'http://192.168.1.5:8000',
          initialAccessToken: 'tok-1',
          initialRefreshToken: 'ref-1',
        ),
        httpClient: client,
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: Scaffold(body: ChatScreen(controller: controller)),
      ),
    );
    await controller.loadConversations();
    await tester.pumpAndSettle();

    expect(find.text('Added task "Buy oat milk"'), findsOneWidget);
    expect(find.textContaining('Call mom'), findsOneWidget);
    expect(find.text('Approve'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(posts, ['/api/v1/actions/done/undo']);
    expect(find.text('Undo'), findsNothing);
  });
}
