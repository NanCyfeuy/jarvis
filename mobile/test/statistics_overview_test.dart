import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/assistant_name.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/models/statistics.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/core/utils/currency_formatter.dart';
import 'package:jarvis_mobile/features/finance/finance_ui.dart' show QuietBar;
import 'package:jarvis_mobile/features/statistics/statistics_labels.dart';
import 'package:jarvis_mobile/features/statistics/statistics_overview_controller.dart';
import 'package:jarvis_mobile/features/statistics/statistics_overview_screen.dart';

import 'support/fake_server.dart';

const _path = '/statistics';

Map<String, dynamic> _item(
  String measure,
  String split,
  (int, num?) first,
  (int, num?) second, {
  bool clear = false,
}) => {
  'measure': measure,
  'split': split,
  'first': {'days': first.$1, 'value': first.$2},
  'second': {'days': second.$1, 'value': second.$2},
  'is_clear': clear,
};

final _shown = [
  _item('tasks', 'sleep', (12, 4.2), (9, 2.6), clear: true),
  _item('mood', 'workout', (8, 78), (14, 55), clear: true),
  _item('spending', 'weekend', (8, 48000), (15, 27000)),
];
final _waiting = [
  _item('sleep', 'workout', (3, null), (15, null)),
  _item('focus', 'sleep', (0, null), (0, null)),
];

Map<String, dynamic> _body(
  List<Map<String, dynamic>> items, {
  String? start = '2026-11-30',
  String? semester,
}) => {
  'today': '2026-12-30',
  'timezone': 'Asia/Makassar',
  'period': 'month',
  'start': start,
  'end': start == null ? null : '2026-12-29',
  'semester': semester,
  'least_days': 7,
  'currency': 'IDR',
  'comparisons': items,
};

