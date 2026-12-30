import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/models/semester.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/grades/grade_labels.dart';
import 'package:jarvis_mobile/features/grades/grades_controller.dart';
import 'package:jarvis_mobile/features/grades/grades_screen.dart';

import 'support/fake_server.dart';

Map<String, dynamic> targetJson(
  String state, {
  double? needed,
  int credits = 20,
  bool follows = false,
}) => {
  'average': 3.5,
  'credits': credits,
  'follows_open_courses': follows,
  'state': state,
  'needed': needed,
};

final _statistics = gradeJson(
  'g1',
  'Statistics',
  semester: 's5',
  target: 'B+',
  known: 80.55,
  components: const [
    ('Assignments', 20, 85),
    ('Midterm', 35, 78),
    ('Final', 45, null),
  ],
  needed: const [
    ('A', 'possible', 90.5),
    ('B+', 'possible', 79.4),
    ('B', 'safe', 0),
    ('C+', 'safe', 0),
  ],
);

void main() {
  late FakeServer server;

  setUp(() => server = FakeServer());
  tearDown(() => appLanguage.value = AppLanguage.en);

  Future<void> pump(WidgetTester tester) async {
    final controller = GradesController(apiClient: server.client());
    addTearDown(controller.dispose);
    final semester = Semester(
      id: 's5',
      name: 'Semester 5',
      start: DateTime(2026, 8),
      end: DateTime(2026, 12, 20),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        home: GradesScreen(
          controller: controller,
          courses: () => const ['Databases', 'Statistics'],
          semesters: () => [semester],
          presentSemester: () => semester,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final target = find.byKey(Key(key));
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String key, String text) async {
    await tester.enterText(
      find.descendant(
        of: find.byKey(Key(key)),
        matching: find.byType(TextField),
        matchRoot: true,
      ),
      text,
    );
    await tester.pumpAndSettle();
  }

  String text(WidgetTester tester, String key) =>
      tester.widget<Text>(find.byKey(Key(key))).data!;

  test('numbers are read and written as the language does', () {
    expect(parseScore('90.5'), 90.5);
    expect(parseScore(' 90,5 '), 90.5);
    for (final wrong in ['', 'a', '1.234', '-1', '1,2,3', '.']) {
      expect(parseScore(wrong), isNull, reason: wrong);
    }
    expect(formatScore(100), '100');
    expect(formatScore(90.5), '90.5');
    expect(formatScore(33.33), '33.33');
    appLanguage.value = AppLanguage.id;
    expect(formatScore(90.5), '90,5');
    expect(formatAverage(3.5), '3,50');
  });

  testWidgets('shows the average, the letters and earlier semesters', (
    tester,
  ) async {
    server.bodies['/grades'] = gradesJson(
      average: 3.49,
      credits: 95,
      termAverage: 3.67,
      grades: [
        gradeJson('g2', 'Databases', letter: 'A', credits: 4),
        _statistics,
      ],
      earlier: [(4, 3.6, 20), (3, 3.55, 20)],
      target: targetJson('possible', needed: 3.55),
    );
    await pump(tester);
    expect(text(tester, 'grades_average'), '3.49');
    for (final line in [
      '95 credits done',
      'Average 3.67',
      '4 credits',
      '3 credits · Target B+',
      'Semester 4',
      '3.55',
      'Needs an average of at least 3.55 in the next 20 credits',
    ]) {
      expect(find.text(line), findsOneWidget, reason: line);
    }
    expect(
      find.bySemanticsLabel('Averages by semester: 3.55, 3.60, 3.67'),
      findsOneWidget,
    );
  });

  testWidgets('says plainly when a target cannot be reached', (tester) async {
    for (final (target, words) in [
      (targetJson('unreachable', needed: 4.31), 'Not reachable in 20 credits'),
      (targetJson('safe', needed: 0), 'Safe already'),
      (targetJson('reached', credits: 0), 'Reached'),
      (targetJson('no_credits', credits: 0), 'Enter the next credits'),
      (targetJson('possible', needed: 3.5, follows: true), 'have no grade yet'),
    ]) {
      server.bodies['/grades'] = gradesJson(
        average: 3.4,
        credits: 95,
        earlier: [(4, 3.4, 95)],
        target: target,
      );
      await tester.pumpWidget(const SizedBox());
      await pump(tester);
      expect(find.textContaining(words), findsOneWidget, reason: words);
    }
  });

  testWidgets('starts empty and adds a course', (tester) async {
    server.bodies['/grades'] = gradesJson();
    await pump(tester);
    expect(find.text('No grades yet'), findsOneWidget);
    await tap(tester, 'grades_simulate');
    expect(find.text('Add a course first.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tap(tester, 'grades_first');
    await tap(tester, 'option_course');
    await tap(tester, 'grade_save');
    expect(find.text('Choose the course.'), findsOneWidget);
    await tap(tester, 'grade_course');
    await tap(tester, 'course_Databases');
    await tester.tap(find.byTooltip('More: Credits'));
    await tap(tester, 'grade_letter_B+');
    await tap(tester, 'grade_save');
    expect(server.changes.single.call, 'POST /grades');
    expect(server.changes.single.body, {
      'course': 'Databases',
      'credits': 4,
      'semester_id': 's5',
      'letter': 'B+',
    });
    expect(find.text('No grades yet'), findsOneWidget);
  });

  testWidgets('changes and deletes a grade', (tester) async {
    server.bodies['/grades'] = gradesJson(
      grades: [gradeJson('g2', 'Databases', letter: 'A', semester: 's5')],
    );
    await pump(tester);
    await tap(tester, 'grade_g2');
    await tap(tester, 'grade_letter_none');
    await tap(tester, 'grade_semester');
    await tap(tester, 'option_');
    server.failures['/grades/g2'] = 'Not now';
    await tap(tester, 'grade_save');
    expect(find.text('Not now'), findsOneWidget);
    server.failures.clear();
    await tap(tester, 'grade_save');
    expect(server.changes.last.call, 'PATCH /grades/g2');
    expect(server.changes.last.body, {
      'course': 'Databases',
      'credits': 3,
      'semester_id': null,
      'letter': null,
    });
    await tap(tester, 'grade_g2');
    await tap(tester, 'grade_delete');
    await tap(tester, 'confirm_delete_button');
    expect(server.changes.last.call, 'DELETE /grades/g2');
  });

  testWidgets('keeps an earlier semester as average and credits', (
    tester,
  ) async {
    server.bodies['/grades'] = gradesJson(earlier: [(1, 3.3, 20)]);
    await pump(tester);
    await tap(tester, 'grades_add');
    await tap(tester, 'option_earlier');
    await type(tester, 'earlier_average', '4,5');
    await tap(tester, 'earlier_save');
    expect(find.text('Enter an average from 0 to 4.'), findsOneWidget);
    await type(tester, 'earlier_average', '3,45');
    await tap(tester, 'earlier_save');
    expect(server.changes.single.call, 'POST /grades/earlier');
    expect(server.changes.single.body, {
      'number': 2,
      'average': 3.45,
      'credits': 20,
    });
    await tap(tester, 'grades_term_e1');
    await tap(tester, 'earlier_delete');
    await tap(tester, 'confirm_delete_button');
    expect(server.changes.last.call, 'DELETE /grades/earlier/e1');
  });

  testWidgets('sets and removes the target', (tester) async {
    server.bodies['/grades'] = gradesJson(
      earlier: [(1, 3.3, 20)],
      target: targetJson('possible', needed: 3.7),
    );
    await pump(tester);
    await tap(tester, 'grades_target');
    await type(tester, 'target_average', '4.2');
    await tap(tester, 'target_save');
    expect(find.text('Enter a target up to 4.'), findsOneWidget);
    await type(tester, 'target_average', '3.6');
    await type(tester, 'target_credits', '0');
    await tap(tester, 'target_save');
    expect(find.text('Enter 1 to 200 credits.'), findsOneWidget);
    await type(tester, 'target_credits', '');
    await tap(tester, 'target_save');
    expect(server.changes.single.call, 'PUT /grades/target');
    expect(server.changes.single.body, {'average': 3.6, 'credits': null});
    await tap(tester, 'grades_target');
    await tap(tester, 'target_delete');
    expect(server.changes.last.call, 'DELETE /grades/target');
  });

  group('the simulation', () {
    testWidgets('tells what the open part needs', (tester) async {
      server.bodies['/grades'] = gradesJson(grades: [_statistics]);
      await pump(tester);
      await tap(tester, 'grades_simulate');
      expect(text(tester, 'simulation_question'), 'What do I need in Final?');
      expect(text(tester, 'needed_A'), 'Final 90.5');
      expect(text(tester, 'needed_hint_A'), 'Hard, but still possible');
      expect(
        text(tester, 'needed_hint_B+'),
        'Target · Like your scores so far',
      );
      expect(text(tester, 'needed_hint_B'), 'Safe already');
      expect(find.byKey(const Key('needed_hint_C+')), findsNothing);

      await tap(tester, 'component_2');
      await type(tester, 'score_value', '101');
      await tap(tester, 'score_save');
      expect(find.text('Enter a score from 0 to 100.'), findsOneWidget);
      await type(tester, 'score_value', '88,5');
      await tap(tester, 'score_save');
      expect(server.changes.single.call, 'PATCH /grades/g1');
      expect(server.changes.single.body, {
        'components': [
          {'name': 'Assignments', 'weight': 20, 'score': 85},
          {'name': 'Midterm', 'weight': 35, 'score': 78},
          {'name': 'Final', 'weight': 45, 'score': 88.5},
        ],
      });
      await tap(tester, 'simulation_target');
      await tap(tester, 'option_A');
      expect(server.changes.last.body, {'target_letter': 'A'});
    });

    testWidgets('says when a letter is out of reach', (tester) async {
      server.bodies['/grades'] = gradesJson(
        grades: [
          gradeJson(
            'g1',
            'Statistics',
            components: const [('Midterm', 60, 50), ('Final', 40, null)],
            needed: const [('A', 'unreachable', 137.5), ('E', 'safe', 0)],
          ),
        ],
      );
      await pump(tester);
      await tap(tester, 'grades_simulate');
      expect(text(tester, 'needed_hint_A'), 'Not reachable any more');
      expect(find.byKey(const Key('needed_A')), findsNothing);
      await tap(tester, 'simulation_target');
      expect(find.byKey(const Key('option_A')), findsNothing);
    });

    testWidgets('refuses weights that are not 100', (tester) async {
      server.bodies['/grades'] = gradesJson(
        grades: [gradeJson('g1', 'Statistics')],
      );
      await pump(tester);
      await tap(tester, 'grades_simulate');
      await tap(tester, 'simulation_begin');
      expect(text(tester, 'components_total'), '100%');
      await type(tester, 'component_weight_2', '60');
      expect(text(tester, 'components_total'), '115%');
      await tap(tester, 'components_save');
      expect(
        find.text('The weights add up to 115%, not to 100%.'),
        findsOneWidget,
      );
      await tap(tester, 'component_remove_1');
      await type(tester, 'component_weight_1', '60');
      await tap(tester, 'components_add');
      await tap(tester, 'components_save');
      expect(find.text('Give every part a name.'), findsOneWidget);
      await type(tester, 'component_name_2', 'Quiz');
      await tap(tester, 'components_save');
      expect(find.text('Give every part a weight.'), findsOneWidget);
      expect(server.changes, isEmpty);
      await type(tester, 'component_weight_2', '20');
      await tap(tester, 'components_save');
      expect(server.changes.single.body, {
        'components': [
          {'name': 'Assignments', 'weight': 20, 'score': null},
          {'name': 'Final exam', 'weight': 60, 'score': null},
          {'name': 'Quiz', 'weight': 20, 'score': null},
        ],
      });
    });

    testWidgets('offers the final letter as grade', (tester) async {
      server.bodies['/grades'] = gradesJson(
        grades: [
          gradeJson(
            'g1',
            'Statistics',
            components: const [('Midterm', 50, 70), ('Final', 50, 90)],
            finalScore: 80,
            finalLetter: 'B+',
          ),
        ],
      );
      await pump(tester);
      await tap(tester, 'grades_simulate');
      expect(text(tester, 'simulation_question'), 'Your score is 80: B+');
      await tap(tester, 'simulation_store');
      expect(server.changes.single.body, {'letter': 'B+'});
    });

    testWidgets('changes the lowest scores', (tester) async {
      server.bodies['/grades'] = gradesJson(grades: [_statistics]);
      await pump(tester);
      await tap(tester, 'grades_simulate');
      await tap(tester, 'simulation_limits');
      await type(tester, 'limit_B+', '85');
      await tap(tester, 'limits_save');
      expect(
        find.text('B+ needs a score below the letter before it.'),
        findsOneWidget,
      );
      await type(tester, 'limit_B+', '77,5');
      await tap(tester, 'limits_save');
      expect(server.changes.single.body, {
        'limits': {'A': 85, 'B+': 77.5, 'B': 70, 'C+': 65, 'C': 55, 'D': 40},
      });
      await tap(tester, 'simulation_limits');
      await tap(tester, 'limits_reset');
      expect(server.changes.last.body, {'limits': null});
    });
  });

  testWidgets('says what failed and tries again', (tester) async {
    server.failures['/grades'] = 'Down for a moment';
    await pump(tester);
    expect(find.text('Down for a moment'), findsOneWidget);
    server.failures.clear();
    server.bodies['/grades'] = gradesJson();
    await tap(tester, 'grades_retry');
    expect(find.text('No grades yet'), findsOneWidget);
  });

  for (final language in AppLanguage.values) {
    testWidgets('fits a small phone with large text in ${language.name}', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      appLanguage.value = language;
      server.bodies['/grades'] = gradesJson(
        average: 3.49,
        credits: 95,
        termAverage: 3.67,
        grades: [_statistics],
        earlier: [(4, 3.6, 20)],
        target: targetJson('unreachable', needed: 4.31),
      );
      await pump(tester);
      Future<void> scroll() async {
        await tester.drag(find.byType(Scrollable).last, const Offset(0, -900));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await scroll();
      await tap(tester, 'grade_g1');
      await scroll();
      await tap(tester, 'grade_simulate');
      await scroll();
      await tap(tester, 'simulation_weights');
      await scroll();
    });
  }
}
