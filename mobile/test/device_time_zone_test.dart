import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/device/device_time_zone.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/finance/finance_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<Object?> preferences;
  late int preferencesStatus;

  http.Response json(Object body, int status) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  Future<AuthController> connect({
    required bool needsSetup,
    required Future<String?> Function() zone,
  }) async {
    final client = MockClient((request) async {
      switch (request.url.path) {
        case '/health':
          return json({'status': 'ok', 'version': '0.6.0', 'db': 'sqlite'}, 200);
        case '/api/v1/auth/status':
          return json({'needs_setup': needsSetup, 'allow_signup': true}, 200);
        case '/api/v1/auth/setup':
        case '/api/v1/auth/register':
        case '/api/v1/auth/login':
          return json({
            'access_token': 'a',
            'refresh_token': 'r',
            'token_type': 'bearer',
            'user': {
              'id': 'u1',
              'email': 'alex@home.lan',
              'username': 'alex',
              'role': 'owner',
              'is_active': true,
              'created_at': '2026-12-05T00:00:00Z',
            },
          }, 200);
        case '/api/v1/preferences':
          preferences.add(jsonDecode(request.body));
          return json({'timezone': 'Asia/Makassar'}, preferencesStatus);
      }
      return http.Response('Not Found', 404);
    });
    final storage = MemoryTokenStorage();
    final auth = AuthController(
      apiClient: JarvisApiClient(storage: storage, httpClient: client),
      storage: storage,
      deviceTimeZone: zone,
    );
    addTearDown(auth.dispose);
    await auth.checkServer('http://jarvis.test');
    return auth;
  }

  Future<bool> setup(AuthController auth) => auth.submitSetup(
    username: 'alex',
    email: 'alex@home.lan',
    password: 'password-1',
  );

  setUp(() {
    preferences = [];
    preferencesStatus = 200;
  });

  test('a new owner gets the time zone of the phone', () async {
    final auth = await connect(
      needsSetup: true,
      zone: () async => 'Asia/Makassar',
    );
    expect(await setup(auth), isTrue);
    expect(preferences, [
      {'timezone': 'Asia/Makassar'},
    ]);
    expect(auth.phase, AuthPhase.authenticated);
  });

  test('a newly registered user gets the time zone of the phone', () async {
    final auth = await connect(
      needsSetup: false,
      zone: () async => 'Asia/Makassar',
    );
    final ok = await auth.submitRegister(
      username: 'alex',
      email: 'alex@home.lan',
      password: 'password-1',
    );
    expect(ok, isTrue);
    expect(preferences, [
      {'timezone': 'Asia/Makassar'},
    ]);
  });

  test('signing in leaves the chosen time zone alone', () async {
    final auth = await connect(
      needsSetup: false,
      zone: () async => 'Asia/Makassar',
    );
    expect(
      await auth.submitLogin(identifier: 'alex', password: 'password-1'),
      isTrue,
    );
    expect(preferences, isEmpty);
  });

  test('the account is created when the time zone cannot be set', () async {
    preferencesStatus = 500;
    final refused = await connect(
      needsSetup: true,
      zone: () async => 'Asia/Makassar',
    );
    expect(await setup(refused), isTrue);
    expect(refused.authError, isNull);

    final unknown = await connect(needsSetup: true, zone: () async => null);
    expect(await setup(unknown), isTrue);
    expect(preferences, hasLength(1));
  });

  testWidgets('a phone that never answers does not hold up the account', (
    tester,
  ) async {
    final auth = await connect(
      needsSetup: true,
      zone: () => Completer<String?>().future,
    );
    bool? done;
    unawaited(setup(auth).then((ok) => done = ok));
    await tester.pump(const Duration(seconds: 4));
    expect(done, isNull);
    await tester.pump(const Duration(seconds: 2));
    expect(done, isTrue);
    expect(preferences, isEmpty);
  });

  test('the platform is asked for the time zone', () async {
    const channel = MethodChannel('jarvis/device');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    expect(await readDeviceTimeZone(), isNull);
    messenger.setMockMethodCallHandler(channel, (call) async {
      return call.method == 'timeZone' ? 'Asia/Makassar' : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    expect(await readDeviceTimeZone(), 'Asia/Makassar');
  });

  test('built-in categories of the server have their own icons', () {
    const names = [
      'restaurant',
      'directions_car',
      'receipt_long',
      'shopping_bag',
      'medical_services',
      'movie',
      'payments',
    ];
    final icons = names.map(categoryIconData).toSet();
    expect(icons, hasLength(names.length));
    expect(icons, isNot(contains(Icons.category_outlined)));
  });
}
