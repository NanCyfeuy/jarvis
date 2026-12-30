import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/core/utils/currency_formatter.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/finance/finance_shell.dart';
import 'package:jarvis_mobile/features/home/overview_screen.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';

void main() {
  late int summaryRequests;
  late MemoryTokenStorage storage;

  Future<void> pumpShell(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    summaryRequests = 0;
    storage = MemoryTokenStorage(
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

  testWidgets('Money is a page of the menu and loads when it is opened', (
    tester,
  ) async {
    await pumpShell(tester);
    expect(find.byType(FinanceShell, skipOffstage: false), findsNothing);

    await tap(tester, menuEntry('Money'));
    expect(find.byType(FinanceShell), findsOneWidget);
    expect(selectedDestination(tester), 4);
    expect(find.byKey(const Key('summary_spent')), findsOneWidget);

    // A second visit asks the server again.
    await tap(tester, menuEntry('Tasks'));
    final before = summaryRequests;
    await tap(tester, menuEntry('Money'));
    expect(summaryRequests, greaterThan(before));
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
    await tap(tester, menuEntry('JARVIS'));
    expect(selectedDestination(tester), 2);
    expect(tester.testTextInput.isVisible, isFalse);

    await tester.showKeyboard(field);
    await tap(tester, menuEntry('Tasks'));
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('back leads to the start page first, then out of the app', (
    tester,
  ) async {
    await pumpShell(tester);
    int selected() =>
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;
    var left = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        left += call.method == 'SystemNavigator.pop' ? 1 : 0;
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    for (final page in ['Tasks', 'JARVIS', 'Habits', 'Money']) {
      await tap(tester, menuEntry(page));
      expect(selected(), isNot(0));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(selected(), 0, reason: page);
    }
    expect(left, 0);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(left, 1);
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

  testWidgets('the eye hides every amount and is remembered', (tester) async {
    addTearDown(() => amountsHidden.value = false);
    await pumpShell(tester);
    await tap(tester, menuEntry('Money'));
    await tap(tester, find.byKey(const Key('finance_nav_wallets')));
    final amount = find.textContaining('1,000', findRichText: true);
    expect(amount, findsWidgets);

    await tap(tester, find.byKey(const Key('finance_hide_amounts')));
    expect(amount, findsNothing);
    expect(find.textContaining('IDR $hiddenAmount'), findsWidgets);
    expect(await storage.readHideAmounts(), isTrue);
    for (final page in ['summary', 'transactions', 'statistics']) {
      await tap(tester, find.byKey(Key('finance_nav_$page')));
      expect(find.textContaining(RegExp(r'IDR -?\d')), findsNothing);
    }

    await tap(tester, find.byKey(const Key('finance_nav_wallets')));
    await tap(tester, find.byKey(const Key('finance_hide_amounts')));
    expect(amount, findsWidgets);
    expect(await storage.readHideAmounts(), isFalse);
  });

  test('hidden amounts say nothing about their size or sign', () {
    addTearDown(() => amountsHidden.value = false);
    amountsHidden.value = true;
    expect(shownMoney(-1250000, 'IDR'), shownMoney(5, 'IDR'));
    expect(formatMoney(5, 'IDR'), contains('5'));
  });
}
