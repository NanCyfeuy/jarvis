import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/finance/finance_controller.dart';
import 'package:jarvis_mobile/features/finance/finance_shell.dart';

/// In-memory stand-in for the Finance API, following docs/FINANCE_API.md.
class FakeFinanceServer {
  FakeFinanceServer() {
    addWallet('w-main', 'Main Wallet', 'cash', 150000, isDefault: true);
    addWallet('w-bca', 'BCA', 'bank', 1250000);
    addWallet('w-gopay', 'GoPay', 'ewallet', 75000);
  }

  final List<Map<String, dynamic>> wallets = [];
  final List<http.Request> writes = [];
  bool failWallets = false;

  void addWallet(
    String id,
    String name,
    String type,
    double balance, {
    bool isDefault = false,
    String currency = 'IDR',
  }) {
    wallets.add({
      'id': id,
      'name': name,
      'wallet_type': type,
      'icon': 'wallet',
      'color': '#2563EB',
      'currency': currency,
      'initial_balance': balance,
      'balance': balance,
      'sort_order': wallets.length,
      'is_default': isDefault,
      'is_archived': false,
      'created_at': '2026-12-01T00:00:00Z',
      'updated_at': '2026-12-01T00:00:00Z',
    });
  }

  Map<String, dynamic> lastBody() =>
      jsonDecode(writes.last.body) as Map<String, dynamic>;

  http.Response _json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  http.Response _error(int status, String code, String message) => _json({
    'error': {'code': code, 'message': message, 'details': {}},
  }, status);

  Map<String, dynamic> _walletList(bool includeArchived) {
    final items = wallets
        .where((w) => includeArchived || w['is_archived'] == false)
        .toList();
    final totals = <String, double>{};
    for (final w in wallets.where((w) => w['is_archived'] == false)) {
      final currency = w['currency'] as String;
      totals[currency] = (totals[currency] ?? 0) + (w['balance'] as double);
    }
    return {
      'items': items,
      'total': items.length,
      'totals': [
        for (final e in totals.entries) {'currency': e.key, 'balance': e.value},
      ],
    };
  }

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path.replaceFirst('/api/v1/finance', '');
    if (request.method != 'GET') {
      writes.add(request);
    }
    if (path == '/wallets' && request.method == 'GET') {
      if (failWallets) {
        return _error(500, 'INTERNAL_ERROR', 'Internal server error');
      }
      return _json(
        _walletList(request.url.queryParameters['include_archived'] == 'true'),
      );
    }
    if (path == '/wallets' && request.method == 'POST') {
      final body = lastBody();
      final name = body['name'] as String;
      if (wallets.any(
        (w) => (w['name'] as String).toLowerCase() == name.toLowerCase(),
      )) {
        return _error(409, 'WALLET_NAME_EXISTS', 'Wallet name already exists');
      }
      addWallet(
        'w-new',
        name,
        body['wallet_type'] as String? ?? 'cash',
        (body['initial_balance'] as num? ?? 0).toDouble(),
      );
      wallets.last['target_amount'] = body['target_amount'];
      return _json(wallets.last, 201);
    }
    if (path == '/wallets/order') {
      final ids = (lastBody()['wallet_ids'] as List).cast<String>();
      wallets.sort(
        (a, b) =>
            ids.indexOf(a['id'] as String) - ids.indexOf(b['id'] as String),
      );
      return _json(_walletList(false));
    }
    if (path.startsWith('/wallets/') && request.method == 'PATCH') {
      final wallet = wallets.firstWhere(
        (w) => path.endsWith(w['id'] as String),
      );
      wallet.addAll(lastBody());
      return _json(wallet);
    }
    if (path == '/categories') {
      Map<String, dynamic> category(String key, String name, String kind) => {
        'id': null,
        'key': key,
        'name': name,
        'kind': kind,
        'icon': 'category',
        'color': '#64748B',
        'is_builtin': true,
      };
      final items = [
        category('food', 'Food', 'expense'),
        category('transport', 'Transport', 'expense'),
        category('salary', 'Salary', 'income'),
        category('other', 'Other', 'both'),
      ];
      return _json({'items': items, 'total': items.length});
    }
    if (path == '/transactions' && request.method == 'POST') {
      return _json({
        'id': 't-new',
        'user_id': 'u-1',
        'currency': 'IDR',
        'category': 'other',
        'notes': null,
        'created_at': '2026-12-24T00:00:00Z',
        'updated_at': '2026-12-24T00:00:00Z',
        ...lastBody(),
      }, 201);
    }
    if (path == '/transfers' && request.method == 'POST') {
      return _json({
        'id': 'tr-new',
        'currency': 'IDR',
        'notes': null,
        'created_at': '2026-12-24T00:00:00Z',
        'updated_at': '2026-12-24T00:00:00Z',
        ...lastBody(),
      }, 201);
    }
    if (request.method == 'GET') {
      return _json({'items': <dynamic>[], 'total': 0});
    }
    return _error(404, 'NOT_FOUND', 'Not found');
  }
}

