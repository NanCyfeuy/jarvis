import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/chat/chat_controller.dart';
import 'package:jarvis_mobile/features/chat/chat_screen.dart';

class _ChatServer {
  _ChatServer({Map<String, int> messageCounts = const {}, int filler = 0}) {
    var age = 0;
    for (final entry in messageCounts.entries) {
      _add(entry.key, 'Chat ${entry.key}', entry.value, age++);
    }
    for (var i = 0; i < filler; i++) {
      _add('f$i', 'Filler $i', 0, age++);
    }
  }

  final List<Map<String, dynamic>> conversations = [];
  final Map<String, List<Map<String, dynamic>>> messages = {};
  final List<Uri> gets = [];
  final Map<String, Completer<void>> gates = {};
  bool failOlder = false;

  void _add(String id, String title, int count, int age) {
    final at = DateTime.utc(2026, 12, 20).subtract(Duration(hours: age));
    conversations.add({
      'id': id,
      'user_id': 'u-1',
      'title': title,
      'last_message_at': at.toIso8601String(),
      'created_at': '2026-12-01T00:00:00Z',
      'updated_at': '2026-12-01T00:00:00Z',
    });
    messages[id] = [
      for (var n = 1; n <= count; n++)
        {
          'id': '$id-$n',
          'conversation_id': id,
          'user_id': 'u-1',
          'role': n.isOdd ? 'user' : 'assistant',
          'content': '$id message $n${' and more words' * (n % 7) * 2}',
          'metadata': null,
          'created_at': DateTime.utc(2026, 12, 1)
              .add(Duration(minutes: n))
              .toIso8601String(),
          'updated_at': '2026-12-01T00:00:00Z',
        },
    ];
  }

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
    final path = request.url.path;
    final query = request.url.queryParameters;
    const root = '/api/v1/conversations';
    if (request.method == 'GET') {
      gets.add(request.url);
    }
    if (request.method == 'GET' && path == root) {
      final offset = int.parse(query['offset'] ?? '0');
      final limit = int.parse(query['limit'] ?? '50');
      return _json({
        'items': conversations.skip(offset).take(limit).toList(),
        'total': conversations.length,
      });
    }
    if (request.method == 'DELETE') {
      conversations.removeWhere((c) => path == '$root/${c['id']}');
      return http.StreamedResponse(const Stream.empty(), 204);
    }
    if (request.method == 'GET' && path.startsWith('$root/')) {
      final id = path.substring(root.length + 1);
      final before = query['before'];
      await gates[before == null ? id : '$id:older']?.future;
      if (before != null && failOlder) {
        return _json({
          'error': {'code': 'SERVER_BUSY', 'message': 'Try later', 'details': {}},
        }, 500);
      }
      final all = messages[id]!;
      final end = before == null
          ? all.length
          : all.indexWhere((m) => m['id'] == before);
      final start = max(0, end - int.parse(query['limit'] ?? '100'));
      return _json({
        ...conversations.firstWhere((c) => c['id'] == id),
        'messages': all.sublist(start, end),
        'total_messages': all.length,
        'has_more': start > 0,
      });
    }
    if (request.method == 'POST' && path.endsWith('/messages')) {
      await body.bytesToString();
      return http.StreamedResponse(
        Stream.value(
          utf8.encode(
            'event: message_start\n'
            'data: {"user_message_id":"u-new","assistant_message_id":"a-new","title":"Renamed by server"}\n\n'
            'event: token\ndata: {"delta":"The newest answer."}\n\n'
            'event: done\ndata: {"message_id":"a-new"}\n\n',
          ),
        ),
        200,
        headers: {'content-type': 'text/event-stream'},
      );
    }
    return _json({}, 404);
  }

  Iterable<Uri> get olderRequests =>
      gets.where((u) => u.queryParameters.containsKey('before'));
}

const _older = Key('chat_load_older');

