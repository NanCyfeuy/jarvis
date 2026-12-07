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
import 'package:jarvis_mobile/features/chat/chat_controller.dart';
import 'package:jarvis_mobile/features/chat/chat_screen.dart';
import 'package:jarvis_mobile/features/home/home_controller.dart';
import 'package:jarvis_mobile/features/home/home_screen.dart';
import 'package:jarvis_mobile/features/profile/profile_controller.dart';
import 'package:jarvis_mobile/features/profile/profile_screen.dart';
import 'package:jarvis_mobile/features/tasks/tasks_controller.dart';
import 'package:jarvis_mobile/features/tasks/tasks_screen.dart';

String _localClock(DateTime utcDt) {
  final local = utcDt.toLocal();
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return '$hh:$mm';
}

String _localDateTime(DateTime utcDt) {
  final local = utcDt.toLocal();
  final month = local.month.toString().padLeft(2, '0');
  final day = local.day.toString().padLeft(2, '0');
  return '${local.year}-$month-$day ${_localClock(utcDt)}';
}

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
    'HomeScreen displays local timestamps and honest smart slot status pill',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final dueUtc = DateTime.utc(2026, 12, 10, 1, 15);
      final remindUtc = DateTime.utc(2026, 12, 10, 2, 30);
      var openedAiSettings = false;

      final storage = MemoryTokenStorage(
        initialServerUrl: 'https://jarvis.home.lan:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      final client = MockClient((request) async {
        if (request.url.path == '/api/v1/dashboard/summary') {
          return http.Response(
            jsonEncode({
              'today_tasks': [
                {
                  'id': 't-local',
                  'user_id': 'u-1',
                  'title': 'Morning standup prep',
                  'description': null,
                  'status': 'todo',
                  'priority': 'high',
                  'due_at': dueUtc.toIso8601String(),
                  'project_tag': 'ops',
                  'parent_task_id': null,
                  'created_at': '2026-12-05T08:00:00Z',
                  'updated_at': '2026-12-05T08:00:00Z',
                },
              ],
              'overdue_count': 0,
              'upcoming_reminders': [
                {
                  'id': 'r-local',
                  'user_id': 'u-1',
                  'task_id': null,
                  'title': 'Check server backup',
                  'remind_at': remindUtc.toIso8601String(),
                  'status': 'scheduled',
                  'recurrence_rule': null,
                  'created_at': '2026-12-05T08:00:00Z',
                  'updated_at': '2026-12-05T08:00:00Z',
                },
              ],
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
        return http.Response('Not Found', 404);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final controller = HomeController(apiClient: api);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          darkTheme: JarvisTheme.dark(),
          themeMode: ThemeMode.dark,
          home: Scaffold(
            body: HomeScreen(
              controller: controller,
              onOpenAiSettings: () => openedAiSettings = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining(_localClock(dueUtc)), findsOneWidget);
      expect(find.textContaining(_localClock(remindUtc)), findsOneWidget);

      if (dueUtc.toLocal().timeZoneOffset != Duration.zero) {
        expect(find.textContaining('01:15'), findsNothing);
      }

      expect(find.byKey(const Key('home_slot_status_pill')), findsOneWidget);
      expect(find.text('Setup AI'), findsOneWidget);
      expect(find.text('AI Ready'), findsNothing);

      await tester.tap(find.byKey(const Key('home_slot_status_pill')));
      await tester.pumpAndSettle();
      expect(openedAiSettings, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'TasksScreen and Profile Audit Log display timestamps in device local time',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final futureUtc = DateTime.utc(2028, 3, 15, 1, 45);
      final auditUtc = DateTime.utc(2026, 12, 5, 1, 20);

      final storage = MemoryTokenStorage(
        initialServerUrl: 'https://jarvis.home.lan:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      final client = MockClient((request) async {
        if (request.url.path == '/api/v1/tasks') {
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'id': 't-1',
                  'user_id': 'u-1',
                  'title': 'Timezone verification task',
                  'description': null,
                  'status': 'todo',
                  'priority': 'medium',
                  'due_at': futureUtc.toIso8601String(),
                  'project_tag': null,
                  'parent_task_id': null,
                  'created_at': '2026-12-05T08:00:00Z',
                  'updated_at': '2026-12-05T08:00:00Z',
                },
              ],
              'total': 1,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/reminders') {
          return http.Response(
            jsonEncode({'items': <dynamic>[], 'total': 0}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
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
        if (request.url.path == '/api/v1/preferences') {
          return http.Response(
            jsonEncode({
              'timezone': 'Asia/Makassar',
              'language': 'en',
              'autonomy_rules': {'create_task': 4},
              'quiet_hours': null,
              'proactivity_level': 'balanced',
              'updated_at': '2026-12-05T08:00:00Z',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/audit-logs') {
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'id': 'a-1',
                  'user_id': 'u-1',
                  'actor': 'assistant',
                  'action_type': 'create_task',
                  'target_type': 'task',
                  'target_id': 't-1',
                  'status': 'executed',
                  'details': <String, dynamic>{},
                  'created_at': auditUtc.toIso8601String(),
                },
              ],
              'total': 1,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('Not Found', 404);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final tasksController = TasksController(
        apiClient: api,
        notificationScheduler: InMemoryReminderNotificationScheduler(),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          darkTheme: JarvisTheme.dark(),
          themeMode: ThemeMode.dark,
          home: Scaffold(body: TasksScreen(controller: tasksController)),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining(_localDateTime(futureUtc)), findsOneWidget);
      if (futureUtc.toLocal().timeZoneOffset != Duration.zero) {
        expect(find.textContaining('2028-03-15 01:45'), findsNothing);
      }

      final authController = AuthController(apiClient: api, storage: storage);
      final profileController = ProfileController(apiClient: api);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          darkTheme: JarvisTheme.dark(),
          themeMode: ThemeMode.dark,
          home: Scaffold(
            body: ProfileScreen(
              controller: profileController,
              authController: authController,
              initiallyShowAdvanced: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const Key('profile_audit_log_button')),
      );
      await tester.tap(find.byKey(const Key('profile_audit_log_button')));
      await tester.pumpAndSettle();

      expect(find.textContaining(_localDateTime(auditUtc)), findsOneWidget);
      if (auditUtc.toLocal().timeZoneOffset != Duration.zero) {
        expect(find.textContaining('2026-12-05 01:20'), findsNothing);
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AuthGateScreen resets stale server check when server URL is edited',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage();
      final client = MockClient((request) async {
        if (request.url.path == '/health') {
          return http.Response(
            jsonEncode({'status': 'ok', 'version': '0.1.0', 'db': 'sqlite'}),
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
      final authController = AuthController(apiClient: api, storage: storage);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          darkTheme: JarvisTheme.dark(),
          themeMode: ThemeMode.dark,
          home: AuthGateScreen(controller: authController),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('auth_server_url_field')),
        'https://server-a.home.lan:8000',
      );
      await tester.tap(find.byKey(const Key('auth_check_server_button')));
      await tester.pumpAndSettle();

      expect(authController.authStatus, isNotNull);
      expect(find.textContaining('Healthy ·'), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('auth_server_url_field')),
        'https://server-b.home.lan:8000',
      );
      await tester.pumpAndSettle();

      expect(authController.authStatus, isNull);
      expect(authController.healthStatus, isNull);
      expect(find.textContaining('Healthy ·'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ChatScreen auto-scrolls to bottom when new streamed messages arrive',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'https://jarvis.home.lan:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );

      final initialMessages = List<Map<String, dynamic>>.generate(14, (i) {
        return {
          'id': 'm-$i',
          'conversation_id': 'c-1',
          'role': i.isEven ? 'user' : 'assistant',
          'content':
              'Historical message line $i with enough vertical content to exceed the viewport height cleanly.',
          'metadata': <String, dynamic>{},
          'created_at': '2026-12-05T09:${i.toString().padLeft(2, '0')}:00Z',
        };
      });

      final client = MockClient.streaming((request, bodyStream) async {
        if (request.url.path == '/api/v1/conversations' &&
            request.method == 'GET') {
          final payload = jsonEncode({
            'items': [
              {
                'id': 'c-1',
                'user_id': 'u-1',
                'title': 'Long Chat',
                'last_message_at': '2026-12-05T09:14:00Z',
                'created_at': '2026-12-05T09:00:00Z',
                'updated_at': '2026-12-05T09:14:00Z',
              },
            ],
            'total': 1,
          });
          return http.StreamedResponse(
            Stream<List<int>>.value(utf8.encode(payload)),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/conversations/c-1' &&
            request.method == 'GET') {
          final payload = jsonEncode({
            'id': 'c-1',
            'user_id': 'u-1',
            'title': 'Long Chat',
            'last_message_at': '2026-12-05T09:14:00Z',
            'created_at': '2026-12-05T09:00:00Z',
            'updated_at': '2026-12-05T09:14:00Z',
            'messages': initialMessages,
            'total_messages': initialMessages.length,
          });
          return http.StreamedResponse(
            Stream<List<int>>.value(utf8.encode(payload)),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/conversations/c-1/messages' &&
            request.method == 'POST') {
          await bodyStream.bytesToString();
          const sse =
              'event: message_start\n'
              'data: {"message_id":"m-new"}\n\n'
              'event: token\n'
              'data: {"delta":"Final streamed answer at bottom."}\n\n'
              'event: done\n'
              'data: {"message_id":"m-new"}\n\n';
          return http.StreamedResponse(
            Stream<List<int>>.value(utf8.encode(sse)),
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }
        return http.StreamedResponse(
          Stream<List<int>>.value(utf8.encode('Not Found')),
          404,
        );
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final chatController = ChatController(apiClient: api);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          darkTheme: JarvisTheme.dark(),
          themeMode: ThemeMode.dark,
          home: Scaffold(body: ChatScreen(controller: chatController)),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('chat_input_field')),
        'Scroll me down',
      );
      await tester.tap(find.byKey(const Key('chat_send_button')));
      await tester.pumpAndSettle();

      final listFinder = find.byType(ListView);
      expect(listFinder, findsOneWidget);
      final scrollable = tester.state<ScrollableState>(
        find.descendant(of: listFinder, matching: find.byType(Scrollable)),
      );
      expect(scrollable.position.maxScrollExtent, greaterThan(0));
      expect(
        scrollable.position.pixels,
        greaterThanOrEqualTo(scrollable.position.maxScrollExtent - 24),
      );
      expect(find.text('Final streamed answer at bottom.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
