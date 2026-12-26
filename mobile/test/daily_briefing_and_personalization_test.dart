import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/home/home_controller.dart';
import 'package:jarvis_mobile/features/home/overview_screen.dart';
import 'package:jarvis_mobile/features/profile/profile_controller.dart';
import 'package:jarvis_mobile/features/profile/profile_screen.dart';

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
    'OverviewScreen renders Daily Briefing card with highlights, proactive insights, and refreshes cleanly',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://localhost:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      var refreshCalls = 0;

      final client = MockClient((request) async {
        if (request.url.path == '/api/v1/dashboard/summary') {
          return http.Response(
            jsonEncode({
              'today_tasks': <dynamic>[],
              'overdue_count': 2,
              'upcoming_reminders': <dynamic>[],
              'pending_approvals_count': 0,
              'active_memories_count': 1,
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
            jsonEncode({'items': <dynamic>[]}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/briefings/today' &&
            request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'id': 'br-1',
              'briefing_date': '2026-12-08',
              'timezone': 'Asia/Makassar',
              'language': 'en',
              'summary_text':
                  'Good morning! You have 2 overdue tasks to clear first.',
              'highlights': <String>['Overdue (2): Pay bills, Send report'],
              'insights': <Map<String, dynamic>>[
                {
                  'code': 'overdue_backlog',
                  'severity': 'medium',
                  'title': 'Overdue tasks',
                  'message': 'You have 2 overdue task(s) requiring attention.',
                  'count': 2,
                },
              ],
              'generated_by': 'llm',
              'cached': true,
              'quiet_hours_active': false,
              'proactivity_level': 'balanced',
              'created_at': '2026-12-08T01:00:00Z',
              'updated_at': '2026-12-08T01:00:00Z',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/briefings/today/refresh' &&
            request.method == 'POST') {
          refreshCalls++;
          return http.Response(
            jsonEncode({
              'id': 'br-1',
              'briefing_date': '2026-12-08',
              'timezone': 'Asia/Makassar',
              'language': 'en',
              'summary_text': 'Refreshed briefing: 1 high-priority task left.',
              'highlights': <String>['Due today (1): Ship Phase 2a'],
              'insights': <Map<String, dynamic>>[],
              'generated_by': 'deterministic',
              'cached': false,
              'quiet_hours_active': true,
              'proactivity_level': 'quiet',
              'created_at': '2026-12-08T01:00:00Z',
              'updated_at': '2026-12-08T02:00:00Z',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('Not Found', 404);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final controller = HomeController(apiClient: api);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          darkTheme: JarvisTheme.dark(),
          themeMode: ThemeMode.dark,
          home: Scaffold(body: OverviewScreen(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('home_daily_briefing_card')), findsOneWidget);
      expect(
        find.text('Good morning! You have 2 overdue tasks to clear first.'),
        findsOneWidget,
      );
      expect(find.text('Overdue tasks'), findsOneWidget);
      expect(find.text('Overdue (2): Pay bills, Send report'), findsOneWidget);

      await tester.tap(find.byKey(const Key('home_briefing_refresh_button')));
      await tester.pumpAndSettle();

      expect(refreshCalls, 1);
      expect(
        find.text('Refreshed briefing: 1 high-priority task left.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'OverviewScreen omits Daily Briefing card gracefully when endpoint is unavailable',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(360, 800));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://localhost:8000',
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
        return http.Response('Not Found', 404);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final controller = HomeController(apiClient: api);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          darkTheme: JarvisTheme.dark(),
          themeMode: ThemeMode.light,
          home: Scaffold(body: OverviewScreen(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('home_daily_briefing_card')), findsNothing);
      expect(controller.errorMessage, isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ProfileScreen exposes Personalization card outside Advanced Settings and patches preferences',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://localhost:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      Map<String, dynamic>? capturedPatch;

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
            jsonEncode({'items': <dynamic>[]}),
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
        if (request.url.path == '/api/v1/preferences' &&
            request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'timezone': 'UTC',
              'language': 'en',
              'autonomy_rules': {'create_task': 4},
              'quiet_hours': null,
              'proactivity_level': 'balanced',
              'updated_at': '2026-12-08T01:00:00Z',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/preferences' &&
            request.method == 'PATCH') {
          capturedPatch = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'timezone': capturedPatch!['timezone'] ?? 'UTC',
              'language': capturedPatch!['language'] ?? 'en',
              'autonomy_rules': {'create_task': 4},
              'quiet_hours': capturedPatch!['quiet_hours'],
              'proactivity_level':
                  capturedPatch!['proactivity_level'] ?? 'balanced',
              'updated_at': '2026-12-08T02:00:00Z',
            }),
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

      // Personalization card visible without expanding Advanced Settings
      expect(
        find.byKey(const Key('profile_personalization_card')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('profile_audit_log_button')), findsNothing);

      final tzField = find.byKey(const Key('pref_timezone_field'));
      await tester.ensureVisible(tzField);
      await tester.enterText(tzField, 'Asia/Jakarta');

      final idChip = find.byKey(const Key('pref_language_id'));
      await tester.ensureVisible(idChip);
      await tester.tap(idChip);
      await tester.pumpAndSettle();

      final proChip = find.byKey(const Key('pref_proactivity_proactive'));
      await tester.ensureVisible(proChip);
      await tester.tap(proChip);
      await tester.pumpAndSettle();

      final qhSwitch = find.byKey(const Key('pref_quiet_hours_switch'));
      await tester.ensureVisible(qhSwitch);
      await tester.tap(qhSwitch);
      await tester.pumpAndSettle();

      final saveBtn = find.byKey(const Key('pref_save_personalization_button'));
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(capturedPatch, isNotNull);
      expect(capturedPatch!['timezone'], 'Asia/Jakarta');
      expect(capturedPatch!['language'], 'id');
      expect(capturedPatch!['proactivity_level'], 'proactive');
      expect(capturedPatch!['quiet_hours'], isA<Map<String, dynamic>>());
      final qh = capturedPatch!['quiet_hours'] as Map<String, dynamic>;
      expect(qh['enabled'], isTrue);
      expect(qh['start'], '22:00');
      expect(qh['end'], '07:00');
      expect(profileController.preferences?.timezone, 'Asia/Jakarta');
      expect(profileController.preferences?.language, 'id');
      expect(profileController.preferences?.proactivityLevel, 'proactive');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ProfileScreen treats omitted quiet_hours.enabled as ON, supports timezone quick-pick, inline error, and saved feedback',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://localhost:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      Map<String, dynamic>? capturedPatch;
      var patchCalls = 0;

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
            jsonEncode({'items': <dynamic>[]}),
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
        if (request.url.path == '/api/v1/preferences' &&
            request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'timezone': 'UTC',
              'language': 'en',
              'autonomy_rules': {'create_task': 4},
              'quiet_hours': {'start': '22:00', 'end': '07:00'},
              'proactivity_level': 'balanced',
              'updated_at': '2026-12-09T01:00:00Z',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/preferences' &&
            request.method == 'PATCH') {
          patchCalls++;
          capturedPatch = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'timezone': capturedPatch!['timezone'] ?? 'UTC',
              'language': capturedPatch!['language'] ?? 'en',
              'autonomy_rules': {'create_task': 4},
              'quiet_hours': capturedPatch!['quiet_hours'],
              'proactivity_level':
                  capturedPatch!['proactivity_level'] ?? 'balanced',
              'updated_at': '2026-12-09T02:00:00Z',
            }),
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

      // QA-008: omitted "enabled" in backend quiet_hours must render switch ON
      final qhSwitch = tester.widget<Switch>(
        find.byKey(const Key('pref_quiet_hours_switch')),
      );
      expect(qhSwitch.value, isTrue);

      // Quick-pick timezone chip fills timezone field
      final jktChip = find.byKey(const Key('pref_tz_chip_Asia/Jakarta'));
      await tester.ensureVisible(jktChip);
      await tester.tap(jktChip);
      await tester.pumpAndSettle();

      // Invalid HH:MM shows inline error inside Personalization card without calling PATCH
      final startField = find.byKey(const Key('pref_quiet_start_field'));
      await tester.ensureVisible(startField);
      await tester.enterText(startField, '9:00');
      final saveBtn = find.byKey(const Key('pref_save_personalization_button'));
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(patchCalls, 0);
      expect(find.byKey(const Key('pref_personalization_error')), findsOneWidget);

      // Fix start time -> Save succeeds, preserves enabled: true, and shows Saved confirmation
      await tester.ensureVisible(startField);
      await tester.enterText(startField, '22:00');
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(patchCalls, 1);
      expect(capturedPatch!['timezone'], 'Asia/Jakarta');
      final qh = capturedPatch!['quiet_hours'] as Map<String, dynamic>;
      expect(qh['enabled'], isTrue);
      expect(find.byKey(const Key('pref_personalization_error')), findsNothing);
      expect(
        find.byKey(const Key('pref_personalization_saved_badge')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
