import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/home/home_controller.dart';
import 'package:jarvis_mobile/features/home/overview_screen.dart';
import 'package:jarvis_mobile/features/profile/profile_controller.dart';
import 'package:jarvis_mobile/features/profile/suggestions_page.dart';
import 'package:jarvis_mobile/features/profile/time_zone_page.dart';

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
    'suggestions, quiet hours and the time zone are stored at once',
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
      final profileController = ProfileController(apiClient: api);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          darkTheme: JarvisTheme.dark(),
          themeMode: ThemeMode.dark,
          home: SuggestionsPage(controller: profileController),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> tap(String key) async {
        await tester.ensureVisible(find.byKey(Key(key)));
        await tester.tap(find.byKey(Key(key)));
        await tester.pumpAndSettle();
      }

      await tap('pref_proactivity_proactive');
      expect(capturedPatch, {'proactivity_level': 'proactive'});
      expect(profileController.preferences?.proactivityLevel, 'proactive');

      await tap('pref_quiet_hours_switch');
      expect(capturedPatch, {
        'quiet_hours': {'enabled': true, 'start': '22:00', 'end': '07:00'},
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          home: TimeZonePage(
            controller: profileController,
            deviceTimeZone: () async => 'Asia/Makassar',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Zone of this phone'), findsOneWidget);
      await tap('time_zone_Asia/Makassar');
      expect(capturedPatch, {'timezone': 'Asia/Makassar'});

      await tester.enterText(
        find.byKey(const Key('pref_timezone_field')),
        'Asia/Tokyo',
      );
      await tap('pref_timezone_save');
      expect(profileController.preferences?.timezone, 'Asia/Tokyo');
      expect(find.text('Tokyo'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'quiet hours without "enabled" are on, and a time can be changed',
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
      final profileController = ProfileController(apiClient: api);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          darkTheme: JarvisTheme.dark(),
          themeMode: ThemeMode.dark,
          home: SuggestionsPage(controller: profileController),
        ),
      );
      await tester.pumpAndSettle();

      // QA-008: omitted "enabled" in backend quiet_hours must render switch ON
      final qhSwitch = tester.widget<Switch>(
        find.byKey(const Key('pref_quiet_hours_switch')),
      );
      expect(qhSwitch.value, isTrue);

      // A chosen time is stored at once and keeps the switch on.
      await tester.tap(find.byKey(const Key('pref_quiet_end_field')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(patchCalls, 1);
      expect(capturedPatch, {
        'quiet_hours': {'enabled': true, 'start': '22:00', 'end': '07:00'},
      });

      await tester.tap(find.byKey(const Key('pref_quiet_hours_switch')));
      await tester.pumpAndSettle();
      expect((capturedPatch!['quiet_hours'] as Map)['enabled'], isFalse);
      expect(find.byKey(const Key('pref_quiet_end_field')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
