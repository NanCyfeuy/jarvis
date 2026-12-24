import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/finance/finance_controller.dart';
import 'package:jarvis_mobile/features/finance/finance_shell.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';

import 'finance_wallets_ui_test.dart' show FakeFinanceServer;

/// Adds deletion, a missing categories endpoint, and a held transaction reply.
class _Server extends FakeFinanceServer {
  final Set<String> walletsInUse = {};
  bool categoriesMissing = false;
  Completer<void>? hold;

  http.Response _error(int status, String code, String message) =>
      http.Response(
        jsonEncode({
          'error': {'code': code, 'message': message, 'details': {}},
        }),
        status,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );

  @override
  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    if (path.endsWith('/finance/categories') && categoriesMissing) {
      return _error(404, 'NOT_FOUND', 'Not found');
    }
    if (request.method == 'DELETE') {
      writes.add(request);
      final id = path.split('/').last;
      if (walletsInUse.contains(id)) {
        return _error(409, 'WALLET_IN_USE', 'Wallet has transactions');
      }
      wallets.removeWhere((w) => w['id'] == id);
      return http.Response('', 204);
    }
    if (path.endsWith('/transactions') && hold != null) {
      final response = super.handle(request);
      await hold!.future;
      return response;
    }
    return super.handle(request);
  }
}

void main() {
  late _Server server;

  setUp(() => server = _Server());

  JarvisApiClient apiClient(TokenStorage storage) =>
      JarvisApiClient(storage: storage, httpClient: MockClient(server.handle));

  MemoryTokenStorage tokenStorage() => MemoryTokenStorage(
    initialServerUrl: 'http://192.168.1.5:8000',
    initialAccessToken: 'tok-1',
    initialRefreshToken: 'ref-1',
  );

  void useSize(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  Future<void> openFinance(WidgetTester tester) async {
    useSize(tester, const Size(360, 800));
    final controller = FinanceController(apiClient: apiClient(tokenStorage()));
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: FinanceShell(controller: controller),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> tapKey(WidgetTester tester, String key) =>
      tap(tester, find.byKey(Key(key)));

  Future<void> openMenu(WidgetTester tester, String walletId) async {
    await tapKey(tester, 'finance_nav_wallets');
    await tapKey(tester, 'wallets_manage_btn');
    await tapKey(tester, 'wallet_manage_menu_$walletId');
  }

  Finder button(String label) => find.widgetWithText(FilledButton, label);

  testWidgets('delete asks first, then removes the wallet', (tester) async {
    await openFinance(tester);
    await openMenu(tester, 'w-gopay');
    await tapKey(tester, 'wallet_manage_delete_w-gopay');
    expect(server.writes, isEmpty);
    await tap(tester, find.text('Cancel'));
    expect(server.writes, isEmpty);

    await tapKey(tester, 'wallet_manage_menu_w-gopay');
    await tapKey(tester, 'wallet_manage_delete_w-gopay');
    await tap(tester, button('Delete'));
    expect(server.writes.single.method, 'DELETE');
    expect(find.text('GoPay'), findsNothing);
  });

  testWidgets('a wallet in use can be archived instead, then restored', (
    tester,
  ) async {
    server.walletsInUse.add('w-bca');
    await openFinance(tester);
    await openMenu(tester, 'w-bca');
    await tapKey(tester, 'wallet_manage_delete_w-bca');
    await tap(tester, button('Delete'));
    expect(find.text('Wallet has transactions'), findsWidgets);
    await tap(tester, button('Archive'));
    expect(server.lastBody(), {'is_archived': true});
    expect(find.text('Archived'), findsOneWidget);
    expect(find.byKey(const Key('wallet_card_w-bca')), findsNothing);

    await tapKey(tester, 'wallet_manage_menu_w-bca');
    await tapKey(tester, 'wallet_manage_restore_w-bca');
    expect(server.lastBody(), {'is_archived': false});
    expect(find.text('Archived'), findsNothing);
  });

  testWidgets('editing sends only the changed fields', (tester) async {
    await openFinance(tester);
    await tapKey(tester, 'finance_nav_wallets');
    await tapKey(tester, 'wallet_card_w-bca');
    await tapKey(tester, 'wallet_form_save');
    expect(server.writes, isEmpty);

    await tapKey(tester, 'wallet_card_w-bca');
    await tester.enterText(
      find.byKey(const Key('wallet_form_balance')),
      '-2,500.50',
    );
    await tapKey(tester, 'wallet_form_save');
    expect(server.lastBody(), {'initial_balance': -2500.5});
  });

  testWidgets('built-in categories are used when the endpoint is missing', (
    tester,
  ) async {
    server.categoriesMissing = true;
    await openFinance(tester);
    expect(find.byKey(const Key('finance_retry')), findsNothing);
    await tapKey(tester, 'finance_nav_add');
    expect(find.byKey(const Key('entry_category_bills')), findsOneWidget);
    expect(find.byKey(const Key('entry_category_salary')), findsNothing);
  });

  testWidgets('a double tap on save records one transaction', (tester) async {
    server.hold = Completer<void>();
    await openFinance(tester);
    await tapKey(tester, 'finance_nav_add');
    await tester.enterText(find.byKey(const Key('entry_amount')), '5000');
    final save = find.byKey(const Key('entry_save'));
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.tap(save);
    await tester.pump();
    await tester.tap(save, warnIfMissed: false);
    server.hold!.complete();
    await tester.pumpAndSettle();
    expect(server.writes, hasLength(1));
    expect(save, findsNothing);
  });

  testWidgets('many wallets with long names fit at 360x800', (tester) async {
    for (var i = 0; i < 25; i++) {
      server.addWallet(
        'w-$i',
        'Emergency savings for the whole family $i',
        'savings',
        -999999999999.99,
      );
    }
    await openFinance(tester);
    await tapKey(tester, 'finance_nav_wallets');
    expect(tester.takeException(), isNull);
    await tapKey(tester, 'wallets_manage_btn');
    expect(tester.takeException(), isNull);
    await tap(tester, find.byKey(const Key('wallet_manage_up_w-24')));
    expect((server.lastBody()['wallet_ids'] as List).last, 'w-23');
    // The list fills the screen here, so only the handle can close it.
    await tester.dragFrom(const Offset(180, 20), const Offset(0, 700));
    await tester.pumpAndSettle();
    expect(find.text('Manage wallets'), findsNothing);
    await tapKey(tester, 'finance_nav_add');
    await tapKey(tester, 'entry_type_transfer');
    await tapKey(tester, 'entry_to_w-24');
    expect(tester.takeException(), isNull);
  });

  testWidgets('ending the session closes Finance and its open sheet', (
    tester,
  ) async {
    useSize(tester, const Size(390, 844));
    final storage = tokenStorage();
    final auth = AuthController(
      apiClient: apiClient(storage),
      storage: storage,
    );
    addTearDown(auth.dispose);
    final signedIn = ValueNotifier(true);
    addTearDown(signedIn.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: ValueListenableBuilder<bool>(
          valueListenable: signedIn,
          builder: (_, value, _) => value
              ? JarvisShell(authController: auth)
              : const Text('Sign-in screen'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(
      tester,
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Finance'),
      ),
    );
    await tapKey(tester, 'finance_nav_add');
    signedIn.value = false;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(FinanceShell), findsNothing);
    expect(find.byKey(const Key('entry_save')), findsNothing);
    expect(find.text('Sign-in screen'), findsOneWidget);
  });
}
