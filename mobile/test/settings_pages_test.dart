import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/network/server_messages.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/core/utils/action_labels.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/profile/permissions_page.dart';
import 'package:jarvis_mobile/features/profile/profile_controller.dart';
import 'package:jarvis_mobile/features/profile/settings_screen.dart';

void main() {
  late Map<String, dynamic> preferences;
  late List<Map<String, dynamic>> patches;
  int? refusal;

  setUp(() {
    refusal = null;
    patches = [];
    preferences = {
      'timezone': 'Asia/Makassar',
      'language': 'en',
      'autonomy_rules': {'create_task': 4},
      'quiet_hours': null,
      'proactivity_level': 'balanced',
      'updated_at': '2026-12-26T02:00:00Z',
    };
    addTearDown(() => appLanguage.value = AppLanguage.en);
  });

  http.Response reply(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path.replaceFirst('/api/v1', '');
    if (request.method == 'POST' && path == '/memories') {
      return reply({
        'error': {'code': 'INVALID', 'message': 'Too long'},
      }, 422);
    }
    if (path == '/auth/me') {
      return reply({
        'id': 'u-1',
        'email': 'sam@example.com',
        'username': 'sam',
        'role': 'owner',
        'is_active': true,
        'created_at': '2026-12-05T08:00:00Z',
      });
    }
    if (path == '/preferences') {
      if (request.method == 'PATCH') {
        if (refusal != null) {
          return reply({
            'error': {'code': 'INVALID', 'message': 'Unknown time zone'},
          }, refusal!);
        }
        final changes = jsonDecode(request.body) as Map<String, dynamic>;
        patches.add(changes);
        preferences = {...preferences, ...changes};
      }
      return reply(preferences);
    }
    if (path == '/llm-configs') {
      return reply({
        'items': [
          {
            'slot': 'smart',
            'provider': 'gemini',
            'model_name': 'gemini-3.5-flash-lite',
            'masked_api_key': '****1234',
            'has_api_key': true,
            'source': 'db',
            'is_active': true,
          },
        ],
      });
    }
    if (path == '/memories') {
      return reply({
        'items': [
          {
            'id': 'm-1',
            'category': 'profile',
            'content': 'Likes short answers',
            'tags': ['style'],
            'is_active': true,
            'created_at': '2026-12-20T02:00:00Z',
            'updated_at': '2026-12-20T02:00:00Z',
          },
        ],
        'total': 1,
      });
    }
    if (path == '/integrations') {
      return reply({
        'items': [
          {
            'provider': 'gmail',
            'display_name': 'Gmail',
            'description': 'Mail',
            'auth_types': ['oauth2'],
            'oauth_family': 'google',
            'oauth_configured': false,
            'oauth_client_editable': true,
          },
          {
            'provider': 'google_calendar',
            'display_name': 'Google Calendar',
            'description': 'Events',
            'auth_types': ['oauth2', 'ics_url'],
            'oauth_family': 'google',
            'oauth_configured': true,
            'connection': {
              'id': 'c-1',
              'provider': 'google_calendar',
              'status': 'connected',
              'auth_type': 'ics_url',
              'account_label': 'Campus',
            },
          },
        ],
      });
    }
    if (path == '/audit-logs') {
      return reply({
        'items': [
          {
            'id': 'a-1',
            'actor': 'assistant',
            'action_type': 'create_task',
            'target_type': 'task',
            'status': 'executed',
            'created_at': '2026-12-26T02:00:00Z',
          },
        ],
        'total': 1,
      });
    }
    return reply({'items': <Object>[], 'total': 0});
  }

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final storage = MemoryTokenStorage(
      initialServerUrl: 'http://localhost:8000',
      initialAccessToken: 'tok',
      initialRefreshToken: 'ref',
    );
    final api = JarvisApiClient(
      storage: storage,
      httpClient: MockClient(handle),
    );
    final auth = AuthController(apiClient: api, storage: storage);
    addTearDown(auth.dispose);
    await auth.bootstrap();
    final profile = ProfileController(apiClient: api);
    addTearDown(profile.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: SettingsScreen(controller: profile, authController: auth),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  testWidgets('each row shows its value', (tester) async {
    await open(tester);
    for (final (row, value) in [
      ('account', 'sam@example.com'),
      ('language', 'English'),
      ('time_zone', 'Makassar'),
      ('ai_model', 'Ready'),
      ('permissions', 'Asks for some'),
      ('memory', '1'),
      ('suggestions', 'Balanced'),
      ('connections', 'Google Calendar'),
    ]) {
      expect(
        find.descendant(
          of: find.byKey(Key('settings_$row')),
          matching: find.text(value),
        ),
        findsOneWidget,
        reason: row,
      );
    }
  });

  testWidgets('the language is also the one JARVIS answers in', (tester) async {
    await open(tester);
    await tap(tester, 'settings_language');
    await tap(tester, 'choice_id');
    expect(appLanguage.value, AppLanguage.id);
    expect(patches, [
      {'language': 'id'},
    ]);
    expect(actionName('create_task'), 'Membuat tugas');
    expect(statusName('approved_and_executed'), 'Selesai');
    expect(actionName('some_new_action'), 'Some new action');
  });

  testWidgets('a refused time zone is explained and changes nothing', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, 'settings_time_zone');
    refusal = 422;
    await tester.enterText(
      find.byKey(const Key('pref_timezone_field')),
      'Asia/Nowhere',
    );
    await tap(tester, 'pref_timezone_save');
    expect(find.text('Unknown time zone'), findsOneWidget);
    expect(find.text('Asia/Nowhere'), findsOneWidget);
    expect(preferences['timezone'], 'Asia/Makassar');
  });

  test('errors of the server are told in the chosen language', () {
    expect(serverMessage('TASK_NOT_FOUND', 'Task not found'), 'Task not found');
    appLanguage.value = AppLanguage.id;
    expect(
      serverMessage('TASK_NOT_FOUND', 'Task not found'),
      'Tugas ini sudah tidak ada.',
    );
    expect(serverMessage('NEW_CODE', 'Something else'), 'Something else');
  });

  test('every permission has an Indonesian name', () {
    appLanguage.value = AppLanguage.id;
    for (final action in const [
      'create_task',
      'update_task',
      'delete_task',
      'propose_task_breakdown',
      'mark_habit',
      'start_focus',
      'set_grade',
      'create_reminder',
      'delete_reminder',
      'create_note',
      'update_note',
      'delete_note',
      'create_debt',
      'record_debt_payment',
      'split_bill',
      'delete_debt',
      'create_subscription',
      'mark_subscription',
      'write_journal',
      'log_water',
      'log_sleep',
      'log_weight',
      'add_cards',
      'save_memory_explicit',
      'save_memory_implicit',
      'delete_memory',
      'create_calendar_event',
      'update_calendar_event',
      'delete_calendar_event',
      'create_email_draft',
      'send_email',
      'record_transaction',
      'set_budget',
      'update_savings_goal',
      'delete_transaction',
      'record_workout',
      'create_workout',
      'update_workout',
      'create_habit',
      'update_habit',
      'add_events',
      'update_event',
      'delete_event',
      'add_classes',
      'update_class',
      'update_transaction',
      'control_focus',
      'update_reminder',
      'update_debt',
      'update_subscription',
      'update_card',
      'update_card_deck',
      'set_grade_target',
      'delete_card',
      'delete_sleep',
      'delete_weight',
    ]) {
      final words = action.replaceAll('_', ' ');
      expect(actionName(action).toLowerCase(), isNot(words), reason: action);
    }
  });

  testWidgets('a permission is on while JARVIS asks first', (tester) async {
    await open(tester);
    await tap(tester, 'settings_permissions');
    bool isOn(String action) => tester
        .widget<Switch>(
          find.descendant(
            of: find.byKey(Key('autonomy_rule_$action')),
            matching: find.byType(Switch),
          ),
        )
        .value;
    expect(find.byType(PermissionsPage), findsOneWidget);
    expect(isOn('create_task'), isFalse);
    expect(isOn('propose_task_breakdown'), isTrue);
    // Deleting asks in any case.
    expect(find.byKey(const Key('autonomy_rule_delete_task')), findsNothing);
    expect(find.textContaining('Deleting always asks'), findsOneWidget);
    await tap(tester, 'autonomy_rule_create_task');
    expect(isOn('create_task'), isTrue);
    expect(patches, [
      {
        'autonomy_rules': {'create_task': 3},
      },
    ]);
  });

  testWidgets('a refused memory keeps the form and says why', (tester) async {
    await open(tester);
    await tap(tester, 'settings_memory');
    await tap(tester, 'profile_add_memory_button');
    await tester.enterText(
      find.byKey(const Key('memory_content_field')),
      'Something',
    );
    await tap(tester, 'memory_submit_button');
    expect(
      find.descendant(
        of: find.byKey(const Key('memory_error')),
        matching: find.text('Too long'),
      ),
      findsOneWidget,
    );
  });

  for (final language in AppLanguage.values) {
    testWidgets('every page fits 320x640 with text scale 2.0 (${language.name})', (
      tester,
    ) async {
      appLanguage.value = language;
      await open(tester, size: const Size(320, 640), textScale: 2);
      expect(tester.takeException(), isNull);
      for (final page in [
        'account',
        'time_zone',
        'ai_model',
        'permissions',
        'memory',
        'suggestions',
        'connections',
        'history',
      ]) {
        await tap(tester, 'settings_$page');
        expect(tester.takeException(), isNull, reason: page);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      for (final (page, button) in [
        ('ai_model', 'ai_model'),
        ('ai_model', 'ai_all_settings'),
        ('ai_model', 'ai_replace_key'),
        ('ai_model', 'ai_change_service'),
        ('ai_model', 'ai_disconnect'),
        ('memory', 'profile_memory_m-1'),
      ]) {
        await tap(tester, 'settings_$page');
        await tap(tester, button);
        expect(tester.takeException(), isNull, reason: button);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
    });
  }
}
