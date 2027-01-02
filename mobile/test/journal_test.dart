import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/core/utils/action_titles.dart';
import 'package:jarvis_mobile/core/utils/moods.dart';
import 'package:jarvis_mobile/features/journal/journal_controller.dart';
import 'package:jarvis_mobile/features/journal/journal_labels.dart';
import 'package:jarvis_mobile/features/journal/journal_screen.dart';

import 'support/fake_server.dart';

final _today = DateTime(2028, 2, 29);

Map<String, dynamic> _day(String day, {int? mood, String text = ''}) => {
  'day': day,
  'mood': mood,
  'text': text,
  'habits_done': 2,
  'tasks_done': 1,
};

Map<String, dynamic> _month({
  String month = '2028-02-01',
  List<Object> days = const [],
  int good = 0,
  bool workouts = false,
}) => {
  'today': '2028-02-29',
  'month': month,
  'days': days,
  'good_days': good,
  'workouts_help': workouts,
};

void main() {
  late FakeServer server;

  setUp(() {
    server = FakeServer();
    server.bodies['/journal'] = _month(
      days: [
        {'day': '2028-02-28', 'mood': 5, 'has_text': false},
        {'day': '2028-02-10', 'mood': null, 'has_text': true},
      ],
      good: 1,
      workouts: true,
    );
    server.bodies['/journal/2028-02-29'] = _day('2028-02-29');
    server.bodies['/journal/2028-02-28'] = _day(
      '2028-02-28',
      mood: 5,
      text: 'Went home',
    );
  });
  tearDown(() => appLanguage.value = AppLanguage.en);

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 1500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = JournalController(
      apiClient: server.client(),
      clock: () => _today,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => JournalScreen(controller: controller),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final target = find.byKey(Key(key));
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('every mood has its own face, also in the month', (tester) async {
    expect({for (final mood in moods) moodEmoji(mood)}, hasLength(moods.length));
    await pump(tester);
    for (final mood in moods) {
      expect(
        find.descendant(
          of: find.byKey(Key('mood_$mood')),
          matching: find.text(moodEmoji(mood)),
        ),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(
        of: find.byKey(const Key('journal_2028-02-28')),
        matching: find.text(moodEmoji(5)),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the chosen day fits a small phone with large text', (
    tester,
  ) async {
    await pump(tester);
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await tap(tester, 'journal_2028-02-28');
    expect(tester.takeException(), isNull);
  });

  test('says what was done', () {
    expect(describeDone(0, 0), isNull);
    expect(describeDone(1, 3), '1 habit, 3 tasks done');
    appLanguage.value = AppLanguage.id;
    expect(describeDone(2, 3), '2 kebiasaan, 3 tugas selesai');
    expect(
      featureActionTitle('write_journal', {'day': '2028-02-28', 'text': 'x'}),
      isNot(contains('x')),
    );
  });

  testWidgets('a mood is stored at once and the text after a moment', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('How is today?'), findsOneWidget);
    expect(find.text('2 habits, 1 task done'), findsOneWidget);
    expect(find.text('1 good day'), findsOneWidget);
    expect(find.textContaining('workout end well'), findsOneWidget);
    expect(find.textContaining('sends nothing of this'), findsOneWidget);

    await tap(tester, 'mood_4');
    expect(server.changes.single.call, 'PATCH /journal/2028-02-29');
    expect(server.changes.single.body, {'mood': 4});

    await tester.enterText(find.byKey(const Key('journal_text')), 'Calm ');
    await tester.pump(const Duration(milliseconds: 300));
    expect(server.changes, hasLength(1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(server.changes.last.body, {'text': 'Calm'});

    // The same mood again takes it back.
    await tap(tester, 'mood_4');
    expect(server.changes.last.body, {'mood': null});
    expect(server.changes, hasLength(3));
  });

  testWidgets('another day opens once this one is stored', (tester) async {
    await pump(tester);
    await tester.enterText(find.byKey(const Key('journal_text')), 'Calm');
    await tap(tester, 'journal_2028-02-28');
    expect(server.changes.single.call, 'PATCH /journal/2028-02-29');
    expect(find.text('How was yesterday?'), findsOneWidget);
    expect(find.text('Went home'), findsOneWidget);

    // Nothing was changed there, so nothing is sent.
    await tap(tester, 'journal_2028-02-29');
    expect(server.changes, hasLength(1));
  });

  testWidgets('months are walked through, but not into the future', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('February 2028'), findsOneWidget);
    expect(find.byKey(const Key('journal_2028-02-29')), findsOneWidget);
    final after = find.byKey(const Key('journal_month_after'));
    expect(tester.widget<IconButton>(after).onPressed, isNull);
    server.bodies['/journal'] = _month(month: '2028-01-01');
    await tap(tester, 'journal_month_before');
    expect(find.text('January 2028'), findsOneWidget);
    expect(find.text('Nothing written yet'), findsOneWidget);
    expect(find.byKey(const Key('journal_2028-01-31')), findsOneWidget);
    expect('${server.reads.last}', endsWith('/journal?month=2028-01'));
  });

  testWidgets('what was not stored is not lost silently', (tester) async {
    await pump(tester);
    server.failures['PATCH /journal/2028-02-29'] = 'Down';
    await tester.enterText(find.byKey(const Key('journal_text')), 'Calm');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.textContaining('Not saved.'), findsOneWidget);

    // Another day does not open over it, and neither does the page close.
    await tap(tester, 'journal_2028-02-28');
    expect(find.text('Calm'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Discard changes'), findsOneWidget);
    await tap(tester, 'confirm_cancel');
    expect(find.text('Calm'), findsOneWidget);

    server.failures.clear();
    await tap(tester, 'journal_save_retry');
    expect(find.textContaining('Not saved.'), findsNothing);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('leaving stores the last words', (tester) async {
    await pump(tester);
    await tester.enterText(find.byKey(const Key('journal_text')), 'Bye');
    await tester.pump();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(server.changes.single.body, {'text': 'Bye'});
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('says when a day or a month cannot be opened', (tester) async {
    server.failures['/journal'] = 'Down';
    server.failures['/journal/2028-02-29'] = 'Down';
    await pump(tester);
    expect(find.byKey(const Key('journal_retry')), findsOneWidget);
    server.failures.clear();
    await tap(tester, 'journal_day_retry');
    await tap(tester, 'journal_retry');
    expect(find.byKey(const Key('mood_5')), findsOneWidget);
    expect(find.text('1 good day'), findsOneWidget);
  });
}
