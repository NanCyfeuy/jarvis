import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/utils/keyboard_observer.dart';

void main() {
  testWidgets('the keyboard stays down after a dialog over a text field', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [KeyboardObserver()],
        home: Builder(
          builder: (context) => Scaffold(
            body: Column(
              children: [
                const TextField(key: Key('below')),
                TextButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => const AlertDialog(
                      content: TextField(key: Key('above'), autofocus: true),
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.showKeyboard(find.byKey(const Key('below')));
    expect(tester.testTextInput.isVisible, isTrue);

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final above = tester.state<EditableTextState>(
      find.descendant(
        of: find.byKey(const Key('above')),
        matching: find.byType(EditableText),
      ),
    );
    expect(above.widget.focusNode.hasFocus, isTrue);

    Navigator.of(tester.element(find.byKey(const Key('above')))).pop();
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
  });
}
