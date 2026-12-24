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

import 'finance_activity_ui_test.dart' show ActivityServer;

final _now = DateTime.now();

String _two(int value) => value.toString().padLeft(2, '0');
String _month(DateTime d) => '${d.year}-${_two(d.month)}';
String _date(DateTime d) => '${_month(d)}-${_two(d.day)}';

/// [ActivityServer] with `GET /stats`, per docs/FINANCE_API.md section 7.
class StatsServer extends ActivityServer {
  bool failStats = false;

  /// When set, `/stats` for this month answers only after [slowReply].
  String? slowMonth;
  late final Completer<void> slowStats = Completer<void>();

  List<Map<String, String>> get statsQueries => [
    for (final uri in reads)
      if (uri.path.endsWith('/stats')) uri.queryParameters,
  ];

  http.Response _send(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  http.Response _fail(int status, String code, String message) => _send({
    'error': {'code': code, 'message': message, 'details': {}},
  }, status);

  Iterable<Map<String, dynamic>> _between(
    DateTime start,
    DateTime end,
    String currency,
    String? walletId,
  ) => transactions.where((t) {
    final time = DateTime.parse(t['occurred_at'] as String).toLocal();
    return !time.isBefore(start) &&
        time.isBefore(DateTime(end.year, end.month, end.day + 1)) &&
        t['currency'] == currency &&
        (walletId == null || t['wallet_id'] == walletId);
  });

  double _sum(Iterable<Map<String, dynamic>> rows, String type) => rows
      .where((t) => t['tx_type'] == type)
      .fold(0, (sum, t) => sum + (t['amount'] as double));

  List<Map<String, dynamic>> _byCategory(
    Iterable<Map<String, dynamic>> rows,
    String type,
  ) {
    final all = _sum(rows, type);
    final totals = <String, double>{};
    final counts = <String, int>{};
    for (final t in rows.where((t) => t['tx_type'] == type)) {
      final key = t['category'] as String;
      totals[key] = (totals[key] ?? 0) + (t['amount'] as double);
      counts[key] = (counts[key] ?? 0) + 1;
    }
    final keys = totals.keys.toList()
      ..sort((a, b) {
        final order = totals[b]!.compareTo(totals[a]!);
        return order != 0 ? order : a.compareTo(b);
      });
    return [
      for (final key in keys)
        {
          'category': key,
          'name': '${key[0].toUpperCase()}${key.substring(1)}',
          'icon': 'category',
          'color': '#64748B',
          'total': totals[key],
          'count': counts[key],
          'share_percent': (totals[key]! / all * 1000).round() / 10,
        },
    ];
  }

  http.Response _stats(Map<String, String> q) {
    final month = q['month'];
    final startText = q['start_date'];
    final endText = q['end_date'];
    if ((month != null && (startText != null || endText != null)) ||
        (startText == null) != (endText == null)) {
      return _fail(400, 'INVALID_PERIOD', 'Invalid period');
    }
    final DateTime start;
    final DateTime end;
    if (startText != null) {
      start = DateTime.parse(startText);
      end = DateTime.parse(endText!);
    } else {
      start = DateTime.parse('${month ?? _month(_now)}-01');
      end = DateTime(start.year, start.month + 1, 0);
    }
    final days =
        DateTime.utc(
          end.year,
          end.month,
          end.day,
        ).difference(DateTime.utc(start.year, start.month, start.day)).inDays +
        1;
    if (days < 1 || days > 3660) {
      return _fail(400, 'INVALID_PERIOD', 'Invalid period');
    }
    final walletId = q['wallet_id'];
    final wallet = wallets.firstWhere(
      (w) => walletId == null ? w['is_default'] == true : w['id'] == walletId,
    );
    final currency = q['currency'] ?? wallet['currency'] as String;
    if (walletId != null && currency != wallet['currency']) {
      return _fail(400, 'WALLET_CURRENCY_MISMATCH', 'Currency mismatch');
    }
    final rows = _between(start, end, currency, walletId).toList();
    final fullMonth =
        start.day == 1 && end == DateTime(start.year, start.month + 1, 0);
    final previousEnd = DateTime(start.year, start.month, start.day - 1);
    final previousStart = fullMonth
        ? DateTime(start.year, start.month - 1)
        : DateTime(start.year, start.month, start.day - days);
    final previous = _between(
      previousStart,
      previousEnd,
      currency,
      walletId,
    ).toList();
    final byMonth = days > 62;
    final buckets = <String, List<Map<String, dynamic>>>{};
    for (var i = 0; i < days; i++) {
      final day = DateTime(start.year, start.month, start.day + i);
      buckets.putIfAbsent(byMonth ? _month(day) : _date(day), () => []);
    }
    for (final t in rows) {
      final time = DateTime.parse(t['occurred_at'] as String).toLocal();
      buckets[byMonth ? _month(time) : _date(time)]!.add(t);
    }
    final income = _sum(rows, 'income');
    final expense = _sum(rows, 'expense');
    return _send({
      'start_date': _date(start),
      'end_date': _date(end),
      'currency': currency,
      'wallet_id': walletId,
      'bucket': byMonth ? 'month' : 'day',
      'total_income': income,
      'total_expense': expense,
      'net': income - expense,
      'transaction_count': rows.length,
      'average_daily_expense': (expense / days * 100).round() / 100,
      'previous': {
        'start_date': _date(previousStart),
        'end_date': _date(previousEnd),
        'total_income': _sum(previous, 'income'),
        'total_expense': _sum(previous, 'expense'),
        'net': _sum(previous, 'income') - _sum(previous, 'expense'),
      },
      'expense_by_category': _byCategory(rows, 'expense'),
      'income_by_category': _byCategory(rows, 'income'),
      'trend': [
        for (final bucket in buckets.entries)
          {
            'bucket': bucket.key,
            'income': _sum(bucket.value, 'income'),
            'expense': _sum(bucket.value, 'expense'),
            'net': _sum(bucket.value, 'income') - _sum(bucket.value, 'expense'),
          },
      ],
      'by_wallet': [
        for (final w in wallets)
          if (rows.any((t) => t['wallet_id'] == w['id']))
            {
              'wallet_id': w['id'],
              'name': w['name'],
              'icon': w['icon'],
              'color': w['color'],
              'income': _sum(
                rows.where((t) => t['wallet_id'] == w['id']),
                'income',
              ),
              'expense': _sum(
                rows.where((t) => t['wallet_id'] == w['id']),
                'expense',
              ),
            },
      ],
    });
  }

  @override
  Future<http.Response> handle(http.Request request) async {
    if (request.method == 'GET' && request.url.path.endsWith('/stats')) {
      reads.add(request.url);
      if (failStats) {
        return _fail(500, 'INTERNAL_ERROR', 'Internal server error');
      }
      final q = request.url.queryParameters;
      final reply = _stats(q);
      if (slowMonth != null && q['month'] == slowMonth) {
        await slowStats.future;
      }
      return reply;
    }
    return super.handle(request);
  }
}

void main() {
  late StatsServer server;

  setUp(() => server = StatsServer());

  Finder key(String value) => find.byKey(Key(value));

  Finder inside(String parent, String text) =>
      find.descendant(of: key(parent), matching: find.textContaining(text));

  Future<void> tapKey(WidgetTester tester, String value) async {
    await tester.ensureVisible(key(value));
    await tester.pumpAndSettle();
    await tester.tap(key(value));
    await tester.pumpAndSettle();
  }

  Future<void> openStats(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    ThemeData? theme,
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final controller = FinanceController(
      apiClient: JarvisApiClient(
        storage: MemoryTokenStorage(
          initialServerUrl: 'http://192.168.1.5:8000',
          initialAccessToken: 'tok-1',
          initialRefreshToken: 'ref-1',
        ),
        httpClient: MockClient(server.handle),
      ),
    );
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
    await tapKey(tester, 'finance_nav_statistics');
  }

  test('the fake server follows the contract', () async {
    Future<Map<String, dynamic>> get(String query) async {
      final reply = await server.handle(
        http.Request('GET', Uri.parse('http://x/api/v1/finance/stats?$query')),
      );
      return jsonDecode(reply.body) as Map<String, dynamic>;
    }

    final month = await get('month=${_month(_now)}');
    expect(month['total_expense'], 50000.0);
    expect(month['total_income'], 5000000.0);
    expect((month['previous'] as Map)['total_expense'], 30000.0);
    expect((month['expense_by_category'] as List).first['category'], 'food');
    final year = await get(
      'start_date=${_now.year}-01-01&end_date=${_now.year}-12-31',
    );
    expect(year['trend'], hasLength(12));
    final bad = await get('month=2026-12&start_date=2026-12-01');
    expect((bad['error'] as Map)['code'], 'INVALID_PERIOD');
  });

  testWidgets('shows the totals and categories of this month', (tester) async {
    await openStats(tester);
    expect(inside('stats_income', '5,000,000'), findsOneWidget);
    expect(inside('stats_expense', '50,000'), findsOneWidget);
    expect(inside('stats_net', '4,950,000'), findsOneWidget);
    expect(key('stats_average'), findsOneWidget);
    // 50,000 now against 30,000 in the month before.
    expect(inside('stats_change', '67%'), findsOneWidget);
    expect(key('stats_donut'), findsOneWidget);
    expect(inside('stats_category_food', '45,000'), findsOneWidget);
    expect(inside('stats_category_food', '90%'), findsOneWidget);
    expect(
      tester.getTopLeft(key('stats_category_food')).dy,
      lessThan(tester.getTopLeft(key('stats_category_transport')).dy),
    );
    await tester.ensureVisible(key('stats_trend'));
    await tester.ensureVisible(key('stats_wallet_row_w-main'));
    expect(inside('stats_wallet_row_w-main', '50,000'), findsOneWidget);
  });

  testWidgets('switches to income categories', (tester) async {
    await openStats(tester);
    await tapKey(tester, 'stats_kind_income');
    expect(inside('stats_category_salary', '5,000,000'), findsOneWidget);
    expect(key('stats_category_food'), findsNothing);
  });

  testWidgets('moves by month and by year', (tester) async {
    await openStats(tester);
    expect(server.statsQueries.last['month'], _month(_now));
    await tapKey(tester, 'stats_prev');
    expect(
      server.statsQueries.last['month'],
      _month(DateTime(_now.year, _now.month - 1)),
    );
    expect(inside('stats_expense', '30,000'), findsOneWidget);
    // Without a period before it to compare with, there is no percentage.
    expect(inside('stats_change', '%'), findsNothing);
    await tapKey(tester, 'stats_period_year');
    await tapKey(tester, 'stats_prev');
    final query = server.statsQueries.last;
    final year = int.parse(query['start_date']!.substring(0, 4));
    expect(query['start_date'], '$year-01-01');
    expect(query['end_date'], '$year-12-31');
    expect(query.containsKey('month'), isFalse);
    expect(year, lessThan(_now.year));
    expect(key('stats_period_custom'), findsOneWidget);
  });

  testWidgets('filters by wallet', (tester) async {
    await openStats(tester);
    await tapKey(tester, 'stats_wallet_w-bca');
    expect(server.statsQueries.last['wallet_id'], 'w-bca');
    expect(inside('stats_income', '5,000,000'), findsOneWidget);
    expect(key('stats_category_food'), findsNothing);
    await tapKey(tester, 'stats_wallet_all');
    expect(server.statsQueries.last.containsKey('wallet_id'), isFalse);
    expect(key('stats_category_food'), findsOneWidget);
  });

  testWidgets('never mixes currencies', (tester) async {
    server.addWallet('w-usd', 'Travel', 'cash', 10, currency: 'USD');
    server.addTx(
      't-usd',
      'Hotel',
      80,
      DateTime(_now.year, _now.month, 11, 9),
      wallet: 'w-usd',
      currency: 'USD',
    );
    await openStats(tester);
    expect(inside('stats_expense', '50,000'), findsOneWidget);
    await tapKey(tester, 'stats_currency_USD');
    expect(server.statsQueries.last['currency'], 'USD');
    expect(inside('stats_expense', 'USD 80'), findsOneWidget);
    // A wallet decides the currency itself.
    await tapKey(tester, 'stats_wallet_w-bca');
    expect(inside('stats_income', 'IDR 5,000,000'), findsOneWidget);
    expect(key('stats_retry'), findsNothing);
  });

  testWidgets('has no currency choice with a single currency', (tester) async {
    await openStats(tester);
    expect(key('stats_currency_IDR'), findsNothing);
  });

  testWidgets('a category opens its transactions, which can be edited', (
    tester,
  ) async {
    await openStats(tester);
    await tapKey(tester, 'stats_category_food');
    expect(key('stats_tx_t-lunch'), findsOneWidget);
    expect(key('stats_tx_t-bus'), findsNothing);
    expect(key('stats_tx_t-old'), findsNothing);
    await tapKey(tester, 'stats_tx_t-lunch');
    await tester.enterText(key('entry_amount'), '95000');
    await tapKey(tester, 'entry_save');
    expect(inside('stats_tx_t-lunch', '95,000'), findsOneWidget);
    await tester.tapAt(const Offset(195, 10));
    await tester.pumpAndSettle();
    expect(inside('stats_expense', '100,000'), findsOneWidget);
  });

  testWidgets('a period without transactions says so', (tester) async {
    server.transactions.clear();
    await openStats(tester);
    expect(key('stats_empty'), findsOneWidget);
    expect(key('stats_donut'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a failed load shows the message and retries', (tester) async {
    server.failStats = true;
    await openStats(tester);
    expect(find.text('Internal server error'), findsOneWidget);
    server.failStats = false;
    await tapKey(tester, 'stats_retry');
    expect(inside('stats_expense', '50,000'), findsOneWidget);
    expect(key('stats_retry'), findsNothing);
  });

  testWidgets('a slow older month does not replace a newer one', (
    tester,
  ) async {
    server.slowMonth = _month(DateTime(_now.year, _now.month - 1));
    await openStats(tester);
    await tester.tap(key('stats_prev'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(key('stats_next'));
    await tester.pump(const Duration(milliseconds: 50));
    server.slowStats.complete();
    await tester.pumpAndSettle();
    expect(inside('stats_expense', '50,000'), findsOneWidget);
  });

  testWidgets('many categories and large text fit at 360x800', (tester) async {
    for (var i = 0; i < 15; i++) {
      server.addTx(
        't-c$i',
        'Item $i',
        999999999.0 + i,
        DateTime(_now.year, _now.month, 3, 8),
        category: 'a rather long category name $i',
      );
    }
    for (final theme in [JarvisTheme.light(), JarvisTheme.dark()]) {
      await openStats(
        tester,
        size: const Size(360, 800),
        theme: theme,
        textScale: 1.3,
      );
      expect(tester.takeException(), isNull);
      await tapKey(tester, 'stats_period_year');
      await tester.ensureVisible(key('stats_trend'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });
}
