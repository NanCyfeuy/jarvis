import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/finance/finance_shell.dart';
import 'package:jarvis_mobile/features/home/overview_screen.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';

void main() {
  late int summaryRequests;

  Future<void> pumpShell(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    summaryRequests = 0;
    final storage = MemoryTokenStorage(
      initialServerUrl: 'http://192.168.1.5:8000',
      initialAccessToken: 'tok-1',
      initialRefreshToken: 'ref-1',
    );
    final client = MockClient((request) async {
      final path = request.url.path;
      if (path == '/api/v1/finance/summary') {
        summaryRequests++;
      }
      if (path == '/api/v1/finance/wallets') {
        return http.Response(
          jsonEncode({
            'items': [
              {
                'id': 'w-main',
                'name': 'Main Wallet',
                'currency': 'IDR',
                'balance': 1000,
                'is_default': true,
              },
            ],
            'totals': [
              {'currency': 'IDR', 'balance': 1000},
            ],
          }),
          200,
        );
      }
      if (path == '/api/v1/finance/categories') {
        return http.Response('{}', 404);
      }
      if (request.method == 'POST') {
        return http.Response('{}', 201);
      }
      return http.Response('{}', 200);
    });
    final api = JarvisApiClient(storage: storage, httpClient: client);
    final auth = AuthController(apiClient: api, storage: storage);
    addTearDown(auth.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: JarvisShell(authController: auth),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder menuEntry(String label) => find.descendant(
    of: find.byType(NavigationBar),
    matching: find.text(label),
  );

  int selectedDestination(WidgetTester tester) =>
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('Finance opens full screen and back returns to the same tab', (
    tester,
  ) async {
    await pumpShell(tester);
    await tap(tester, menuEntry('Tasks'));
    expect(selectedDestination(tester), 1);

    await tap(tester, menuEntry('Money'));
    expect(find.byType(FinanceShell), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.byKey(const Key('finance_nav_wallets')), findsOneWidget);

    await tap(tester, find.byType(BackButton));
    expect(find.byType(FinanceShell), findsNothing);
    expect(selectedDestination(tester), 1);

    await tap(tester, menuEntry('Money'));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(FinanceShell), findsNothing);
    expect(selectedDestination(tester), 1);
  });

  testWidgets('Settings open above the menu and back returns', (tester) async {
    await pumpShell(tester);
    await tap(tester, find.byKey(const Key('home_open_settings')));
    expect(find.byKey(const Key('settings_language')), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    await tap(tester, find.byKey(const Key('settings_overview')));
    expect(find.byType(OverviewScreen), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(selectedDestination(tester), 0);
  });

  testWidgets('Home reloads after a transaction is saved in Finance', (
    tester,
  ) async {
    await pumpShell(tester);
    await tap(tester, menuEntry('Money'));
    final before = summaryRequests;
    await tap(tester, find.byKey(const Key('finance_nav_add')));
    await tester.enterText(find.byKey(const Key('entry_amount')), '5000');
    await tap(tester, find.byKey(const Key('entry_save')));
    expect(find.byKey(const Key('entry_save')), findsNothing);
    expect(summaryRequests, greaterThan(before));
  });

  testWidgets('leaving the chat field does not bring the keyboard back', (
    tester,
  ) async {
    await pumpShell(tester);
    await tap(tester, menuEntry('JARVIS'));
    final field = find.byKey(const Key('chat_input_field'));

    await tester.showKeyboard(field);
    expect(tester.testTextInput.isVisible, isTrue);
    await tap(tester, menuEntry('Money'));
    await tap(tester, find.byType(BackButton));
    expect(selectedDestination(tester), 2);
    expect(tester.testTextInput.isVisible, isFalse);

    await tester.showKeyboard(field);
    await tap(tester, menuEntry('Tasks'));
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('the icon buttons of the chat field have a name', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpShell(tester);
    await tap(tester, menuEntry('JARVIS'));
    for (final (key, name) in const [
      ('chat_camera_button', 'Add a photo'),
      ('chat_mic_button', 'Speak a message'),
      ('chat_send_button', 'Send message'),
    ]) {
      if (key == 'chat_send_button') {
        await tester.enterText(
          find.byKey(const Key('chat_input_field')),
          'Hello',
        );
        await tester.pump();
      }
      expect(
        tester.getSemantics(find.byKey(Key(key))),
        isSemantics(tooltip: name, isButton: true),
      );
    }
    semantics.dispose();
  });
}
