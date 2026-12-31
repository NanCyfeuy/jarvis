import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/core/utils/currency_formatter.dart';
import 'package:jarvis_mobile/core/utils/new_id.dart';
import 'package:jarvis_mobile/features/debts/debt_labels.dart';
import 'package:jarvis_mobile/features/debts/debts_controller.dart';
import 'package:jarvis_mobile/features/debts/debts_screen.dart';
import 'package:jarvis_mobile/features/debts/split_bill_sheet.dart';
import 'package:jarvis_mobile/features/finance/finance_controller.dart';
import 'package:jarvis_mobile/features/tasks/tasks_controller.dart';

import 'support/fake_server.dart';

final _now = DateTime.now();
String _day(int add) => isoDay(DateTime(_now.year, _now.month, _now.day + add));

final _bill = {
  'id': 'b1',
  'title': 'Dinner',
  'total': 180000,
  'own_amount': 45000,
  'currency': 'IDR',
  'occurred_on': _day(-1),
  'transaction_id': null,
  'created_at': '2026-12-18T04:00:00Z',
};

Map<String, dynamic> _debtsJson({
  List<Object> items = const [],
  List<Object> bills = const [],
  double lent = 0,
  double borrowed = 0,
}) => {
  'today': _day(0),
  'items': items,
  'bills': bills,
  'totals': [
    if (lent + borrowed > 0)
      {'currency': 'IDR', 'lent': lent, 'borrowed': borrowed},
  ],
};

