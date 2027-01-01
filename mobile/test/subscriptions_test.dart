import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/models/subscription_models.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/core/utils/action_titles.dart';
import 'package:jarvis_mobile/core/utils/currency_formatter.dart';
import 'package:jarvis_mobile/features/finance/finance_controller.dart';
import 'package:jarvis_mobile/features/subscriptions/subscription_labels.dart';
import 'package:jarvis_mobile/features/subscriptions/subscriptions_controller.dart';
import 'package:jarvis_mobile/features/subscriptions/subscriptions_screen.dart';

import 'support/fake_server.dart';

final _now = DateTime.now();
String _day(int add) => isoDay(DateTime(_now.year, _now.month, _now.day + add));

void main() {
  late FakeServer server;
  late int moved;
  late int reminded;

  Map<String, dynamic> list(
    List<Object> items, {
    List<Object> candidates = const [],
  }) => {
    'today': _day(0),
    'items': items,
    'totals': [
      if (items.isNotEmpty)
        {
          'currency': 'IDR',
          'per_month': 297000,
          'per_year': 3564000,
          'count': items.length,
        },
    ],
    'candidates': candidates,
  };

  setUp(() {
    moved = 0;
    reminded = 0;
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

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 1500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = server.client();
    final subscriptions = SubscriptionsController(
      apiClient: api,
      onMoneyMoved: () => moved++,
      onRemindersChanged: () => reminded++,
    );
    final finance = FinanceController(apiClient: api);
    addTearDown(subscriptions.dispose);
    addTearDown(finance.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: SubscriptionsScreen(
          tools: (subscriptions: subscriptions, finance: finance),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final target = find.byKey(Key(key));
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  test('words of periods and dates', () {
    expect(everyPeriod('monthly', 1), 'every month');
    expect(everyPeriod('weekly', 2), 'every 2 weeks');
    final today = DateTime(2028, 2, 29);
    expect(dueDay(DateTime(2028, 3), today), 'Tomorrow');
    expect(dueDay(DateTime(2028, 2, 29), today), 'Today');
    expect(dueDay(DateTime(2028, 2, 26), today), '3 days ago');
    expect(dueDay(DateTime(2028, 3, 31), today), '31 Mar');

    SubscriptionItem item({String? used}) => SubscriptionItem.fromJson(
      subscriptionJson('s', 'TV', 1, used: used, created: '2027-10-31'),
    );
    appLanguage.value = AppLanguage.id;
    expect(
      askIfNeeded(item(used: '2027-12-29'), today),
      'TV terakhir ditandai dipakai 2 bulan lalu. Masih perlu?',
    );
    expect(
      askIfNeeded(item(), today),
      'TV dicatat 4 bulan lalu dan belum pernah ditandai dipakai. '
      'Masih perlu?',
    );
    expect(
      featureActionTitle('mark_subscription', {
        'subscription_name': 'TV',
        'action': 'paid',
        'amount': 65000,
        'currency': 'IDR',
      }),
      'TV dibayar, Rp65.000',
    );
  });

  testWidgets('sorts them by what they need', (tester) async {
    server.bodies['/subscriptions'] = list(
      [
        subscriptionJson('late', 'Internet', 150000, due: _day(-2)),
        subscriptionJson('week', 'Phone', 50000, due: _day(7)),
        subscriptionJson(
          'far',
          'Music',
          55000,
          due: _day(8),
          needsLook: true,
          used: _day(-61),
        ),
        subscriptionJson('off', 'Games', 9000, isActive: false),
      ],
      candidates: [
        {
          'id': 'r1',
          'name': 'Rent',
          'amount': 900000,
          'currency': 'IDR',
          'frequency': 'monthly',
          'interval': 1,
          'next_due_on': _day(4),
        },
      ],
    );
    await pump(tester);
    expect(find.text('IDR 297,000'), findsOneWidget);
    expect(find.text('IDR 3,564,000 a year'), findsOneWidget);
    expect(find.text('2 days ago · from Cash'), findsOneWidget);
    // Only those of this week ask to be settled.
    expect(find.byKey(const Key('subscription_pay_late')), findsOneWidget);
    expect(find.byKey(const Key('subscription_pay_week')), findsOneWidget);
    expect(find.byKey(const Key('subscription_pay_far')), findsNothing);
    expect(find.byKey(const Key('subscription_pay_off')), findsNothing);
    expect(find.textContaining('last marked as used 2 months'), findsOneWidget);

    await tap(tester, 'subscription_used_far');
    expect(server.changes.last.call, endsWith('/subscriptions/far/used'));
    await tap(tester, 'subscription_pause_far');
    expect(server.changes.last.body, {'is_active': false});

    await tap(tester, 'subscription_adopt_r1');
    expect(find.textContaining('no longer recorded by itself'), findsOneWidget);
    await tap(tester, 'confirm_cancel');
    expect(server.changes, hasLength(2));
    await tap(tester, 'subscription_adopt_r1');
    await tap(tester, 'confirm_action');
    expect(server.changes.last.body, {'recurring_id': 'r1', 'remind_days': 1});

    amountsHidden.value = true;
    await tester.pumpAndSettle();
    expect(find.textContaining('IDR 1'), findsNothing);
    expect(find.textContaining(hiddenAmount), findsWidgets);
  });

  testWidgets('two taps pay once, and undo takes it back', (tester) async {
    server.bodies['/subscriptions'] = list([
      subscriptionJson('s1', 'Internet', 150000, due: _day(1)),
    ]);
    await pump(tester);
    final pay = find.byKey(const Key('subscription_pay_s1'));
    await tester.tap(pay);
    await tester.tap(pay);
    await tester.pumpAndSettle();
    expect(server.changes, hasLength(1));
    expect(server.changes.single.call, endsWith('/subscriptions/s1/paid'));
    expect(server.changes.single.body, {'due_on': _day(1)});
    expect((moved, reminded), (1, 1));
    expect(find.text('Internet is recorded in Cash'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(server.changes.last.call, endsWith('/s1/periods/${_day(1)}'));

    server.failures['/subscriptions/s1/paid'] = 'SUBSCRIPTION_CHANGED';
    await tap(tester, 'subscription_pay_s1');
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.text('Internet is recorded in Cash'), findsNothing);
  });

  testWidgets('adds one and changes only what differs', (tester) async {
    server.bodies['/subscriptions'] = list([]);
    await pump(tester);
    expect(find.textContaining('No subscriptions yet'), findsOneWidget);
    await tap(tester, 'subscriptions_add');
    await tap(tester, 'subscription_save');
    expect(find.textContaining('amount above zero'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('subscription_amount')),
      '65,000',
    );
    await tester.enterText(find.byKey(const Key('subscription_name')), ' TV ');
    await tester.enterText(find.byKey(const Key('subscription_interval')), '0');
    await tap(tester, 'subscription_save');
    expect(find.textContaining('from 1 to 365'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('subscription_interval')), '3');
    await tap(tester, 'subscription_remind');
    await tap(tester, 'option_-1');
    await tap(tester, 'subscription_save');
    final sent = server.changes.single.body! as Map<String, dynamic>;
    expect(sent.remove('id'), isNotNull);
    expect(sent, {
      'name': 'TV',
      'amount': 65000,
      'frequency': 'monthly',
      'interval': 3,
      'next_due_on': _day(0),
      'wallet_id': 'w1',
      'category': 'bills',
      'remind_days': null,
    });
    expect(find.byKey(const Key('subscription_save')), findsNothing);
  });

  testWidgets('one can be changed, paused and deleted', (tester) async {
    server.bodies['/subscriptions'] = list([
      subscriptionJson(
        's1',
        'Cloud',
        120000,
        frequency: 'yearly',
        due: _day(30),
      ),
    ]);
    await pump(tester);
    await tap(tester, 'subscription_s1');
    expect(find.text('every year · IDR 10,000 per month'), findsOneWidget);
    await tap(tester, 'subscription_edit');
    await tester.enterText(find.byKey(const Key('subscription_name')), 'Disk');
    await tap(tester, 'subscription_save');
    expect(server.changes.last.body, {'name': 'Disk'});
    await tap(tester, 'subscription_pause');
    expect(server.changes.last.body, {'is_active': false});
    await tap(tester, 'subscription_delete');
    await tap(tester, 'confirm_action');
    expect(server.changes.last.call, endsWith('/subscriptions/s1'));
    expect(find.byKey(const Key('subscription_edit')), findsNothing);
  });

  testWidgets('says when the list could not be loaded', (tester) async {
    server.failures['/subscriptions'] = 'INTERNAL_ERROR';
    await pump(tester);
    expect(find.byKey(const Key('subscriptions_retry')), findsOneWidget);
    server.failures.clear();
    server.bodies['/subscriptions'] = list([]);
    await tap(tester, 'subscriptions_retry');
    expect(find.textContaining('No subscriptions yet'), findsOneWidget);
  });

  testWidgets('deleting one with payments asks what becomes of them', (
    tester,
  ) async {
    server.bodies['/subscriptions'] = list([
      subscriptionJson('s1', 'Cloud', 120000, due: _day(30), payments: 2),
    ]);
    await pump(tester);
    await tap(tester, 'subscription_s1');
    await tap(tester, 'subscription_delete');
    expect(find.textContaining('It has 2 transactions'), findsOneWidget);
    expect(find.textContaining('the balance goes back'), findsWidgets);
    final before = server.changes.length;
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(server.changes, hasLength(before));
    await tap(tester, 'subscription_delete');
    await tap(tester, 'delete_everything');
    expect(server.writes.last.path, endsWith('/subscriptions/s1'));
    expect(server.writes.last.query, 'delete_transactions=true');
  });
}
