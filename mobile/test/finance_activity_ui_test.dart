import 'dart:async';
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

import 'finance_wallets_ui_test.dart' show FakeFinanceServer;

final _now = DateTime.now();

/// Local time in the current month, or [monthOffset] months away from it.
DateTime _at(int day, int hour, {int monthOffset = 0}) =>
    DateTime(_now.year, _now.month + monthOffset, day, hour);

String _two(int value) => value.toString().padLeft(2, '0');
String _month(DateTime d) => '${d.year}-${_two(d.month)}';
String _date(DateTime d) => '${_month(d)}-${_two(d.day)}';

/// Finance API with stored transactions and transfers, per docs/FINANCE_API.md.
class ActivityServer extends FakeFinanceServer {
  ActivityServer() {
    addTx('t-lunch', 'Lunch', 45000, _at(12, 12));
    addTx('t-bus', 'Bus ticket', 5000, _at(12, 8), category: 'transport');
    addTx(
      't-pay',
      'Payday',
      5000000,
      _at(10, 9),
      type: 'income',
      category: 'salary',
      wallet: 'w-bca',
    );
    addTx('t-old', 'Old lunch', 30000, _at(15, 12, monthOffset: -1));
    transfers.add({
      'id': 'tr-1',
      'from_wallet_id': 'w-bca',
      'to_wallet_id': 'w-gopay',
      'amount': 200000.0,
      'currency': 'IDR',
      'occurred_at': _at(10, 15).toUtc().toIso8601String(),
      'notes': 'Top up',
      'created_at': '2026-12-01T00:00:00Z',
      'updated_at': '2026-12-01T00:00:00Z',
    });
  }

  final List<Map<String, dynamic>> transactions = [];
  final List<Map<String, dynamic>> transfers = [];
  final List<Uri> reads = [];
  bool failTransactions = false;

  /// When set, a search for this text answers only after [slowReply] completes.
  String? slowSearch;
  late final Completer<void> slowReply = Completer<void>();

  void addTx(
    String id,
    String description,
    double amount,
    DateTime at, {
    String type = 'expense',
    String category = 'food',
    String wallet = 'w-main',
    String currency = 'IDR',
    String? notes,
  }) {
    transactions.add({
      'id': id,
      'user_id': 'u-1',
      'wallet_id': wallet,
      'tx_type': type,
      'amount': amount,
      'currency': currency,
      'category': category,
      'description': description,
      'occurred_at': at.toUtc().toIso8601String(),
      'notes': notes,
      'created_at': '2026-12-01T00:00:00Z',
      'updated_at': '2026-12-01T00:00:00Z',
    });
  }

