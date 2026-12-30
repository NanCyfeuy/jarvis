import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/core/utils/currency_formatter.dart';
import 'package:jarvis_mobile/features/finance/calendar_view.dart';
import 'package:jarvis_mobile/features/finance/finance_controller.dart';
import 'package:jarvis_mobile/features/finance/finance_shell.dart';
import 'package:jarvis_mobile/features/finance/finance_ui.dart';
import 'package:jarvis_mobile/features/finance/spending_chart.dart';

String _month(DateTime day) =>
    '${day.year}-${day.month.toString().padLeft(2, '0')}';

/// Two budgets and one transaction in this month, nothing in the others.
class _Server {
  final months = <String>[];
  bool fails = false;
  bool hasOverall = false;
  bool hasDays = false;
  bool daysFail = false;

  Map<String, dynamic> _budget(String category, double limit, double spent) => {
    'id': 'b-$category',
    'category': category,
    'monthly_limit': limit,
    'currency': 'IDR',
    'spent': spent,
    'remaining': limit - spent,
    'percent_used': spent / limit * 100,
    'is_over_budget': spent > limit,
  };

  Future<http.Response> handle(http.Request request) async {
    final query = request.url.queryParameters;
    final now = DateTime.now();
    final isNow = query['month'] == _month(now);
    Object body = {'items': [], 'total': 0};
    switch (request.url.path.split('/').last) {
      case 'summary':
        months.add(query['month'] ?? '');
        if (fails) {
          return http.Response('{"detail": "Busy"}', 503);
        }
        body = {
          'currency': 'IDR',
          'total_income': isNow ? 1500000 : 0,
          'total_expense': isNow ? 1240000 : 0,
          'net_cashflow': 0,
          'by_category': [],
          'budgets': [
            _budget('food', 1000000, 720000),
            _budget('transport', 300000, 310000),
            if (hasOverall) _budget('overall', 1000000, 1240000),
          ],
          'goals': [],
        };
      case 'calendar':
        if (daysFail) {
          return http.Response('{"detail": "Busy"}', 503);
        }
        body = {
          'month': query['month'],
          'currency': 'IDR',
          'total_income': 0,
          'total_expense': 0,
          'net': 0,
          'days': [
            // 5,000 on the 1st of this month, 8,000 on that of the last one.
            if (hasDays)
              {
                'date': '${query['month']}-01',
                'income': 0,
                'expense': isNow ? 5000 : 8000,
                'net': 0,
              },
          ],
        };
      case 'transactions' when isNow:
        body = {
          'total': 1,
          'items': [
            {
              'id': 't1',
              'tx_type': 'expense',
              'amount': 25000,
              'currency': 'IDR',
              'category': 'food',
              'description': 'Lunch',
              'wallet_id': 'w1',
              'occurred_at': DateTime(
                now.year,
                now.month,
                now.day,
              ).toUtc().toIso8601String(),
            },
          ],
        };
    }
    return http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
}

Future<void> _open(
  WidgetTester tester,
  _Server server, {
  Size size = const Size(390, 844),
  double scale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final controller = FinanceController(
    apiClient: JarvisApiClient(
      storage: MemoryTokenStorage(
        initialServerUrl: 'http://10.0.0.2:8000',
        initialAccessToken: 'a',
        initialRefreshToken: 'r',
      ),
      httpClient: MockClient(server.handle),
    ),
  );
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: JarvisTheme.light(),
      home: FinanceShell(
        controller: controller,
        initialEntry: FinanceEntryPoint.summary,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void _useIndonesian() {
  appLanguage.value = AppLanguage.id;
  addTearDown(() => appLanguage.value = AppLanguage.en);
}

void main() {
  testWidgets('the summary shows what was spent and what is left', (
    tester,
  ) async {
    await _open(tester, _Server());
    expect(find.text('IDR 1,240,000'), findsOneWidget);
    expect(find.text('IDR 270,000 of the budget left'), findsOneWidget);
    expect(find.text('IDR 720,000 of IDR 1,000,000'), findsOneWidget);
    expect(find.byKey(const Key('summary_tx_t1')), findsOneWidget);
  });

  testWidgets('an overall budget counts instead of the categories', (
    tester,
  ) async {
    await _open(tester, _Server()..hasOverall = true);
    expect(find.text('IDR 240,000 over budget'), findsOneWidget);
  });

  testWidgets('another month is asked for and shown', (tester) async {
    final server = _Server();
    await _open(tester, server);
    await tester.tap(find.byKey(const Key('summary_month_prev')));
    await tester.pumpAndSettle();
    final now = DateTime.now();
    expect(server.months.last, _month(DateTime(now.year, now.month - 1)));
    expect(find.text('IDR 0'), findsOneWidget);
    expect(find.byKey(const Key('summary_tx_t1')), findsNothing);
  });

  testWidgets('a failed summary can be loaded again', (tester) async {
    final server = _Server()..fails = true;
    await _open(tester, server);
    final retry = find.byKey(const Key('summary_retry'));
    expect(retry, findsOneWidget);
    server.fails = false;
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(retry, findsNothing);
    expect(find.text('IDR 1,240,000'), findsOneWidget);
  });

  testWidgets('the chart compares with the month before and reads a day', (
    tester,
  ) async {
    await _open(tester, _Server()..hasDays = true);
    final now = DateTime.now();
    final before = monthName(DateTime(now.year, now.month - 1).month);
    final chart = find.byKey(const Key('summary_chart'));
    expect(
      find.text('IDR 3,000 less than at this point in $before'),
      findsOneWidget,
    );

    final first = tester.getTopLeft(chart) + const Offset(2, 60);
    await tester.tapAt(first);
    await tester.pump();
    final day = formatShortDay(DateTime(now.year, now.month));
    final details = '$day · IDR 5,000 that day · IDR 5,000 in all';
    expect(find.text(details), findsOneWidget);
    final semantics = tester.getSemantics(find.byType(SpendingChart));
    expect(semantics.label, startsWith('Spending by day.'));
    expect(semantics.value, details);

    // The same day again leads back to the comparison.
    await tester.tapAt(first);
    await tester.pump();
    expect(find.text(details), findsNothing);
  });

  testWidgets('the summary stands without the chart when it cannot load', (
    tester,
  ) async {
    final server = _Server()
      ..hasDays = true
      ..daysFail = true;
    await _open(tester, server);
    expect(find.text('IDR 1,240,000'), findsOneWidget);
    expect(find.byType(SpendingChart), findsNothing);
    server.daysFail = false;
    await tester.tap(find.byKey(const Key('summary_chart_retry')));
    await tester.pumpAndSettle();
    expect(find.byType(SpendingChart), findsOneWidget);
  });

  testWidgets('a screen reader hears the name of a budget first', (
    tester,
  ) async {
    await _open(tester, _Server());
    final budget = find.byKey(const Key('summary_budget_food'));
    await tester.ensureVisible(budget);
    await tester.pump();
    expect(
      tester.getSemantics(budget).label,
      'Food\nIDR 720,000 of IDR 1,000,000',
    );
  });

  for (final language in AppLanguage.values) {
    testWidgets('every part fits a small screen in ${language.name}', (
      tester,
    ) async {
      appLanguage.value = language;
      addTearDown(() => appLanguage.value = AppLanguage.en);
      await _open(tester, _Server(), size: const Size(320, 640), scale: 2);
      for (final view in ['transactions', 'statistics', 'wallets']) {
        expect(tester.takeException(), isNull);
        final tab = find.byKey(Key('finance_nav_$view'));
        await tester.ensureVisible(tab);
        await tester.tap(tab);
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const Key('finance_nav_calendar')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('money and built-in categories follow the language', (
    tester,
  ) async {
    _useIndonesian();
    await _open(tester, _Server());
    expect(find.text('Rp1.240.000'), findsOneWidget);
    expect(find.text('Sisa anggaran Rp270.000'), findsOneWidget);
    expect(find.text('-Rp25.000'), findsOneWidget);
    expect(find.text('Makan'), findsOneWidget);
  });

  test('rupiah get their separators while they are typed', () {
    TextEditingValue type(
      String text, {
      int? cursor,
      String currency = 'IDR',
    }) => AmountFormatter(currency).formatEditUpdate(
      TextEditingValue.empty,
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: cursor ?? text.length),
      ),
    );
    expect(type('45000').text, '45,000');
    expect(type('45,0000').text, '450,000');
    expect(type('-1500.5').text, '-1,500.5');
    expect(type('4x').text, '4x');
    expect(type('1500', currency: 'USD').text, '1500');
    // The cursor stays before the same digits.
    expect(type('1234567', cursor: 3).selection.end, 4);
    // Behind a deleted separator the next delete takes a digit.
    expect(type('1500', cursor: 1).selection.end, 1);

    _useIndonesian();
    expect(type('1500000').text, '1.500.000');
    expect(type('1500,25').text, '1.500,25');
    expect(parseAmount(type('1500000').text), 1500000);
  });

  test('amounts are written and read in the language of the app', () {
    expect(formatMoney(1240000.5, 'IDR'), 'IDR 1,240,000.50');
    expect(parseAmount('1,500.50'), 1500.5);
    expect(parseAmount('1.500'), isNull);

    _useIndonesian();
    expect(formatMoney(1240000.5, 'IDR'), 'Rp1.240.000,50');
    expect(formatMoney(-12, 'USD'), '-USD 12');
    expect(formatMoney(1500, ''), '1.500');
    expect(parseAmount('1.500'), 1500);
    expect(parseAmount('1.500.000,25'), 1500000.25);
    expect(parseAmount('12,5'), 12.5);
    expect(parseAmount('45000'), 45000);
    // Forms fill in what is saved without separators of thousands.
    expect(parseAmount('12.50'), 12.5);
    expect(parseAmount('1,500'), isNull);
    expect(parseAmount('1.50.000'), isNull);
    expect(compactAmount(1250000), '1,3jt');
    expect(compactAmount(45000), '45rb');
  });
}
