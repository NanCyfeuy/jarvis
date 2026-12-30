import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

/// Goes from the start page to the summary with the money and the routines.
Future<void> openOverview(WidgetTester tester) async {
  for (final key in ['home_open_settings', 'settings_overview']) {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }
}
