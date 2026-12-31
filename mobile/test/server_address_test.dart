import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/network/server_address.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/main.dart';

void main() {
  test('an unencrypted address outside private networks is exposed', () {
    for (final url in [
      'http://jarvis.example.com',
      ' HTTP://Jarvis.Example.com:8000/ ',
      'http://8.8.8.8:8000',
      'http://172.32.0.1',
      'http://172.15.0.1',
      'http://100.128.0.1',
      'http://192.169.1.5',
      'http://[2001:db8::1]:8000',
      'http://10.0.0.1.example.com',
      'http://lan.example.com',
      'http://134744072',
      'http://0x08080808',
    ]) {
      expect(isExposedServer(url), isTrue, reason: url);
    }
  });

  test('encrypted, home and private addresses are not', () {
    for (final url in [
      '',
      'jarvis.example.com',
      'https://jarvis.example.com',
      'https://8.8.8.8',
      'http://localhost:8000',
      'http://127.0.0.1:8000',
      'http://10.1.2.3',
      'http://172.16.0.1',
      'http://172.31.255.1',
      'http://192.168.1.5:8000',
      'http://169.254.3.4',
      'http://100.100.1.2:8000',
      'http://[::1]:8000',
      'http://[fe80::1]',
      'http://[fd12:3456::1]',
      'http://raspberrypi:8000',
      'http://jarvis.home.lan:8000',
      'http://jarvis.local',
      'http://jarvis.tail1234.ts.net',
    ]) {
      expect(isExposedServer(url), isFalse, reason: url);
    }
  });

  testWidgets('the warning stands above the password, and leaves with https', (
    tester,
  ) async {
    // Narrow with large text, and tall enough to hold the whole page.
    tester.view.physicalSize = const Size(320, 2400);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final storage = MemoryTokenStorage();
    final sent = <String>[];
    final api = JarvisApiClient(
      storage: storage,
      httpClient: MockClient((request) async {
        sent.add(request.url.path);
        return http.Response(
          jsonEncode(
            request.url.path == '/health'
                ? {'status': 'ok', 'version': '1', 'db': 'sqlite'}
                : {'needs_setup': false, 'allow_signup': false},
          ),
          200,
        );
      }),
    );
    await tester.pumpWidget(
      JarvisApp(
        authController: AuthController(apiClient: api, storage: storage),
      ),
    );
    await tester.pumpAndSettle();
    final warning = find.byKey(const Key('auth_exposed_server_warning'));

    Future<void> check(String url) async {
      final field = find.byKey(const Key('auth_server_url_field'));
      await tester.ensureVisible(field);
      await tester.enterText(field, url);
      final button = find.byKey(const Key('auth_check_server_button'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    await check('http://jarvis.example.com');
    expect(warning, findsOneWidget);
    expect(
      tester.getBottomLeft(warning).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const Key('auth_password_field'))).dy,
      ),
    );
    expect(sent.toSet(), {'/health', '/api/v1/auth/status'});

    final password = find.byKey(const Key('auth_password_field'));
    await check('http://192.168.1.5:8000');
    expect(password, findsOneWidget);
    expect(warning, findsNothing);
    await check('http://jarvis.example.com');
    expect(warning, findsOneWidget);
    await check('https://jarvis.example.com');
    expect(password, findsOneWidget);
    expect(warning, findsNothing);
    expect(tester.takeException(), isNull);
  });
}
