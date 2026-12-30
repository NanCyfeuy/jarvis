import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/assistant_name.dart';
import 'package:jarvis_mobile/core/background/proactive_sync_service.dart';
import 'package:jarvis_mobile/core/network/api_models.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/on_device/on_device_server.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/auth/auth_gate_screen.dart';
import 'package:jarvis_mobile/features/profile/account_card.dart';
import 'package:jarvis_mobile/main.dart';

class _FakeServer implements OnDeviceServer {
  _FakeServer({this.isSupported = true});

  @override
  final bool isSupported;
  OnDeviceStartException? failure;
  int starts = 0;
  int restarts = 0;

  @override
  Future<OnDeviceAddress> start() async {
    starts++;
    if (failure case final failure?) {
      throw failure;
    }
    return const OnDeviceAddress(url: 'http://127.0.0.1:4000', appKey: 'k1');
  }

  @override
  Future<void> restartApp() async => restarts++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeServer server;
  late MemoryTokenStorage storage;
  late InMemoryBackgroundSyncScheduler background;
  late List<http.Request> requests;
  late bool needsSetup;
  late String owner;
  late bool tokensAccepted;

  http.Response json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  AuthController build({String preset = ''}) {
    late final AuthController auth;
    final client = MockClient((request) async {
      requests.add(request);
      final onDevice = request.url.host == '127.0.0.1';
      if (onDevice && request.headers['X-Jarvis-App-Key'] != 'k1') {
        return json({
          'error': {'code': 'APP_KEY_REQUIRED', 'message': 'no'},
        }, 403);
      }
      switch (request.url.path) {
        case '/health':
          return json({'status': 'ok', 'version': '0.7.0', 'db': 'sqlite'});
        case '/api/v1/auth/status':
          return json({'needs_setup': needsSetup, 'allow_signup': false});
        case '/api/v1/auth/on-device':
          owner = jsonDecode(request.body)['username'] as String? ?? owner;
          needsSetup = false;
          tokensAccepted = true;
          return json({
            'access_token': 'a',
            'refresh_token': 'r',
            'user': {
              'id': 'u1',
              'email': 'owner@jarvis.local',
              'username': owner,
              'role': 'owner',
              'is_active': true,
              'created_at': '2026-12-05T00:00:00Z',
            },
          });
        case '/api/v1/preferences':
          return json({'timezone': 'Asia/Makassar'});
        case '/api/v1/tasks':
          return tokensAccepted
              ? json({'items': <Object>[]})
              : json({'error': {'code': 'UNAUTHORIZED', 'message': 'x'}}, 401);
      }
      return http.Response('{}', 401);
    });
    auth = AuthController(
      apiClient: JarvisApiClient(
        storage: storage,
        httpClient: client,
        onSessionExpired: () => auth.handleSessionExpired(),
      ),
      storage: storage,
      backgroundSyncScheduler: background,
      defaultServerUrl: preset,
      deviceTimeZone: () async => 'Asia/Makassar',
      onDeviceServer: server,
    );
    addTearDown(auth.dispose);
    return auth;
  }

  int calls(String path) => requests.where((r) => r.url.path == path).length;

  setUp(() {
    server = _FakeServer();
    storage = MemoryTokenStorage();
    background = InMemoryBackgroundSyncScheduler();
    requests = [];
    needsSetup = true;
    owner = 'Owner';
    tokensAccepted = true;
  });

  test('the first start creates the owner and is remembered', () async {
    final auth = build();
    await auth.bootstrap();
    expect(auth.needsServerChoice, isTrue);
    expect(server.starts, 0);

    await auth.useOnDevice(username: 'Ayu');
    expect(auth.phase, AuthPhase.authenticated);
    expect(auth.currentUser!.username, 'Ayu');
    expect(calls('/api/v1/preferences'), 1);
    expect(background.isOnDevice, isTrue);

    final later = build();
    await later.bootstrap();
    expect(later.phase, AuthPhase.authenticated);
    expect(later.isOnDevice, isTrue);
    expect(later.currentUser!.username, 'Ayu');
    // The user may have picked another time zone since.
    expect(calls('/api/v1/preferences'), 1);
  });