void main() {
  late FakeServer server;
  late int moved;

  setUp(() {
    moved = 0;
    server = FakeServer();
    server.bodies['/finance/wallets'] = {
      'items': [
        walletJson('w1', 'Cash', isDefault: true),
        walletJson('w2', 'Dollars', currency: 'USD'),
      ],
      'totals': <Object>[],
    };
  });
  tearDown(() {
    appLanguage.value = AppLanguage.en;
    amountsHidden.value = false;
  });

  Future<TasksController> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 1500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = server.client();
    final debts = DebtsController(apiClient: api, onMoneyMoved: () => moved++);
    final finance = FinanceController(apiClient: api);
    final tasks = TasksController(
      apiClient: api,
      notificationScheduler: InMemoryReminderNotificationScheduler(),
    );
    addTearDown(debts.dispose);
    addTearDown(finance.dispose);
    addTearDown(tasks.dispose);
    await tasks.load();
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: DebtsScreen(
          tools: (debts: debts, finance: finance, tasks: tasks),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tasks;
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final target = find.byKey(Key(key));
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String key, String text) async {
    await tester.enterText(find.byKey(Key(key)), text);
    await tester.pumpAndSettle();
  }

  Map<String, dynamic> sent(int index) =>
      server.changes[index].body! as Map<String, dynamic>;

  test('splits a bill as the server does', () {
    expect(splitEvenly(180000, 4, 'IDR'), (each: 45000.0, own: 45000.0));
    expect(splitEvenly(100000, 3, 'IDR'), (each: 33333.0, own: 33334.0));
    expect(splitEvenly(10, 3, 'USD'), (each: 3.33, own: 3.34));
    expect(splitEvenly(2, 3, 'IDR'), (each: 0.0, own: 2.0));
  });

  test('the same content keeps its id', () {
    final ids = RequestId();
    final first = ids.of({'a': 1});
    expect(
      first,
      matches(
        RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab].{3}-.{12}$'),
      ),
    );
    expect(ids.of({'a': 1}), first);
    expect(ids.of({'a': 2}), isNot(first));
  });

  test('says how long ago', () {
    final today = DateTime(2028, 3);
    expect(daysAgo(today, DateTime(2028, 3)), 'today');
    expect(daysAgo(today, DateTime(2028, 2, 29)), 'yesterday');
    expect(daysAgo(today, DateTime(2028, 2, 18)), '12 days ago');
    expect(daysAgo(today, DateTime(2027, 5, 31)), '31 May 2027');
  });

  testWidgets('shows who owes whom and the last bill', (tester) async {
    server.bodies['/debts'] = _debtsJson(
      lent: 165000,
      borrowed: 60000,
      items: [
        debtJson('d3', 'Bagas', 60000, isLent: false, promised: _day(-2)),
        debtJson('d1', 'Dina', 120000, note: 'Train', day: _day(-12)),
        debtJson('d2', 'Raka', 45000, bill: 'b1', day: _day(-1)),
        for (final name in ['Ayu', 'Budi'])
          debtJson(name, name, 45000, bill: 'b1', payments: [45000]),
      ],
      bills: [_bill],
    );
    await pump(tester);
    for (final text in [
      '+IDR 105,000',
      'You will get more than you pay',
      'IDR 165,000',
      'IDR 60,000',
      '3 people',
      'Train · 12 days ago',
      '+IDR 120,000',
      '-IDR 60,000',
      'IDR 180,000 split by 4, IDR 45,000 each',
      '2 of 3 paid',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.textContaining('promised for'), findsOneWidget);
    // The settled ones have a page of their own.
    expect(find.text('Ayu'), findsNothing);
    await tap(tester, 'debts_settled');
    expect(find.text('Ayu'), findsOneWidget);

    amountsHidden.value = true;
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.textContaining('105'), findsNothing);
    expect(find.text('You will get more than you pay'), findsNothing);
  });

  testWidgets('starts empty, and says when it could not load', (tester) async {
    server.bodies['/debts'] = _debtsJson();
    server.failures['/debts'] = 'No connection';
    await pump(tester);
    expect(find.text('No connection'), findsOneWidget);
    server.failures.clear();
    await tap(tester, 'debts_retry');
    expect(find.textContaining('Nobody owes anything'), findsOneWidget);
  });

  testWidgets('writes a debt down and sets its reminder', (tester) async {
    server.bodies['/debts'] = _debtsJson();
    server.bodies['POST /debts'] = debtJson(
      'd1',
      'Dina',
      120000,
      promised: _day(3),
    );
    server.bodies['POST /reminders'] = {
      'id': 'r1',
      'title': 'x',
      'debt_id': 'd1',
      'remind_at': DateTime(
        _now.year,
        _now.month,
        _now.day + 3,
        9,
      ).toUtc().toIso8601String(),
      'status': 'scheduled',
      'created_at': '2026-12-18T04:00:00Z',
      'updated_at': '2026-12-18T04:00:00Z',
    };
    await pump(tester);
    await tap(tester, 'debts_add');
    await tap(tester, 'debt_save');
    expect(find.textContaining('above zero'), findsOneWidget);
    await type(tester, 'debt_amount', '120000');
    await tap(tester, 'debt_save');
    expect(find.text('Write who it is.'), findsOneWidget);
    await type(tester, 'debt_person', ' Dina ');
    await type(tester, 'debt_note', 'Train');
    expect(find.byKey(const Key('debt_reminds')), findsNothing);
    await tap(tester, 'debt_promised');
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    server.failures['POST /debts'] = 'Down';
    await tap(tester, 'debt_save');
    expect(find.text('Down'), findsOneWidget);
    server.failures.clear();
    await tap(tester, 'debt_save');
    expect(sent(0), {
      'person': 'Dina',
      'amount': 120000,
      'note': 'Train',
      'occurred_on': _day(0),
      'promised_on': _day(0),
      'direction': 'lent',
      // Nothing moves in a wallet unless the user says so.
      'wallet_id': null,
      'id': sent(0)['id'],
    });
    // Tried again with the same id, so that it is stored once.
    expect(sent(1), sent(0));
    expect(moved, 1);
    expect(find.byKey(const Key('debt_save')), findsNothing);
  });

  testWidgets('the reminder follows the promised day', (tester) async {
    final debt = debtJson('d1', 'Dina', 120000, promised: _day(3));
    server.bodies['/debts'] = _debtsJson(lent: 120000, items: [debt]);
    server.bodies['PATCH /debts/d1'] = debt;
    final time = DateTime(_now.year, _now.month, _now.day + 3, 9);
    Map<String, dynamic> reminder(String id) => {
      'id': id,
      'title': 'Dina promised to pay back today',
      'debt_id': 'd1',
      'remind_at': time.toUtc().toIso8601String(),
      'status': 'scheduled',
      'created_at': '2026-12-18T04:00:00Z',
      'updated_at': '2026-12-18T04:00:00Z',
    };
    server.bodies['POST /reminders'] = reminder('r1');
    final tasks = await pump(tester);
    await tap(tester, 'debt_d1');
    await tap(tester, 'debt_edit');
    await tap(tester, 'debt_reminds');
    await tap(tester, 'debt_save');
    expect(server.changes.map((change) => change.call), [
      'PATCH /debts/d1',
      'POST /reminders',
    ]);
    expect(sent(1), {
      // The amount stays out of a notification.
      'title': 'Dina promised to pay back today',
      'remind_at': time.toUtc().toIso8601String(),
      'debt_id': 'd1',
    });
    expect(tasks.reminderOfDebt('d1')?.id, 'r1');
    expect(find.text('Reminder'), findsOneWidget);
    await tap(tester, 'debt_edit');
    await tap(tester, 'debt_reminds');
    await tap(tester, 'debt_save');
    expect(server.changes.last.call, 'DELETE /reminders/r1');
  });

  testWidgets('records a payment, wholly or in part', (tester) async {
    server.bodies['/debts'] = _debtsJson(
      lent: 120000,
      items: [
        debtJson('d1', 'Dina', 120000, payments: [20000], inWallet: true),
      ],
    );
    await pump(tester);
    await tap(tester, 'debt_d1');
    expect(find.text('still to come back, of IDR 120,000'), findsOneWidget);
    await tap(tester, 'debt_pay');
    await type(tester, 'payment_amount', '100001');
    await tap(tester, 'payment_save');
    expect(find.text('Only IDR 100,000 is left.'), findsOneWidget);
    await type(tester, 'payment_amount', '30000');
    await tap(tester, 'wallet_switch');
    // Only wallets in the currency of the debt.
    expect(find.byKey(const Key('wallet_w2')), findsNothing);
    // Two taps at once store it once.
    await tester.tap(find.byKey(const Key('payment_save')));
    await tester.tap(find.byKey(const Key('payment_save')));
    await tester.pumpAndSettle();
    expect(server.changes.single.call, 'POST /debts/d1/payments');
    expect(sent(0)['amount'], 30000);
    expect(sent(0)['wallet_id'], 'w1');
    expect(sent(0)['paid_on'], _day(0));

    await tap(tester, 'payment_delete_d1p0');
    await tap(tester, 'delete_everything');
    expect(server.changes.last.call, 'DELETE /debts/d1/payments/d1p0');
  });

  testWidgets('asks what happens with the transactions', (tester) async {
    server.bodies['/debts'] = _debtsJson(
      lent: 100000,
      items: [
        debtJson('d1', 'Dina', 120000, payments: [20000], inWallet: true),
      ],
    );
    await pump(tester);
    await tap(tester, 'debt_d1');
    await tap(tester, 'debt_delete');
    expect(find.textContaining('2 transactions'), findsOneWidget);
    expect(find.textContaining('“Dina, '), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(server.changes, isEmpty);
    await tap(tester, 'debt_delete');
    await tap(tester, 'delete_keep_transactions');
    expect(server.changes.single.call, 'DELETE /debts/d1');
    expect(find.byType(DebtsScreen), findsOneWidget);
  });

  testWidgets('splits a bill evenly or by amounts', (tester) async {
    server.bodies['/debts'] = _debtsJson(
      lent: 1,
      items: [debtJson('d1', 'Dina', 120000)],
    );
    await pump(tester);
    await tap(tester, 'debts_split');
    await type(tester, 'bill_total', '100000');
    await type(tester, 'bill_title', 'Dinner');
    await tap(tester, 'bill_save');
    expect(find.text('Add who shares the bill.'), findsOneWidget);
    await tap(tester, 'bill_person_Dina');
    await type(tester, 'bill_name', 'dina');
    await tap(tester, 'bill_add');
    expect(find.text('dina is already in.'), findsOneWidget);
    await type(tester, 'bill_name', 'Raka');
    await tap(tester, 'bill_add');
    expect(
      find.text(
        'IDR 33,333 each. Your part is IDR 33,334, as IDR 1 cannot be divided.',
      ),
      findsOneWidget,
    );
    await tap(tester, 'bill_uneven');
    await type(tester, 'bill_amount_Dina', '60000');
    await type(tester, 'bill_amount_Raka', '50000');
    await tap(tester, 'bill_save');
    expect(
      find.text('The parts are IDR 10,000 more than the bill.'),
      findsNWidgets(2),
    );
    await type(tester, 'bill_amount_Raka', '25000');
    expect(find.text('Your part is IDR 15,000.'), findsOneWidget);
    server.failures['POST /debts/bills'] = 'Down';
    await tap(tester, 'bill_save');
    expect(sent(0)['own_amount'], 15000);
    expect(sent(0)['shares'], [
      {'person': 'Dina', 'amount': 60000},
      {'person': 'Raka', 'amount': 25000},
    ]);
    server.failures.clear();
    await tap(tester, 'bill_even');
    await tap(tester, 'bill_save');
    expect(sent(1).containsKey('own_amount'), isFalse);
    // Other content is another bill.
    expect(sent(1)['id'], isNot(sent(0)['id']));
    expect(find.byKey(const Key('bill_save')), findsNothing);
  });

  testWidgets('fits a small phone with large text', (tester) async {
    for (final language in AppLanguage.values) {
      appLanguage.value = language;
      server.bodies['/debts'] = _debtsJson(
        lent: 165000000,
        borrowed: 60000,
        items: [
          debtJson('d1', 'Dina Kusumaningrum', 120000000, note: 'Train'),
          debtJson('d2', 'Raka', 45000, bill: 'b1'),
        ],
        bills: [_bill],
      );
      await tester.pumpWidget(const SizedBox());
      await pump(tester);
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      for (final button in ['debts_split', 'debts_add']) {
        await tap(tester, button);
        await tap(tester, 'wallet_switch');
        expect(tester.takeException(), isNull, reason: button);
        Navigator.of(
          tester.element(find.byKey(const Key('wallet_switch'))),
        ).pop();
        await tester.pumpAndSettle();
      }
      await tester.scrollUntilVisible(
        find.byKey(const Key('debt_d1')),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      await tap(tester, 'debt_d1');
      expect(tester.takeException(), isNull);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
    }
  });

  test('the cards of the assistant say what happens', () {
    ActionProposalItem proposal(String type, Map<String, dynamic> payload) =>
        ActionProposalItem.fromJson({
          'id': 'p',
          'action_type': type,
          'payload': payload,
          'status': 'pending',
          'created_at': '2026-12-18T04:00:00Z',
          'updated_at': '2026-12-18T04:00:00Z',
        });
    appLanguage.value = AppLanguage.id;
    expect(
      proposal('create_debt', {
        'person': 'Dina',
        'direction': 'lent',
        'amount': 120000,
        'currency': 'IDR',
      }).displayTitle,
      'Dina berutang Rp120.000 ke Anda',
    );
    expect(
      proposal('delete_debt', {
        'debt_id': 'd1',
        'debt_person': 'Dina',
      }).displayTitle,
      'Hapus utang Dina',
    );
  });
}