void main() {
  late FakeServer server;
  late StatisticsOverviewController controller;
  late List<String> asked;

  setUp(() {
    server = FakeServer()..bodies[_path] = _body([..._shown, ..._waiting]);
    controller = StatisticsOverviewController(apiClient: server.client());
    asked = [];
  });

  tearDown(() {
    controller.dispose();
    appLanguage.value = AppLanguage.en;
    amountsHidden.value = false;
    chosenAssistantName.value = kAppName;
  });

  Finder key(String name) => find.byKey(Key(name));

  Future<void> show(
    WidgetTester tester, {
    Size size = const Size(390, 1800),
    double scale = 1,
    bool showsClassHint = true,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: StatisticsOverviewScreen(
          controller: controller,
          onAsk: asked.add,
          showsClassHint: showsClassHint,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String name) async {
    await tester.ensureVisible(key(name));
    await tester.pumpAndSettle();
    await tester.tap(key(name));
    await tester.pumpAndSettle();
  }

  testWidgets('shows both numbers with their days, and what is missing', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await show(tester);
    expect(server.reads.last.queryParameters['period'], 'month');
    expect(
      find.text(
        'On days after 7 hours of sleep or more, you finished more tasks',
      ),
      findsOneWidget,
    );
    expect(find.text('30 Nov – 29 Dec 2026'), findsOneWidget);
    expect(
      find.text('Days with a workout ended well more often'),
      findsOneWidget,
    );
    // Without a clear difference the page says so.
    expect(find.text('The difference is not clear'), findsOneWidget);
    expect(find.text('78%'), findsOneWidget);
    expect(find.text('IDR 48,000'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Slept 7 hours or more\n4.2\n12 days'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('Slept less than 7 hours\n2.6\n9 days'),
      findsOneWidget,
    );
    final bars = tester.widgetList<QuietBar>(find.byType(QuietBar)).toList();
    expect(bars.map((bar) => bar.part), [
      1,
      closeTo(2.6 / 4.2, 0.001),
      0.78,
      0.55,
      1,
      closeTo(27 / 48, 0.001),
    ]);
    expect(find.text('Night after a workout: 3 of 7'), findsOneWidget);
    // More than enough of one kind does not read like a mistake.
    expect(find.text('Other nights: 7 of 7'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('without days it says what is missing', (tester) async {
    server.bodies[_path] = _body(_waiting);
    await show(tester);
    expect(find.text('Not enough days to compare yet'), findsOneWidget);
    expect(find.textContaining('once each side has 7 days'), findsOneWidget);
    expect(key('statistics_wait_focus_sleep'), findsOneWidget);
    expect(find.byType(QuietBar), findsNothing);
    expect(key('statistics_ask'), findsNothing);
  });

  testWidgets('a hidden schedule is not pointed at', (tester) async {
    server.bodies[_path] = _body(const [], start: null);
    await show(tester, showsClassHint: false);
    expect(find.text('No semester has started.'), findsOneWidget);
    expect(find.textContaining('class schedule'), findsNothing);
  });

  testWidgets('no clear difference makes no claim', (tester) async {
    server.bodies[_path] = _body([_shown.last]);
    await show(tester);
    expect(find.text('No clear difference between your days'), findsOneWidget);
    expect(find.textContaining('On weekends,'), findsNothing);
  });

  testWidgets('each period is loaded on its own', (tester) async {
    await show(tester);
    server.bodies[_path] = _body(const [], start: null);
    await tap(tester, 'statistics_semester');
    expect(server.reads.last.queryParameters['period'], 'semester');
    expect(find.textContaining('No semester has started'), findsOneWidget);
    expect(find.byType(QuietBar), findsNothing);
    server.bodies[_path] = _body(const [], start: null, semester: 'Semester 5');
    await tap(tester, 'statistics_year');
    expect(find.textContaining('Semester 5 has only just'), findsOneWidget);
  });

  testWidgets('an error can be tried again', (tester) async {
    server.failures[_path] = 'Server is busy';
    await show(tester);
    expect(find.text('Server is busy'), findsOneWidget);
    expect(key('statistics_headline'), findsNothing);
    server.failures.clear();
    await tap(tester, 'statistics_retry');
    expect(find.text('Server is busy'), findsNothing);
    expect(key('statistics_headline'), findsOneWidget);
  });

  testWidgets('the assistant gets the summary only after a second touch', (
    tester,
  ) async {
    chosenAssistantName.value = 'Bintang';
    await show(tester);
    expect(find.text('Ask Bintang about this'), findsOneWidget);
    await tap(tester, 'statistics_ask');
    expect(asked, isEmpty);
    final text = tester.widget<Text>(key('statistics_message')).data!;
    expect(
      text,
      contains(
        '- Tasks finished per day: Slept 7 hours or more 4.2 (12 days), '
        'Slept less than 7 hours 2.6 (9 days)',
      ),
    );
    expect(text, contains('IDR 27,000 (15 days); the difference is not clear'));
    // What has too few days is not sent.
    expect(text, isNot(contains('Length of sleep')));
    await tester.tapAt(const Offset(200, 20));
    await tester.pumpAndSettle();
    expect(asked, isEmpty);
    await tap(tester, 'statistics_ask');
    await tap(tester, 'statistics_send');
    expect(asked, [text]);
  });

  testWidgets('hidden amounts are neither shown nor sent', (tester) async {
    amountsHidden.value = true;
    await show(tester);
    expect(find.textContaining('48,000'), findsNothing);
    expect(find.textContaining(hiddenAmount), findsNWidgets(2));
    await tap(tester, 'statistics_ask');
    expect(find.textContaining('Spending is left out'), findsOneWidget);
    final text = tester.widget<Text>(key('statistics_message')).data!;
    expect(text, isNot(contains('Spending')));
    expect(text, contains('Tasks finished'));

    // Only spending: there is nothing to ask about.
    server.bodies[_path] = _body([_shown.last]);
    await tester.tapAt(const Offset(200, 20));
    await controller.load();
    await tester.pumpAndSettle();
    expect(key('statistics_ask'), findsNothing);
    amountsHidden.value = false;
    await tester.pumpAndSettle();
    expect(key('statistics_ask'), findsOneWidget);
    expect(find.text('IDR 48,000'), findsOneWidget);
  });

  test('no text claims a cause or opens the journal', () {
    // Words after which the assistant may read the journal.
    final journal = RegExp(
      r'\b(jurnal\w*|journal\w*|diary|diaries|diari\w*|buku harian\w*'
      r'|catatan harian\w*|mood\w*|suasana hati\w*)\b',
      caseSensitive: false,
    );
    final cause = RegExp(
      r'\b(because|karena|sebabkan|membuat|makes?|berkat|thanks to|akibatnya)\b',
      caseSensitive: false,
    );
    for (final language in AppLanguage.values) {
      appLanguage.value = language;
      final sentences = <String>{};
      for (final measure in Measure.values) {
        for (final split in DaySplit.values) {
          for (final (first, second) in [(2.0, 1.0), (1.0, 2.0)]) {
            final item = Comparison(
              measure: measure,
              split: split,
              first: (days: 7, value: first),
              second: (days: 8, value: second),
              isClear: true,
            );
            final sentence = describeComparison(item)!;
            sentences.add(sentence);
            expect(sentence, isNot(matches(cause)));
            final text = askAboutText(
              Statistics(
                comparisons: [item],
                leastDays: 7,
                currency: 'IDR',
                start: DateTime(2026, 12),
                end: DateTime(2026, 12, 30),
              ),
            );
            expect(journal.hasMatch(text), isFalse, reason: text);
          }
        }
      }
      expect(sentences, hasLength(36));
    }
  });

  test('a comparison that is not known yet does no harm', () {
    final read = Statistics.fromJson(
      _body([_item('moon', 'sleep', (9, 1), (9, 2)), _shown.first]),
    );
    expect(read.comparisons, hasLength(1));
    expect(Statistics.fromJson(const {}).comparisons, isEmpty);
  });

  for (final language in AppLanguage.values) {
    testWidgets('fits a small phone with large text in ${language.name}', (
      tester,
    ) async {
      appLanguage.value = language;
      server.bodies[_path] = _body([
        _shown.first,
        _item('spending', 'weekend', (100, 123456789), (250, 98765432)),
        ..._waiting,
      ], semester: 'Semester Genap 2026/2027');
      await show(tester, size: const Size(320, 640), scale: 2);
      expect(tester.takeException(), isNull);
      await tap(tester, 'statistics_ask');
      expect(tester.takeException(), isNull);
      await tap(tester, 'statistics_send');
      expect(asked, hasLength(1));
    });
  }
}
