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
import 'package:jarvis_mobile/features/home/home_controller.dart';
import 'package:jarvis_mobile/features/home/overview_screen.dart';

Map<String, dynamic> _goal(
  String id,
  String name, {
  num target = 1000000,
  num current = 100000,
  String status = 'active',
  String? date,
}) => {
  'id': id,
  'name': name,
  'target_amount': target,
  'current_amount': current,
  'currency': 'IDR',
  'target_date': date,
  'status': status,
  'progress_percent': current / target * 100,
};

class _Server {
  List<Map<String, dynamic>> goals = [_goal('g1', 'Trip')];
  Completer<void>? writeGate;
  bool failWrites = false;
  int writes = 0;
  Object? lastBody;

  http.Response _json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    if (path == '/api/v1/finance/goals' && request.method == 'GET') {
      return _json({'items': goals, 'total': goals.length});
    }
    if (path.startsWith('/api/v1/finance/goals')) {
      writes++;
      lastBody = request.body.isEmpty ? null : jsonDecode(request.body);
      await writeGate?.future;
      return failWrites
          ? _json({
              'error': {'code': 'FAILED', 'message': 'Write failed'},
            }, 500)
          : _json(goals.first);
    }
    if (path == '/api/v1/finance/summary') {
      return _json({
        'currency': 'IDR',
        'total_expense': 0,
        'goals': goals,
        'budgets': [],
      });
    }
    if (path == '/api/v1/finance/wallets') {
      return _json({
        'items': [
          {'id': 'w1', 'name': 'Cash', 'currency': 'IDR', 'is_default': true},
        ],
        'totals': [],
      });
    }
    return _json({'items': [], 'total': 0});
  }

  JarvisApiClient client() => JarvisApiClient(
    storage: MemoryTokenStorage(
      initialServerUrl: 'http://192.168.1.5:8000',
      initialAccessToken: 'tok-1',
      initialRefreshToken: 'ref-1',
    ),
    httpClient: MockClient(handle),
  );
}

void main() {
  Future<void> openShell(
    WidgetTester tester,
    _Server server, {
    FinanceEntryPoint entry = FinanceEntryPoint.goals,
    Size size = const Size(390, 844),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final controller = FinanceController(apiClient: server.client());
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: FinanceShell(controller: controller, initialEntry: entry),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  /// Starts a deposit that stays in flight and closes its sheet.
  Future<void> depositAndClose(WidgetTester tester, _Server server) async {
    server.writeGate = Completer<void>();
    await tapKey(tester, 'goal_money_g1');
    await tester.enterText(find.byKey(const Key('goal_money_amount')), '5000');
    await tester.tap(find.byKey(const Key('goal_money_save')));
    await tester.pump();
    Navigator.of(
      tester.element(find.byKey(const Key('goal_money_save'))),
    ).pop();
  }

  testWidgets('Home opens Finance at the savings goals', (tester) async {
    tester.view.physicalSize = const Size(390, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final server = _Server()..goals = [_goal('near', 'Near', current: 996000)];
    final home = HomeController(apiClient: server.client());
    addTearDown(home.dispose);
    await home.load();
    final opened = <FinanceEntryPoint>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: Scaffold(
          body: OverviewScreen(controller: home, onOpenFinance: opened.add),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('99%'), findsOneWidget);
    await tapKey(tester, 'home_goals_open');
    expect(opened, [FinanceEntryPoint.goals]);
  });

  testWidgets('the goals entry point shows the goals screen', (tester) async {
    await openShell(tester, _Server());
    expect(find.widgetWithText(AppBar, 'Savings goals'), findsOneWidget);
  });

  testWidgets('only an unfinished goal with a past date is overdue', (
    tester,
  ) async {
    final today = DateTime.now();
    final noonToday = DateTime(
      today.year,
      today.month,
      today.day,
      12,
    ).toUtc().toIso8601String();
    const past = '2020-01-15T05:00:00Z';
    final server = _Server()
      ..goals = [
        _goal('late', 'Late', date: past),
        _goal('today', 'Today', date: noonToday),
        _goal(
          'done',
          'Done',
          current: 1000000,
          status: 'completed',
          date: past,
        ),
        _goal('near', 'Near', current: 996000),
      ];
    await openShell(tester, server);
    Finder inRow(String id, String text) => find.descendant(
      of: find.byKey(Key('goal_row_$id')),
      matching: find.text(text),
    );
    expect(inRow('late', 'Overdue'), findsOneWidget);
    expect(inRow('today', 'Overdue'), findsNothing);
    await tester.scrollUntilVisible(
      find.byKey(const Key('goal_row_done')),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(inRow('done', 'Overdue'), findsNothing);
    expect(inRow('near', '99%'), findsOneWidget);
  });

  testWidgets('a failure after the sheet closed is still shown', (
    tester,
  ) async {
    final server = _Server()..failWrites = true;
    await openShell(tester, server);
    await depositAndClose(tester, server);
    await tester.pumpAndSettle();
    server.writeGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Write failed'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a request that ends while the sheet closes keeps the screen', (
    tester,
  ) async {
    final server = _Server();
    await openShell(tester, server);
    await depositAndClose(tester, server);
    await tester.pump(const Duration(milliseconds: 20));
    server.writeGate!.complete();
    await tester.pumpAndSettle();
    expect(server.writes, 1);
    expect(find.widgetWithText(AppBar, 'Savings goals'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a request that ends after the sheet closed does not throw', (
    tester,
  ) async {
    final server = _Server();
    await openShell(tester, server);
    await depositAndClose(tester, server);
    await tester.pumpAndSettle();
    server.writeGate!.complete();
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Savings goals'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('renaming a goal with cents does not resend its target', (
    tester,
  ) async {
    final server = _Server()
      ..goals = [_goal('g1', 'Trip', target: 1234567.89, current: 0.1)];
    await openShell(tester, server);
    await tapKey(tester, 'goal_menu_g1');
    await tapKey(tester, 'goal_edit_g1');
    await tester.enterText(find.byKey(const Key('goal_form_name')), 'Bali');
    await tapKey(tester, 'goal_form_save');
    expect(server.lastBody, {'name': 'Bali'});
  });

  testWidgets('sheets fit a small screen with double text and a keyboard', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final server = _Server()
      ..goals = [
        _goal(
          'g1',
          'A long goal name ' * 6,
          target: 999999999999,
          current: 123456789012.5,
          status: 'paused',
          date: '2020-01-15T05:00:00Z',
        ),
      ];
    await openShell(tester, server, size: const Size(320, 640));
    expect(tester.takeException(), isNull);
    for (final (open, save) in [
      ('goal_money_g1', 'goal_money_save'),
      ('goals_add_btn', 'goal_form_save'),
    ]) {
      await tapKey(tester, open);
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(Key(save)));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(Key(save))).bottom, lessThan(361));
      expect(tester.takeException(), isNull);
      Navigator.of(tester.element(find.byKey(Key(save)))).pop();
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
    }
  });
}
