import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/profile/accent_sheet.dart';

void main() {
  Future<List<CustomAccent?>> open(WidgetTester tester) async {
    final results = <CustomAccent?>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => results.add(
              await showAccentSheet(
                context,
                current: const CustomAccent(100, 50),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return results;
  }

  testWidgets('save gives the mixed colour, by drag and keys', (tester) async {
    final results = await open(tester);
    final hue = find.byKey(const Key('accent_hue'));
    await tester.ensureVisible(hue);
    await tester.drag(hue, const Offset(1000, 0));
    await tester.pumpAndSettle();
    // Tab goes to the hue first, then to the strength.
    for (var i = 0; i < 2; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('accent_save')));
    await tester.tap(find.byKey(const Key('accent_save')));
    await tester.pumpAndSettle();
    expect([for (final accent in results) accent?.stored], ['custom:360:55']);
  });

  testWidgets('leaving changes nothing', (tester) async {
    final results = await open(tester);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(results, [null]);
  });

  testWidgets('fits 320 px with large text, values are spoken', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final semantics = tester.ensureSemantics();
    await open(tester);
    expect(tester.takeException(), isNull);
    for (final (key, value) in [
      ('accent_hue', 'Hue 100 of 360'),
      ('accent_strength', 'Strength 50 percent'),
    ]) {
      await tester.ensureVisible(find.byKey(Key(key)));
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.byKey(Key(key))),
        isSemantics(isSlider: true, value: value),
      );
    }
    await tester.ensureVisible(find.byKey(const Key('accent_save')));
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });
}
