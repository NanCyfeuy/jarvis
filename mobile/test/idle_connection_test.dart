import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/network/api_models.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';

void main() {
  late HttpServer server;
  late JarvisApiClient api;
  late Set<int> clientPorts;

  setUp(() async {
    clientPorts = {};
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      clientPorts.add(request.connectionInfo!.remotePort);
      request.response
        ..headers.contentType = ContentType.json
        ..write('{}')
        ..close();
    });
    api = JarvisApiClient(
      storage: MemoryTokenStorage(
        initialServerUrl: 'http://127.0.0.1:${server.port}',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      ),
    );
  });

  tearDown(() async {
    api.close();
    await server.close(force: true);
  });

  test('a connection idle for 4 seconds is not used again', () async {
    await api.getJson('/api/v1/tasks');
    await api.getJson('/api/v1/tasks');
    expect(clientPorts, hasLength(1));

    await Future<void>.delayed(const Duration(seconds: 4));
    await api.getJson('/api/v1/tasks');
    expect(clientPorts, hasLength(2));
  });

  test('an unreachable server is told in plain words', () async {
    await server.close(force: true);
    await expectLater(
      api.getJson('/api/v1/tasks'),
      throwsA(
        isA<ApiException>()
            .having((e) => e.code, 'code', 'NETWORK_ERROR')
            .having(
              (e) => e.message,
              'message',
              'No connection to the server. Check your network and try again.',
            ),
      ),
    );
  });
}
