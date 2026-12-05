import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';

void main() {
  testWidgets('JarvisShell renders 4-tab navigation and switches tabs in dark mode', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        darkTheme: JarvisTheme.dark(),
        themeMode: ThemeMode.dark,
        home: const JarvisShell(),
      ),
    );

    expect(find.text('JARVIS Command Center'), findsWidgets);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Chat'), findsOneWidget);
    expect(find.text('Tasks'), findsOneWidget);
    expect(find.text('Profile'), findsOneWidget);

    await tester.tap(find.text('Chat'));
    await tester.pumpAndSettle();
    expect(find.text('JARVIS Chat'), findsWidgets);

    await tester.tap(find.text('Tasks'));
    await tester.pumpAndSettle();
    expect(find.text('Tasks & Reminders'), findsWidgets);

    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    expect(find.text('Memory & Settings'), findsWidgets);
  });
}
