import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/assistant_name.dart';
import 'package:jarvis_mobile/core/background/proactive_sync_service.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/look.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/main.dart';

const _longest = 'Wwwwwwwwwwww Mmmmmmmmmmm';

void main() {
  tearDown(() {
    appLanguage.value = AppLanguage.en;
    chosenAssistantName.value = kAppName;
  });

  test('a name is cleaned as on the server', () {
    for (final (typed, kept) in [
      ('Friday', 'Friday'),
      ('  Mas \n Budi\t', 'Mas Budi'),
      ('', null),
      (' \n\u200b\u200d', null),
      ('a\x07b\u202ec\u2028d', 'abc d'),
      ('Bibi 🧕🏽 👩‍💻', 'Bibi 🧕🏽 👩‍💻'),
      ('x\u{e0041}\u{e0042}', 'x'),
      ('He said "hi" \\ {}', 'He said "hi" \\ {}'),
      ('山田さん', '山田さん'),
    ]) {
      expect(cleanName(typed), kept, reason: typed);
    }
  });

  test('typing stops at the longest name, between two characters', () {
    String type(String text, [String before = '']) =>
        const NameLengthFormatter()
            .formatEditUpdate(
              TextEditingValue(text: before),
              TextEditingValue(text: text),
            )
            .text;
    expect(_longest.runes, hasLength(kMaxNameLength));
    expect(type(_longest), _longest);
    expect(type('${_longest}x', _longest), _longest);
    expect(type('${'a' * 22}👩‍💻'), 'a' * 22);
    expect(type('🙂' * 30), '🙂' * 24);
  });

  test('texts say JARVIS only where they mean the product', () {
    const product = {
      'lib/core/assistant_name.dart',
      'lib/core/config/app_config.dart',
      'lib/core/network/server_messages.dart',
      'lib/core/on_device/on_device_server_io.dart',
      'lib/core/on_device/on_device_server_stub.dart',
      'lib/features/auth/auth_controller.dart',
      'lib/features/auth/auth_gate_screen.dart',
      'lib/features/backup/auto_backup.dart',
      'lib/features/backup/backup_page.dart',
      'lib/features/backup/backup_sheets.dart',
      'lib/features/profile/account_page.dart',
    };
    // Where the user must find the app in the phone, or before anyone signed in.
    const lines = [
      'while JARVIS is closed',
      'saat JARVIS ditutup',
      'Open JARVIS to sign in',
      'Buka JARVIS untuk masuk',
      'Hold the JARVIS icon',
      'Tahan ikon JARVIS',
      'Allow the microphone for JARVIS in the phone settings',
      'JARVIS did not start',
      // What Android itself calls the app.
      'JARVIS. If nothing appears, allow shortcuts for JARVIS',
      'yang pertama tetap bernama JARVIS',
      'izinkan pintasan untuk JARVIS',
    ];
    final found = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      final path = file.path.replaceAll(r'\', '/');
      if (file is! File || !path.endsWith('.dart') || product.contains(path)) {
        continue;
      }
      for (final line in file.readAsLinesSync()) {
        if (line.contains('JARVIS') &&
            !line.trimLeft().startsWith('//') &&
            !lines.any(line.contains)) {
          found.add('$path: ${line.trim()}');
        }
      }
    }
    expect(found, isEmpty);
  });

  group('look', () {
    late MemoryTokenStorage storage;
    late List<Object?> sent;
    late bool isDown;
    late String answeredAt;

    setUp(() {
      storage = MemoryTokenStorage(
        initialServerUrl: 'http://localhost:8000',
        initialAccessToken: 'a',
        initialRefreshToken: 'r',
      );
      sent = [];
      isDown = false;
      answeredAt = '2026-12-30T10:00:00Z';
    });

    Look build() {
      final api = JarvisApiClient(
        storage: storage,
        httpClient: MockClient((request) async {
          if (isDown) {
            return http.Response('{}', 503);
          }
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          sent.add(body['look']);
          return http.Response(
            jsonEncode({...body, 'updated_at': answeredAt}),
            200,
          );
        }),
      );
      addTearDown(api.close);
      final look = Look(storage: storage, apiClient: api);
      addTearDown(look.dispose);
      return look;
    }

    UserPreferences server(Map<String, String>? look, {String? at}) =>
        UserPreferences.fromJson({
          'look': look,
          'updated_at': at ?? '2026-12-30T11:00:00Z',
        });

    test('a choice stays on the phone and goes to the server', () async {
      final look = build();
      await look.load();
      expect(look['accent'], isNull);
      look.choose('accent', 'pink');
      await pumpEventQueue();
      expect(look['accent'], 'pink');
      expect(sent, [
        {'accent': 'pink'},
      ]);
      final next = build();
      await next.load();
      expect(next['accent'], 'pink');
      // An answer that was on its way before the choice says nothing new.
      look.use(server({'accent': 'blue'}, at: '2026-12-30T09:00:00Z'));
      expect(look['accent'], 'pink');
    });

    test('what the server did not get is sent with its next answer', () async {
      isDown = true;
      final look = build();
      await look.load();
      look.choose('accent', 'teal');
      await pumpEventQueue();
      expect(sent, isEmpty);

      isDown = false;
      final next = build();
      await next.load();
      next.use(server({'accent': 'blue', 'other': 'kept?'}));
      await pumpEventQueue();
      expect(next['accent'], 'teal');
      expect(sent.single, containsPair('accent', 'teal'));
      expect(sent.single, containsPair('other', 'kept?'));
    });

    test('the server decides on a phone that is new', () async {
      final look = build();
      await look.load();
      look.use(server({'accent': 'green', 'later': '1'}));
      await pumpEventQueue();
      expect(look['accent'], 'green');
      expect(sent, isEmpty);
      final next = build();
      await next.load();
      expect(next['later'], '1');
    });

    test('the colour of an earlier version goes to the server', () async {
      storage = MemoryTokenStorage(
        initialServerUrl: 'http://localhost:8000',
        initialAccessToken: 'a',
        initialRefreshToken: 'r',
        initialAccent: 'violet',
      );
      final look = build();
      await look.load();
      expect(look['accent'], 'violet');
      look.use(server({}));
      await pumpEventQueue();
      expect(sent, [
        {'accent': 'violet'},
      ]);
    });

    test('an older server and broken data change nothing', () async {
      await storage.writeLook('not json');
      final look = build();
      await look.load();
      expect(look['accent'], isNull);
      look.choose('accent', 'pink');
      await pumpEventQueue();
      sent.clear();
      look.use(server(null));
      await pumpEventQueue();
      expect(look['accent'], 'pink');
      expect(sent, isEmpty);
    });
  });

  test(
    'the notification of the day has the name, with the app closed',
    () async {
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://localhost:8000',
        initialAccessToken: 'a',
        initialRefreshToken: 'r',
      );
      await storage.writeAssistantName('Mbak Sri');
      await loadAssistantName(storage);
      final api = JarvisApiClient(
        storage: storage,
        httpClient: MockClient(
          (request) async => http.Response(
            jsonEncode(
              request.url.path.endsWith('/briefings/today')
                  ? {
                      'date': '2026-12-22',
                      'timezone': 'UTC',
                      'summary_text': 'One reminder today.',
                      'quiet_hours_active': false,
                    }
                  : {'items': <Object>[], 'total': 0},
            ),
            200,
          ),
        ),
      );
      addTearDown(api.close);
      final notifications = InMemoryReminderNotificationScheduler();
      await runProactiveBackgroundSync(
        storage: storage,
        apiClient: api,
        notificationScheduler: notifications,
        now: DateTime.utc(2026, 12, 22, 8),
      );
      expect(
        notifications.shownBriefings.single.title,
        'Your day, from Mbak Sri',
      );
    },
  );

  group('in the app', () {
    late MemoryTokenStorage storage;
    late Map<String, dynamic> preferences;
    late List<Map<String, dynamic>> patches;
    late bool isDown;

    setUp(() {
      storage = MemoryTokenStorage(
        initialServerUrl: 'http://localhost:8000',
        initialAccessToken: 'a',
        initialRefreshToken: 'r',
      );
      preferences = {
        'timezone': 'Asia/Makassar',
        'language': 'en',
        'proactivity_level': 'balanced',
        'assistant_name': null,
        'user_address': null,
        'speaking_style': null,
        'look': <String, String>{},
        'updated_at': '2026-12-26T02:00:00Z',
      };
      patches = [];
      isDown = false;
    });

    Future<AuthController> open(
      WidgetTester tester, {
      double textScale = 1,
    }) async {
      tester.view.physicalSize = const Size(360, 812);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final auth = AuthController(
        storage: storage,
        apiClient: JarvisApiClient(
          storage: storage,
          httpClient: MockClient((request) async {
            final path = request.url.path.replaceFirst('/api/v1', '');
            if (path == '/preferences' && request.method == 'PATCH') {
              if (isDown) {
                return http.Response(
                  '{"error": {"code": "DOWN", "message": "Down"}}',
                  503,
                );
              }
              patches.add(jsonDecode(request.body) as Map<String, dynamic>);
              preferences = {...preferences, ...patches.last};
            }
            return http.Response(
              jsonEncode(switch (path) {
                '/auth/me' => {
                  'id': 'u',
                  'email': 'a@b.c',
                  'username': 'a',
                  'role': 'owner',
                  'is_active': true,
                },
                '/preferences' => preferences,
                _ => {'items': <Object>[], 'total': 0},
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }),
        ),
      );
      await tester.pumpWidget(JarvisApp(authController: auth));
      await tester.pumpAndSettle();
      return auth;
    }

    Future<void> tap(WidgetTester tester, String key) async {
      final target = find.byKey(Key(key));
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    String tabName(WidgetTester tester) => tester
        .widget<NavigationDestination>(find.byKey(const Key('nav_chat')))
        .label;

    testWidgets('a new name is used at once and can be emptied again', (
      tester,
    ) async {
      final auth = await open(tester);
      await tap(tester, 'home_open_settings');
      await tap(tester, 'settings_names');
      await tester.enterText(
        find.byKey(const Key('assistant_name_field')),
        '  Mbak  "Sri" 🧕🏽 ',
      );
      await tester.enterText(
        find.byKey(const Key('user_address_field')),
        'Kak Ayu',
      );
      isDown = true;
      await tap(tester, 'names_save');
      expect(find.byKey(const Key('names_error')), findsOneWidget);
      isDown = false;
      await tap(tester, 'names_save');
      expect(patches, [
        {'assistant_name': 'Mbak "Sri" 🧕🏽', 'user_address': 'Kak Ayu'},
      ]);
      expect(find.byKey(const Key('assistant_name_field')), findsNothing);
      expect(await storage.readAssistantName(), 'Mbak "Sri" 🧕🏽');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tabName(tester), 'Mbak "Sri" 🧕🏽');

      await tap(tester, 'home_open_settings');
      await tap(tester, 'settings_names');
      expect(find.text('Kak Ayu'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('assistant_name_field')),
        ' ',
      );
      await tap(tester, 'names_save');
      expect(patches.last['assistant_name'], isNull);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tabName(tester), 'JARVIS');
      expect(await storage.readAssistantName(), isNull);

      preferences['assistant_name'] = 'Friday';
      await storage.writeAssistantName('Friday');
      await auth.logout();
      await tester.pumpAndSettle();
      expect(await storage.readAssistantName(), isNull);
    });

    testWidgets('the way of speaking can go back to the usual one', (
      tester,
    ) async {
      await open(tester);
      await tap(tester, 'home_open_settings');
      await tap(tester, 'settings_style');
      await tap(tester, 'choice_formal');
      expect(find.text('Formal'), findsOneWidget);
      await tap(tester, 'settings_style');
      await tap(tester, 'choice_');
      expect(patches, [
        {'speaking_style': 'formal'},
        {'speaking_style': null},
      ]);
    });

    testWidgets('the longest name fits, also with very large text', (
      tester,
    ) async {
      preferences['assistant_name'] = _longest;
      preferences['look'] = {'accent': 'green'};
      final auth = await open(tester, textScale: 2);
      expect(tabName(tester), _longest);
      expect(auth.accent, JarvisAccent.green);
      final label = find.descendant(
        of: find.byKey(const Key('nav_chat')),
        matching: find.text(_longest),
      );
      expect(tester.getSize(label).height, lessThan(30));
      for (final tab in ['nav_chat', 'nav_tasks', 'nav_habits']) {
        await tap(tester, tab);
      }
      expect(tester.takeException(), isNull);
    });
  });
}
