import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/profile/profile_controller.dart';
import 'package:jarvis_mobile/features/profile/profile_screen.dart';

void main() {
  testWidgets('Google sign-in is offered once the client is saved', (
    tester,
  ) async {
    Map<String, dynamic>? saved;
    final storage = MemoryTokenStorage(
      initialServerUrl: 'http://127.0.0.1:4000',
      initialAccessToken: 'a',
      initialRefreshToken: 'r',
    );
    final api = JarvisApiClient(
      storage: storage,
      httpClient: MockClient((request) async {
        if (request.url.path == '/api/v1/integrations/google/client') {
          saved = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response('', 204);
        }
        if (request.url.path == '/api/v1/integrations') {
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'provider': 'gmail',
                  'display_name': 'Gmail',
                  'description': '',
                  'oauth_family': 'google',
                  'supported_auth_types': ['oauth2'],
                  'oauth_configured': saved != null,
                  'oauth_client_editable': true,
                },
              ],
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'items': <Object>[]}), 200);
      }),
    );
    addTearDown(api.close);
    final auth = AuthController(apiClient: api, storage: storage);
    addTearDown(auth.dispose);
    final profile = ProfileController(apiClient: api);
    addTearDown(profile.dispose);
    await profile.refreshIntegrations();
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        home: Scaffold(
          body: ProfileScreen(controller: profile, authController: auth),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Finder key(String name) => find.byKey(Key(name));
    expect(key('integration_oauth_btn_gmail'), findsNothing);
    await tester.ensureVisible(key('integration_google_client_btn_gmail'));
    await tester.tap(key('integration_google_client_btn_gmail'));
    await tester.pumpAndSettle();
    await tester.enterText(key('google_client_id_field'), 'not a client');
    await tester.enterText(key('google_client_secret_field'), ' s1 ');
    await tester.ensureVisible(key('google_client_save'));
    await tester.tap(key('google_client_save'));
    await tester.pump();
    expect(key('google_client_error'), findsOneWidget);
    expect(saved, isNull);

    await tester.enterText(
      key('google_client_id_field'),
      '1-a.apps.googleusercontent.com',
    );
    await tester.ensureVisible(key('google_client_save'));
    await tester.tap(key('google_client_save'));
    await tester.pumpAndSettle();
    expect(saved, {
      'client_id': '1-a.apps.googleusercontent.com',
      'client_secret': 's1',
    });
    expect(key('google_client_save'), findsNothing);
    expect(key('integration_oauth_btn_gmail'), findsOneWidget);
  });
}
