import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/network/session_lock.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';

/// Refresh tokens work once, as on the server.
class _Server {
  var _session = 0;
  int refreshes = 0;
  bool isRevoked = false;

  Future<http.Response> handle(http.Request request) async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    http.Response json(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );
    const refused = {
      'error': {'code': 'UNAUTHORIZED', 'message': 'no'},
    };
    if (request.url.path.endsWith('/auth/refresh')) {
      final token = (jsonDecode(request.body) as Map)['refresh_token'];
      if (isRevoked || token != 'r$_session') {
        return json(refused, 401);
      }
      _session++;
      refreshes++;
      return json({
        'access_token': 'a$_session',
        'refresh_token': 'r$_session',
        'token_type': 'bearer',
        'expires_in': 900,
      });
    }
    return request.headers['Authorization'] == 'Bearer a$_session' &&
            _session > 0
        ? json({'items': <Object>[]})
        : json(refused, 401);
  }
}

/// Takes the lock in another isolate, as another part of the app does.
Future<void> _holdElsewhere((SendPort, int) message) async {
  final (tell, milliseconds) = message;
  await withSessionLock(() async {
    tell.send('has');
    await Future<void>.delayed(Duration(milliseconds: milliseconds));
    tell.send('done');
  });
}

Future<void> _dieWithLock(SendPort tell) async {
  await withSessionLock(() async {
    tell.send('has');
    Isolate.exit();
  });
}

void main() {
  test('the app and the panel renew one session without losing it', () async {
    final server = _Server();
    final storage = MemoryTokenStorage(
      initialServerUrl: 'http://localhost:8000',
      initialAccessToken: 'a0',
      initialRefreshToken: 'r0',
    );
    var expired = 0;
    JarvisApiClient client() => JarvisApiClient(
      storage: storage,
      httpClient: MockClient(server.handle),
      onSessionExpired: () => expired++,
    );
    final app = client();
    final panel = client();

    await Future.wait([
      for (var i = 0; i < 4; i++) ...[
        app.getJson('/api/v1/tasks'),
        panel.getJson('/api/v1/notes'),
      ],
    ]);
    expect(server.refreshes, 1);
    expect(expired, 0);
    expect(await storage.readRefreshToken(), 'r1');

    // A session that is over ends for both.
    server.isRevoked = true;
    server._session = 9;
    await Future.wait([
      for (final one in [app, panel])
        expectLater(one.getJson('/api/v1/tasks'), throwsA(anything)),
    ]);
    expect(await storage.readRefreshToken(), isNull);
    expect(expired, 2);
  });

  test('only one isolate has the lock', () async {
    final port = ReceivePort();
    final messages = StreamIterator(port);
    await Isolate.spawn(_holdElsewhere, (port.sendPort, 300));
    await messages.moveNext();
    expect(messages.current, 'has');
    var isDone = false;
    final done = messages.moveNext().then((_) => isDone = true);
    await withSessionLock(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(isDone, isTrue);
    });
    await done;
    port.close();
  });

  test('many wait their turn, and an error gives the lock back', () async {
    var inside = 0;
    final order = <int>[];
    await Future.wait([
      for (var i = 0; i < 20; i++)
        withSessionLock(() async {
          expect(++inside, 1);
          await Future<void>.delayed(const Duration(milliseconds: 1));
          inside--;
          order.add(i);
        }),
    ]);
    expect(order, hasLength(20));
    await expectLater(
      withSessionLock(() async => throw StateError('x')),
      throwsStateError,
    );
    expect(IsolateNameServer.lookupPortByName('jarvis_session'), isNull);
  });

  test('a holder that ended without a word is passed over', () async {
    final port = ReceivePort();
    await Isolate.spawn(_dieWithLock, port.sendPort);
    await port.first;
    final watch = Stopwatch()..start();
    expect(await withSessionLock(() async => 1), 1);
    expect(watch.elapsed, lessThan(const Duration(seconds: 8)));
  });
}