void main() {
  ChatController makeController(_ChatServer server) => ChatController(
    apiClient: JarvisApiClient(
      storage: MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      ),
      httpClient: MockClient.streaming(server.handle),
    ),
  );

  Future<ChatController> open(
    WidgetTester tester,
    _ChatServer server, {
    Size size = const Size(390, 844),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final controller = makeController(server);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: Scaffold(body: ChatScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  Finder message(String id, int n) =>
      find.textContaining(RegExp('^$id message $n( |\$)'));

  Future<void> scrollToOldest(WidgetTester tester) async {
    await tester.dragUntilVisible(
      find.byKey(_older),
      find.byType(ListView),
      const Offset(0, 500),
      maxIteration: 200,
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a long conversation opens at its newest message', (
    tester,
  ) async {
    final server = _ChatServer(messageCounts: {'a': 250});
    final controller = await open(tester, server);
    expect(message('a', 250).hitTestable(), findsOneWidget);
    expect(controller.messages, hasLength(100));
    expect(controller.messages.first.id, 'a-151');
    expect(tester.takeException(), isNull);
  });

  testWidgets('loading earlier messages keeps the reading position', (
    tester,
  ) async {
    final server = _ChatServer(messageCounts: {'a': 250});
    final controller = await open(tester, server);

    await scrollToOldest(tester);
    final before = tester.getTopLeft(message('a', 151)).dy;
    await tester.tap(find.byKey(_older));
    await tester.pumpAndSettle();

    expect(server.olderRequests.single.queryParameters['before'], 'a-151');
    expect(tester.getTopLeft(message('a', 151)).dy, closeTo(before, 1));

    await scrollToOldest(tester);
    await tester.tap(find.byKey(_older));
    await tester.pumpAndSettle();
    expect(server.olderRequests.last.queryParameters['before'], 'a-51');
    expect(
      controller.messages.map((m) => m.id),
      [for (var n = 1; n <= 250; n++) 'a-$n'],
    );

    await tester.dragUntilVisible(
      message('a', 1),
      find.byType(ListView),
      const Offset(0, 500),
      maxIteration: 200,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(_older), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a failed load of earlier messages can be retried', (
    tester,
  ) async {
    final server = _ChatServer(messageCounts: {'a': 130})..failOlder = true;
    final controller = await open(tester, server);
    await scrollToOldest(tester);
    await tester.tap(find.byKey(_older));
    await tester.pumpAndSettle();

    expect(find.textContaining('Try later'), findsOneWidget);
    expect(controller.messages, hasLength(100));

    server.failOlder = false;
    await tester.tap(find.byKey(_older));
    await tester.pumpAndSettle();
    expect(controller.messages, hasLength(130));
    expect(find.textContaining('Try later'), findsNothing);
  });

  testWidgets('tapping twice sends one request for earlier messages', (
    tester,
  ) async {
    final server = _ChatServer(messageCounts: {'a': 250});
    final controller = await open(tester, server);
    await scrollToOldest(tester);
    server.gates['a:older'] = Completer<void>();
    await tester.tap(find.byKey(_older));
    await tester.pump();
    await tester.tap(find.byKey(_older), warnIfMissed: false);
    await tester.pump();
    server.gates['a:older']!.complete();
    await tester.pumpAndSettle();
    expect(server.olderRequests, hasLength(1));
    expect(controller.messages, hasLength(200));
  });

  testWidgets('earlier messages of a conversation left behind are dropped', (
    tester,
  ) async {
    final server = _ChatServer(messageCounts: {'a': 250, 'b': 130});
    final controller = await open(tester, server);
    await scrollToOldest(tester);
    server.gates['a:older'] = Completer<void>();
    await tester.tap(find.byKey(_older));
    await tester.pump();
    await controller.selectConversation('b');
    server.gates['a:older']!.complete();
    await tester.pumpAndSettle();

    expect(controller.messages, hasLength(100));
    expect(controller.messages.every((m) => m.conversationId == 'b'), isTrue);
    expect(message('b', 130).hitTestable(), findsOneWidget);

    await scrollToOldest(tester);
    await tester.tap(find.byKey(_older));
    await tester.pumpAndSettle();
    expect(controller.messages, hasLength(130));
  });

  testWidgets('the conversation selected last wins over a slow reply', (
    tester,
  ) async {
    final server = _ChatServer(messageCounts: {'a': 5, 'b': 5, 'c': 5});
    final controller = await open(tester, server);
    server.gates['b'] = Completer<void>();
    final slow = controller.selectConversation('b');
    await tester.pump();
    await controller.selectConversation('c');
    server.gates['b']!.complete();
    await slow;
    await tester.pumpAndSettle();
    expect(controller.activeConversation?.id, 'c');
    expect(controller.messages.every((m) => m.conversationId == 'c'), isTrue);
    expect(controller.isLoadingMessages, isFalse);
  });

  testWidgets('a short conversation starts at the top of the screen', (
    tester,
  ) async {
    final server = _ChatServer(messageCounts: {'a': 2});
    await open(tester, server);
    expect(find.byKey(_older), findsNothing);
    expect(tester.getTopLeft(message('a', 1)).dy, lessThan(160));
  });

  testWidgets('sending from the old end jumps to the new answer', (
    tester,
  ) async {
    final server = _ChatServer(messageCounts: {'a': 250});
    await open(tester, server);
    await scrollToOldest(tester);
    await tester.enterText(find.byKey(const Key('chat_input_field')), 'Hello');
    await tester.pump();
    await tester.tap(find.byKey(const Key('chat_send_button')));
    await tester.pumpAndSettle();
    expect(find.text('The newest answer.').hitTestable(), findsOneWidget);
  });

  testWidgets('sending renames the conversation and moves it to the front', (
    tester,
  ) async {
    final server = _ChatServer(messageCounts: {'a': 2, 'b': 2});
    final controller = await open(tester, server);
    await controller.selectConversation('b');
    await tester.pumpAndSettle();
    await controller.sendMessage('Hello');
    await tester.pumpAndSettle();
    expect(find.text('Renamed by server'), findsOneWidget);
    expect(controller.conversations.map((c) => c.id), ['b', 'a']);
    expect(controller.conversations.first.title, 'Renamed by server');
  });

  for (final size in const [Size(390, 844), Size(360, 800)]) {
    testWidgets(
      'the conversation list loads the rest on request at ${size.width}',
      (tester) async {
        final server = _ChatServer(messageCounts: {'a': 2}, filler: 59);
        final controller = await open(tester, server, size: size);
        expect(controller.conversations, hasLength(50));

        await tester.tap(find.byKey(const Key('chat_drawer_button')));
        await tester.pumpAndSettle();
        // One touch is not enough to lose a conversation.
        final before = controller.conversations.length;
        await tester.tap(find.byTooltip('Options').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('confirm_delete_cancel')));
        await tester.pumpAndSettle();
        expect(controller.conversations, hasLength(before));

        // A deleted conversation must not make the next page skip one.
        await tester.tap(find.byTooltip('Options').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('confirm_delete_button')));
        await tester.pumpAndSettle();
        expect(controller.conversations, hasLength(before - 1));
        const more = Key('conversations_load_more');
        await tester.dragUntilVisible(
          find.byKey(more),
          find.byType(ListView).last,
          const Offset(0, -300),
          maxIteration: 100,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(more));
        await tester.pumpAndSettle();

        final ids = controller.conversations.map((c) => c.id).toList();
        expect(ids, hasLength(59));
        expect(ids.toSet(), server.conversations.map((c) => c['id']).toSet());
        expect(find.byKey(more), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