  http.Response _reply(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  DateTime _time(Map<String, dynamic> row) =>
      DateTime.parse(row['occurred_at'] as String).toLocal();

  http.Response _page(
    Iterable<Map<String, dynamic>> rows,
    Map<String, String> q,
  ) {
    final sorted = rows.toList()..sort((a, b) => _time(b).compareTo(_time(a)));
    final limit = int.parse(q['limit'] ?? '100');
    if (limit < 1 || limit > 500) {
      return _reply({
        'error': {'code': 'VALIDATION', 'message': 'limit', 'details': {}},
      }, 422);
    }
    return _reply({
      'items': sorted.skip(int.parse(q['offset'] ?? '0')).take(limit).toList(),
      'total': sorted.length,
    });
  }

  @override
  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path.replaceFirst('/api/v1/finance', '');
    final q = request.url.queryParameters;
    if (request.method == 'GET') {
      reads.add(request.url);
      if (path == '/transactions') {
        if (failTransactions) {
          return _reply({
            'error': {
              'code': 'INTERNAL_ERROR',
              'message': 'Internal server error',
              'details': {},
            },
          }, 500);
        }
        final text = (q['q'] ?? '').toLowerCase();
        final start = DateTime.tryParse(q['start_date'] ?? '');
        final end = DateTime.tryParse(q['end_date'] ?? '');
        final rows = transactions
            .where(
              (t) =>
                  (q['tx_type'] == null || t['tx_type'] == q['tx_type']) &&
                  (q['category'] == null || t['category'] == q['category']) &&
                  (q['wallet_id'] == null ||
                      t['wallet_id'] == q['wallet_id']) &&
                  (q['month'] == null || _month(_time(t)) == q['month']) &&
                  (start == null || !_time(t).isBefore(start)) &&
                  (end == null || !_time(t).isAfter(end)) &&
                  '${t['description']} ${t['notes']}'.toLowerCase().contains(
                    text,
                  ),
            )
            .toList();
        if (slowSearch != null && q['q'] == slowSearch) {
          await slowReply.future;
        }
        return _page(rows, q);
      }
      if (path == '/transfers') {
        return _page(
          transfers.where(
            (t) =>
                (q['wallet_id'] == null ||
                    t['from_wallet_id'] == q['wallet_id'] ||
                    t['to_wallet_id'] == q['wallet_id']) &&
                (q['month'] == null || _month(_time(t)) == q['month']),
          ),
          q,
        );
      }
      if (path == '/calendar') {
        final month = q['month'] ?? _month(_now);
        final days = <String, Map<String, dynamic>>{};
        var income = 0.0, expense = 0.0;
        for (final t in transactions.where(
          (t) => _month(_time(t)) == month && t['currency'] == 'IDR',
        )) {
          final day = days.putIfAbsent(
            _date(_time(t)),
            () => {
              'date': _date(_time(t)),
              'income': 0.0,
              'expense': 0.0,
              'net': 0.0,
              'count': 0,
            },
          );
          final amount = t['amount'] as double;
          final type = t['tx_type'] as String;
          day[type] = (day[type] as double) + amount;
          day['net'] = (day['income'] as double) - (day['expense'] as double);
          day['count'] = (day['count'] as int) + 1;
          type == 'income' ? income += amount : expense += amount;
        }
        return _reply({
          'month': month,
          'currency': 'IDR',
          'wallet_id': null,
          'total_income': income,
          'total_expense': expense,
          'net': income - expense,
          'days': [for (final key in days.keys.toList()..sort()) days[key]],
        });
      }
    }
    for (final entry in {
      '/transactions/': transactions,
      '/transfers/': transfers,
    }.entries) {
      if (!path.startsWith(entry.key)) {
        continue;
      }
      writes.add(request);
      final row = entry.value.firstWhere((r) => path.endsWith('/${r['id']}'));
      if (request.method == 'DELETE') {
        entry.value.remove(row);
        return http.Response('', 204);
      }
      row.addAll(lastBody());
      return _reply(row);
    }
    return super.handle(request);
  }
}

