import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/auth/auth_gate_screen.dart';
import 'package:jarvis_mobile/features/profile/profile_controller.dart';
import 'package:jarvis_mobile/features/profile/profile_screen.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';

void main() {
  Future<void> setViewport(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  testWidgets(
    'AuthGateScreen auto-checks preset defaultServerUrl and collapses URL editor until Change is tapped',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage();
      var healthCheckedCount = 0;

      final client = MockClient((request) async {
        if (request.url.path == '/health') {
          healthCheckedCount++;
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
      final authController = AuthController(
        apiClient: api,
        storage: storage,
        defaultServerUrl: 'https://jarvis-personal.onrender.com',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          darkTheme: JarvisTheme.dark(),
          themeMode: ThemeMode.dark,
          home: AuthGateScreen(controller: authController),
        ),
      );
      await tester.pumpAndSettle();

      expect(healthCheckedCount, 1);
      expect(authController.authStatus, isNotNull);
      expect(find.byKey(const Key('auth_preset_server_bar')), findsOneWidget);
      expect(find.byKey(const Key('auth_server_url_field')), findsNothing);
      expect(find.byKey(const Key('auth_identifier_field')), findsOneWidget);

      await tester.tap(find.byKey(const Key('auth_change_server_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('auth_server_url_field')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ProfileScreen keeps daily controls visible and collapses technical settings under Advanced Settings by default',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'https://jarvis-personal.onrender.com',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      final client = MockClient((request) async {
        if (request.url.path == '/api/v1/memories') {
          return http.Response(
            jsonEncode({'items': <dynamic>[], 'total': 0}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/llm-configs') {
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'slot': 'smart',
                  'provider': 'gemini',
                  'model_name': 'gemini-2.5-flash',
                  'base_url': null,
                  'has_api_key': true,
                  'masked_api_key': '****1234',
                  'source': 'env',
                  'is_active': true,
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/preferences') {
          return http.Response(
            jsonEncode({
              'timezone': 'Asia/Makassar',
              'language': 'en',
              'autonomy_rules': {'create_task': 4},
              'quiet_hours': null,
              'proactivity_level': 'balanced',
              'updated_at': '2026-12-07T08:00:00Z',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/audit-logs') {
          return http.Response(
            jsonEncode({'items': <dynamic>[], 'total': 0}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('Not Found', 404);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final auth = AuthController(apiClient: api, storage: storage);
      final profileController = ProfileController(apiClient: api);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          darkTheme: JarvisTheme.dark(),
          themeMode: ThemeMode.dark,
          home: Scaffold(
            body: ProfileScreen(
              controller: profileController,
              authController: auth,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Daily controls visible immediately
      expect(find.byKey(const Key('profile_theme_toggle_button')), findsOneWidget);
      expect(find.byKey(const Key('profile_add_memory_button')), findsOneWidget);
      expect(find.byKey(const Key('profile_sign_out_button')), findsOneWidget);
      expect(find.byKey(const Key('profile_advanced_settings_toggle')), findsOneWidget);

      // Technical controls collapsed by default
      expect(find.byKey(const Key('profile_edit_slot_smart')), findsNothing);
      expect(find.byKey(const Key('autonomy_rule_create_task')), findsNothing);
      expect(find.byKey(const Key('profile_audit_log_button')), findsNothing);

      // Expand Advanced Settings
      await tester.ensureVisible(
        find.byKey(const Key('profile_advanced_settings_toggle')),
      );
      await tester.tap(
        find.byKey(const Key('profile_advanced_settings_toggle')),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('profile_edit_slot_smart')), findsOneWidget);
      expect(find.byKey(const Key('autonomy_rule_create_task')), findsOneWidget);
      expect(find.byKey(const Key('profile_audit_log_button')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'JarvisShell tapping Home Setup AI pill opens Profile with Advanced Settings expanded',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'https://jarvis-personal.onrender.com',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      final client = MockClient((request) async {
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
        if (request.url.path == '/api/v1/actions') {
          return http.Response(
            jsonEncode({'items': <dynamic>[], 'total': 0}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/llm-configs') {
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'slot': 'smart',
                  'provider': 'unconfigured',
                  'model_name': '',
                  'base_url': null,
                  'has_api_key': false,
                  'source': 'unconfigured',
                  'is_active': false,
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/preferences') {
          return http.Response(
            jsonEncode({
              'timezone': 'Asia/Makassar',
              'language': 'en',
              'autonomy_rules': {'create_task': 4},
              'quiet_hours': null,
              'proactivity_level': 'balanced',
              'updated_at': '2026-12-07T08:00:00Z',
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

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final auth = AuthController(apiClient: api, storage: storage);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          darkTheme: JarvisTheme.dark(),
          themeMode: ThemeMode.dark,
          home: JarvisShell(
            authController: auth,
            notificationScheduler: InMemoryReminderNotificationScheduler(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Setup AI'), findsOneWidget);
      await tester.tap(find.byKey(const Key('home_slot_status_pill')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('profile_edit_slot_smart')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
