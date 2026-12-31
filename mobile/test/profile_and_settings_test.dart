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
import 'package:jarvis_mobile/features/profile/memory_page.dart';
import 'package:jarvis_mobile/features/profile/settings_screen.dart';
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

  test('AuthController persists ThemeMode across bootstrap and clearTokens keeps preference', () async {
    final storage = MemoryTokenStorage(initialServerUrl: 'https://jarvis.home.lan:8000');
    final client = MockClient((request) async => http.Response('Not Found', 404));
    final api = JarvisApiClient(storage: storage, httpClient: client);

    final controller1 = AuthController(apiClient: api, storage: storage);
    controller1.setThemeMode(ThemeMode.dark);
    expect(await storage.readThemeMode(), 'dark');

    await storage.clearTokens();
    expect(await storage.readThemeMode(), 'dark');

    final controller2 = AuthController(apiClient: api, storage: storage);
    await controller2.bootstrap();
    expect(controller2.themeMode, ThemeMode.dark);

    controller2.toggleThemeMode(Brightness.dark);
    expect(controller2.themeMode, ThemeMode.light);
    expect(await storage.readThemeMode(), 'light');
  });

  testWidgets('ProfileScreen manages Personal Memory CRUD, filter, search, and toggle at 390x844 dark', (
    WidgetTester tester,
  ) async {
    await setViewport(tester, const Size(390, 844));
    final storage = MemoryTokenStorage(
      initialServerUrl: 'https://jarvis.home.lan:8000',
      initialAccessToken: 'tok-1',
      initialRefreshToken: 'ref-1',
    );

    final memories = <Map<String, dynamic>>[
      {
        'id': 'm-1',
        'user_id': 'u-1',
        'category': 'profile',
        'content': 'Prefers concise bullet replies in ID/EN',
        'tags': ['style'],
        'is_active': true,
        'source_message_id': null,
        'created_at': '2026-12-05T08:00:00Z',
        'updated_at': '2026-12-05T08:00:00Z',
      },
      {
        'id': 'm-2',
        'user_id': 'u-1',
        'category': 'contextual',
        'content': 'Old laptop benchmark notes',
        'tags': <String>[],
        'is_active': false,
        'source_message_id': null,
        'created_at': '2026-12-04T08:00:00Z',
        'updated_at': '2026-12-04T08:00:00Z',
      },
    ];
    var toggledActive = true;
    var deletedMemoryId = '';

    final client = MockClient((request) async {
      final path = request.url.path;
      if (request.method == 'GET' && path == '/api/v1/memories') {
        return http.Response(jsonEncode({'items': memories, 'total': memories.length}), 200);
      }
      if (request.method == 'POST' && path == '/api/v1/memories') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final created = {
          'id': 'm-new',
          'user_id': 'u-1',
          'category': body['category'],
          'content': body['content'],
          'tags': body['tags'] ?? <String>[],
          'is_active': true,
          'source_message_id': null,
          'created_at': '2026-12-05T09:00:00Z',
          'updated_at': '2026-12-05T09:00:00Z',
        };
        memories.insert(0, created);
        return http.Response(jsonEncode(created), 201);
      }
      if (request.method == 'PATCH' && path == '/api/v1/memories/m-1') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        toggledActive = body['is_active'] as bool;
        final idx = memories.indexWhere((m) => m['id'] == 'm-1');
        memories[idx]['is_active'] = toggledActive;
        return http.Response(jsonEncode(memories[idx]), 200);
      }
      if (request.method == 'DELETE' && path == '/api/v1/memories/m-2') {
        deletedMemoryId = 'm-2';
        memories.removeWhere((m) => m['id'] == 'm-2');
        return http.Response('', 204);
      }
      if (path == '/api/v1/llm-configs') {
        return http.Response(jsonEncode({'items': <Map<String, dynamic>>[]}), 200);
      }
      if (path == '/api/v1/preferences') {
        return http.Response(
          jsonEncode({
            'timezone': 'Asia/Makassar',
            'language': 'en',
            'autonomy_rules': {'create_task': 4, 'delete_task': 3},
            'quiet_hours': null,
            'proactivity_level': 'balanced',
            'updated_at': '2026-12-05T08:00:00Z',
          }),
          200,
        );
      }
      if (path == '/api/v1/audit-logs') {
        return http.Response(
          jsonEncode({'items': <Map<String, dynamic>>[], 'total': 0, 'limit': 50, 'offset': 0}),
          200,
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
        home: Scaffold(
          body: MemoryPage(controller: profileController),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Prefers concise bullet replies in ID/EN'), findsOneWidget);
    expect(find.text('Old laptop benchmark notes'), findsOneWidget);

    // One that the chat added since the start of the app.
    memories.insert(0, {
      ...memories.first,
      'id': 'm-chat',
      'content': 'Added in the chat',
    });
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: MemoryPage(controller: profileController)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Added in the chat'), findsOneWidget);
    memories.removeAt(0);
    await profileController.loadMemories();
    await tester.pumpAndSettle();

    // Filter by profile category
    await tester.tap(find.byKey(const Key('profile_memory_filter_profile')));
    await tester.pumpAndSettle();
    expect(find.text('Prefers concise bullet replies in ID/EN'), findsOneWidget);
    expect(find.text('Old laptop benchmark notes'), findsNothing);

    // Reset filter to All
    await tester.tap(find.byKey(const Key('profile_memory_filter_all')));
    await tester.pumpAndSettle();

    // Toggle memory active switch
    await tester.tap(find.byKey(const Key('profile_memory_switch_m-1')));
    await tester.pumpAndSettle();
    expect(toggledActive, isFalse);

    // Delete m-2
    await tester.tap(find.byKey(const Key('profile_memory_m-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('memory_delete_button')));
    await tester.pumpAndSettle();
    expect(deletedMemoryId, isEmpty);
    await tester.tap(find.byKey(const Key('confirm_delete_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('memory_content_field')), findsNothing);
    expect(deletedMemoryId, 'm-2');

    // Add memory via + Add modal
    await tester.ensureVisible(find.byKey(const Key('profile_add_memory_button')));
    await tester.tap(find.byKey(const Key('profile_add_memory_button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('memory_content_field')),
      'Works in WITA UTC+8',
    );
    await tester.ensureVisible(find.byKey(const Key('memory_submit_button')));
    await tester.tap(find.byKey(const Key('memory_submit_button')));
    await tester.pumpAndSettle();

    expect(find.text('Works in WITA UTC+8'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ProfileScreen saves BYOK slot, tests connection, toggles autonomy, and opens audit log at 360x800 light', (
    WidgetTester tester,
  ) async {
    await setViewport(tester, const Size(360, 800));
    final storage = MemoryTokenStorage(
      initialServerUrl: 'https://jarvis.home.lan:8000',
      initialAccessToken: 'tok-1',
      initialRefreshToken: 'ref-1',
    );

    final slots = <Map<String, dynamic>>[
      {
        'slot': 'smart',
        'provider': 'gemini',
        'model_name': 'gemini-2.5-flash',
        'base_url': null,
        'masked_api_key': '****8899',
        'has_api_key': true,
        'source': 'db',
        'is_active': true,
      },
      {
        'slot': 'fast',
        'provider': 'ollama',
        'model_name': 'llama3.2',
        'base_url': 'http://localhost:11434/v1',
        'masked_api_key': '',
        'has_api_key': false,
        'source': 'db',
        'is_active': true,
      },
    ];
    final autonomyRules = <String, int>{
      'create_task': 4,
      'update_task': 4,
      'create_reminder': 4,
      'delete_task': 3,
      'propose_task_breakdown': 3,
      'save_memory_implicit': 3,
      'delete_memory': 3,
    };
    var savedModel = '';
    var testedSlot = '';

    final client = MockClient((request) async {
      final path = request.url.path;
      if (path == '/api/v1/memories') {
        return http.Response(jsonEncode({'items': <Map<String, dynamic>>[], 'total': 0}), 200);
      }
      if (request.method == 'GET' && path == '/api/v1/llm-configs') {
        return http.Response(jsonEncode({'items': slots}), 200);
      }
      if (request.method == 'PUT' && path == '/api/v1/llm-configs/smart') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        savedModel = body['model_name'] as String;
        slots[0] = {
          'slot': 'smart',
          'provider': body['provider'],
          'model_name': savedModel,
          'base_url': body['base_url'],
          'masked_api_key': '****1234',
          'has_api_key': true,
          'source': 'db',
          'is_active': true,
        };
        return http.Response(jsonEncode(slots[0]), 200);
      }
      if (request.method == 'POST' && path == '/api/v1/llm-configs/smart/test') {
        testedSlot = 'smart';
        return http.Response(
          jsonEncode({
            'ok': true,
            'slot': 'smart',
            'provider': 'gemini',
            'model_name': slots[0]['model_name'],
            'source': 'db',
            'latency_ms': 142,
            'message': 'Connection verified',
          }),
          200,
        );
      }
      if (request.method == 'GET' && path == '/api/v1/preferences') {
        return http.Response(
          jsonEncode({
            'timezone': 'Asia/Makassar',
            'language': 'en',
            'autonomy_rules': autonomyRules,
            'quiet_hours': null,
            'proactivity_level': 'balanced',
            'updated_at': '2026-12-05T08:00:00Z',
          }),
          200,
        );
      }
      if (request.method == 'PATCH' && path == '/api/v1/preferences') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final updates = body['autonomy_rules'] as Map<String, dynamic>;
        for (final entry in updates.entries) {
          autonomyRules[entry.key] = (entry.value as num).toInt();
        }
        return http.Response(
          jsonEncode({
            'timezone': 'Asia/Makassar',
            'language': 'en',
            'autonomy_rules': autonomyRules,
            'quiet_hours': null,
            'proactivity_level': 'balanced',
            'updated_at': '2026-12-05T09:00:00Z',
          }),
          200,
        );
      }
      if (request.method == 'GET' && path == '/api/v1/audit-logs') {
        return http.Response(
          jsonEncode({
            'items': [
              {
                'id': 'aud-1',
                'user_id': 'u-1',
                'actor': 'assistant',
                'action_type': 'create_task',
                'target_type': 'task',
                'target_id': 't-1',
                'status': 'executed',
                'details': {'title': 'Review audit log'},
                'created_at': '2026-12-05T09:30:00Z',
              },
            ],
            'total': 1,
            'limit': 50,
            'offset': 0,
          }),
          200,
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
        themeMode: ThemeMode.light,
        home: Scaffold(
          body: SettingsScreen(
            controller: profileController,
            authController: auth,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> open(String key) async {
      await tester.ensureVisible(find.byKey(Key(key)));
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
    }

    await open('settings_ai_model');
    await open('ai_all_settings');
    expect(find.textContaining('gemini-2.5-flash'), findsOneWidget);
    expect(find.textContaining('****8899'), findsOneWidget);

    // Edit smart slot
    await tester.ensureVisible(find.byKey(const Key('profile_edit_slot_smart')));
    await tester.tap(find.byKey(const Key('profile_edit_slot_smart')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('llm_model_field')), 'gemini-2.5-pro');
    await tester.ensureVisible(find.byKey(const Key('llm_save_button')));
    await tester.tap(find.byKey(const Key('llm_save_button')));
    await tester.pumpAndSettle();
    expect(savedModel, 'gemini-2.5-pro');

    // Run Test Ping on smart slot
    await tester.ensureVisible(find.byKey(const Key('profile_test_smart_button')));
    await tester.tap(find.byKey(const Key('profile_test_smart_button')));
    await tester.pumpAndSettle();
    expect(testedSlot, 'smart');
    expect(find.textContaining('142 ms'), findsOneWidget);

    // Toggle autonomy rule create_task from 4 -> 3
    for (var i = 0; i < 2; i++) {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    await open('settings_permissions');
    await tester.ensureVisible(find.byKey(const Key('autonomy_rule_create_task')));
    await tester.tap(find.byKey(const Key('autonomy_rule_create_task')));
    await tester.pumpAndSettle();
    expect(autonomyRules['create_task'], 3);

    // Open the history
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await open('settings_history');
    expect(find.text('Create a task'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('JarvisApp Settings page toggles Dark/Light theme and signs out to AuthGateScreen', (
    WidgetTester tester,
  ) async {
    await setViewport(tester, const Size(390, 844));
    final storage = MemoryTokenStorage(
      initialServerUrl: 'https://jarvis.home.lan:8000',
      initialAccessToken: 'tok-live',
      initialRefreshToken: 'ref-live',
    );
    var loggedOut = false;

    final client = MockClient((request) async {
      final path = request.url.path;
      if (path == '/api/v1/auth/me') {
        return http.Response(
          jsonEncode({
            'id': 'u-1',
            'email': 'alex@home.lan',
            'username': 'alex',
            'role': 'owner',
            'is_active': true,
            'created_at': '2026-12-05T08:00:00Z',
          }),
          200,
        );
      }
      if (path == '/api/v1/auth/logout') {
        loggedOut = true;
        return http.Response(jsonEncode({'status': 'logged_out'}), 200);
      }
      if (path == '/api/v1/dashboard/summary') {
        return http.Response(
          jsonEncode({
            'today_tasks': <Map<String, dynamic>>[],
            'overdue_count': 0,
            'upcoming_reminders': <Map<String, dynamic>>[],
            'pending_approvals_count': 0,
            'active_memories_count': 0,
          }),
          200,
        );
      }
      if (path == '/api/v1/preferences') {
        return http.Response(
          jsonEncode({
            'timezone': 'UTC',
            'language': 'en',
            'autonomy_rules': {'create_task': 4, 'delete_task': 3},
            'quiet_hours': null,
            'proactivity_level': 'balanced',
            'updated_at': '2026-12-05T08:00:00Z',
          }),
          200,
        );
      }
      if (path == '/api/v1/audit-logs') {
        return http.Response(
          jsonEncode({'items': <Map<String, dynamic>>[], 'total': 0, 'limit': 50, 'offset': 0}),
          200,
        );
      }
      return http.Response(jsonEncode({'items': <Map<String, dynamic>>[], 'total': 0}), 200);
    });

    final api = JarvisApiClient(storage: storage, httpClient: client);
    final auth = AuthController(
      apiClient: api,
      storage: storage,
      initialThemeMode: ThemeMode.dark,
    );

    await tester.pumpWidget(JarvisApp(authController: auth));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('home_open_settings')));
    await tester.pumpAndSettle();

    // Toggle Dark -> Light
    await tester.tap(find.byKey(const Key('settings_theme')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('choice_light')));
    await tester.pumpAndSettle();
    expect(auth.themeMode, ThemeMode.light);
    expect(await storage.readThemeMode(), 'light');

    await tester.tap(find.byKey(const Key('settings_accent')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('choice_green')));
    await tester.pumpAndSettle();
    expect(auth.accent, JarvisAccent.green);
    expect(await storage.readLook(), contains('"accent":"green"'));
    expect(find.text('Green'), findsOneWidget);
    final settings = tester.element(find.byKey(const Key('settings_accent')));
    expect(
      settings.jarvis.brandAccent,
      JarvisAccent.green.tokens(Brightness.light).brandAccent,
    );

    // Sign Out -> returns to AuthGateScreen
    await tester.tap(find.byKey(const Key('settings_account')));
    await tester.pumpAndSettle();
    final signOutBtn = find.byKey(const Key('profile_sign_out_button'));
    await tester.ensureVisible(signOutBtn);
    await tester.pumpAndSettle();
    await tester.tap(signOutBtn);
    await tester.pumpAndSettle();

    expect(loggedOut, isTrue);
    expect(find.byKey(const Key('auth_server_url_field')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