  testWidgets('the first page asks for the name of the assistant', (
    tester,
  ) async {
    addTearDown(() => chosenAssistantName.value = kAppName);
    final auth = build();
    await tester.pumpWidget(JarvisApp(authController: auth));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('on_device_assistant_field')),
      ' Mbak  Sri ',
    );
    await tester.ensureVisible(find.byKey(const Key('on_device_start_button')));
    await tester.tap(find.byKey(const Key('on_device_start_button')));
    await tester.pumpAndSettle();
    expect(auth.phase, AuthPhase.authenticated);
    expect(
      [
        for (final request in requests)
          if (request.method == 'PATCH') jsonDecode(request.body),
      ],
      [
        {'timezone': 'Asia/Makassar'},
        {'assistant_name': 'Mbak Sri'},
      ],
    );
  });

  test('an update keeps the server a user already had', () async {
    storage = MemoryTokenStorage(initialServerUrl: 'http://jarvis.test');
    final auth = build();
    await auth.bootstrap();
    expect(auth.needsServerChoice, isFalse);
    expect(auth.isOnDevice, isFalse);
    expect(server.starts, 0);
  });

  test('a phone that cannot run it, or a preset server, gets no choice', () async {
    final preset = build(preset: 'http://jarvis.test');
    await preset.bootstrap();
    expect(preset.needsServerChoice, isFalse);
    server = _FakeServer(isSupported: false);
    final old = build();
    await old.bootstrap();
    expect(old.needsServerChoice, isFalse);
  });

  test('another server never sees the app key', () async {
    final auth = build();
    await auth.bootstrap();
    await auth.useOnDevice();
    await auth.useRemoteServer();
    expect(auth.phase, AuthPhase.unauthenticated);
    expect(await storage.readRefreshToken(), isNull);
    requests.clear();
    await auth.checkServer('http://jarvis.test');
    expect(requests, isNotEmpty);
    for (final request in requests) {
      expect(request.headers, isNot(contains('X-Jarvis-App-Key')));
    }
    final later = build();
    await later.bootstrap();
    expect(later.isOnDevice, isFalse);
  });

  test('an ended session signs in again without asking', () async {
    final auth = build();
    await auth.bootstrap();
    await auth.useOnDevice();
    tokensAccepted = false;
    await expectLater(
      auth.apiClient.getJson('/api/v1/tasks'),
      throwsA(isA<ApiException>()),
    );
    await pumpEventQueue();
    expect(auth.phase, AuthPhase.authenticated);
    expect(auth.authError, isNull);
    await auth.apiClient.getJson('/api/v1/tasks');
  });

  testWidgets('the first screen offers this phone or a server', (tester) async {
    final auth = build();
    await auth.bootstrap();
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        home: AuthGateScreen(controller: auth),
      ),
    );
    final remote = find.byKey(const Key('choose_remote_server_button'));
    await tester.ensureVisible(remote);
    await tester.pumpAndSettle();
    await tester.tap(remote);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('auth_server_url_field')), findsOneWidget);

    final back = find.byKey(const Key('auth_use_phone_instead_button'));
    await tester.ensureVisible(back);
    await tester.tap(back);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('on_device_name_field')),
      '  Ayu ',
    );
    await tester.tap(find.byKey(const Key('on_device_start_button')));
    await tester.pumpAndSettle();
    expect(auth.phase, AuthPhase.authenticated);
    expect(auth.currentUser!.username, 'Ayu');
  });

  testWidgets('a failed start says why and offers a restart', (tester) async {
    storage = MemoryTokenStorage(initialServerMode: ServerMode.onDevice);
    server.failure = const OnDeviceStartException(
      'The phone is almost full.',
      details: 'on_device.py:1 run',
    );
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await tester.pumpWidget(JarvisApp(authController: build()));
    await tester.pumpAndSettle();
    expect(find.text('JARVIS did not start'), findsOneWidget);
    expect(find.text('The phone is almost full.'), findsOneWidget);
    expect(find.byKey(const Key('bootstrap_sign_out_button')), findsNothing);

    await tester.tap(find.byKey(const Key('bootstrap_copy_details_button')));
    await tester.pumpAndSettle();
    expect(copied, contains('on_device.py:1 run'));
    await tester.tap(find.byKey(const Key('bootstrap_retry_button')));
    expect(server.restarts, 1);
  });

  testWidgets('the owner can change the name but has no password', (
    tester,
  ) async {
    final auth = build();
    await auth.bootstrap();
    await auth.useOnDevice(username: 'Ayu');
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: auth,
            builder: (_, _) => AccountCard(authController: auth),
          ),
        ),
      ),
    );
    expect(find.text('owner@jarvis.local'), findsNothing);
    expect(find.byKey(const Key('profile_password_change')), findsNothing);

    await tester.tap(find.byKey(const Key('profile_account_edit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('account_password_field')), findsNothing);
    expect(find.byKey(const Key('password_visibility')), findsNothing);
    await tester.enterText(
      find.byKey(const Key('account_username_field')),
      'Budi',
    );
    await tester.tap(find.byKey(const Key('account_save')));
    await tester.pumpAndSettle();
    expect(find.text('Budi'), findsOneWidget);
  });
}
