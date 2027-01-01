import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/finance/finance_controller.dart';
import 'package:jarvis_mobile/shared/widgets/action_cards.dart';

Map<String, dynamic> _wallet(String id, String name) => {
  'id': id,
  'name': name,
  'wallet_type': 'cash',
  'icon': 'wallet',
  'color': '#64748B',
  'currency': 'IDR',
  'initial_balance': 0,
  'balance': 0,
  'is_default': id == 'w1',
  'is_archived': false,
};

FinanceController _finance() => FinanceController(
  apiClient: JarvisApiClient(
    storage: MemoryTokenStorage(
      initialServerUrl: 'http://192.168.1.5:8000',
      initialAccessToken: 'token',
    ),
    httpClient: MockClient((request) async {
      final items = request.url.path.endsWith('/wallets')
          ? [_wallet('w1', 'Main Wallet'), _wallet('w2', 'Dompet')]
          : [
              for (final key in ['food', 'salary', 'other'])
                {'key': key, 'name': key, 'kind': 'both', 'is_builtin': true},
            ];
      return http.Response(
        jsonEncode({'items': items, 'totals': <Object>[]}),
        200,
        headers: {'content-type': 'application/json'},
      );
    }),
  ),
);

Future<void> _open(
  WidgetTester tester, {
  required String actionType,
  required Map<String, dynamic> payload,
  required ValueChanged<Map<String, dynamic>> onEdit,
  bool isOpened = true,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: JarvisTheme.light(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: ApprovalActionCard(
            proposalId: 'p',
            actionType: actionType,
            title: 'Card',
            payload: payload,
            status: 'pending',
            onApprove: () async {},
            onEditApprove: (edited) async => onEdit(edited),
            onReject: () async {},
            newFinance: _finance,
          ),
        ),
      ),
    ),
  );
  if (isOpened) {
    await tester.tap(find.byKey(const Key('action_edit_p')));
    await tester.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key(key)));
  await tester.pumpAndSettle();
}

void _small(WidgetTester tester) {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = 2;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

void main() {
  testWidgets('wallet and category are chosen from the lists of the user', (
    tester,
  ) async {
    _small(tester);
    Map<String, dynamic>? sent;
    await _open(
      tester,
      actionType: 'record_transaction',
      payload: const {
        'tx_type': 'income',
        'amount': 50000,
        'description': 'Cash',
        'currency': 'IDR',
      },
      onEdit: (edited) => sent = edited,
    );
    expect(find.text('No wallet chosen yet.'), findsOneWidget);
    expect(find.text('No category chosen yet.'), findsOneWidget);
    expect(find.byKey(const Key('action_edit_field_currency_p')), findsNothing);
    expect(find.byKey(const Key('action_edit_date_occurred_at_p')), findsOne);

    await _tap(tester, 'action_edit_confirm_p');
    expect(sent, isNull);

    await _tap(tester, 'wallet_w2');
    await _tap(tester, 'action_edit_category_salary');
    await _tap(tester, 'action_edit_confirm_p');

    expect(sent!['wallet_id'], 'w2');
    expect(sent!['wallet_name'], 'Dompet');
    expect(sent!['category'], 'salary');
    expect(sent!['amount'], 50000);
    expect(sent!.containsKey('occurred_at'), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('steps of a breakdown are renamed, removed and added', (
    tester,
  ) async {
    _small(tester);
    Map<String, dynamic>? sent;
    await _open(
      tester,
      actionType: 'propose_task_breakdown',
      payload: const {
        'project_title': 'Move house',
        'tasks': [
          {'title': 'Pack', 'priority': 'high'},
          {'title': 'Clean', 'task_id': 't2'},
        ],
      },
      onEdit: (edited) => sent = edited,
    );
    await tester.enterText(
      find.byKey(const Key('action_edit_field_project_title_p')),
      'Move out',
    );
    await tester.enterText(
      find.byKey(const Key('action_edit_step_title_0_p')),
      'Pack books',
    );
    await _tap(tester, 'action_edit_step_remove_1_p');
    await _tap(tester, 'action_edit_step_add_p');
    await tester.enterText(
      find.byKey(const Key('action_edit_step_title_1_p')),
      'Return keys',
    );
    await _tap(tester, 'action_edit_confirm_p');

    expect(sent!['project_title'], 'Move out');
    expect(sent!['tasks'], [
      {'title': 'Pack books', 'priority': 'high'},
      {'title': 'Return keys'},
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no Edit button without a field to correct', (tester) async {
    for (final (type, payload) in [
      ('log_water', {'glasses': 2}),
      ('add_events', {'events': <Object>[]}),
      ('delete_event', {'event_title': 'Standup', 'event_id': 'e'}),
    ]) {
      await _open(
        tester,
        actionType: type,
        payload: payload,
        onEdit: (_) {},
        isOpened: false,
      );
      expect(find.byKey(const Key('action_edit_p')), findsNothing, reason: type);
    }
  });
}
