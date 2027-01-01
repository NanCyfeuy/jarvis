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
import 'package:lucide_icons_flutter/lucide_icons.dart';

void main() {
  testWidgets('a question of the assistant is not shown as a failure', (
    tester,
  ) async {
    const reply =
        'event: message_start\n'
        'data: {"conversation_id":"c","user_message_id":"u","assistant_message_id":"a"}\n\n'
        'event: tool_status\n'
        'data: {"tool":"record_transaction","state":"asking","summary":""}\n\n'
        'event: token\n'
        'data: {"delta":"Which wallet?"}\n\n'
        'event: done\n'
        'data: {"message_id":"a"}\n\n';
    final client = MockClient.streaming((request, body) async {
      await body.drain<void>();
      final isSend = request.method == 'POST';
      final isChat = request.url.path.endsWith('/messages');
      return http.StreamedResponse(
        Stream.value(
          utf8.encode(
            isChat
                ? reply
                : jsonEncode(
                    isSend
                        ? {
                            'id': 'c',
                            'user_id': 'me',
                            'title': 'New',
                            'created_at': '2026-12-05T09:00:00Z',
                            'updated_at': '2026-12-05T09:00:00Z',
                          }
                        : {'items': <Object>[], 'total': 0},
                  ),
          ),
        ),
        200,
        headers: {
          'content-type': isChat ? 'text/event-stream' : 'application/json',
        },
      );
    });
    final controller = ChatController(
      apiClient: JarvisApiClient(
        storage: MemoryTokenStorage(
          initialServerUrl: 'http://localhost:8000',
          initialAccessToken: 'a',
          initialRefreshToken: 'r',
        ),
        httpClient: client,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: Scaffold(body: ChatScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('chat_input_field')),
      'Spent 5000',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('chat_send_button')));
    await tester.pumpAndSettle();

    expect(find.byIcon(LucideIcons.circleQuestionMark), findsOneWidget);
    expect(find.byIcon(LucideIcons.circleAlert), findsNothing);
  });
}
