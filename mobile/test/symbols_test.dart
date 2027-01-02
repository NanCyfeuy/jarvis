import 'package:jarvis_mobile/features/finance/finance_ui.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/shared/symbols.dart';
import 'package:jarvis_mobile/shared/widgets/symbol_picker.dart';

void main() {
  testWidgets('a wallet or category takes a mixed colour as #RRGGBB', (
    tester,
  ) async {
    var chosen = walletColors.first;
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => ColorChoice(
              keyPrefix: 'color_',
              selected: chosen,
              onSelected: (color) => setState(() => chosen = color),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('color_own')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('accent_save')));
    await tester.pumpAndSettle();
    expect(chosen, matches(r'^#[0-9A-F]{6}$'));
    expect(walletColors, isNot(contains(chosen)));
  });

  test('every symbol has a name of its own in both languages', () {
    for (final AppSymbol(:en, :id) in symbols.values) {
      expect(en, isNotEmpty);
      expect(id, isNotEmpty);
    }
    for (final kind in SymbolKind.values) {
      final offered = symbolNames(kind);
      expect(offered, containsAll(kind.suggestions));
      for (final language in [(AppSymbol s) => s.en, (AppSymbol s) => s.id]) {
        final names = [
          for (final name in offered) language(symbolOf(name, kind)),
        ];
        expect(names.toSet(), hasLength(names.length), reason: kind.name);
      }
    }
    // The server accepts these names for a wallet or a category.
    expect(symbols.keys, everyElement(matches(r'^[a-z0-9_]{1,32}$')));
  });

  test('the server lists the same names for the assistant', () {
    final source = File(
      '../backend/app/core/symbols.py',
    ).readAsStringSync().split('SYMBOL_NAMES = (')[1].split(')')[0];
    expect(
      [for (final match in RegExp('"(\\w+)"').allMatches(source)) match[1]],
      symbols.keys,
    );
  });

  test('stored names keep their look', () {
    const habits = {
      'run': JarvisHue.orange,
      'book': JarvisHue.blue,
      'water': JarvisHue.cyan,
      'sleep': JarvisHue.violet,
      'notes': JarvisHue.green,
      'gym': JarvisHue.violet,
      'morning': JarvisHue.orange,
      'pray': JarvisHue.blue,
      'health': JarvisHue.green,
      'language': JarvisHue.cyan,
      'music': JarvisHue.violet,
      'check': JarvisHue.grey,
    };
    for (final MapEntry(:key, :value) in habits.entries) {
      expect(symbolOf(key, SymbolKind.habit).hue, value, reason: key);
    }
    for (final name in [
      'food',
      'directions_car',
      'receipt_long',
      'shopping_bag',
      'medical_services',
      'movie',
      'payments',
      'fitness',
    ]) {
      expect(
        symbolOf(name, SymbolKind.category),
        isNot(symbols['category']),
        reason: name,
      );
    }
    expect(symbolOf('unknown', SymbolKind.habit), symbols['check']);
  });

  test('the search knows both languages', () {
    bool finds(String name, String query) =>
        symbolMatches(name, SymbolKind.habit, query);
    expect(finds('bike', 'bicycle'), isTrue);
    expect(finds('bike', 'Sepeda'), isTrue);
    expect(finds('health', 'obat'), isTrue);
    expect(finds('bike', 'kopi'), isFalse);
  });

  testWidgets('a symbol is found and chosen on a narrow phone with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final before = appLanguage.value;
    appLanguage.value = AppLanguage.id;
    addTearDown(() => appLanguage.value = before);
    var chosen = 'run';
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => SymbolField(
              kind: SymbolKind.habit,
              selected: chosen,
              color: Colors.white,
              onSelected: (name) => setState(() => chosen = name),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('symbol_all')));
    await tester.pumpAndSettle();
    expect(find.text('Tubuh dan olahraga'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('symbol_search')), 'bicycle');
    await tester.pump();
    expect(find.byTooltip('Sepeda'), findsOneWidget);
    await tester.tap(find.byKey(const Key('symbol_bike')));
    await tester.pumpAndSettle();
    expect(chosen, 'bike');
    // Not a suggestion, so the form shows it before them.
    expect(find.byTooltip('Sepeda'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