void main() {
  late ActivityServer server;

  setUp(() => server = ActivityServer());

  Future<void> openFinance(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    ThemeData? theme,
    double textScale = 1,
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
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: FinanceShell(controller: controller),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder key(String value) => find.byKey(Key(value));

  Future<void> tapKey(WidgetTester tester, String value) async {
    await tester.ensureVisible(key(value));
    await tester.pumpAndSettle();
    await tester.tap(key(value));
    await tester.pumpAndSettle();
  }

  Future<void> search(WidgetTester tester, String text) async {
    await tester.enterText(key('tx_search'), text);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
  }

  Finder inside(String parent, String text) =>
      find.descendant(of: key(parent), matching: find.textContaining(text));

  testWidgets('lists this month by day, newest first, with transfers', (
    tester,
  ) async {
    await openFinance(tester);
    final newer = 'tx_day_${_date(_at(12, 0))}';
    final older = 'tx_day_${_date(_at(10, 0))}';
    expect(
      tester.getTopLeft(key(newer)).dy,
      lessThan(tester.getTopLeft(key(older)).dy),
    );
    expect(
      tester.getTopLeft(key('tx_t-lunch')).dy,
      lessThan(tester.getTopLeft(key('tx_t-bus')).dy),
    );
    expect(inside('tx_t-lunch', '45,000'), findsOneWidget);
    expect(inside('tx_t-lunch', 'Main Wallet'), findsOneWidget);
    expect(inside(newer, '50,000'), findsOneWidget);
    // The transfer is listed but does not change the day's total.
    // Once for the day and once in the row of the salary.
    expect(inside(older, '+IDR 5,000,000'), findsNWidgets(2));
    expect(inside('transfer_tr-1', 'BCA'), findsOneWidget);
    expect(inside('transfer_tr-1', 'GoPay'), findsOneWidget);
    expect(key('tx_t-old'), findsNothing);
  });

  testWidgets('the money of a debt is no part of the total of its day', (
    tester,
  ) async {
    server.addTx('t-debt', 'Dina · Train', 120000, _at(12, 13));
    server.transactions.last['is_loan'] = true;
    await openFinance(tester);
    final day = 'tx_day_${_date(_at(12, 0))}';
    expect(inside(day, '-IDR 50,000'), findsOneWidget);
    expect(inside('tx_t-debt', 'Debt · Main Wallet'), findsOneWidget);
    // What it is worth and where is changed at the debt.
    await tapKey(tester, 'tx_t-debt');
    expect(find.textContaining('the money of a debt'), findsOneWidget);
    expect(key('entry_amount'), findsNothing);
    expect(key('entry_type_income'), findsNothing);
    expect(key('entry_note'), findsOneWidget);
  });

  testWidgets('the month can be changed', (tester) async {
    await openFinance(tester);
    await tapKey(tester, 'tx_month_prev');
    expect(key('tx_t-old'), findsOneWidget);
    expect(key('tx_t-lunch'), findsNothing);
    await tapKey(tester, 'tx_month_next');
    expect(key('tx_t-lunch'), findsOneWidget);
  });

  testWidgets('filters by type, wallet, and category', (tester) async {
    await openFinance(tester);
    await tapKey(tester, 'tx_type_income');
    expect(key('tx_t-pay'), findsOneWidget);
    expect(key('tx_t-lunch'), findsNothing);
    expect(key('transfer_tr-1'), findsNothing);

    await tapKey(tester, 'tx_type_transfer');
    expect(key('transfer_tr-1'), findsOneWidget);
    expect(key('tx_t-pay'), findsNothing);

    await tapKey(tester, 'tx_type_all');
    await tapKey(tester, 'tx_filter_btn');
    await tapKey(tester, 'tx_filter_wallet_w-gopay');
    await tapKey(tester, 'tx_filter_apply');
    expect(key('transfer_tr-1'), findsOneWidget);
    expect(key('tx_t-lunch'), findsNothing);

    await tapKey(tester, 'tx_filter_btn');
    await tapKey(tester, 'tx_filter_reset');
    await tapKey(tester, 'tx_filter_btn');
    await tapKey(tester, 'tx_filter_category_transport');
    await tapKey(tester, 'tx_filter_apply');
    expect(key('tx_t-bus'), findsOneWidget);
    expect(key('tx_t-lunch'), findsNothing);
    expect(key('transfer_tr-1'), findsNothing);
  });

  testWidgets('search covers all months and clears again', (tester) async {
    await openFinance(tester);
    await search(tester, 'lunch');
    expect(key('tx_t-lunch'), findsOneWidget);
    expect(key('tx_t-old'), findsOneWidget);
    expect(key('tx_t-bus'), findsNothing);
    await search(tester, 'nothing like this');
    expect(key('tx_empty'), findsOneWidget);
    await search(tester, '');
    expect(key('tx_t-bus'), findsOneWidget);
    expect(key('tx_t-old'), findsNothing);
  });

  testWidgets('a slow older search does not replace a newer one', (
    tester,
  ) async {
    server.slowSearch = 'bus';
    await openFinance(tester);
    await tester.enterText(key('tx_search'), 'bus');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.enterText(key('tx_search'), 'payday');
    await tester.pump(const Duration(milliseconds: 600));
    server.slowReply.complete();
    await tester.pumpAndSettle();
    expect(key('tx_t-pay'), findsOneWidget);
    expect(key('tx_t-bus'), findsNothing);
  });

  testWidgets('loads every transaction of a month over 500 rows', (
    tester,
  ) async {
    for (var i = 0; i < 620; i++) {
      server.addTx('t-many-$i', 'Many $i', 1, _at(5, 1));
    }
    await openFinance(tester);
    final offsets = server.reads
        .where((u) => u.path.endsWith('/transactions'))
        .map((u) => u.queryParameters['offset'] ?? '0');
    expect(offsets, contains('500'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('editing sends only changed fields', (tester) async {
    server.transactions.first['notes'] = 'Kept note';
    await openFinance(tester);
    await tapKey(tester, 'tx_t-lunch');
    expect(find.widgetWithText(TextField, 'Lunch'), findsOneWidget);
    await tester.enterText(key('entry_amount'), '47500');
    await tapKey(tester, 'entry_wallet_w-gopay');
    await tapKey(tester, 'entry_save');
    expect(server.writes.single.method, 'PATCH');
    expect(server.lastBody(), {'amount': 47500, 'wallet_id': 'w-gopay'});
    expect(inside('tx_t-lunch', '47,500'), findsOneWidget);
    expect(inside('tx_t-lunch', 'GoPay'), findsOneWidget);
  });

  testWidgets('an entry in an archived wallet and unknown category is kept', (
    tester,
  ) async {
    server.wallets.last['is_archived'] = true;
    server.addTx(
      't-arch',
      'Vet',
      9000,
      _at(12, 7),
      wallet: 'w-gopay',
      category: 'pets',
    );
    await openFinance(tester);
    await tapKey(tester, 'tx_t-arch');
    expect(key('entry_wallet_w-gopay'), findsOneWidget);
    expect(key('entry_category_pets'), findsOneWidget);
    await tester.enterText(key('entry_note'), 'Vet visit');
    await tapKey(tester, 'entry_save');
    expect(server.lastBody(), {'description': 'Vet visit'});
  });

  testWidgets('a transfer can be edited and deleted', (tester) async {
    await openFinance(tester);
    await tapKey(tester, 'transfer_tr-1');
    await tester.enterText(key('entry_amount'), '250000');
    await tapKey(tester, 'entry_save');
    expect(server.writes.last.url.path, endsWith('/transfers/tr-1'));
    expect(server.lastBody(), {'amount': 250000});

    await tapKey(tester, 'transfer_tr-1');
    await tapKey(tester, 'entry_delete');
    await tapKey(tester, 'entry_delete_confirm');
    expect(server.writes.last.method, 'DELETE');
    expect(key('transfer_tr-1'), findsNothing);
  });

  testWidgets('a new expense appears in the list', (tester) async {
    await openFinance(tester);
    final before = server.reads.length;
    await tapKey(tester, 'finance_nav_add');
    await tester.enterText(key('entry_amount'), '1000');
    await tapKey(tester, 'entry_save');
    expect(
      server.reads.skip(before).where((u) => u.path.endsWith('/transactions')),
      isNotEmpty,
    );
  });

  testWidgets('a failed load shows the message and retries', (tester) async {
    server.failTransactions = true;
    await openFinance(tester);
    expect(find.text('Internal server error'), findsOneWidget);
    server.failTransactions = false;
    await tapKey(tester, 'tx_retry');
    expect(key('tx_t-lunch'), findsOneWidget);
  });

  testWidgets('calendar shows daily totals and the entries of a day', (
    tester,
  ) async {
    await openFinance(tester);
    await tapKey(tester, 'finance_nav_calendar');
    expect(inside('calendar_income', '5,000,000'), findsOneWidget);
    expect(inside('calendar_expense', '50,000'), findsOneWidget);
    final lastDay = DateTime(_now.year, _now.month + 1, 0);
    expect(key('calendar_day_${_date(lastDay)}'), findsOneWidget);

    await tapKey(tester, 'calendar_day_${_date(_at(12, 0))}');
    expect(key('calendar_tx_t-lunch'), findsOneWidget);
    expect(key('calendar_tx_t-bus'), findsOneWidget);
    expect(key('calendar_tx_t-pay'), findsNothing);

    await tapKey(tester, 'calendar_tx_t-lunch');
    await tapKey(tester, 'entry_delete');
    await tapKey(tester, 'entry_delete_confirm');
    expect(key('calendar_tx_t-lunch'), findsNothing);
    expect(inside('calendar_expense', '5,000'), findsOneWidget);

    await tapKey(tester, 'calendar_month_prev');
    final previous = _at(15, 0, monthOffset: -1);
    await tapKey(tester, 'calendar_day_${_date(previous)}');
    expect(key('calendar_tx_t-old'), findsOneWidget);
  });

  testWidgets('large text and light theme do not overflow at 360x800', (
    tester,
  ) async {
    server.addTx(
      't-big',
      'A very long description ' * 6,
      999999999999.99,
      _at(12, 6),
    );
    await openFinance(
      tester,
      size: const Size(360, 800),
      theme: JarvisTheme.light(),
      textScale: 1.3,
    );
    expect(tester.takeException(), isNull);
    await tapKey(tester, 'finance_nav_calendar');
    await tapKey(tester, 'calendar_day_${_date(_at(12, 0))}');
    expect(tester.takeException(), isNull);
  });
}
