import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Android marks the view that has the focus after a key of a keyboard. The
/// view is the whole app here, so a light veil would lie over it. Only a phone
/// can show that; this is the setting that prevents it.
void main() {
  for (final folder in ['values', 'values-night']) {
    test('no theme in $folder lets Android cover the app', () {
      final styles = RegExp(r'<style .*?</style>', dotAll: true).allMatches(
        File(
          'android/app/src/main/res/$folder/styles.xml',
        ).readAsStringSync(),
      );
      expect(styles, isNotEmpty);
      for (final style in styles) {
        expect(
          style[0],
          matches(RegExp(r'defaultFocusHighlightEnabled"[^>]*>false<')),
        );
      }
    });
  }
}
