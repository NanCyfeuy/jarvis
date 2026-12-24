import 'dart:async';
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

Map<String, dynamic> _conversation(String id) => {
  'id': id,
  'user_id': 'u-1',
  'title': 'Chat $id',
  'last_message_at': null,
  'created_at': '2026-12-01T00:00:00Z',
  'updated_at': '2026-12-01T00:00:00Z',
};

class _Server {
  _Server(int count)
    : conversations = [for (var i = 0; i < count; i++) _conversation('c$i')];

  final List<Map<String, dynamic>> conversations;
  final Map<String, Completer<void>> gates = {};
  bool failNextPage = false;

  http.StreamedResponse _json(Object body, [int status = 200]) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(body))),
        status,
        headers: {'content-type': 'application/json'},
      );

  Future<http.StreamedResponse> handle(
    http.BaseRequest request,
    http.ByteStream body,
  ) async {
    const root = '/api/v1/conversations';
    final path = request.url.path;
    if (request.method == 'POST' && path == root) {
      final created = _conversation('created');
      conversations.insert(0, created);
      return _json(created, 201);
    }
    if (request.method == 'DELETE') {
      conversations.removeWhere((c) => path == '$root/${c['id']}');
      return http.StreamedResponse(const Stream.empty(), 204);
    }
    if (path == root) {
      final offset = int.parse(request.url.queryParameters['offset'] ?? '0');
      if (offset > 0 && failNextPage) {
        return _json({
          'error': {'code': 'SERVER_BUSY', 'message': 'Try later'},
        }, 500);
      }
      return _json({
        'items': conversations.skip(offset).take(2).toList(),
        'total': conversations.length,
      });
    }
    final id = path.substring(root.length + 1);
    await gates[id]?.future;
    return _json({
      ..._conversation(id),
      'messages': [
        {
          'id': '$id-1',
          'conversation_id': id,
          'user_id': 'u-1',
          'role': 'user',
          'content': '$id message',
          'created_at': '2026-12-01T00:00:00Z',
          'updated_at': '2026-12-01T00:00:00Z',
        },
      ],
      'has_more': false,
    });
  }
}

ChatController _controller(_Server server) => ChatController(
  apiClient: JarvisApiClient(
    storage: MemoryTokenStorage(
      initialServerUrl: 'http://192.168.1.5:8000',
      initialAccessToken: 'tok-1',
      initialRefreshToken: 'ref-1',
    ),
    httpClient: MockClient.streaming(server.handle),
  ),
);

void main() {
  test('a slow reply does not replace a newly created conversation', () async {
    final server = _Server(2);
    final controller = _controller(server);
    await controller.loadConversations();
    server.gates['c1'] = Completer<void>();
    final slow = controller.selectConversation('c1');
    await Future<void>.delayed(Duration.zero);

    await controller.createNewConversation();
    server.gates['c1']!.complete();
    await slow;

    expect(controller.activeConversation?.id, 'created');
    expect(controller.messages, isEmpty);
    expect(controller.isLoadingMessages, isFalse);
  });

  testWidgets('a failed "Show more" shows the reason and can be retried', (
    tester,
  ) async {
    final server = _Server(4)..failNextPage = true;
    final controller = _controller(server);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: Scaffold(body: ChatScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('chat_drawer_button')));
    await tester.pumpAndSettle();
    const more = Key('conversations_load_more');
    await tester.tap(find.byKey(more));
    await tester.pumpAndSettle();

    expect(find.text('Try later'), findsOneWidget);
    expect(controller.conversations, hasLength(2));

    server.failNextPage = false;
    await tester.tap(find.byKey(more));
    await tester.pumpAndSettle();
    expect(find.text('Try later'), findsNothing);
    expect(controller.conversations, hasLength(4));
    expect(find.byKey(more), findsNothing);
  });

  test('deleting the last loaded conversation reloads the rest', () async {
    final server = _Server(3);
    final controller = _controller(server);
    await controller.loadConversations();
    expect(controller.conversations, hasLength(2));

    await controller.deleteConversation('c1');
    await controller.deleteConversation('c0');

    expect(controller.conversations.map((c) => c.id), ['c2']);
    expect(controller.activeConversation?.id, 'c2');
    expect(controller.messages.single.id, 'c2-1');
    expect(controller.hasMoreConversations, isFalse);
  });
}
