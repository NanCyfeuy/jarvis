import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/main.dart';

void main() {
  MockClient buildAuthMockClient({
    required bool needsSetup,
    required bool allowSignup,
    bool failLogin = false,
  }) {
    return MockClient((request) async {
      if (request.url.path == '/health') {
        return http.Response(
          jsonEncode({'status': 'ok', 'version': '0.1.0', 'db': 'sqlite'}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path == '/api/v1/auth/status') {
        return http.Response(
          jsonEncode({'needs_setup': needsSetup, 'allow_signup': allowSignup}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path == '/api/v1/auth/setup') {
        return http.Response(
          jsonEncode({
            'access_token': 'setup-access',
            'refresh_token': 'setup-refresh',
            'token_type': 'bearer',
            'user': {
              'id': 'owner-1',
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
      }
      if (request.url.path == '/api/v1/auth/login') {
        if (failLogin) {
          return http.Response(
            jsonEncode({
              'error': {
                'code': 'INVALID_CREDENTIALS',
                'message': 'Invalid email/username or password',
                'details': {},
              },
            }),
            401,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode({
            'access_token': 'login-access',
            'refresh_token': 'login-refresh',
            'token_type': 'bearer',
            'user': {
              'id': 'owner-1',
              'email': 'alex@home.lan',
              'username': 'alex',
              'role': 'owner',
              'is_active': true,
              'created_at': '2026-12-05T00:00:00Z',
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path == '/api/v1/auth/me') {
        return http.Response(
          jsonEncode({
            'id': 'owner-1',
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
      return http.Response('Not Found', 404);
    });
  }

  Future<void> setViewport(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  testWidgets('First-Run Owner Setup connects, validates health, and enters 4-tab shell', (
    WidgetTester tester,
  ) async {
    await setViewport(tester, const Size(390, 844));
    final storage = MemoryTokenStorage();
    final api = JarvisApiClient(
      storage: storage,
      httpClient: buildAuthMockClient(needsSetup: true, allowSignup: false),
    );
    final controller = AuthController(apiClient: api, storage: storage);

    await tester.pumpWidget(
      JarvisApp(authController: controller, themeMode: ThemeMode.dark),
    );
    await tester.pumpAndSettle();

    expect(find.text('JARVIS'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('auth_server_url_field')),
      'https://jarvis.home.lan:8000',
    );
    await tester.tap(find.byKey(const Key('auth_check_server_button')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Healthy'), findsOneWidget);
    expect(find.text('First-Run Owner Setup'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('auth_username_field')), 'alex');
    await tester.enterText(find.byKey(const Key('auth_email_field')), 'alex@home.lan');
    await tester.enterText(find.byKey(const Key('auth_password_field')), 'strong-pass-123');
    await tester.ensureVisible(find.byKey(const Key('auth_submit_button')));
    await tester.tap(find.byKey(const Key('auth_submit_button')));
    await tester.pumpAndSettle();

    expect(find.text('JARVIS Command Center'), findsWidgets);
    expect(await storage.readAccessToken(), 'setup-access');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Login hides Register when allow_signup is false and shows error on 401 without clearing input', (
    WidgetTester tester,
  ) async {
    await setViewport(tester, const Size(360, 800));
    final storage = MemoryTokenStorage();
    final api = JarvisApiClient(
      storage: storage,
      httpClient: buildAuthMockClient(
        needsSetup: false,
        allowSignup: false,
        failLogin: true,
      ),
    );
    final controller = AuthController(apiClient: api, storage: storage);

    await tester.pumpWidget(
      JarvisApp(authController: controller, themeMode: ThemeMode.light),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('auth_server_url_field')),
      'https://jarvis.home.lan:8000',
    );
    await tester.tap(find.byKey(const Key('auth_check_server_button')));
    await tester.pumpAndSettle();

    expect(find.text('Sign In'), findsWidgets);
    expect(find.byKey(const Key('auth_toggle_register_button')), findsNothing);

    await tester.enterText(find.byKey(const Key('auth_identifier_field')), 'alex');
    await tester.enterText(find.byKey(const Key('auth_password_field')), 'wrong-pass');
    await tester.ensureVisible(find.byKey(const Key('auth_submit_button')));
    await tester.tap(find.byKey(const Key('auth_submit_button')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Invalid email/username or password'), findsOneWidget);
    // Input must remain preserved on failed login.
    expect(find.text('alex'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Register toggle appears only when allow_signup is true', (
    WidgetTester tester,
  ) async {
    await setViewport(tester, const Size(390, 844));
    final storage = MemoryTokenStorage();
    final api = JarvisApiClient(
      storage: storage,
      httpClient: buildAuthMockClient(needsSetup: false, allowSignup: true),
    );
    final controller = AuthController(apiClient: api, storage: storage);

    await tester.pumpWidget(
      JarvisApp(authController: controller, themeMode: ThemeMode.light),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('auth_server_url_field')),
      'https://jarvis.home.lan:8000',
    );
    await tester.tap(find.byKey(const Key('auth_check_server_button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('auth_toggle_register_button')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('auth_toggle_register_button')));
    await tester.tap(find.byKey(const Key('auth_toggle_register_button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('auth_username_field')), findsOneWidget);
    expect(find.byKey(const Key('auth_email_field')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
