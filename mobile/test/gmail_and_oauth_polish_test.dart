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
    Map<String, dynamic>? gmailConnection,
  }) {
    return [
      {
        'provider': 'google_calendar',
        'display_name': 'Google Calendar',
        'description': 'Read and schedule calendar events',
        'oauth_family': 'google',
        'supported_auth_types': ['oauth2', 'ics_url'],
        'oauth_configured': true,
        'connection': null,
      },
      {
        'provider': 'gmail',
        'display_name': 'Gmail',
        'description':
            'Read inbox messages and draft or send emails with approval',
        'oauth_family': 'google',
        'supported_auth_types': ['oauth2'],
        'oauth_configured': true,
        'connection': gmailConnection,
      },
    ];
  }

  testWidgets(
    'ApprovalActionCard displays create_email_draft preview and supports structured Fields editing at 390x844 dark',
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
                proposalId: 'prop-draft-1',
                actionType: 'create_email_draft',
                title: 'Create Gmail Draft',
                riskLevel: 'medium',
                payload: const {
                  'to': 'alice@example.com',
                  'cc': 'bob@example.com',
                  'subject': 'Weekly Status Update',
                  'body': 'Hi Alice,\nHere is our weekly summary.',
                  'thread_id': 'thr-99',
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

      expect(find.textContaining('Gmail Draft'), findsOneWidget);
      expect(find.textContaining('alice@example.com'), findsWidgets);
      expect(find.textContaining('bob@example.com'), findsWidgets);
      expect(find.textContaining('Weekly Status Update'), findsWidgets);
      expect(find.textContaining('Here is our weekly summary.'), findsWidgets);

      await tester.tap(find.byKey(const Key('action_edit_prop-draft-1')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('action_edit_field_to_prop-draft-1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('action_edit_field_cc_prop-draft-1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('action_edit_field_subject_prop-draft-1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('action_edit_field_body_prop-draft-1')),
        findsOneWidget,
      );

      await tester.enterText(
        find.byKey(const Key('action_edit_field_cc_prop-draft-1')),
        '',
      );
      await tester.enterText(
        find.byKey(const Key('action_edit_field_subject_prop-draft-1')),
        'Updated Weekly Status',
      );
      await tester.enterText(
        find.byKey(const Key('action_edit_field_body_prop-draft-1')),
        'Hi Alice,\nUpdated summary attached.',
      );

      await tester.tap(
        find.byKey(const Key('action_edit_confirm_prop-draft-1')),
      );
      await tester.pumpAndSettle();

      expect(editedPayload, isNotNull);
      expect(editedPayload!['to'], 'alice@example.com');
      expect(editedPayload!['cc'], isNull);
      expect(editedPayload!['subject'], 'Updated Weekly Status');
      expect(editedPayload!['body'], 'Hi Alice,\nUpdated summary attached.');
      expect(editedPayload!['thread_id'], 'thr-99');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ApprovalActionCard highlights send_email as high-risk external action and validates required To and Subject at 360x800 light',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(360, 800));
      Map<String, dynamic>? editedPayload;

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: ApprovalActionCard(
                proposalId: 'prop-send-1',
                actionType: 'send_email',
                title: 'Send Email',
                riskLevel: 'high',
                payload: const {
                  'to': 'client@example.com',
                  'subject': 'Invoice #42',
                  'body': 'Please find the invoice attached.',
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

      expect(find.textContaining('Send Email'), findsWidgets);
      expect(find.textContaining('client@example.com'), findsWidgets);
      expect(find.textContaining('Invoice #42'), findsWidgets);

      await tester.tap(find.byKey(const Key('action_edit_prop-send-1')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('action_edit_field_to_prop-send-1')),
        '   ',
      );
      await tester.tap(
        find.byKey(const Key('action_edit_confirm_prop-send-1')),
      );
      await tester.pumpAndSettle();

      expect(editedPayload, isNull);
      expect(
        find.byKey(const Key('action_edit_field_to_prop-send-1')),
        findsOneWidget,
      );

      await tester.enterText(
        find.byKey(const Key('action_edit_field_to_prop-send-1')),
        'billing@example.com',
      );
      await tester.tap(
        find.byKey(const Key('action_edit_confirm_prop-send-1')),
      );
      await tester.pumpAndSettle();

      expect(editedPayload, isNotNull);
      expect(editedPayload!['to'], 'billing@example.com');
      expect(editedPayload!['subject'], 'Invoice #42');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ExecutedActionStrip formats human-friendly labels for create_email_draft and send_email',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  ExecutedActionStrip(
                    proposalId: 'exec-draft-1',
                    actionType: 'create_email_draft',
                    summary: 'Drafted email to alice@example.com',
                    canUndo: false,
                    status: 'executed',
                    onUndo: () async {},
                  ),
                  const SizedBox(height: 12),
                  ExecutedActionStrip(
                    proposalId: 'exec-send-1',
                    actionType: 'send_email',
                    summary: 'Sent email to client@example.com',
                    canUndo: false,
                    status: 'executed',
                    onUndo: () async {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Email Draft Created'), findsOneWidget);
      expect(find.textContaining('Email Sent'), findsOneWidget);
      expect(find.byKey(const Key('action_undo_exec-draft-1')), findsNothing);
      expect(find.byKey(const Key('action_undo_exec-send-1')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ProfileScreen manual Refresh button updates Connected Accounts status and notifies workspace mutation',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      Map<String, dynamic>? gmailConnection;
      var integrationGets = 0;
      var workspaceMutated = 0;

      final client = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'GET' && path == '/api/v1/integrations') {
          integrationGets += 1;
          return http.Response(
            jsonEncode({
              'items': sampleCatalog(gmailConnection: gmailConnection),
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
        onWorkspaceMutated: () => workspaceMutated += 1,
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

      expect(integrationGets, 1);

      final refreshBtn = find.byKey(const Key('connected_accounts_refresh_btn'));
      await tester.scrollUntilVisible(
        refreshBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(refreshBtn, findsOneWidget);

      gmailConnection = {
        'id': 'conn-gmail-1',
        'provider': 'gmail',
        'auth_type': 'oauth2',
        'status': 'connected',
        'account_label': 'owner@gmail.com',
        'scopes': ['https://www.googleapis.com/auth/gmail.modify'],
        'has_refresh_token': true,
        'expires_at': '2026-12-23T10:00:00Z',
        'last_error': null,
        'created_at': '2026-12-22T10:00:00Z',
        'updated_at': '2026-12-22T10:00:00Z',
      };

      await tester.tap(refreshBtn);
      await tester.pumpAndSettle();

      expect(integrationGets, 2);
      expect(workspaceMutated, 1);
      expect(find.text('owner@gmail.com'), findsOneWidget);
      expect(
        find.byKey(const Key('integration_disconnect_btn_gmail')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ProfileScreen auto-refreshes Connected Accounts on AppLifecycleState.resumed after OAuth connect',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      Map<String, dynamic>? gmailConnection;
      var integrationGets = 0;
      var workspaceMutated = 0;

      final client = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'GET' && path == '/api/v1/integrations') {
          integrationGets += 1;
          return http.Response(
            jsonEncode({
              'items': sampleCatalog(gmailConnection: gmailConnection),
            }),
            200,
          );
        }
        if (request.method == 'GET' &&
            path == '/api/v1/integrations/gmail/authorize') {
          return http.Response(
            jsonEncode({
              'provider': 'gmail',
              'authorization_url':
                  'https://accounts.google.com/o/oauth2/v2/auth?state=gmail-state-1',
              'state': 'gmail-state-1',
              'expires_in': 600,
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
        onWorkspaceMutated: () => workspaceMutated += 1,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(
            body: ProfileScreen(
              controller: controller,
              authController: auth,
              onOpenExternalUrl: (_) async => true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final gmailOauthBtn = find.byKey(const Key('integration_oauth_btn_gmail'));
      await tester.scrollUntilVisible(
        gmailOauthBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(gmailOauthBtn);
      await tester.pumpAndSettle();

      // Simulate user completing OAuth in Chrome and returning to JARVIS
      gmailConnection = {
        'id': 'conn-gmail-2',
        'provider': 'gmail',
        'auth_type': 'oauth2',
        'status': 'connected',
        'account_label': 'user@gmail.com',
        'scopes': ['https://www.googleapis.com/auth/gmail.modify'],
        'has_refresh_token': true,
        'expires_at': '2026-12-23T10:00:00Z',
        'last_error': null,
        'created_at': '2026-12-22T10:00:00Z',
        'updated_at': '2026-12-22T10:00:00Z',
      };

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(integrationGets, 2);
      expect(workspaceMutated, 1);
      expect(find.text('user@gmail.com'), findsOneWidget);
      expect(
        find.byKey(const Key('integration_disconnect_btn_gmail')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ProfileScreen ignores AppLifecycleState.resumed when no OAuth flow was started',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      var integrationGets = 0;

      final client = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'GET' && path == '/api/v1/integrations') {
          integrationGets += 1;
          return http.Response(
            jsonEncode({'items': sampleCatalog()}),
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
            body: ProfileScreen(controller: controller, authController: auth),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(integrationGets, 1);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(integrationGets, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Hold-out: ApprovalActionCard rejects CRLF in Subject after JSON-to-Fields switch and clears empty BCC to null',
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
                proposalId: 'prop-crlf-1',
                actionType: 'send_email',
                title: 'Send Email',
                riskLevel: 'high',
                payload: const {
                  'to': 'alice@example.com',
                  'bcc': 'audit@example.com',
                  'subject': 'Normal Subject',
                  'body': 'Line 1\nLine 2',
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

      await tester.tap(find.byKey(const Key('action_edit_prop-crlf-1')));
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('action_edit_mode_json_prop-crlf-1')),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('action_edit_payload_field_prop-crlf-1')),
        jsonEncode({
          'to': 'alice@example.com',
          'bcc': '',
          'subject': 'Injected\r\nBcc: evil@example.com',
          'body': 'Line 1\nLine 2',
        }),
      );
      await tester.tap(
        find.byKey(const Key('action_edit_mode_fields_prop-crlf-1')),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('action_edit_confirm_prop-crlf-1')),
      );
      await tester.pumpAndSettle();

      expect(editedPayload, isNull);
      expect(find.textContaining('without line breaks'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('action_edit_field_subject_prop-crlf-1')),
        'Clean Subject',
      );
      await tester.tap(
        find.byKey(const Key('action_edit_confirm_prop-crlf-1')),
      );
      await tester.pumpAndSettle();

      expect(editedPayload, isNotNull);
      expect(editedPayload!['subject'], 'Clean Subject');
      expect(editedPayload!['bcc'], isNull);
      expect(editedPayload!['body'], 'Line 1\nLine 2');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Hold-out: ProfileScreen manual refresh tolerates HTTP 503 without wiping catalog or showing error banner',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      var failNextRefresh = false;
      var workspaceMutated = 0;

      final client = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'GET' && path == '/api/v1/integrations') {
          if (failNextRefresh) {
            return http.Response('Upstream Unavailable', 503);
          }
          return http.Response(
            jsonEncode({
              'items': sampleCatalog(
                gmailConnection: {
                  'id': 'conn-gmail-keep',
                  'provider': 'gmail',
                  'auth_type': 'oauth2',
                  'status': 'connected',
                  'account_label': 'keep@gmail.com',
                  'scopes': ['https://www.googleapis.com/auth/gmail.modify'],
                  'has_refresh_token': true,
                  'expires_at': '2026-12-23T10:00:00Z',
                  'last_error': null,
                  'created_at': '2026-12-22T10:00:00Z',
                  'updated_at': '2026-12-22T10:00:00Z',
                },
              ),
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
        onWorkspaceMutated: () => workspaceMutated += 1,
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

      failNextRefresh = true;
      final refreshBtn = find.byKey(const Key('connected_accounts_refresh_btn'));
      await tester.scrollUntilVisible(
        refreshBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(refreshBtn);
      await tester.pumpAndSettle();

      expect(controller.errorMessage, isNull);
      expect(workspaceMutated, 0);
      expect(find.text('keep@gmail.com'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Hold-out: OAuth resume auto-refresh fires only once and ignores subsequent resumes',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      var integrationGets = 0;

      final client = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'GET' && path == '/api/v1/integrations') {
          integrationGets += 1;
          return http.Response(jsonEncode({'items': sampleCatalog()}), 200);
        }
        if (request.method == 'GET' &&
            path == '/api/v1/integrations/gmail/authorize') {
          return http.Response(
            jsonEncode({
              'provider': 'gmail',
              'authorization_url':
                  'https://accounts.google.com/o/oauth2/v2/auth?state=once-1',
              'state': 'once-1',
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
              onOpenExternalUrl: (_) async => true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final gmailOauthBtn = find.byKey(const Key('integration_oauth_btn_gmail'));
      await tester.scrollUntilVisible(
        gmailOauthBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(gmailOauthBtn);
      await tester.pumpAndSettle();

      void cycleResume() {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      }

      cycleResume();
      await tester.pumpAndSettle();
      expect(integrationGets, 2);

      cycleResume();
      await tester.pumpAndSettle();
      expect(integrationGets, 2);
      expect(tester.takeException(), isNull);
    },
  );
}
