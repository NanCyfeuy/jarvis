import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/models/workout_models.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/core/utils/action_changes.dart';
import 'package:jarvis_mobile/core/utils/action_titles.dart';
import 'package:jarvis_mobile/features/workouts/session_detail_screen.dart';
import 'package:jarvis_mobile/features/workouts/session_draft.dart';
import 'package:jarvis_mobile/features/workouts/session_screen.dart';
import 'package:jarvis_mobile/features/workouts/session_summary_screen.dart';
import 'package:jarvis_mobile/features/workouts/workout_labels.dart';
import 'package:jarvis_mobile/features/workouts/workout_timer.dart';
import 'package:jarvis_mobile/features/workouts/workouts_controller.dart';
import 'package:timezone/data/latest.dart' as tz_data;

import 'support/fake_server.dart';

Map<String, dynamic> _set(int amount, [int? loadG]) => {
  'amount': amount,
  'load_g': loadG,
};

void main() {
  tz_data.initializeTimeZones();
  // A Saturday.
  var now = DateTime(2026, 12, 26, 9);
  late FakeServer server;
  late JarvisApiClient api;

  setUp(() {
    now = DateTime(2026, 12, 26, 9);
    server = FakeServer();
    api = server.client();
    timerSettings.value = const TimerSettings(layout: TrainingLayout.list);
  });
  tearDown(() {
    appLanguage.value = AppLanguage.en;
    timerSettings.value = const TimerSettings();
  });

  final squat = {
    ...exerciseJson('squat', 'Squat', muscles: ['legs']),
    'load': 'weight',
    'best': {'amount': 8, 'load_g': 40000, 'day': '2026-12-19'},
  };
  final dip = {
    ...exerciseJson('dip', 'Dip', muscles: ['chest']),
    'load': 'added',
  };
  final up = {
    ...exerciseJson('up', 'Push-up', muscles: ['chest']),
    'load': 'body',
    'best': {'amount': 12, 'load_g': null, 'day': '2026-12-19'},
  };
  final last = {
    ...sessionJson('old', 'legs', 'Legs', DateTime(2026, 12, 19), []),
    'entries': [
      {
        'exercise_id': 'squat',
        'name': 'Squat',
        'unit': 'reps',
        'per_side': false,
        'sets': 3,
        'amount': 8,
        'note': null,
        'set_results': [_set(10, 37500), _set(8, 40000), _set(8, 40000)],
      },
    ],
  };

  void serve({List<Map<String, dynamic>> sessions = const []}) {
    server.bodies['/workouts'] = {
      'timezone': 'Asia/Makassar',
      'items': [
        workoutJson('legs', 'Legs', exercises: {'squat': null, 'up': null}),
      ],
    };
    server.bodies['/exercises'] = {
      'items': [squat, up, dip],
    };
    server.bodies['/workout-sessions'] = {
      'items': [...sessions, last],
      'total': sessions.length + 1,
    };
  }

  WorkoutsController newController() {
    final controller = WorkoutsController(
      apiClient: api,
      notificationScheduler: InMemoryReminderNotificationScheduler(),
      clock: () => now,
    );
    addTearDown(controller.dispose);
    return controller;
  }

  Future<WorkoutsController> open(
    WidgetTester tester, {
    Size size = const Size(390, 2400),
    double scale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final controller = newController();
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        theme: JarvisTheme.dark(),
        home: SessionScreen(
          controller: controller,
          workout: controller.workoutById('legs')!,
          day: controller.today,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final target = find.byKey(Key(key));
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  /// Closes the page, so that no timer is left over.
  Future<void> close(
    WidgetTester tester,
    WorkoutsController controller,
  ) async {
    controller.runner.stop();
    await tester.pumpWidget(const SizedBox());
  }

  test('records of the three kinds, and ties', () {
    BestSet best(int amount, [int? loadG]) =>
        BestSet(amount: amount, loadG: loadG, day: DateTime(2026));
    const body = ExerciseLoad.body;
    const weight = ExerciseLoad.weight;
    const added = ExerciseLoad.added;
    expect(const SetResult(13).beats(best(12), body), isTrue);
    expect(const SetResult(12).beats(best(12), body), isFalse);
    expect(const SetResult(1, 42500).beats(best(8, 40000), weight), isTrue);
    expect(const SetResult(9, 40000).beats(best(8, 40000), weight), isTrue);
    expect(const SetResult(8, 40000).beats(best(8, 40000), weight), isFalse);
    expect(const SetResult(99).beats(best(8, 40000), weight), isFalse);
    expect(const SetResult(9).beats(best(8), added), isTrue);
    expect(const SetResult(1, 500).beats(best(8), added), isTrue);
    expect(const SetResult(20).beats(best(8, 5000), added), isFalse);
  });

  test('sets and changes are written with their load', () {
    expect(
      formatSets(
        const [SetResult(10, 40000), SetResult(8, 40000)],
        unit: ExerciseUnit.reps,
        perSide: false,
        load: ExerciseLoad.weight,
      ),
      '10, 8 · 40 kg',
    );
    // Nothing about kg for the own body.
    expect(
      formatSets(
        const [SetResult(10, 40000), SetResult(10)],
        unit: ExerciseUnit.reps,
        perSide: false,
      ),
      '2 × 10',
    );
    WorkoutEntry entry(List<Map<String, dynamic>> now, List<Object> before) =>
        WorkoutEntry.fromJson({
          'unit': 'reps',
          'set_results': now,
          'previous': {'unit': 'reps', 'set_results': before},
        });
    const weight = ExerciseLoad.weight;
    expect(
      formatChange(entry([_set(8, 40000)], [_set(10, 37500)]), weight),
      '+2.5 kg',
    );
    expect(
      formatChange(entry([_set(9)], [_set(8)]), ExerciseLoad.body),
      '+1 rep',
    );
    expect(formatChange(entry([_set(8)], [_set(8)]), weight), 'same');
    appLanguage.value = AppLanguage.id;
    expect(
      formatChange(entry([_set(8, 37500)], [_set(8, 40000)]), weight),
      '−2,5 kg',
    );
  });

  test('a swap keeps the marks, and an old draft still loads', () {
    DraftRow row(String id) => DraftRow(
      exerciseId: id,
      name: id,
      unit: ExerciseUnit.reps,
      perSide: false,
      sets: 3,
      amount: 10,
    );
    SessionDraft base() => SessionDraft(
      workoutId: 'legs',
      origin: DateTime(2026, 12, 26),
      rows: [row('a'), row('b')],
    );
    final draft = base();
    draft.rows.first.doneSets.add(1);
    draft.rows.first.setValue(1, const SetResult(7, 5000), andAfter: false);
    draft.swap(draft.rows.first, row('c'));
    draft.swap(draft.rows.last, row('d'));
    final back = SessionDraft.restore(draft.toJson(), base());
    expect(back.rows.map((row) => row.key), ['a', 'c', 'd']);
    expect(back.rows.map((row) => row.sets), [1, 2, 3]);
    expect(back.rows.first.resultOf(0), const SetResult(7, 5000));
    final entries = back.toRequest((_) => true)['entries'] as List;
    expect((entries.single as Map)['set_results'], [_set(7, 5000)]);

    final old = SessionDraft.restore({
      'workout_id': 'legs',
      'origin': '2026-12-26',
      'day': '2026-12-26',
      'rows': [
        {'exercise_id': 'a', 'sets': 2, 'amount': 9, 'done': true},
      ],
    }, base());
    expect(old.rows.first.resultOf(1), const SetResult(9));
    expect(old.startedAt, isNull);
  });

  testWidgets('sets take the last load, are changed and saved, and the '
      'summary tells the training', (tester) async {
    serve();
    final controller = await open(tester);
    expect(find.text('10 × 37.5 kg'), findsOneWidget);
    expect(find.text('8 × 40 kg'), findsNWidgets(2));
    // The own body shows no kg.
    expect(
      find.descendant(
        of: find.byKey(const Key('session_row_up')),
        matching: find.textContaining('kg'),
      ),
      findsNothing,
    );

    await tap(tester, 'set_squat_0');
    expect(find.bySemanticsLabel(RegExp('record')), findsNothing);
    await tap(tester, 'num_squat_1');
    await tester.tap(find.byKey(const Key('kg_plus')));
    await tester.pumpAndSettle();
    await tap(tester, 'set_done');
    expect(find.text('8 × 42.5 kg'), findsNWidgets(2));
    await tap(tester, 'num_squat_2');
    await tester.longPress(find.byKey(const Key('kg_minus')));
    await tester.pumpAndSettle();
    await tap(tester, 'set_done');
    expect(find.text('8 × 42 kg'), findsOneWidget);
    now = now.add(const Duration(minutes: 45));
    await tap(tester, 'set_squat_1');
    expect(find.bySemanticsLabel(RegExp('record')), findsOneWidget);

    server.bodies['PUT /workout-sessions'] = {
      ...last,
      'id': 'new',
      'day': '2026-12-26',
      'duration_seconds': 2700,
      'entries': [
        {
          ...(last['entries']! as List).single as Map,
          'set_results': [_set(10, 37500), _set(8, 42500)],
          'sets': 2,
          'record_set': 1,
          'previous': {
            'day': '2026-12-19',
            'unit': 'reps',
            'set_results': [_set(8, 40000)],
          },
        },
      ],
    };
    await tap(tester, 'session_save');
    final body = server.changes.single.body! as Map;
    expect(body['duration_seconds'], 2700);
    expect(((body['entries'] as List).single as Map)['set_results'], [
      _set(10, 37500),
      _set(8, 42500),
    ]);
    expect(find.byType(SessionSummaryScreen), findsOneWidget);
    expect(find.text('45 min'), findsOneWidget);
    expect(find.text('+2.5 kg'), findsOneWidget);
    expect(find.text('Record 8 × 42.5 kg'), findsOneWidget);
    await close(tester, controller);
  });

  testWidgets('an exercise is swapped for today', (tester) async {
    serve();
    final controller = await open(tester);
    await tap(tester, 'session_menu_up');
    await tester.tap(find.byKey(const Key('session_swap')));
    await tester.pumpAndSettle();
    // Those of the workout are not offered.
    expect(find.byKey(const Key('picker_squat')), findsNothing);
    await tap(tester, 'picker_dip');
    expect(find.byKey(const Key('session_row_dip')), findsOneWidget);
    expect(find.byKey(const Key('session_row_up')), findsNothing);
    expect(server.changes, isEmpty);
    await close(tester, controller);
  });

  testWidgets('the history leads to the summary', (tester) async {
    serve();
    final controller = newController();
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: SessionDetailScreen(controller: controller, sessionId: 'old'),
      ),
    );
    expect(find.textContaining('10 × 37.5 kg'), findsOneWidget);
    await tap(tester, 'session_summary');
    expect(find.byType(SessionSummaryScreen), findsOneWidget);
    expect(find.byKey(const Key('summary_duration')), findsNothing);
    await tap(tester, 'summary_done');
    expect(find.byType(SessionDetailScreen), findsOneWidget);
  });

  test('the card of the assistant tells the change of the load', () {
    const payload = {
      'exercise_name': 'Squat',
      'load': 'weight',
      'before': {'load': 'body'},
    };
    expect(changedFields(payload), ['Load: Body weight → Weight']);
    expect(
      featureActionDetail('set_exercise_load', payload),
      'Load: Body weight → Weight',
    );
  });

  for (final layout in TrainingLayout.values) {
    testWidgets('$layout fits 320x640 with text scale 2.0', (tester) async {
      timerSettings.value = TimerSettings(layout: layout);
      appLanguage.value = AppLanguage.id;
      serve();
      final controller = await open(
        tester,
        size: const Size(320, 640),
        scale: 2,
      );
      if (layout == TrainingLayout.classic) {
        expect(find.byKey(const Key('session_kg_squat')), findsOneWidget);
        expect(find.byKey(const Key('session_kg_up')), findsNothing);
        expect(find.byKey(const Key('session_menu_squat')), findsNothing);
      } else {
        await tap(
          tester,
          layout == TrainingLayout.full ? 'session_value' : 'num_squat_0',
        );
        expect(find.byKey(const Key('set_sheet')), findsOneWidget);
        await tap(tester, 'set_done');
      }
      expect(tester.takeException(), isNull);
      await close(tester, controller);
    });
  }
}
