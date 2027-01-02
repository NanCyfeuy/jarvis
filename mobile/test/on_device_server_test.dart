import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/on_device/on_device_server.dart';
import 'package:jarvis_mobile/core/on_device/on_device_server_io.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';

void main() {
  late Directory directory;
  late MemoryTokenStorage storage;
  late List<Map<String, String>> launches;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('jarvis_on_device');
    storage = MemoryTokenStorage();
    launches = [];
  });
  tearDown(() => directory.delete(recursive: true));

  void write(String name, Map<String, Object?> content) => File(
    '${directory.path}/$name.json',
  ).writeAsStringSync(jsonEncode(content));

  PythonOnDeviceServer server({
    String startId = '7-100',
    void Function(Map<String, String> environment)? onLaunch,
    Duration timeout = const Duration(seconds: 5),
    int silentRounds = 100,
    http.Client? client,
  }) => PythonOnDeviceServer(
    storage: storage,
    dataDirectory: () async => directory,
    startId: () => startId,
    timeout: timeout,
    silentRounds: silentRounds,
    httpClient: client ?? MockClient((_) async => http.Response('{}', 200)),
    launch: (environment) async {
      launches.add(environment);
      onLaunch?.call(environment);
    },
  );

  Map<String, Object?> address(String startId, {int port = 4000}) => {
    'start_id': startId,
    'port': port,
    'app_key': 'key-$port',
  };

  test('starts the server and reads its address', () async {
    final found = await server(
      onLaunch: (env) => write('server', address(env['JARVIS_START_ID']!)),
    ).start();
    expect(found.url, 'http://127.0.0.1:4000');
    expect(found.appKey, 'key-4000');
    expect(launches.single['JARVIS_DATA_DIR'], directory.path);
    // The backend takes 32 bytes in URL-safe Base64 as an encryption key.
    expect(
      base64Url.decode(launches.single['JARVIS_ENCRYPTION_KEY']!),
      hasLength(32),
    );
    expect(
      launches.single['JARVIS_JWT_SECRET'],
      isNot(launches.single['JARVIS_ENCRYPTION_KEY']),
    );
  });

  test('two screens in one process share one server', () async {
    void launch(Map<String, String> env) => Future<void>.delayed(
      const Duration(milliseconds: 200),
      () => write('server', address('7-100')),
    );
    final found = await Future.wait([
      server(onLaunch: launch).start(),
      server(onLaunch: launch).start(),
    ]);
    expect(launches, hasLength(1));
    expect(found.map((a) => a.url).toSet(), hasLength(1));

    await server(onLaunch: launch).start();
    expect(launches, hasLength(1));
  });

  test('a launch whose caller was ended is taken over by one', () async {
    File('${directory.path}/start-7-100-0').writeAsStringSync('3');
    PythonOnDeviceServer waiting() => server(
      silentRounds: 3,
      onLaunch: (_) => write('server', address('7-100')),
    );
    final found = await Future.wait([waiting().start(), waiting().start()]);
    expect(launches, hasLength(1));
    expect(found.map((a) => a.url).toSet(), hasLength(1));
  });

  test('a launch that is done or still at it is not repeated', () async {
    final claim = File('${directory.path}/start-7-100-0')
      ..writeAsStringSync('launched');
    final waiting = server(
      silentRounds: 3,
      timeout: const Duration(milliseconds: 600),
    );
    await expectLater(waiting.start(), throwsA(isA<OnDeviceStartException>()));

    var beats = 0;
    final pulse = Timer.periodic(
      const Duration(milliseconds: 20),
      (_) => claim.writeAsStringSync('${++beats}'),
    );
    await expectLater(
      server(
        silentRounds: 10,
        timeout: const Duration(milliseconds: 900),
      ).start(),
      throwsA(isA<OnDeviceStartException>()),
    );
    pulse.cancel();
    expect(launches, isEmpty);
  });

  test('a new process ignores the files of the last one', () async {
    write('server', address('7-99', port: 3999));
    write('server-error', {'start_id': '7-99', 'type': 'X', 'message': 'old'});
    File('${directory.path}/start-7-99-0').createSync();
    final found = await server(
      onLaunch: (_) => write('server', address('7-100')),
    ).start();
    expect(found.url, endsWith(':4000'));
    expect(File('${directory.path}/start-7-99-0').existsSync(), isFalse);
  });

  test('keys stay the same between starts and after signing out', () async {
    for (final id in ['7-100', '8-100']) {
      await server(
        startId: id,
        onLaunch: (_) => write('server', address(id)),
      ).start();
      await storage.clearAll();
    }
    expect(
      launches.map((env) => env['JARVIS_ENCRYPTION_KEY']).toSet(),
      hasLength(1),
    );
  });

  test('waits until the server answers', () async {
    var asked = 0;
    await server(
      onLaunch: (_) => write('server', address('7-100')),
      client: MockClient(
        (_) async => ++asked < 3
            ? throw const SocketException('refused')
            : http.Response('{}', 200),
      ),
    ).start();
    expect(asked, 3);
  });

  test('passes the reason of a failed start on', () async {
    final failing = server(
      onLaunch: (_) => write('server-error', {
        'start_id': '7-100',
        'type': 'StartError',
        'message': 'The phone is almost full.',
        'trace': ['on_device.py:1 run'],
      }),
    );
    await expectLater(
      failing.start(),
      throwsA(
        isA<OnDeviceStartException>()
            .having((e) => e.message, 'message', 'The phone is almost full.')
            .having((e) => e.details, 'details', contains('on_device.py:1')),
      ),
    );
  });

  test('gives up after the time limit', () async {
    await expectLater(
      server(timeout: const Duration(milliseconds: 200)).start(),
      throwsA(isA<OnDeviceStartException>()),
    );
  });
}
