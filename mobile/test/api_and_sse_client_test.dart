import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/api_models.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/network/sse_parser.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';

void main() {
  group('normalizeServerUrl', () {
    test('trims whitespace and trailing slashes for valid http/https URLs', () {
      expect(
        normalizeServerUrl('  https://jarvis.home.lan:8000///  '),
        'https://jarvis.home.lan:8000',
      );
      expect(
        normalizeServerUrl('http://192.168.1.50:8000/'),
        'http://192.168.1.50:8000',
      );
    });

    test('rejects invalid or non-http URLs with ApiException', () {
      expect(
        () => normalizeServerUrl(''),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'INVALID_URL')),
      );
      expect(
        () => normalizeServerUrl('ftp://jarvis.local'),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'INVALID_URL')),
      );
      expect(
        () => normalizeServerUrl('jarvis.local:8000'),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'INVALID_URL')),
      );
    });
  });

  group('JarvisApiClient REST & Auth', () {
    test('checkHealth and getAuthStatus parse backend contracts', () async {
      final storage = MemoryTokenStorage();
      final mockClient = MockClient((request) async {
        if (request.url.toString() == 'https://jarvis.home.lan:8000/health') {
          return http.Response(
            jsonEncode({'status': 'ok', 'version': '0.1.0', 'db': 'sqlite'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.toString() == 'https://jarvis.home.lan:8000/api/v1/auth/status') {
          return http.Response(
            jsonEncode({'needs_setup': true, 'allow_signup': false}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('Not Found', 404);
      });

      final api = JarvisApiClient(storage: storage, httpClient: mockClient);

      final health = await api.checkHealth('https://jarvis.home.lan:8000/');
      expect(health.isOk, isTrue);
      expect(health.version, '0.1.0');
      expect(health.db, 'sqlite');

      final status = await api.getAuthStatus('https://jarvis.home.lan:8000');
      expect(status.needsSetup, isTrue);
      expect(status.allowSignup, isFalse);
    });

    test('setupOwner persists server URL and JWT tokens', () async {
      final storage = MemoryTokenStorage();
      final mockClient = MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/api/v1/auth/setup');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['username'], 'alex');
        expect(body['email'], 'alex@home.lan');
        expect(body['password'], 'strong-pass-123');

        return http.Response(
          jsonEncode({
            'access_token': 'acc-setup',
            'refresh_token': 'ref-setup',
            'token_type': 'bearer',
            'user': {
              'id': 'u-1',
              'email': 'alex@home.lan',
              'username': 'alex',
              'role': 'owner',
              'is_active': true,
              'created_at': '2026-12-05T00:00:00Z',
            },
          }),
          201,
          headers: {'content-type': 'application/json'},
        );
      });

      final api = JarvisApiClient(storage: storage, httpClient: mockClient);
      final pair = await api.setupOwner(
        serverUrl: 'https://jarvis.home.lan:8000/',
        username: 'alex',
        email: 'alex@home.lan',
        password: 'strong-pass-123',
      );

      expect(pair.accessToken, 'acc-setup');
      expect(pair.user?.username, 'alex');
      expect(await storage.readServerUrl(), 'https://jarvis.home.lan:8000');
      expect(await storage.readAccessToken(), 'acc-setup');
      expect(await storage.readRefreshToken(), 'ref-setup');
    });

    test('automatically rotates refresh token on 401 and retries request once', () async {
      final storage = MemoryTokenStorage(
        initialServerUrl: 'https://jarvis.home.lan:8000',
        initialAccessToken: 'expired-access',
        initialRefreshToken: 'refresh-v1',
      );
      var meCalls = 0;
      var refreshCalls = 0;

      final mockClient = MockClient((request) async {
        if (request.url.path == '/api/v1/auth/me') {
          meCalls++;
          final auth = request.headers['authorization'] ?? request.headers['Authorization'];
          if (auth == 'Bearer expired-access') {
            return http.Response(
              jsonEncode({
                'error': {
                  'code': 'INVALID_TOKEN',
                  'message': 'Access token expired',
                  'details': {},
                },
              }),
              401,
              headers: {'content-type': 'application/json'},
            );
          }
          expect(auth, 'Bearer fresh-access');
          return http.Response(
            jsonEncode({
              'id': 'u-1',
              'email': 'alex@home.lan',
              'username': 'alex',
              'role': 'owner',
              'is_active': true,
              'created_at': '2026-12-05T00:00:00Z',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (request.url.path == '/api/v1/auth/refresh') {
          refreshCalls++;
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['refresh_token'], 'refresh-v1');
          return http.Response(
            jsonEncode({
              'access_token': 'fresh-access',
              'refresh_token': 'refresh-v2',
              'token_type': 'bearer',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        return http.Response('Not Found', 404);
      });

      final api = JarvisApiClient(storage: storage, httpClient: mockClient);
      final user = await api.getMe();

      expect(user.username, 'alex');
      expect(meCalls, 2);
      expect(refreshCalls, 1);
      expect(await storage.readAccessToken(), 'fresh-access');
      expect(await storage.readRefreshToken(), 'refresh-v2');
    });

    test('clears tokens and triggers onSessionExpired when refresh fails', () async {
      final storage = MemoryTokenStorage(
        initialServerUrl: 'https://jarvis.home.lan:8000',
        initialAccessToken: 'expired-access',
        initialRefreshToken: 'revoked-refresh',
      );
      var expiredTriggered = false;

      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'error': {
              'code': 'UNAUTHORIZED',
              'message': 'Token revoked',
              'details': {},
            },
          }),
          401,
          headers: {'content-type': 'application/json'},
        );
      });

      final api = JarvisApiClient(
        storage: storage,
        httpClient: mockClient,
        onSessionExpired: () => expiredTriggered = true,
      );

      await expectLater(
        api.getMe(),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'statusCode', 401)),
      );

      expect(expiredTriggered, isTrue);
      expect(await storage.readAccessToken(), isNull);
      expect(await storage.readRefreshToken(), isNull);
      expect(await storage.readServerUrl(), 'https://jarvis.home.lan:8000');
    });

    test('logout sends refresh token and always clears stored tokens', () async {
      final storage = MemoryTokenStorage(
        initialServerUrl: 'https://jarvis.home.lan:8000',
        initialAccessToken: 'acc-1',
        initialRefreshToken: 'ref-1',
      );
      var logoutCalled = false;

      final mockClient = MockClient((request) async {
        if (request.url.path == '/api/v1/auth/logout') {
          logoutCalled = true;
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['refresh_token'], 'ref-1');
          return http.Response(jsonEncode({'status': 'logged_out'}), 200);
        }
        return http.Response('Not Found', 404);
      });

      final api = JarvisApiClient(storage: storage, httpClient: mockClient);
      await api.logout();

      expect(logoutCalled, isTrue);
      expect(await storage.readAccessToken(), isNull);
      expect(await storage.readRefreshToken(), isNull);
    });
  });

  group('SSE parser & streamChatMessage', () {
    test('parseSseStream handles split byte chunks across all Phase 1 events', () async {
      const payload =
          ': keep-alive\n\n'
          'event: message_start\n'
          'data: {"conversation_id":"c1","user_message_id":"m1","assistant_message_id":"m2"}\n\n'
          'event: tool_status\n'
          'data: {"tool":"create_task","state":"running","summary":"Executing create_task..."}\n\n'
          'event: action_executed\n'
          'data: {"proposal_id":"p1","action_type":"create_task","summary":"Created task","can_undo":true}\n\n'
          'event: action_proposal\n'
          'data: {"proposal_id":"p2","action_type":"delete_task","risk_level":3,"summary":"Delete old task","payload":{"task_id":"t9"}}\n\n'
          'event: token\n'
          'data: {"delta":"Halo "}\n\n'
          'event: token\n'
          'data: {"delta":"dunia!"}\n\n'
          'event: done\n'
          'data: {"message_id":"m2","usage":{"model":"gemini-flash","prompt_tokens":10,"completion_tokens":5}}\n\n';

      final bytes = utf8.encode(payload);
      // Split into tiny 7-byte chunks to force arbitrary frame and line splits.
      final chunks = <List<int>>[];
      for (var i = 0; i < bytes.length; i += 7) {
        chunks.add(bytes.sublist(i, i + 7 > bytes.length ? bytes.length : i + 7));
      }

      final events = await parseSseStream(Stream.fromIterable(chunks)).toList();

      expect(events.map((e) => e.event).toList(), [
        'message_start',
        'tool_status',
        'action_executed',
        'action_proposal',
        'token',
        'token',
        'done',
      ]);
      expect(events[0].data['conversation_id'], 'c1');
      expect(events[2].data['can_undo'], isTrue);
      expect(events[3].data['risk_level'], 3);
      expect('${events[4].data['delta']}${events[5].data['delta']}', 'Halo dunia!');
      expect(events[6].data['usage']['model'], 'gemini-flash');
    });

    test('streamChatMessage yields SSE events and surfaces LLM_NOT_CONFIGURED on HTTP 400', () async {
      final storage = MemoryTokenStorage(
        initialServerUrl: 'https://jarvis.home.lan:8000',
        initialAccessToken: 'acc-live',
        initialRefreshToken: 'ref-live',
      );

      final streamingClient = MockClient.streaming((request, bodyStream) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/api/v1/conversations/conv-1/messages');
        final reqBody = await bodyStream.bytesToString();
        final parsed = jsonDecode(reqBody) as Map<String, dynamic>;

        if (parsed['content'] == 'trigger-400') {
          final errBytes = utf8.encode(
            jsonEncode({
              'error': {
                'code': 'LLM_NOT_CONFIGURED',
                'message': 'No smart LLM provider configured',
                'details': {'slot': 'smart'},
              },
            }),
          );
          return http.StreamedResponse(
            Stream.value(errBytes),
            400,
            headers: {'content-type': 'application/json'},
          );
        }

        const sseBody =
            'event: token\n'
            'data: {"delta":"Ready"}\n\n'
            'event: done\n'
            'data: {"message_id":"m9","usage":{"model":"test","prompt_tokens":1,"completion_tokens":1}}\n\n';
        return http.StreamedResponse(
          Stream.value(utf8.encode(sseBody)),
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      });

      final api = JarvisApiClient(storage: storage, httpClient: streamingClient);

      final events = await api.streamChatMessage('conv-1', 'hello').toList();
      expect(events.length, 2);
      expect(events[0].event, 'token');
      expect(events[0].data['delta'], 'Ready');
      expect(events[1].event, 'done');

      await expectLater(
        api.streamChatMessage('conv-1', 'trigger-400').toList(),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'statusCode', 400)
              .having((e) => e.code, 'code', 'LLM_NOT_CONFIGURED'),
        ),
      );
    });
  });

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
}
