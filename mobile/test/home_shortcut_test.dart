import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/assistant_name.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/profile/profile_sheet.dart';
import 'package:jarvis_mobile/features/profile/shortcut_sheet.dart';

void main() {
  const channel = MethodChannel('jarvis/home_shortcut');
  late List<Object?> asked;
  late Object? answer;

  setUp(() {
    asked = [];
    answer = true;
    addTearDown(() => chosenAssistantName.value = kAppName);
  });

  Future<void> open(WidgetTester tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      asked.add(call.arguments);
      if (answer case final Exception failure) {
        throw failure;
      }
      return answer;
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                showProfileSheet(context, (_) => const ShortcutSheet()),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> add(WidgetTester tester, String name) async {
    await tester.enterText(find.byKey(const Key('shortcut_name_field')), name);
    await tester.tap(find.byKey(const Key('shortcut_add')));
    await tester.pumpAndSettle();
  }

  testWidgets('the shortcut has the typed name, or that of the assistant', (
    tester,
  ) async {
    chosenAssistantName.value = 'Mbak Sri';
    await open(tester);
    expect(find.text('Mbak Sri'), findsWidgets);
    await add(tester, ' Asisten\u202e  "Ayu" 🧕🏽 ');
    expect(find.byType(ShortcutSheet), findsNothing);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await add(tester, '  ');
    expect(asked, ['Asisten "Ayu" 🧕🏽', 'Mbak Sri']);
  });

  testWidgets('a home screen without shortcuts is explained', (tester) async {
    for (final failure in [false, null, PlatformException(code: 'x')]) {
      answer = failure;
      await open(tester);
      await add(tester, 'Friday');
      expect(find.byKey(const Key('shortcut_error')), findsOneWidget);
      closeProfileSheet(tester.element(find.byType(ShortcutSheet)));
      await tester.pumpAndSettle();
    }
  });

  test('the shortcut does not depend on the chosen icon', () {
    const main = 'android/app/src/main';
    final code = File(
      '$main/kotlin/io/github/nancyfeuy/jarvis/HomeShortcut.kt',
    ).readAsStringSync();
    expect(code, contains('getLaunchIntentForPackage'));
    expect(code, contains('OpenAppActivity::class'));
    expect(code, isNot(contains('.setActivity(')));
    expect(
      File('$main/AndroidManifest.xml').readAsStringSync(),
      contains('android:name=".OpenAppActivity"'),
    );
  });
}
