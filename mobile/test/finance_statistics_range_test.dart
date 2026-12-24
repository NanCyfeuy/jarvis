import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/finance/category_sheet.dart';
import 'package:jarvis_mobile/features/finance/finance_controller.dart';
import 'package:jarvis_mobile/features/finance/finance_shell.dart';

import 'finance_statistics_ui_test.dart' show StatsServer;

final _now = DateTime.now();

String _two(int value) => value.toString().padLeft(2, '0');
String _date(int day) => '${_now.year}-${_two(_now.month)}-${_two(day)}';
String _typed(int year, int month, int day) =>
    '${_two(month)}/${_two(day)}/$year';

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
        theme: JarvisTheme.dark(),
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

  /// Types a range into the open date range picker and confirms it.
  Future<void> enterRange(WidgetTester tester, String from, String to) async {
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle();
    final fields = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(fields.first, from);
    await tester.enterText(fields.last, to);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
  }

  Future<void> pickDays(WidgetTester tester, int from, int to) async {
    await tapKey(tester, 'stats_period_custom');
    await enterRange(
      tester,
      _typed(_now.year, _now.month, from),
      _typed(_now.year, _now.month, to),
    );
  }

  testWidgets('a custom range is sent, shown, and can be changed', (
    tester,
  ) async {
    await openStats(tester);
    await pickDays(tester, 11, 12);
    expect(server.statsQueries.last['start_date'], _date(11));
    expect(server.statsQueries.last['end_date'], _date(12));
    expect(server.statsQueries.last.containsKey('month'), isFalse);
    expect(key('stats_prev'), findsNothing);
    expect(key('stats_next'), findsNothing);
    expect(key('stats_range'), findsOneWidget);
    expect(inside('stats_income', 'IDR 0'), findsOneWidget);
    expect(inside('stats_expense', '50,000'), findsOneWidget);

    await tapKey(tester, 'stats_range');
    await enterRange(
      tester,
      _typed(_now.year, _now.month, 10),
      _typed(_now.year, _now.month, 12),
    );
    expect(server.statsQueries.last['start_date'], _date(10));
    expect(inside('stats_income', '5,000,000'), findsOneWidget);
  });

  testWidgets('a cancelled picker keeps the former period', (tester) async {
    await openStats(tester);
    final requests = server.statsQueries.length;
    await tapKey(tester, 'stats_period_custom');
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(server.statsQueries, hasLength(requests));
    expect(key('stats_prev'), findsOneWidget);
    expect(key('stats_range'), findsNothing);
  });

  testWidgets('a range that is too long shows the server message', (
    tester,
  ) async {
    await openStats(tester);
    await tapKey(tester, 'stats_period_custom');
    await enterRange(
      tester,
      _typed(2000, 1, 1),
      _typed(_now.year, _now.month, 12),
    );
    expect(find.text('Invalid period'), findsOneWidget);
    expect(key('stats_income'), findsNothing);
    expect(key('stats_range'), findsOneWidget);
  });

  testWidgets('touching a bar shows its date and amounts', (tester) async {
    await openStats(tester);
    await pickDays(tester, 10, 12);
    await tester.ensureVisible(key('stats_trend'));
    await tester.pumpAndSettle();
    final chart = tester.getRect(
      find.descendant(of: key('stats_trend'), matching: find.byType(BarChart)),
    );
    String details() =>
        tester.widget<Text>(key('stats_trend_details')).data ?? '';

    await tester.tapAt(
      Offset(chart.left + chart.width * 0.85, chart.center.dy),
    );
    await tester.pumpAndSettle();
    expect(details(), contains('12, ${_now.year}'));
    expect(details(), contains('Expense IDR 50,000'));
    expect(details(), contains('Income IDR 0'));

    await tester.tapAt(
      Offset(chart.left + chart.width * 0.25, chart.center.dy),
    );
    await tester.pumpAndSettle();
    expect(details(), contains('10, ${_now.year}'));
    expect(details(), contains('Income IDR 5,000,000'));
  });

  testWidgets('axis labels never overlap at 360 wide', (tester) async {
    await openStats(tester, size: const Size(360, 800));

    void expectApart() {
      final labels = find.descendant(
        of: find.byType(BarChart),
        matching: find.byType(Text),
      );
      final rects = [
        for (var i = 0; i < labels.evaluate().length; i++)
          tester.getRect(labels.at(i)),
      ];
      expect(rects.length, greaterThan(4));
      for (var i = 0; i < rects.length; i++) {
        for (var j = i + 1; j < rects.length; j++) {
          expect(rects[i].overlaps(rects[j]), isFalse);
        }
      }
    }

    await tester.ensureVisible(key('stats_trend'));
    await tester.pumpAndSettle();
    expectApart();
    await tapKey(tester, 'stats_period_year');
    await tester.ensureVisible(key('stats_trend'));
    await tester.pumpAndSettle();
    expectApart();
  });

  testWidgets('a category lists more than 500 transactions', (tester) async {
    server.addTx('t-first', 'First', 1, DateTime(_now.year, _now.month, 1));
    for (var i = 0; i < 600; i++) {
      server.addTx(
        't-many$i',
        'Snack $i',
        1,
        DateTime(_now.year, _now.month, 2, 0, i),
      );
    }
    server.addTx(
      't-usd',
      'Hotel',
      80,
      DateTime(_now.year, _now.month, 11),
      currency: 'USD',
    );
    await openStats(tester);
    await tapKey(tester, 'stats_category_food');
    final offsets = [
      for (final uri in server.reads)
        if (uri.queryParameters['category'] == 'food')
          uri.queryParameters['offset'],
    ];
    expect(offsets, ['0', '500']);
    expect(key('stats_tx_t-usd'), findsNothing);

    await tester.scrollUntilVisible(
      key('stats_tx_t-first'),
      2000,
      scrollable: find.descendant(
        of: find.byType(CategorySheet),
        matching: find.byType(Scrollable),
      ),
      maxScrolls: 100,
    );
    expect(key('stats_tx_t-first'), findsOneWidget);
  });

  testWidgets('deleting from the category sheet updates the statistics', (
    tester,
  ) async {
    await openStats(tester);
    await tapKey(tester, 'stats_category_food');
    await tapKey(tester, 'stats_tx_t-lunch');
    await tapKey(tester, 'entry_delete');
    await tapKey(tester, 'entry_delete_confirm');
    expect(key('stats_tx_t-lunch'), findsNothing);
    expect(find.text('No transactions in this period.'), findsOneWidget);

    await tester.tapAt(const Offset(195, 20));
    await tester.pumpAndSettle();
    expect(key('stats_category_food'), findsNothing);
    expect(inside('stats_expense', '5,000'), findsOneWidget);
  });

  testWidgets('the category sheet shows a failed load and retries', (
    tester,
  ) async {
    await openStats(tester);
    server.failTransactions = true;
    await tapKey(tester, 'stats_category_food');
    expect(key('stats_sheet_retry'), findsOneWidget);
    expect(find.text('No transactions in this period.'), findsNothing);
    server.failTransactions = false;
    await tapKey(tester, 'stats_sheet_retry');
    expect(key('stats_sheet_retry'), findsNothing);
    expect(key('stats_tx_t-lunch'), findsOneWidget);
  });

  testWidgets('a reload that fails keeps the figures of the same period', (
    tester,
  ) async {
    await openStats(tester);
    server.failStats = true;
    await tester.fling(
      find.byType(RefreshIndicator).hitTestable(),
      const Offset(0, 400),
      1000,
    );
    await tester.pumpAndSettle();
    expect(key('stats_retry'), findsOneWidget);
    expect(inside('stats_expense', '50,000'), findsOneWidget);

    await tapKey(tester, 'stats_prev');
    expect(key('stats_retry'), findsOneWidget);
    expect(key('stats_expense'), findsNothing);
  });

  testWidgets('a year with large amounts and large text fits at 320 wide', (
    tester,
  ) async {
    server.addTx(
      't-huge',
      'House',
      999999999999.99,
      DateTime(_now.year, _now.month, 3),
      category: 'a very long category name that needs more than one line',
    );
    await openStats(tester, size: const Size(320, 640), textScale: 2);
    await tapKey(tester, 'stats_period_year');
    await tester.ensureVisible(key('stats_trend'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
