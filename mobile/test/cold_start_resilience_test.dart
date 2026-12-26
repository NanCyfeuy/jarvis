import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/auth/auth_gate_screen.dart';
import 'package:jarvis_mobile/main.dart';

void main() {
  Future<void> setViewport(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  test(
    'JarvisApiClient defaults startupTimeout to 65s while respecting explicit startupTimeout for cold starts',
    () async {
      final storage = MemoryTokenStorage();
      final defaultApi = JarvisApiClient(storage: storage);
      expect(defaultApi.startupTimeout, const Duration(seconds: 65));
      defaultApi.close();

      final slowWakeClient = MockClient((request) async {
        await Future<void>.delayed(const Duration(milliseconds: 80));
        return http.Response(
          jsonEncode({'status': 'ok', 'version': '0.1.0', 'db': 'postgresql'}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final coldStartApi = JarvisApiClient(
        storage: storage,
        httpClient: slowWakeClient,
        requestTimeout: const Duration(milliseconds: 30),
        startupTimeout: const Duration(milliseconds: 300),
      );
      final health = await coldStartApi.checkHealth(
        'https://jarvis-personal.onrender.com',
      );
      expect(health.isOk, isTrue);
    },
  );

  testWidgets(
    'AuthController.bootstrap preserves tokens on transient timeout and recovers on Retry without logging out',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'https://jarvis-personal.onrender.com',
        initialAccessToken: 'tok-valid',
        initialRefreshToken: 'ref-valid',
      );
      var meAttempts = 0;

      final client = MockClient((request) async {
        if (request.url.path == '/api/v1/auth/me') {
          meAttempts++;
          if (meAttempts == 1) {
            await Future<void>.delayed(const Duration(milliseconds: 120));
          }
          return http.Response(
            jsonEncode({
              'id': 'u-1',
              'email': 'owner@example.com',
              'username': 'owner',
              'role': 'owner',
              'is_active': true,
              'created_at': '2026-12-07T08:00:00Z',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/dashboard/summary') {
          return http.Response(
            jsonEncode({
              'today_tasks': <dynamic>[],
              'overdue_count': 0,
              'upcoming_reminders': <dynamic>[],
              'pending_approvals_count': 0,
              'active_memories_count': 0,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode({'items': <dynamic>[], 'total': 0}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final api = JarvisApiClient(
        storage: storage,
        httpClient: client,
        requestTimeout: const Duration(milliseconds: 40),
        startupTimeout: const Duration(milliseconds: 40),
      );
      final auth = AuthController(
        apiClient: api,
        storage: storage,
        defaultServerUrl: 'https://jarvis-personal.onrender.com',
      );

      await tester.pumpWidget(JarvisApp(authController: auth));
      await tester.pumpAndSettle(const Duration(milliseconds: 200));

      // Still in checking phase with Retry button, NOT kicked to AuthGateScreen
      expect(auth.phase, AuthPhase.checking);
      expect(auth.bootstrapError, isNotNull);
      expect(await storage.readAccessToken(), 'tok-valid');
      expect(find.byKey(const Key('bootstrap_retry_button')), findsOneWidget);
      expect(find.byKey(const Key('bootstrap_sign_out_button')), findsOneWidget);
      expect(find.byKey(const Key('auth_identifier_field')), findsNothing);

      // Tap Retry -> second attempt responds immediately -> enters JarvisShell
      await tester.tap(find.byKey(const Key('bootstrap_retry_button')));
      await tester.pumpAndSettle();

      expect(auth.phase, AuthPhase.authenticated);
      expect(auth.bootstrapError, isNull);
      expect(find.byKey(const Key('nav_today')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AuthGateScreen preset mode shows natural personal subtitle and auto-collapses URL editor after successful Check',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage();
      final client = MockClient((request) async {
        if (request.url.path == '/health') {
          return http.Response(
            jsonEncode({'status': 'ok', 'version': '0.1.0', 'db': 'postgresql'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/auth/status') {
          return http.Response(
            jsonEncode({'needs_setup': false, 'allow_signup': false}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('Not Found', 404);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final auth = AuthController(
        apiClient: api,
        storage: storage,
        defaultServerUrl: 'https://jarvis-personal.onrender.com',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          darkTheme: JarvisTheme.dark(),
          themeMode: ThemeMode.dark,
          home: AuthGateScreen(controller: auth),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('self-hosted backend'), findsNothing);
      expect(find.byKey(const Key('auth_preset_server_bar')), findsOneWidget);

      await tester.tap(find.byKey(const Key('auth_change_server_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('auth_server_url_field')), findsOneWidget);

      await tester.tap(find.byKey(const Key('auth_check_server_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('auth_preset_server_bar')), findsOneWidget);
      expect(find.byKey(const Key('auth_server_url_field')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
