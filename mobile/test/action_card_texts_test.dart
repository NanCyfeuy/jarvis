import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/core/utils/action_labels.dart';
import 'package:jarvis_mobile/shared/widgets/action_cards.dart';

/// Every action that the server can propose or carry out.
List<String> _actionTypes() {
  final source = File(
    '../backend/app/services/autonomy.py',
  ).readAsStringSync().replaceAll('\r\n', '\n');
  final start = source.indexOf('ACTION_RISK_LEVEL');
  final table = source.substring(start, source.indexOf('\n}', start));
  return [
    for (final match in RegExp(r'"([a-z_]+)": "').allMatches(table))
      match.group(1)!,
  ];
}

void main() {
  tearDown(() => appLanguage.value = AppLanguage.en);

  test('no card shows the raw name of an action', () {
    final types = _actionTypes();
    expect(types, contains('start_focus'));
    expect(types.length, greaterThan(60));
    for (final type in types) {
      appLanguage.value = AppLanguage.en;
      final english = actionName(type);
      expect(
        actionTitle(type, const {}),
        isNot(matches(RegExp('Proposed|Executed|_'))),
        reason: type,
      );
      appLanguage.value = AppLanguage.id;
      expect(actionName(type), isNot(english), reason: '$type has no label');
    }
  });

  test('a focus session says its length', () {
    const payload = {'minutes': 25, 'course': 'Math'};
    expect(actionTitle('start_focus', payload), 'Focus for 25 minutes');
    appLanguage.value = AppLanguage.id;
    expect(actionTitle('start_focus', payload), 'Fokus 25 menit');
  });

  testWidgets('a transaction card names type and category in Indonesian', (
    tester,
  ) async {
    appLanguage.value = AppLanguage.id;
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: Scaffold(
          body: ApprovalActionCard(
            proposalId: 'p',
            actionType: 'record_transaction',
            title: 'Parkir',
            payload: const {
              'tx_type': 'income',
              'category': 'other',
              'amount': 5000,
            },
            status: 'pending',
            onApprove: () async {},
            onEditApprove: (_) async {},
            onReject: () async {},
          ),
        ),
      ),
    );
    expect(find.text('Pemasukan'), findsOneWidget);
    expect(find.text('Lainnya'), findsOneWidget);
    expect(find.text('INCOME'), findsNothing);
    expect(find.text('other'), findsNothing);
  });
}
