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

class _GoalServer {
  final List<Map<String, dynamic>> goals = [
    _goal('g-trip', 'Bali Trip', 10000000, 2500000, date: '2027-06-30T04:00:00Z'),
    _goal('g-fund', 'Emergency Fund', 6000000, 6000000, status: 'completed'),
    _goal('g-bike', 'Bike', 4000000, 1000000, status: 'paused'),
  ];
  final List<String> currencies = ['IDR'];
  final List<http.Request> writes = [];
  bool failList = false;
  bool failWrites = false;
  Completer<void>? writeGate;

  static Map<String, dynamic> _goal(
    String id,
    String name,
    num target,
    num current, {
    String status = 'active',
    String currency = 'IDR',
    String? date,
  }) => {
    'id': id,
    'user_id': 'u-1',
    'name': name,
    'target_amount': target,
    'current_amount': current,
    'currency': currency,
    'target_date': date,
    'status': status,
    'progress_percent': (current / target * 100).clamp(0, 100),
    'created_at': '2026-12-01T00:00:00Z',
    'updated_at': '2026-12-01T00:00:00Z',
  };

  http.Response _json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  http.Response _error(String message, [int status = 500]) => _json({
    'error': {'code': 'FAILED', 'message': message, 'details': {}},
  }, status);

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path.replaceFirst('/api/v1/finance', '');
    if (path == '/wallets') {
      return _json({
        'items': [
          for (final (i, currency) in currencies.indexed)
            {
              'id': 'w-$i',
              'name': 'Wallet $i',
              'wallet_type': 'cash',
              'icon': 'wallet',
              'color': '#2563EB',
              'currency': currency,
              'initial_balance': 0.0,
              'balance': 0.0,
              'sort_order': i,
              'is_default': i == 0,
              'is_archived': false,
              'created_at': '2026-12-01T00:00:00Z',
              'updated_at': '2026-12-01T00:00:00Z',
            },
        ],
        'total': currencies.length,
        'totals': [],
      });
    }
    if (path == '/goals' && request.method == 'GET') {
      return failList
          ? _error('Goals are unavailable')
          : _json({'items': goals, 'total': goals.length});
    }
    if (path.startsWith('/goals')) {
      writes.add(request);
      await writeGate?.future;
      if (failWrites) {
        return _error('Resulting current_amount cannot be negative', 400);
      }
      if (request.method == 'POST') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final created = _goal(
          'g-new',
          body['name'] as String,
          body['target_amount'] as num,
          (body['current_amount'] ?? 0) as num,
          currency: body['currency'] as String,
          date: body['target_date'] as String?,
        );
        goals.insert(0, created);
        return _json(created, 201);
      }
      final goal = goals.firstWhere((g) => path == '/goals/${g['id']}');
      if (request.method == 'DELETE') {
        goals.remove(goal);
        return http.Response('', 204);
      }
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final add = body.remove('add_amount') as num? ?? 0;
      goal.addAll(body);
      goal['current_amount'] = (goal['current_amount'] as num) + add;
      goal['progress_percent'] =
          (goal['current_amount'] as num) / (goal['target_amount'] as num) * 100;
      return _json(goal);
    }
    return _json({'items': [], 'total': 0});
  }

  Map<String, dynamic> get lastBody =>
      jsonDecode(writes.last.body) as Map<String, dynamic>;
}

