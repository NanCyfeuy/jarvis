import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/models/semester.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/grades/grade_labels.dart';
import 'package:jarvis_mobile/features/grades/grades_controller.dart';
import 'package:jarvis_mobile/features/grades/grade_sheets.dart';
import 'package:jarvis_mobile/features/grades/grades_screen.dart';
import 'package:jarvis_mobile/shared/widgets/app_ui.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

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
  target: 'A-',
  known: 80.55,
  components: const [
    ('Assignments', 20, 85),
    ('Midterm', 35, 78),
    ('Final', 45, null),
  ],
  needed: const [
    ('A', 'possible', 90.5),
    ('A-', 'possible', 79.4),
    ('B+', 'possible', 68.3),
    ('B', 'safe', 0),
    ('B-', 'safe', 0),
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
      '3 credits · Target A-',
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
        text(tester, 'needed_hint_A-'),
        'Target · Like your scores so far',
      );
      expect(text(tester, 'needed_hint_B'), 'Safe already');
      expect(find.byKey(const Key('needed_hint_B-')), findsNothing);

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
  });

  group('the scale', () {
    /// The lines of the page: letter, points and lowest score.
    List<(String, String, String)> lines(WidgetTester tester) {
      String of(String part, String letter) => tester
          .widget<TextField>(
            find.descendant(
              of: find.byKey(Key('scale_${part}_$letter'), skipOffstage: false),
              matching: find.byType(TextField, skipOffstage: false),
            ),
          )
          .controller!
          .text;
      return [
        for (final widget in tester.widgetList<ScoreField>(
          find.byType(ScoreField, skipOffstage: false),
        ))
          if ((widget.key! as ValueKey<String>).value.split('_') case [
            'scale',
            'points',
            final letter,
          ])
            (letter, of('points', letter), of('score', letter)),
      ];
    }

    Future<void> open(WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await pump(tester);
      await tap(tester, 'grades_scale');
    }

    testWidgets('has the usual letters and is changed', (tester) async {
      server.bodies['/grades'] = gradesJson(grades: [_statistics]);
      await open(tester);
      expect(lines(tester), [
        ('A', '4.00', '85'),
        ('A-', '3.75', '80'),
        ('B+', '3.50', '75'),
        ('B', '3.00', '70'),
        ('B-', '2.75', '65'),
        ('C', '2.00', '50'),
        ('D', '1.00', '40'),
        ('E', '0.00', '0'),
      ]);
      for (final (key, wrong, right, words) in [
        ('points_A', '4,1', '4', 'A needs points from 0 to 4.'),
        ('score_A', '101', '85', 'A needs a lowest score from 0 to 100.'),
        ('points_B', '3.5', '3', 'B needs fewer points than B+.'),
        ('score_B', '75', '70', 'B needs a lower score than B+.'),
        ('score_E', '1', '0', 'The last letter must start at score 0'),
      ]) {
        await type(tester, 'scale_$key', wrong);
        await tap(tester, 'scale_save');
        expect(find.textContaining(words), findsOneWidget, reason: words);
        await type(tester, 'scale_$key', right);
      }
      expect(server.changes, isEmpty);

      await tap(tester, 'scale_remove_A-');
      await tap(tester, 'scale_remove_B-');
      await tap(tester, 'scale_add');
      await tap(tester, 'letter_add');
      expect(find.text('Enter the letter.'), findsOneWidget);
      await type(tester, 'letter_name', 'b+');
      await tap(tester, 'letter_add');
      expect(find.text('B+ is in the scale already.'), findsOneWidget);
      await type(tester, 'letter_name', 'c\u2013');
      await type(tester, 'letter_points', '1,5');
      await type(tester, 'letter_score', '45');
      await tap(tester, 'letter_add');
      // It stands where its points belong.
      expect(lines(tester).map((line) => line.$1), [
        'A',
        'B+',
        'B',
        'C',
        'C-',
        'D',
        'E',
      ]);
      await tap(tester, 'scale_save');
      expect(server.changes.single.call, 'PUT /grades/scale');
      expect(server.changes.single.body, {
        'scale': scaleJson(const [
          ('A', 4, 85),
          ('B+', 3.5, 75),
          ('B', 3, 70),
          ('C', 2, 50),
          ('C-', 1.5, 45),
          ('D', 1, 40),
          ('E', 0, 0),
        ]),
      });
    });

    testWidgets('keeps a letter that a course has', (tester) async {
      server.bodies['/grades'] = gradesJson(
        scale: otherScale,
        grades: [gradeJson('g1', 'Databases', letter: 'AB')],
      );
      await open(tester);
      await tap(tester, 'scale_remove_AB');
      expect(
        find.text('Databases has the grade AB. Change that first.'),
        findsOneWidget,
      );
      expect(lines(tester), hasLength(7));

      server.failures['/grades/scale'] = 'Not now';
      await tap(tester, 'scale_reset');
      await tap(tester, 'confirm_delete_button');
      expect(find.text('Not now'), findsOneWidget);
      server.failures.clear();
      await tap(tester, 'scale_reset');
      await tap(tester, 'confirm_delete_button');
      expect(server.changes.last.body, {'scale': null});
      expect(find.byKey(const Key('scale_save')), findsNothing);
    });

    testWidgets('decides on the letters and the best average', (tester) async {
      server.bodies['/grades'] = gradesJson(
        average: 3.5,
        credits: 3,
        scale: [('A', 3.8, 80), ...otherScale.skip(1)],
        grades: [gradeJson('g1', 'Databases', letter: 'AB')],
        target: targetJson('unreachable', needed: 3.9),
      );
      await pump(tester);
      expect(find.textContaining('the highest is 3.80'), findsOneWidget);
      await tap(tester, 'grade_g1');
      expect(
        [
          for (final pill in tester.widgetList<ChoicePill>(
            find.byType(ChoicePill),
          ))
            pill.label,
        ],
        ['Not yet', 'A', 'AB', 'B', 'C+', 'C', 'D', 'E'],
      );
      await tap(tester, 'grade_letter_C+');
      await tap(tester, 'grade_save');
      expect(server.changes.single.body, containsPair('letter', 'C+'));
    });

    test('gives a letter its colour by what it is worth', () {
      final hues = {
        for (final (letter, points, _) in [...usualScale, ...otherScale])
          letter: pointsHue(points),
      };
      expect(hues, {
        'A': JarvisHue.green,
        'A-': JarvisHue.green,
        'AB': JarvisHue.blue,
        'B+': JarvisHue.blue,
        'B': JarvisHue.blue,
        'B-': JarvisHue.blue,
        'C+': JarvisHue.orange,
        'C': JarvisHue.orange,
        'D': JarvisHue.red,
        'E': JarvisHue.red,
      });
    });
  });

  testWidgets('says how a repeated course counts, only if there is one', (
    tester,
  ) async {
    for (final isRepeated in [false, true]) {
      server.bodies['/grades'] = gradesJson(
        average: 3.5,
        credits: 3,
        isRepeated: isRepeated,
        grades: [gradeJson('g1', 'Databases', letter: 'A')],
      );
      await tester.pumpWidget(const SizedBox());
      await pump(tester);
      expect(
        find.text('A repeated course counts once, with its best grade.'),
        isRepeated ? findsOneWidget : findsNothing,
      );
    }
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
        isRepeated: true,
      );
      await pump(tester);

      /// To the end, which a long list only builds on the way.
      Future<void> scroll() async {
        final page = find.byWidgetPredicate(
          (widget) => widget is ScrollView || widget is SingleChildScrollView,
        );
        for (var i = 0; i < 4; i++) {
          await tester.drag(page.last, const Offset(0, -900));
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
      }

      await scroll();
      await tap(tester, 'grade_g1');
      await scroll();
      await tap(tester, 'grade_simulate');
      await scroll();
      await tap(tester, 'simulation_scale');
      await scroll();
      await tap(tester, 'scale_add');
      expect(tester.takeException(), isNull);
      Navigator.of(tester.element(find.byKey(const Key('letter_add')))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(LucideIcons.arrowLeft));
      await tester.pumpAndSettle();
      await tap(tester, 'simulation_weights');
      await scroll();
    });
  }
}
