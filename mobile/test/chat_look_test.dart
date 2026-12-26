import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/shared/widgets/action_cards.dart';

Future<void> _pump(WidgetTester tester, Widget child) => tester.pumpWidget(
  MaterialApp(
    theme: JarvisTheme.light(),
    home: Scaffold(body: SingleChildScrollView(child: child)),
  ),
);

ApprovalActionCard _card(String type, Map<String, dynamic> payload) =>
    ApprovalActionCard(
      proposalId: 'p1',
      actionType: type,
      title: 'Title',
      payload: payload,
      status: 'pending',
      onApprove: () async {},
      onEditApprove: (_) async {},
      onReject: () async {},
    );

void main() {
  testWidgets('only actions without undo warn that they are final', (
    tester,
  ) async {
    const warning = 'This cannot be taken back';
    for (final (type, isFinal) in const [
      ('send_email', true),
      ('delete_calendar_event', true),
      ('delete_task', false),
      ('delete_reminder', false),
      ('create_task', false),
    ]) {
      await _pump(tester, _card(type, const {'title': 'A'}));
      expect(
        find.text(warning),
        isFinal ? findsOneWidget : findsNothing,
        reason: type,
      );
    }
  });

  for (final language in AppLanguage.values) {
    testWidgets('cards fit a small screen with large text in ${language.name}', (
      tester,
    ) async {
      appLanguage.value = language;
      addTearDown(() => appLanguage.value = AppLanguage.en);
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _pump(
        tester,
        Column(
          children: [
            _card('delete_calendar_event', const {
              'summary': 'Meeting',
              'start': '2026-12-26T09:00:00Z',
              'end': '2026-12-26T10:00:00Z',
            }),
            ExecutedActionStrip(
              proposalId: 'p2',
              actionType: 'create_calendar_event',
              summary: 'A long summary of what was added to the calendar',
              canUndo: true,
              status: 'executed',
              onUndo: () async {},
              onEdit: () async {},
            ),
          ],
        ),
      );
      expect(tester.takeException(), isNull);
      for (final key in const [
        'action_reject_p1',
        'action_edit_p1',
        'action_approve_p1',
        'action_undo_p2',
        'action_edit_result_p2',
      ]) {
        final size = tester.getSize(find.byKey(Key(key)));
        expect(size.height, greaterThanOrEqualTo(48), reason: key);
        expect(size.width, greaterThanOrEqualTo(48), reason: key);
      }
    });
  }
}
