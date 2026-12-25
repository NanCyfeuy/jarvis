import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/home/home_controller.dart';
import 'package:jarvis_mobile/features/home/home_screen.dart';
import 'package:jarvis_mobile/features/profile/profile_controller.dart';
import 'package:jarvis_mobile/features/profile/profile_screen.dart';
import 'package:jarvis_mobile/shared/widgets/action_cards.dart';

void main() {
  Future<void> setViewport(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  Map<String, dynamic> emptyProfileBaseResponses(String path) {
    if (path == '/api/v1/memories') {
      return {'items': <dynamic>[], 'total': 0};
    }
    if (path == '/api/v1/llm-configs') {
      return {
        'items': [
          {
            'slot': 'smart',
            'provider': 'gemini',
            'model_name': 'gemini-3.5-flash-lite',
            'base_url': null,
            'masked_api_key': '****1234',
            'has_api_key': true,
            'source': 'env',
            'is_active': true,
          },
        ],
      };
    }
    if (path == '/api/v1/preferences') {
      return {
        'timezone': 'Asia/Makassar',
        'language': 'en',
        'autonomy_rules': {'create_task': 4, 'delete_task': 3},
        'quiet_hours': {'enabled': true, 'start': '22:00', 'end': '07:00'},
        'proactivity_level': 'balanced',
        'updated_at': '2026-12-22T08:00:00Z',
      };
    }
    if (path == '/api/v1/audit-logs') {
      return {'items': <dynamic>[], 'total': 0};
    }
    return <String, dynamic>{};
  }

  List<Map<String, dynamic>> sampleCatalog({
    bool googleOAuthConfigured = true,
    Map<String, dynamic>? calendarConnection,
  }) {
    return [
      {
        'provider': 'google_calendar',
        'display_name': 'Google Calendar',
        'description': 'Read and schedule calendar events',
        'oauth_family': 'google',
        'supported_auth_types': ['oauth2', 'ics_url'],
        'oauth_configured': googleOAuthConfigured,
        'connection': calendarConnection,
      },
      {
        'provider': 'gmail',
        'display_name': 'Gmail',
        'description': 'Read inbox messages and draft or send emails with approval',
        'oauth_family': 'google',
        'supported_auth_types': ['oauth2'],
        'oauth_configured': googleOAuthConfigured,
        'connection': null,
      },
      {
        'provider': 'notion',
        'display_name': 'Notion',
        'description': 'Search and read pages and databases in Notion',
        'oauth_family': 'notion',
        'supported_auth_types': ['oauth2', 'api_token'],
        'oauth_configured': false,
        'connection': null,
      },
    ];
  }

  testWidgets(
    'ProfileScreen displays Connected Accounts catalog and connects Google Calendar via ICS URL at 390x844 dark',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      Map<String, dynamic>? calConnection;
      var workspaceMutatedCount = 0;

      final client = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'GET' && path == '/api/v1/integrations') {
          return http.Response(
            jsonEncode({
              'items': sampleCatalog(
                googleOAuthConfigured: false,
                calendarConnection: calConnection,
              ),
            }),
            200,
          );
        }
        if (request.method == 'POST' &&
            path == '/api/v1/integrations/google_calendar/connect') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['auth_type'], 'ics_url');
          expect(body['credential'], 'https://calendar.example.com/private/basic.ics');
          calConnection = {
            'id': 'conn-1',
            'provider': 'google_calendar',
            'auth_type': 'ics_url',
            'status': 'connected',
            'account_label': body['account_label'] ?? 'Personal',
            'scopes': <String>[],
            'has_refresh_token': false,
            'expires_at': null,
            'last_error': null,
            'created_at': '2026-12-22T10:00:00Z',
            'updated_at': '2026-12-22T10:00:00Z',
          };
          return http.Response(jsonEncode(calConnection), 200);
        }
        return http.Response(jsonEncode(emptyProfileBaseResponses(path)), 200);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final auth = AuthController(apiClient: api, storage: storage);
      final controller = ProfileController(
        apiClient: api,
        onWorkspaceMutated: () => workspaceMutatedCount += 1,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(
            body: ProfileScreen(controller: controller, authController: auth),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final card = find.byKey(const Key('profile_connected_accounts_card'));
      await tester.scrollUntilVisible(
        card,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(card, findsOneWidget);
      expect(find.text('Google Calendar'), findsOneWidget);

      final directBtn = find.byKey(
        const Key('integration_direct_btn_google_calendar'),
      );
      await tester.ensureVisible(directBtn);
      await tester.tap(directBtn);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('integration_direct_credential_input')),
        'https://calendar.example.com/private/basic.ics',
      );
      await tester.enterText(
        find.byKey(const Key('integration_direct_label_input')),
        'Personal Cal',
      );
      await tester.tap(find.byKey(const Key('integration_direct_submit_btn')));
      await tester.pumpAndSettle();

      expect(workspaceMutatedCount, 1);
      expect(find.text('Personal Cal'), findsOneWidget);
      expect(
        find.byKey(const Key('integration_disconnect_btn_google_calendar')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ProfileScreen starts Google OAuth authorize flow and invokes external URL opener',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      Uri? launchedUri;

      final client = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'GET' && path == '/api/v1/integrations') {
          return http.Response(
            jsonEncode({'items': sampleCatalog(googleOAuthConfigured: true)}),
            200,
          );
        }
        if (request.method == 'GET' &&
            path == '/api/v1/integrations/google_calendar/authorize') {
          return http.Response(
            jsonEncode({
              'provider': 'google_calendar',
              'authorization_url':
                  'https://accounts.google.com/o/oauth2/v2/auth?state=signed-state-1',
              'state': 'signed-state-1',
              'expires_in': 600,
            }),
            200,
          );
        }
        return http.Response(jsonEncode(emptyProfileBaseResponses(path)), 200);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final auth = AuthController(apiClient: api, storage: storage);
      final controller = ProfileController(apiClient: api);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(
            body: ProfileScreen(
              controller: controller,
              authController: auth,
              onOpenExternalUrl: (uri) async {
                launchedUri = uri;
                return true;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final oauthBtn = find.byKey(
        const Key('integration_oauth_btn_google_calendar'),
      );
      await tester.scrollUntilVisible(
        oauthBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(oauthBtn);
      await tester.pumpAndSettle();

      expect(launchedUri, isNotNull);
      expect(
        launchedUri.toString(),
        contains('https://accounts.google.com/o/oauth2/v2/auth'),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ProfileScreen disconnects connected integration and notifies workspace mutation',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      Map<String, dynamic>? calConnection = {
        'id': 'conn-2',
        'provider': 'google_calendar',
        'auth_type': 'oauth2',
        'status': 'connected',
        'account_label': 'owner@gmail.com',
        'scopes': ['https://www.googleapis.com/auth/calendar'],
        'has_refresh_token': true,
        'expires_at': '2026-12-23T10:00:00Z',
        'last_error': null,
        'created_at': '2026-12-22T10:00:00Z',
        'updated_at': '2026-12-22T10:00:00Z',
      };
      var mutated = 0;

      final client = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'GET' && path == '/api/v1/integrations') {
          return http.Response(
            jsonEncode({
              'items': sampleCatalog(calendarConnection: calConnection),
            }),
            200,
          );
        }
        if (request.method == 'DELETE' &&
            path == '/api/v1/integrations/google_calendar') {
          calConnection = null;
          return http.Response(
            jsonEncode({
              'provider': 'google_calendar',
              'status': 'disconnected',
            }),
            200,
          );
        }
        return http.Response(jsonEncode(emptyProfileBaseResponses(path)), 200);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final auth = AuthController(apiClient: api, storage: storage);
      final controller = ProfileController(
        apiClient: api,
        onWorkspaceMutated: () => mutated += 1,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(
            body: ProfileScreen(controller: controller, authController: auth),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final discBtn = find.byKey(
        const Key('integration_disconnect_btn_google_calendar'),
      );
      await tester.scrollUntilVisible(
        discBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('owner@gmail.com'), findsOneWidget);

      await tester.tap(discBtn);
      await tester.pumpAndSettle();

      expect(mutated, 1);
      expect(
        find.byKey(const Key('integration_disconnect_btn_google_calendar')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ProfileScreen shows Reconnect state when integration status is needs_reauth',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(360, 800));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      final calConnection = {
        'id': 'conn-3',
        'provider': 'google_calendar',
        'auth_type': 'oauth2',
        'status': 'needs_reauth',
        'account_label': 'owner@gmail.com',
        'scopes': ['https://www.googleapis.com/auth/calendar'],
        'has_refresh_token': true,
        'expires_at': null,
        'last_error': 'Token revoked by provider',
        'created_at': '2026-12-22T10:00:00Z',
        'updated_at': '2026-12-22T10:00:00Z',
      };

      final client = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'GET' && path == '/api/v1/integrations') {
          return http.Response(
            jsonEncode({
              'items': sampleCatalog(calendarConnection: calConnection),
            }),
            200,
          );
        }
        return http.Response(jsonEncode(emptyProfileBaseResponses(path)), 200);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final auth = AuthController(apiClient: api, storage: storage);
      final controller = ProfileController(apiClient: api);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          home: Scaffold(
            body: ProfileScreen(controller: controller, authController: auth),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final card = find.byKey(const Key('profile_connected_accounts_card'));
      await tester.scrollUntilVisible(
        card,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('Reconnect'), findsWidgets);
      expect(find.textContaining('Token revoked by provider'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'HomeScreen renders Today Calendar card when connected and hides it when disconnected at 360x800 light',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(360, 800));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      var calendarConnected = true;

      final client = MockClient((request) async {
        final path = request.url.path;
        if (path == '/api/v1/dashboard/summary') {
          return http.Response(
            jsonEncode({
              'today_tasks': <dynamic>[],
              'overdue_count': 0,
              'upcoming_reminders': <dynamic>[],
              'pending_approvals_count': 0,
              'active_memories_count': 1,
            }),
            200,
          );
        }
        if (path == '/api/v1/actions') {
          return http.Response(jsonEncode({'items': <dynamic>[], 'total': 0}), 200);
        }
        if (path == '/api/v1/llm-configs') {
          return http.Response(
            jsonEncode(emptyProfileBaseResponses(path)),
            200,
          );
        }
        if (path == '/api/v1/briefings/today') {
          return http.Response(
            jsonEncode({
              'id': 'b-1',
              'briefing_date': '2026-12-22',
              'timezone': 'Asia/Makassar',
              'language': 'en',
              'summary_text': 'Clear schedule with 1 meeting.',
              'highlights': ['Calendar today (1): Product Sync'],
              'insights': <dynamic>[],
              'generated_by': 'deterministic',
              'cached': true,
              'quiet_hours_active': false,
              'proactivity_level': 'balanced',
              'created_at': '2026-12-22T01:00:00Z',
              'updated_at': '2026-12-22T01:00:00Z',
            }),
            200,
          );
        }
        if (path == '/api/v1/calendar/events') {
          if (!calendarConnected) {
            return http.Response(
              jsonEncode({
                'connected': false,
                'auth_type': null,
                'items': <dynamic>[],
                'total': 0,
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'connected': true,
              'auth_type': 'ics_url',
              'items': [
                {
                  'id': 'evt-1',
                  'summary': 'Product Sync',
                  'description': 'Weekly roadmap review',
                  'location': 'Google Meet',
                  'start': '2026-12-22T02:00:00Z',
                  'end': '2026-12-22T03:00:00Z',
                  'all_day': false,
                  'html_link': null,
                  'source': 'google_calendar',
                },
              ],
              'total': 1,
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final home = HomeController(
        apiClient: api,
        clock: () => DateTime.utc(2026, 12, 22, 2).toLocal(),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          home: Scaffold(body: HomeScreen(controller: home)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('home_calendar_card')), findsOneWidget);
      expect(find.text('Product Sync'), findsOneWidget);
      expect(find.textContaining('Google Meet'), findsOneWidget);
      expect(find.textContaining('Read-only'), findsOneWidget);
      expect(tester.takeException(), isNull);

      calendarConnected = false;
      await home.load();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('home_calendar_card')), findsNothing);
    },
  );

  testWidgets(
    'HomeScreen remains resilient when /api/v1/calendar/events fails',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );

      final client = MockClient((request) async {
        final path = request.url.path;
        if (path == '/api/v1/dashboard/summary') {
          return http.Response(
            jsonEncode({
              'today_tasks': <dynamic>[],
              'overdue_count': 0,
              'upcoming_reminders': <dynamic>[],
              'pending_approvals_count': 0,
              'active_memories_count': 0,
            }),
            200,
          );
        }
        if (path == '/api/v1/actions') {
          return http.Response(jsonEncode({'items': <dynamic>[], 'total': 0}), 200);
        }
        if (path == '/api/v1/llm-configs') {
          return http.Response(
            jsonEncode(emptyProfileBaseResponses(path)),
            200,
          );
        }
        if (path == '/api/v1/calendar/events') {
          return http.Response('Upstream Down', 503);
        }
        return http.Response('{}', 404);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final home = HomeController(apiClient: api);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(body: HomeScreen(controller: home)),
        ),
      );
      await tester.pumpAndSettle();

      expect(home.errorMessage, isNull);
      expect(find.byKey(const Key('home_calendar_card')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ApprovalActionCard displays calendar event summary, time, location and supports structured Fields editing',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      Map<String, dynamic>? editedPayload;

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: ApprovalActionCard(
                proposalId: 'prop-cal-1',
                actionType: 'create_calendar_event',
                title: 'Schedule Calendar Event',
                riskLevel: 'medium',
                payload: const {
                  'summary': 'Sprint Planning',
                  'start': '2026-12-23T09:00:00+08:00',
                  'end': '2026-12-23T10:00:00+08:00',
                  'location': 'Room 4B',
                },
                status: 'pending',
                onApprove: () async {},
                onEditApprove: (override) async {
                  editedPayload = override;
                },
                onReject: () async {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Sprint Planning'), findsWidgets);
      expect(find.textContaining('Room 4B'), findsWidgets);

      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();

      expect(find.text('Summary'), findsOneWidget);
      expect(find.text('Location'), findsOneWidget);

      final summaryField = find.widgetWithText(TextField, 'Sprint Planning');
      await tester.enterText(summaryField, 'Sprint Planning Q1');
      await tester.tap(find.byKey(const Key('action_edit_confirm_prop-cal-1')));
      await tester.pumpAndSettle();

      expect(editedPayload, isNotNull);
      expect(editedPayload!['summary'], 'Sprint Planning Q1');
      expect(editedPayload!['location'], 'Room 4B');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Hold-out: Direct ICS dialog validates invalid scheme locally without POST',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      var postCalled = false;

      final client = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'GET' && path == '/api/v1/integrations') {
          return http.Response(
            jsonEncode({'items': sampleCatalog(googleOAuthConfigured: false)}),
            200,
          );
        }
        if (request.method == 'POST' &&
            path == '/api/v1/integrations/google_calendar/connect') {
          postCalled = true;
          return http.Response('{}', 200);
        }
        return http.Response(jsonEncode(emptyProfileBaseResponses(path)), 200);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final auth = AuthController(apiClient: api, storage: storage);
      final controller = ProfileController(apiClient: api);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(
            body: ProfileScreen(controller: controller, authController: auth),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final directBtn = find.byKey(
        const Key('integration_direct_btn_google_calendar'),
      );
      await tester.scrollUntilVisible(
        directBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(directBtn);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('integration_direct_credential_input')),
        'ftp://bad.example.com/cal.ics',
      );
      await tester.tap(find.byKey(const Key('integration_direct_submit_btn')));
      await tester.pumpAndSettle();

      expect(postCalled, isFalse);
      expect(
        find.byKey(const Key('integration_direct_credential_input')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Hold-out: OAuth opener returning false falls back cleanly without throwing',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      String? copiedClipboardText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              final args = call.arguments as Map<dynamic, dynamic>?;
              copiedClipboardText = args?['text']?.toString();
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );

      final client = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'GET' && path == '/api/v1/integrations') {
          return http.Response(
            jsonEncode({'items': sampleCatalog(googleOAuthConfigured: true)}),
            200,
          );
        }
        if (request.method == 'GET' &&
            path == '/api/v1/integrations/google_calendar/authorize') {
          return http.Response(
            jsonEncode({
              'provider': 'google_calendar',
              'authorization_url':
                  'https://accounts.google.com/o/oauth2/v2/auth?state=fallback-1',
              'state': 'fallback-1',
              'expires_in': 600,
            }),
            200,
          );
        }
        return http.Response(jsonEncode(emptyProfileBaseResponses(path)), 200);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final auth = AuthController(apiClient: api, storage: storage);
      final controller = ProfileController(apiClient: api);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(
            body: ProfileScreen(
              controller: controller,
              authController: auth,
              onOpenExternalUrl: (_) async => false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final oauthBtn = find.byKey(
        const Key('integration_oauth_btn_google_calendar'),
      );
      await tester.scrollUntilVisible(
        oauthBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(oauthBtn);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(
        copiedClipboardText,
        'https://accounts.google.com/o/oauth2/v2/auth?state=fallback-1',
      );
      expect(find.byType(SnackBar), findsOneWidget);
      expect(
        find.textContaining('Link copied to clipboard'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Hold-out: HomeScreen shows clean empty state when calendar connected with 0 events today',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(360, 800));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );

      final client = MockClient((request) async {
        final path = request.url.path;
        if (path == '/api/v1/dashboard/summary') {
          return http.Response(
            jsonEncode({
              'today_tasks': <dynamic>[],
              'overdue_count': 0,
              'upcoming_reminders': <dynamic>[],
              'pending_approvals_count': 0,
              'active_memories_count': 0,
            }),
            200,
          );
        }
        if (path == '/api/v1/actions') {
          return http.Response(jsonEncode({'items': <dynamic>[], 'total': 0}), 200);
        }
        if (path == '/api/v1/llm-configs') {
          return http.Response(
            jsonEncode(emptyProfileBaseResponses(path)),
            200,
          );
        }
        if (path == '/api/v1/calendar/events') {
          return http.Response(
            jsonEncode({
              'connected': true,
              'auth_type': 'oauth2',
              'items': <dynamic>[],
              'total': 0,
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final home = HomeController(apiClient: api);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(body: HomeScreen(controller: home)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('home_calendar_card')), findsOneWidget);
      expect(find.text('No events scheduled today'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