void main() {
  Future<void> open(
    WidgetTester tester,
    _GoalServer server, {
    Size size = const Size(390, 844),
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
        home: FinanceShell(controller: controller),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('finance_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('finance_menu_goals')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Savings goals'), findsOneWidget);
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String goalId, String action) async {
    await tapKey(tester, 'goal_menu_$goalId');
    await tapKey(tester, 'goal_${action}_$goalId');
  }

  Finder inRow(String goalId, String text) => find.descendant(
    of: find.byKey(Key('goal_row_$goalId')),
    matching: find.textContaining(text),
  );

  testWidgets('goals show progress, remaining amount, date and state', (
    tester,
  ) async {
    await open(tester, _GoalServer());
    expect(inRow('g-trip', 'Bali Trip'), findsOneWidget);
    expect(inRow('g-trip', '25%'), findsOneWidget);
    expect(inRow('g-trip', '7,500,000'), findsOneWidget);
    expect(inRow('g-trip', 'Jun 30, 2027'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('goal_row_g-fund')));
    expect(inRow('g-fund', 'Completed'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('goal_row_g-bike')));
    expect(inRow('g-bike', 'Paused'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a goal is created in the currency of the default wallet', (
    tester,
  ) async {
    final server = _GoalServer();
    await open(tester, server);
    await tapKey(tester, 'goals_add_btn');
    await tester.enterText(find.byKey(const Key('goal_form_name')), ' Laptop ');
    await tester.enterText(
      find.byKey(const Key('goal_form_target')),
      '15000000',
    );
    await tester.enterText(
      find.byKey(const Key('goal_form_current')),
      '500000',
    );
    await tapKey(tester, 'goal_form_save');
    expect(server.writes.single.method, 'POST');
    expect(server.lastBody, {
      'name': 'Laptop',
      'target_amount': 15000000,
      'current_amount': 500000,
      'currency': 'IDR',
    });
    expect(find.byKey(const Key('goal_row_g-new')), findsOneWidget);
  });

  testWidgets('a currency can be picked when wallets use several', (
    tester,
  ) async {
    final server = _GoalServer()..currencies.add('USD');
    await open(tester, server);
    await tapKey(tester, 'goals_add_btn');
    await tester.enterText(find.byKey(const Key('goal_form_name')), 'Course');
    await tester.enterText(find.byKey(const Key('goal_form_target')), '250.50');
    await tapKey(tester, 'goal_form_currency_USD');
    await tapKey(tester, 'goal_form_save');
    expect(server.lastBody['currency'], 'USD');
    expect(server.lastBody['target_amount'], 250.5);
  });

  testWidgets('invalid input is refused without a request', (tester) async {
    final server = _GoalServer();
    await open(tester, server);
    await tapKey(tester, 'goals_add_btn');
    await tapKey(tester, 'goal_form_save');
    await tester.enterText(find.byKey(const Key('goal_form_name')), 'Laptop');
    await tester.enterText(find.byKey(const Key('goal_form_target')), '0');
    await tapKey(tester, 'goal_form_save');
    expect(server.writes, isEmpty);
    expect(find.byKey(const Key('goal_form_save')), findsOneWidget);
  });

  testWidgets('editing sends only what changed', (tester) async {
    final server = _GoalServer();
    await open(tester, server);
    await choose(tester, 'g-trip', 'edit');
    await tapKey(tester, 'goal_form_save');
    expect(server.writes, isEmpty);
    expect(find.byKey(const Key('goal_form_save')), findsNothing);

    await choose(tester, 'g-trip', 'edit');
    await tapKey(tester, 'goal_form_date_clear');
    await tester.enterText(
      find.byKey(const Key('goal_form_target')),
      '12000000',
    );
    await tapKey(tester, 'goal_form_save');
    expect(server.writes.single.method, 'PATCH');
    expect(server.lastBody, {'target_amount': 12000000, 'target_date': null});
  });

  testWidgets('a picked date stays on the same day', (tester) async {
    final server = _GoalServer();
    await open(tester, server);
    await choose(tester, 'g-trip', 'edit');
    await tapKey(tester, 'goal_form_date');
    await tester.tap(find.text('15'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tapKey(tester, 'goal_form_save');
    final sent = server.lastBody['target_date'] as String;
    expect(sent, endsWith('Z'));
    final local = DateTime.parse(sent).toLocal();
    expect((local.year, local.month, local.day), (2027, 6, 15));
    expect(inRow('g-trip', 'Jun 15, 2027'), findsOneWidget);
  });

  testWidgets('money is added and withdrawn', (tester) async {
    final server = _GoalServer();
    await open(tester, server);
    await tapKey(tester, 'goal_money_g-trip');
    await tester.enterText(
      find.byKey(const Key('goal_money_amount')),
      '1500000',
    );
    await tapKey(tester, 'goal_money_save');
    expect(server.lastBody, {'add_amount': 1500000});
    expect(inRow('g-trip', '40%'), findsOneWidget);

    await tapKey(tester, 'goal_money_g-trip');
    await tapKey(tester, 'goal_money_withdraw');
    await tester.enterText(
      find.byKey(const Key('goal_money_amount')),
      '99000000',
    );
    await tapKey(tester, 'goal_money_save');
    expect(server.writes, hasLength(1));
    await tester.enterText(
      find.byKey(const Key('goal_money_amount')),
      '1000000',
    );
    await tapKey(tester, 'goal_money_save');
    expect(server.lastBody, {'add_amount': -1000000});
  });

  testWidgets('a double tap adds the money once and errors keep the input', (
    tester,
  ) async {
    final server = _GoalServer()
      ..writeGate = Completer<void>()
      ..failWrites = true;
    await open(tester, server);
    await tapKey(tester, 'goal_money_g-trip');
    await tester.enterText(find.byKey(const Key('goal_money_amount')), '5000');
    final save = find.byKey(const Key('goal_money_save'));
    await tester.tap(save);
    await tester.pump();
    await tester.tap(save, warnIfMissed: false);
    await tester.pump();
    server.writeGate!.complete();
    await tester.pumpAndSettle();
    expect(server.writes, hasLength(1));
    expect(
      find.textContaining('current_amount cannot be negative'),
      findsOneWidget,
    );
    expect(find.text('5,000'), findsOneWidget);
  });

  testWidgets('goals can be paused, resumed and deleted', (tester) async {
    final server = _GoalServer();
    await open(tester, server);
    await choose(tester, 'g-trip', 'pause');
    expect(server.lastBody, {'status': 'paused'});
    await choose(tester, 'g-bike', 'resume');
    expect(server.lastBody, {'status': 'active'});

    await choose(tester, 'g-fund', 'delete');
    expect(find.textContaining('Emergency Fund'), findsWidgets);
    expect(server.writes, hasLength(2));
    await tapKey(tester, 'goal_delete_confirm');
    expect(server.writes.last.method, 'DELETE');
    expect(find.byKey(const Key('goal_row_g-fund')), findsNothing);
  });

  testWidgets('a failed load can be retried and an empty list says so', (
    tester,
  ) async {
    final server = _GoalServer()
      ..failList = true
      ..goals.clear();
    await open(tester, server);
    expect(find.textContaining('Goals are unavailable'), findsOneWidget);
    expect(find.byKey(const Key('goals_empty')), findsNothing);
    server.failList = false;
    await tapKey(tester, 'goals_retry');
    expect(find.byKey(const Key('goals_empty')), findsOneWidget);
  });

  testWidgets('a small screen with large text has no overflow', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final server = _GoalServer();
    server.goals.first['name'] = 'A very long goal name ' * 5;
    await open(tester, server, size: const Size(320, 640));
    await tapKey(tester, 'goal_money_g-trip');
    expect(tester.takeException(), isNull);
  });
}