void main() {
  late FakeFinanceServer server;

  setUp(() => server = FakeFinanceServer());

  Future<void> openFinance(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    ThemeData? theme,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final api = JarvisApiClient(
      storage: MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      ),
      httpClient: MockClient(server.handle),
    );
    final controller = FinanceController(apiClient: api);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? JarvisTheme.dark(),
        home: FinanceShell(controller: controller),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    final finder = find.byKey(Key(key));
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> enter(WidgetTester tester, String key, String text) async {
    final finder = find.byKey(Key(key));
    await tester.ensureVisible(finder);
    await tester.enterText(finder, text);
    await tester.pumpAndSettle();
  }

  testWidgets('menu shows five entries in order', (tester) async {
    await openFinance(tester);
    final keys = [
      'finance_nav_transactions',
      'finance_nav_calendar',
      'finance_nav_add',
      'finance_nav_statistics',
      'finance_nav_wallets',
    ];
    var previousX = -1.0;
    for (final key in keys) {
      final x = tester.getCenter(find.byKey(Key(key))).dx;
      expect(x, greaterThan(previousX), reason: key);
      previousX = x;
    }
  });

  testWidgets('wallets stand below each other with balances and a total', (
    tester,
  ) async {
    for (final size in const [Size(390, 844), Size(360, 800)]) {
      await openFinance(tester, size: size);
      await tapKey(tester, 'finance_nav_wallets');
      final first = tester.getRect(find.byKey(const Key('wallet_card_w-main')));
      final second = tester.getRect(find.byKey(const Key('wallet_card_w-bca')));
      expect(second.top, greaterThanOrEqualTo(first.bottom));
      expect(first.width, size.width);
      expect(second.width, size.width);
      expect(find.text('BCA'), findsOneWidget);
      expect(find.text('IDR 1,250,000'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('wallets_total')),
          matching: find.textContaining('1,475,000'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('wallets_manage_btn')), findsOneWidget);
      expect(find.byKey(const Key('wallets_add_btn')), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('totals of different currencies are not added together', (
    tester,
  ) async {
    server.addWallet('w-usd', 'Travel', 'cash', 40, currency: 'USD');
    await openFinance(tester);
    await tapKey(tester, 'finance_nav_wallets');
    final total = find.byKey(const Key('wallets_total'));
    expect(
      find.descendant(of: total, matching: find.textContaining('1,475,000')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: total, matching: find.textContaining('USD 40')),
      findsOneWidget,
    );
  });

  testWidgets('add wallet validates, posts, and refreshes the grid', (
    tester,
  ) async {
    await openFinance(tester);
    await tapKey(tester, 'finance_nav_wallets');
    await tapKey(tester, 'wallets_add_btn');
    await tapKey(tester, 'wallet_form_save');
    expect(server.writes, isEmpty);

    await enter(tester, 'wallet_form_name', ' Savings ');
    await enter(tester, 'wallet_form_balance', '250000');
    await tapKey(tester, 'wallet_form_type_savings');
    await tapKey(tester, 'wallet_form_save');

    expect(server.lastBody()['name'], 'Savings');
    expect(server.lastBody()['wallet_type'], 'savings');
    expect(server.lastBody()['initial_balance'], 250000);
    expect(find.byKey(const Key('wallet_form_save')), findsNothing);
    expect(find.byKey(const Key('wallet_card_w-new')), findsOneWidget);
  });

  testWidgets('a savings wallet gets a target and shows how far it is', (
    tester,
  ) async {
    await openFinance(tester);
    await tapKey(tester, 'finance_nav_wallets');
    await tapKey(tester, 'wallets_add_btn');
    expect(find.byKey(const Key('wallet_form_target')), findsNothing);
    await enter(tester, 'wallet_form_name', 'Laptop');
    await tapKey(tester, 'wallet_form_type_savings');
    await enter(tester, 'wallet_form_balance', '2499999');
    await enter(tester, 'wallet_form_target', '0');
    await tapKey(tester, 'wallet_form_save');
    expect(server.writes, isEmpty);
    await enter(tester, 'wallet_form_target', '10000000');
    await tapKey(tester, 'wallet_form_save');
    expect(server.lastBody()['target_amount'], 10000000);
    expect(server.lastBody().containsKey('target_date'), isFalse);
    // 24.99999 percent is not rounded up.
    expect(find.textContaining('24% of'), findsOneWidget);
    // A screen reader starts with the name, not with the percent of the bar.
    expect(
      tester.getSemantics(find.text('Laptop')).label,
      startsWith('Laptop'),
    );

    await tapKey(tester, 'wallet_card_w-new');
    await enter(tester, 'wallet_form_target', '2000000');
    await tapKey(tester, 'wallet_form_save');
    expect(server.lastBody(), {'target_amount': 2000000});
    expect(find.textContaining('reached'), findsOneWidget);

    await tapKey(tester, 'wallet_card_w-new');
    await enter(tester, 'wallet_form_target', '');
    await tapKey(tester, 'wallet_form_save');
    expect(server.lastBody(), {'target_amount': null});
    expect(find.byKey(const Key('wallet_target_w-new')), findsNothing);
  });

  testWidgets('server error keeps the wallet form open with its input', (
    tester,
  ) async {
    await openFinance(tester);
    await tapKey(tester, 'finance_nav_wallets');
    await tapKey(tester, 'wallets_add_btn');
    await enter(tester, 'wallet_form_name', 'bca');
    await tapKey(tester, 'wallet_form_save');
    expect(find.text('Wallet name already exists'), findsOneWidget);
    expect(find.text('bca'), findsOneWidget);
  });

  testWidgets('manage wallets sets default, archives, and reorders', (
    tester,
  ) async {
    await openFinance(tester);
    await tapKey(tester, 'finance_nav_wallets');
    await tapKey(tester, 'wallets_manage_btn');

    await tapKey(tester, 'wallet_manage_down_w-main');
    expect(server.writes.last.method, 'PUT');
    expect(server.lastBody()['wallet_ids'], ['w-bca', 'w-main', 'w-gopay']);

    await tapKey(tester, 'wallet_manage_menu_w-gopay');
    await tapKey(tester, 'wallet_manage_archive_w-gopay');
    expect(server.writes.last.url.path, endsWith('/wallets/w-gopay'));
    expect(server.lastBody(), {'is_archived': true});

    await tapKey(tester, 'wallet_manage_menu_w-bca');
    await tapKey(tester, 'wallet_manage_default_w-bca');
    expect(server.lastBody(), {'is_default': true});
  });

  testWidgets('add sheet records an expense with wallet, category, and note', (
    tester,
  ) async {
    await openFinance(tester);
    await tapKey(tester, 'finance_nav_add');
    await tapKey(tester, 'entry_save');
    expect(server.writes, isEmpty);

    await enter(tester, 'entry_amount', '45000');
    await tapKey(tester, 'entry_wallet_w-bca');
    expect(find.byKey(const Key('entry_category_salary')), findsNothing);
    await tapKey(tester, 'entry_category_food');
    await enter(tester, 'entry_note', 'Nasi goreng');
    await tapKey(tester, 'entry_save');

    expect(server.writes.single.url.path, endsWith('/transactions'));
    final body = server.lastBody();
    expect(body['tx_type'], 'expense');
    expect(body['amount'], 45000);
    expect(body['wallet_id'], 'w-bca');
    expect(body['category'], 'food');
    expect(body['description'], 'Nasi goreng');
    final occurredAt = DateTime.parse(body['occurred_at'] as String);
    expect(occurredAt.isUtc, isTrue);
    expect(
      DateTime.now().toUtc().difference(occurredAt).inMinutes.abs(),
      lessThan(5),
    );
    expect(find.byKey(const Key('entry_save')), findsNothing);
  });

  testWidgets('income uses income categories and a blank note is allowed', (
    tester,
  ) async {
    await openFinance(tester);
    await tapKey(tester, 'finance_nav_add');
    await tapKey(tester, 'entry_type_income');
    expect(find.byKey(const Key('entry_category_food')), findsNothing);
    await enter(tester, 'entry_amount', '5000000');
    await tapKey(tester, 'entry_category_salary');
    await tapKey(tester, 'entry_save');
    final body = server.lastBody();
    expect(body['tx_type'], 'income');
    expect(body['wallet_id'], 'w-main');
    expect(body['category'], 'salary');
    expect(body['description'], 'Salary');
  });

  testWidgets('transfer posts both wallets and rejects the same wallet', (
    tester,
  ) async {
    await openFinance(tester);
    await tapKey(tester, 'finance_nav_add');
    await tapKey(tester, 'entry_type_transfer');
    await enter(tester, 'entry_amount', '100000');
    await tapKey(tester, 'entry_from_w-bca');
    await tapKey(tester, 'entry_to_w-bca');
    await tapKey(tester, 'entry_save');
    expect(server.writes, isEmpty);

    await tapKey(tester, 'entry_to_w-gopay');
    await tapKey(tester, 'entry_save');
    expect(server.writes.single.url.path, endsWith('/transfers'));
    final body = server.lastBody();
    expect(body['from_wallet_id'], 'w-bca');
    expect(body['to_wallet_id'], 'w-gopay');
    expect(body['amount'], 100000);
  });

  testWidgets('load failure shows retry and recovers', (tester) async {
    server.failWallets = true;
    await openFinance(tester);
    await tapKey(tester, 'finance_nav_wallets');
    expect(find.byKey(const Key('wallet_card_w-main')), findsNothing);
    server.failWallets = false;
    await tapKey(tester, 'finance_retry');
    expect(find.byKey(const Key('wallet_card_w-main')), findsOneWidget);
  });

  testWidgets('large text and light theme do not overflow at 360x800', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    server.addWallet(
      'w-long',
      'A very long wallet name that needs truncating',
      'investment',
      999999999999.99,
    );
    await openFinance(
      tester,
      size: const Size(360, 800),
      theme: JarvisTheme.light(),
    );
    await tapKey(tester, 'finance_nav_wallets');
    expect(tester.takeException(), isNull);
    await tapKey(tester, 'finance_nav_add');
    expect(tester.takeException(), isNull);
  });
}
