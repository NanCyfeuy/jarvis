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

/// [ActivityServer] with failures and delays on chosen requests.
class _EdgeServer extends ActivityServer {
  bool failCalendar = false;
  bool failWrites = false;
  String? slowMonth;
  late final Completer<void> slowMonthReply = Completer<void>();

  @override
  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    if ((failCalendar && path.endsWith('/calendar')) ||
        (failWrites && request.method != 'GET')) {
      return http.Response(
        jsonEncode({
          'error': {'code': 'X', 'message': 'Not available', 'details': {}},
        }),
        500,
        headers: {'content-type': 'application/json'},
      );
    }
    if (slowMonth != null &&
        path.endsWith('/transactions') &&
        request.url.queryParameters['month'] == slowMonth) {
      await slowMonthReply.future;
    }
    return super.handle(request);
  }
}

void main() {
  late _EdgeServer server;

  setUp(() => server = _EdgeServer());

  Future<void> openFinance(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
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

  testWidgets('an expense can become an income', (tester) async {
    await openFinance(tester);
    await tapKey(tester, 'tx_t-lunch');
    expect(key('entry_type_transfer'), findsNothing);
    await tapKey(tester, 'entry_type_income');
    await tapKey(tester, 'entry_category_salary');
    await tapKey(tester, 'entry_save');
    expect(server.lastBody(), {'tx_type': 'income', 'category': 'salary'});
  });

  testWidgets('saving an unchanged entry sends nothing', (tester) async {
    await openFinance(tester);
    await tapKey(tester, 'tx_t-lunch');
    await tapKey(tester, 'entry_save');
    expect(server.writes, isEmpty);
    expect(key('entry_save'), findsNothing);
  });

  testWidgets('a failed edit keeps the sheet and shows the error', (
    tester,
  ) async {
    await openFinance(tester);
    await tapKey(tester, 'tx_t-lunch');
    await tester.enterText(key('entry_amount'), '1');
    server.failWrites = true;
    await tapKey(tester, 'entry_save');
    expect(find.text('Not available'), findsOneWidget);
    expect(find.widgetWithText(TextField, '1'), findsOneWidget);
    server.failWrites = false;
    await tapKey(tester, 'entry_save');
    expect(server.lastBody(), {'amount': 1});
    expect(key('entry_save'), findsNothing);
  });

  testWidgets('a transaction can be deleted from the list', (tester) async {
    await openFinance(tester);
    await tapKey(tester, 'tx_t-lunch');
    await tapKey(tester, 'entry_delete');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(server.writes, isEmpty);
    await tapKey(tester, 'entry_delete');
    await tapKey(tester, 'entry_delete_confirm');
    expect(server.writes.single.method, 'DELETE');
    expect(key('tx_t-lunch'), findsNothing);
    expect(key('tx_t-bus'), findsOneWidget);
  });

  testWidgets('a slow month does not replace the month shown', (tester) async {
    server.slowMonth = _month(DateTime(_now.year, _now.month - 1));
    await openFinance(tester);
    await tester.tap(key('tx_month_prev'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(key('tx_month_next'));
    await tester.pump(const Duration(milliseconds: 50));
    server.slowMonthReply.complete();
    await tester.pumpAndSettle();
    expect(key('tx_t-lunch'), findsOneWidget);
    expect(key('tx_t-old'), findsNothing);
  });

  testWidgets('a search with over 500 matches says so', (tester) async {
    for (var i = 0; i < 510; i++) {
      server.addTx(
        't-many-$i',
        'Parking $i',
        1,
        DateTime(_now.year, _now.month - 2, 5, 1),
      );
    }
    await openFinance(tester);
    await tester.enterText(key('tx_search'), 'parking');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.text('Showing the newest 500 of 510'), findsOneWidget);
  });

  testWidgets('active filters are counted and survive a month change', (
    tester,
  ) async {
    await openFinance(tester);
    await tapKey(tester, 'tx_filter_btn');
    await tapKey(tester, 'tx_filter_wallet_w-bca');
    await tapKey(tester, 'tx_filter_category_salary');
    await tapKey(tester, 'tx_filter_apply');
    expect(find.text('Filter (2)'), findsOneWidget);
    await tapKey(tester, 'tx_month_prev');
    expect(server.reads.last.queryParameters['wallet_id'], 'w-bca');
    expect(server.reads.last.queryParameters['category'], 'salary');
    expect(key('tx_empty'), findsOneWidget);
  });

  testWidgets('calendar retries and includes the last second of a day', (
    tester,
  ) async {
    server.addTx(
      't-late',
      'Late snack',
      7000,
      DateTime(_now.year, _now.month, 12, 23, 59, 59),
    );
    server.addTx(
      't-next',
      'Next day',
      8000,
      DateTime(_now.year, _now.month, 13),
    );
    server.failCalendar = true;
    await openFinance(tester);
    await tapKey(tester, 'finance_nav_calendar');
    expect(find.text('Not available'), findsOneWidget);
    server.failCalendar = false;
    await tapKey(tester, 'calendar_retry');
    expect(find.text('Not available'), findsNothing);
    await tapKey(tester, 'calendar_day_${_month(_now)}-12');
    expect(key('calendar_tx_t-late'), findsOneWidget);
    expect(key('calendar_tx_t-next'), findsNothing);
  });
}
