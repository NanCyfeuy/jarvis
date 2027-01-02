import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/models/workout_models.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/notifications/routine_alerts.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/habits/habits_controller.dart';
import 'package:jarvis_mobile/features/habits/habits_screen.dart';
import 'package:jarvis_mobile/features/workouts/example_plan.dart';
import 'package:jarvis_mobile/features/workouts/exercise_detail_screen.dart';
import 'package:jarvis_mobile/features/workouts/workout_labels.dart';
import 'package:jarvis_mobile/features/workouts/workout_timer.dart';
import 'package:jarvis_mobile/features/workouts/workouts_controller.dart';
import 'package:timezone/data/latest.dart' as tz_data;

import 'support/fake_server.dart';

void main() {
  tz_data.initializeTimeZones();
  // A Saturday.
  final now = DateTime(2026, 12, 26, 9);
  DateTime december(int day) => DateTime(2026, 12, day);
  late FakeServer server;
  late JarvisApiClient api;
  late InMemoryReminderNotificationScheduler alarms;

  setUp(() {
    server = FakeServer();
    api = server.client();
    alarms = InMemoryReminderNotificationScheduler();
    // The page of a training as it always was.
    timerSettings.value = const TimerSettings(layout: TrainingLayout.classic);
  });
  tearDown(() {
    appLanguage.value = AppLanguage.en;
    timerSettings.value = const TimerSettings();
  });

  void serve({
    List<Map<String, dynamic>> workouts = const [],
    List<Map<String, dynamic>> exercises = const [],
    List<Map<String, dynamic>> sessions = const [],
    int? total,
  }) {
    server.bodies['/workouts'] = {
      'timezone': 'Asia/Makassar',
      'items': workouts,
    };
    server.bodies['/exercises'] = {'items': exercises};
    server.bodies['/workout-sessions'] = {
      'items': sessions,
      'total': total ?? sessions.length,
    };
  }

  /// A push day today, a pull day on Monday, and last Saturday's training.
  void serveUsual({List<Map<String, dynamic>> sessions = const []}) => serve(
    workouts: [
      workoutJson(
        'push',
        'Push',
        weekdays: [6],
        exercises: {'up': null, 'plank': (2, 40, null)},
      ),
      workoutJson('pull', 'Pull', weekdays: [1], exercises: {'row': null}),
    ],
    exercises: [
      exerciseJson('plank', 'Plank', unit: 'seconds', target: (3, 45, 60)),
      exerciseJson('up', 'Push-up', note: 'Keep the body straight.'),
      exerciseJson('row', 'Row', muscles: ['back']),
    ],
    sessions: [
      ...sessions,
      sessionJson('old', 'push', 'Push', december(19), [
        ('up', 'Push-up', 4, 11),
      ]),
    ],
  );

  WorkoutsController newController() {
    final controller = WorkoutsController(
      apiClient: api,
      notificationScheduler: alarms,
      clock: () => now,
    );
    addTearDown(controller.dispose);
    return controller;
  }

  Future<WorkoutsController> open(
    WidgetTester tester, {
    Size size = const Size(390, 1600),
    double scale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final controller = newController();
    final habits = HabitsController(
      apiClient: api,
      notificationScheduler: alarms,
      clock: () => now,
    )..setTab(HabitsTab.workouts);
    addTearDown(habits.dispose);
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        // A new app each time, as after a restart.
        key: UniqueKey(),
        theme: JarvisTheme.dark(),
        home: HabitsScreen(controller: habits, workoutsController: controller),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final target = find.byKey(Key(key));
    if (target.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        target,
        200,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Finder within(String key, Finder finder) =>
      find.descendant(of: find.byKey(Key(key)), matching: finder);

  /// Touches the `+` or the `-` of a stepper.
  Future<void> step(WidgetTester tester, String key, {bool up = true}) async {
    final buttons = within(key, find.byType(IconButton));
    await tester.tap(up ? buttons.last : buttons.first);
    await tester.pumpAndSettle();
  }

  String numberIn(WidgetTester tester, String key) => tester
      .widget<TextField>(within(key, find.byType(TextField)))
      .controller!
      .text;

  Future<void> goBack(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
  }

  group('reminders', () {
    // 09:00 on Saturday in Makassar.
    final moment = DateTime.utc(2026, 12, 26, 1);
    List<RepeatingAlert> plan(
      Map<String, dynamic> workout, [
      Set<DateTime> trained = const {},
    ]) => planWorkoutAlerts(
      [Workout.fromJson(workout)],
      trained,
      'Asia/Makassar',
      moment,
    );

    test('ring on each planned day', () {
      final alerts = plan(
        workoutJson('w', 'Push', weekdays: [1, 6], remind: '17:00'),
      );
      expect(alerts.map((alert) => alert.weekday), [1, 6]);
      expect(alerts.map((alert) => alert.firstTime.day), [28, 26]);
      expect(alerts.first.payload, 'workout:w');
    });

    test('stay quiet on a trained day, without a day and without a time', () {
      final alerts = plan(
        workoutJson('w', 'Push', weekdays: [6], remind: '17:00'),
        {december(26)},
      );
      expect(alerts.single.firstTime.day, 2);
      expect(plan(workoutJson('w', 'Push', remind: '17:00')), isEmpty);
      expect(plan(workoutJson('w', 'Push', weekdays: [6])), isEmpty);
    });

    test('are set when the workouts are loaded', () async {
      serve(
        workouts: [
          workoutJson('w', 'Push', weekdays: [6], remind: '17:00'),
        ],
      );
      await newController().load();
      expect(alarms.workoutAlerts.single.name, 'Push');
    });
  });

  test('targets and results are written with their unit', () {
    String target(int? max, ExerciseUnit unit, bool perSide) => formatTarget(
      WorkoutTarget(sets: 3, min: 8, max: max),
      unit: unit,
      perSide: perSide,
    );
    expect(target(12, ExerciseUnit.reps, false), '3 × 8–12');
    expect(target(null, ExerciseUnit.seconds, true), '3 × 8 sec per side');
    appLanguage.value = AppLanguage.id;
    expect(target(12, ExerciseUnit.seconds, true), '3 × 8–12 detik per sisi');
  });

  test('the best result has the largest amount in the present unit', () {
    ExerciseResult result(int day, int sets, int amount, [String? unit]) =>
        ExerciseResult.fromJson({
          'day': isoDay(december(day)),
          'unit': unit ?? 'reps',
          'sets': sets,
          'amount': amount,
        });
    final results = [
      result(9, 3, 12),
      result(8, 3, 12),
      result(7, 4, 10),
      result(6, 1, 90, 'seconds'),
    ];
    expect(bestResult(results, ExerciseUnit.reps)?.day, december(8));
    expect(bestResult(results, ExerciseUnit.seconds)?.amount, 90);
    expect(bestResult(const [], ExerciseUnit.reps), isNull);
  });

  test('the example plan is complete in both languages', () {
    for (final language in AppLanguage.values) {
      appLanguage.value = language;
      final plan = examplePlanRequest();
      final exercises = plan['exercises'] as List;
      final workouts = plan['workouts'] as List;
      expect(workouts, hasLength(5));
      final used = {
        for (final workout in workouts.cast<Map>())
          for (final item in (workout['exercises'] as List).cast<Map>())
            item['exercise'] as int,
      };
      expect(used, {for (var i = 0; i < exercises.length; i++) i});
      expect(
        exercises.map((exercise) => (exercise as Map)['name']).toSet(),
        hasLength(exercises.length),
      );
    }
  });

  testWidgets('a training starts with the last numbers and stores the marked '
      'exercises', (tester) async {
    serveUsual();
    final controller = await open(tester);
    expect(find.text('0 of 2 done'), findsOneWidget, reason: 'this week');
    await tap(tester, 'workout_start_push');

    expect(numberIn(tester, 'session_sets_up'), '4');
    expect(numberIn(tester, 'session_amount_up'), '11');
    expect(find.text('Target 3 × 8–12'), findsOneWidget);
    expect(find.text('Last 4 × 11, Sat 19 Dec'), findsOneWidget);
    // Without an earlier result the target of this workout counts.
    expect(numberIn(tester, 'session_sets_plank'), '2');
    expect(numberIn(tester, 'session_amount_plank'), '40');

    await tap(tester, 'session_save');
    expect(find.text('Mark at least one exercise as done.'), findsOneWidget);
    expect(server.changes, isEmpty);

    await step(tester, 'session_amount_up');
    expect(find.text('1 of 2 done'), findsOneWidget);
    serveUsual(
      sessions: [
        sessionJson('new', 'push', 'Push', now, [('up', 'Push-up', 4, 12)]),
      ],
    );
    server.bodies['PUT /workout-sessions'] = {'id': 'new'};
    await tap(tester, 'session_save');

    expect(server.changes.single.body, {
      'workout_id': 'push',
      'day': '2026-12-26',
      'duration_seconds': 0,
      'note': null,
      'warm_up_done': false,
      'cool_down_done': false,
      'entries': [
        {
          'exercise_id': 'up',
          'name': 'Push-up',
          'unit': 'reps',
          'per_side': false,
          'sets': 4,
          'amount': 12,
          'note': null,
          'set_results': List.filled(4, {'amount': 12, 'load_g': null}),
        },
      ],
    });
    expect(find.text('Push is done'), findsOneWidget);
    expect(find.text('1 exercise, 4 sets'), findsWidgets);
    expect(controller.unfinished, isEmpty);
    expect(await api.storage.readWorkoutDrafts(), isNull);
  });

  testWidgets('numbers can be typed, and steps of seconds are five', (
    tester,
  ) async {
    serveUsual();
    await open(tester);
    await tap(tester, 'workout_start_push');
    final field = within('session_amount_up', find.byType(TextField));
    await tester.enterText(field, '');
    expect(numberIn(tester, 'session_amount_up'), '');
    await tester.enterText(field, '15');
    await step(tester, 'session_amount_plank');
    expect(numberIn(tester, 'session_amount_plank'), '45');
    await step(tester, 'session_amount_plank', up: false);
    expect(numberIn(tester, 'session_amount_plank'), '40');
    expect(numberIn(tester, 'session_amount_up'), '15');

    await tap(tester, 'session_fold_up');
    expect(find.text('Keep the body straight.'), findsOneWidget);
    await tester.enterText(
      within('session_fold_up', find.byType(TextField)),
      'Easy',
    );
    await tester.pumpAndSettle();
    await tap(tester, 'session_save');
    final body = server.changes.single.body! as Map;
    final entries = (body['entries'] as List).cast<Map>();
    expect(entries.map((entry) => entry['amount']), [15, 40]);
    expect(entries.first['note'], 'Easy');
  });

  testWidgets('entries survive a closed app and leaving, until discarded', (
    tester,
  ) async {
    serveUsual();
    await open(tester);
    await tap(tester, 'workout_start_push');
    await step(tester, 'session_sets_up');

    // The app starts again without a chance to save.
    await open(tester);
    expect(find.text('Continue training'), findsOneWidget);
    await tap(tester, 'workout_start_push');
    expect(find.text('Your entries are still here'), findsOneWidget);
    expect(numberIn(tester, 'session_sets_up'), '5');
    expect(find.text('1 of 2 done'), findsOneWidget);

    await goBack(tester);
    expect(find.text('Continue training'), findsOneWidget);
    await tap(tester, 'workout_start_push');
    expect(numberIn(tester, 'session_sets_up'), '5');
    await tap(tester, 'session_discard');
    await tap(tester, 'workout_loss_cancel');
    expect(numberIn(tester, 'session_sets_up'), '5');
    await tap(tester, 'session_start_over');
    expect(numberIn(tester, 'session_sets_up'), '4');

    await tap(tester, 'session_mark_all');
    expect(find.text('2 of 2 done'), findsOneWidget);
    await tap(tester, 'session_discard');
    await tap(tester, 'workout_loss_confirm');
    expect(find.text('Start training'), findsOneWidget);
    expect(await api.storage.readWorkoutDrafts(), isNull);

    // Nothing was entered, so nothing can be lost.
    await tap(tester, 'workout_start_push');
    await goBack(tester);
    expect(find.text('Start training'), findsOneWidget);
    expect(server.changes, isEmpty);
  });

  testWidgets('unsaved trainings of other days are named', (tester) async {
    serveUsual();
    await open(tester);
    for (final key in ['workout_pull', 'session_old']) {
      await tap(tester, key);
      if (key == 'session_old') {
        await tap(tester, 'session_edit');
      }
      await tap(tester, 'session_mark_all');
      await open(tester);
    }
    expect(find.text('Pull is not saved'), findsOneWidget);
    expect(find.text('Push is not saved'), findsOneWidget);
    await tester.tap(find.text('Continue').last);
    await tester.pumpAndSettle();
    expect(find.text('Sat 19 Dec'), findsOneWidget);
    expect(find.text('2 of 2 done'), findsOneWidget);
  });

  testWidgets('a refused training stays on the page', (tester) async {
    serveUsual();
    server.failures['PUT /workout-sessions'] = 'Server is away';
    await open(tester);
    await tap(tester, 'workout_start_push');
    await tap(tester, 'session_done_up');
    await tap(tester, 'session_save');
    expect(find.text('Server is away'), findsOneWidget);
    expect(find.text('1 of 2 done'), findsOneWidget);
    expect(await api.storage.readWorkoutDrafts(), isNotNull);
  });

  testWidgets('a training can be stored for an earlier day', (tester) async {
    serveUsual();
    await open(tester);
    await tap(tester, 'workout_start_push');
    await step(tester, 'session_sets_up');
    await tap(tester, 'session_day');
    await tester.tap(find.text('19'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(numberIn(tester, 'session_sets_up'), '5', reason: 'kept');

    await tap(tester, 'session_save');
    expect(find.text('Replace the training?'), findsOneWidget);
    await tap(tester, 'workout_loss_confirm');
    final body = server.changes.single.body! as Map;
    expect(body['day'], '2026-12-19');
    expect(body['moved_from'], '2026-12-26');
  });

  testWidgets('a rest day names the next workout, and others can be started', (
    tester,
  ) async {
    serve(
      workouts: [
        workoutJson('pull', 'Pull', weekdays: [1, 2], exercises: {'row': null}),
        workoutJson('free', 'Travel'),
      ],
      exercises: [exerciseJson('row', 'Row')],
      sessions: [
        sessionJson('s', 'pull', 'Pull', december(22), [
          ('row', 'Row', 3, 8),
        ]),
      ],
    );
    await open(tester);
    expect(find.text('Rest day'), findsOneWidget);
    expect(find.text('Next is Pull on Monday'), findsOneWidget);
    expect(find.text('1 of 2 done'), findsOneWidget);

    await tap(tester, 'workout_day_1');
    expect(find.text('Mon 21 Dec'), findsOneWidget, reason: 'a missed day');
    await goBack(tester);
    await tap(tester, 'workout_day_2');
    expect(find.text('Tuesday, 22 December'), findsOneWidget);
    await goBack(tester);
    await tap(tester, 'workout_day_7');
    expect(find.text('Rest day'), findsOneWidget, reason: 'nothing to open');

    await tap(tester, 'workout_free');
    expect(find.text('No exercises yet'), findsOneWidget);
    expect(find.byKey(const Key('session_save')), findsNothing);
  });

  testWidgets('a stored training is shown, changed and deleted', (
    tester,
  ) async {
    serveUsual(
      sessions: [
        sessionJson('new', 'push', 'Push', now, [
          ('up', 'Push-up', 3, 9),
          (null, 'Gone', 2, 7),
        ]),
        sessionJson('gone', null, 'Old plan', december(24), [
          ('row', 'Row', 3, 8),
        ]),
      ],
    );
    await open(tester);
    await tap(tester, 'workout_done_new');
    expect(find.text('3 × 9'), findsOneWidget);
    await tap(tester, 'session_edit');
    expect(find.text('2 of 3 done'), findsOneWidget);
    expect(find.text('Last 4 × 11, Sat 19 Dec'), findsOneWidget);
    await step(tester, 'session_sets_Gone');
    await tap(tester, 'session_save');
    final body = server.changes.single.body! as Map;
    final gone = (body['entries'] as List).cast<Map>().last;
    expect((gone['exercise_id'], gone['name'], gone['sets']), (null, 'Gone', 3));
    expect(body.containsKey('moved_from'), isFalse);
    server.changes.clear();

    await goBack(tester);
    await tap(tester, 'session_gone');
    expect(find.byKey(const Key('session_edit')), findsNothing);
    await tap(tester, 'session_delete');
    serveUsual();
    await tap(tester, 'workout_loss_confirm');
    expect(server.changes.single.call, 'DELETE /workout-sessions/gone');
    expect(find.text('Old plan'), findsNothing);
    expect(find.text('Start training'), findsOneWidget);
  });

  testWidgets('older trainings are loaded when asked for', (tester) async {
    serve(
      workouts: [workoutJson('push', 'Push')],
      sessions: [
        for (var day = 20; day > 10; day--)
          sessionJson('s$day', 'push', 'Push', december(day), [
            (null, 'Push-up', 3, 8),
          ]),
      ],
      total: 11,
    );
    await open(tester);
    expect(find.byKey(const Key('session_s15')), findsNothing);
    await tap(tester, 'workouts_history');
    expect(find.text('December 2026'), findsOneWidget);
    expect(find.byKey(const Key('session_s11')), findsOneWidget);
    (server.bodies['/workout-sessions']! as Map)['total'] = 10;
    await tap(tester, 'sessions_older');
    expect(find.byKey(const Key('sessions_older')), findsNothing);
  });

  testWidgets('the example plan is shown before it is added', (tester) async {
    serve();
    await open(tester);
    expect(find.text('No workouts yet'), findsOneWidget);
    await tap(tester, 'workouts_example');
    expect(find.text('Monday: Push'), findsOneWidget);
    server.failures['POST /workouts/plan'] = 'Server is away';
    await tap(tester, 'example_add');
    await tester.scrollUntilVisible(find.text('Server is away'), 200);
    server.failures.clear();
    server.changes.clear();
    serveUsual();
    await tap(tester, 'example_add');
    expect(server.changes.single.call, 'POST /workouts/plan');
    expect(find.text('Start training'), findsOneWidget);
  });

  testWidgets('a workout is made with days, exercises and its own target', (
    tester,
  ) async {
    serveUsual();
    await open(tester);
    await tap(tester, 'workouts_manage');
    expect(find.textContaining('not sent to the AI'), findsOneWidget);
    await tap(tester, 'manage_add_workout');
    await tap(tester, 'workout_save');
    expect(find.text('Give the workout a name.'), findsOneWidget);
    await tester.enterText(
      within('workout_name', find.byType(TextField)),
      ' Core ',
    );
    await tap(tester, 'workout_weekday_4');
    await tap(tester, 'workout_add_exercises');
    await tap(tester, 'picker_up');
    await tap(tester, 'picker_plank');
    expect(find.text('Use 2 exercises'), findsOneWidget);
    await tap(tester, 'picker_done');
    await tap(tester, 'workout_exercise_plank');
    await step(tester, 'target_min', up: false);
    await tap(tester, 'target_use');
    expect(
      find.text('3 × 40–60 sec · only in this workout'),
      findsOneWidget,
    );
    server.bodies['POST /workouts'] = {'id': 'core'};
    await tap(tester, 'workout_save');
    expect(server.changes.single.body, {
      'name': 'Core',
      'weekdays': [4],
      'remind_time': null,
      'exercises': [
        {'exercise_id': 'up', 'target': null},
        {
          'exercise_id': 'plank',
          'target': {'sets': 3, 'min': 40, 'max': 60},
        },
      ],
      'warm_up': <Object>[],
      'cool_down': <Object>[],
    });
  });

  testWidgets('workouts are dragged into another order', (tester) async {
    serveUsual();
    await open(tester);
    await tap(tester, 'workouts_manage');
    final handle = within(
      'manage_workout_push',
      find.byType(ReorderableDragStartListener),
    );
    await tester.timedDrag(
      handle,
      const Offset(0, 70),
      const Duration(milliseconds: 500),
    );
    await tester.pumpAndSettle();
    expect(server.changes.single.call, 'PUT /workouts/order');
    expect(server.changes.single.body, {
      'ids': ['pull', 'push'],
    });
  });

  testWidgets('an exercise is made with its unit, target and muscles', (
    tester,
  ) async {
    serveUsual();
    server.bodies['POST /exercises'] = exerciseJson('new', 'Wall sit');
    await open(tester);
    await tap(tester, 'workouts_manage');
    await tap(tester, 'manage_add_exercise');
    await tester.enterText(
      within('exercise_name', find.byType(TextField)),
      'Wall sit',
    );
    await tap(tester, 'exercise_unit_seconds');
    expect(numberIn(tester, 'target_max'), '60');
    // The end of the range moves along with its start.
    await tester.enterText(
      within('target_min', find.byType(TextField)),
      '90',
    );
    await tester.pumpAndSettle();
    expect(numberIn(tester, 'target_max'), '90');
    await tap(tester, 'exercise_muscle_legs');
    await tap(tester, 'exercise_per_side');
    await tap(tester, 'exercise_save');
    expect(server.changes.single.body, {
      'name': 'Wall sit',
      'muscles': ['legs'],
      'unit': 'seconds',
      'per_side': true,
      'target': {'sets': 3, 'min': 90, 'max': null},
      'note': null,
      'rest_seconds': null,
      'load': 'body',
    });
  });

  testWidgets('typing the end of a range keeps its start', (tester) async {
    serveUsual();
    server.bodies['POST /exercises'] = exerciseJson('new', 'Row');
    await open(tester);
    await tap(tester, 'workouts_manage');
    await tap(tester, 'manage_add_exercise');
    await tester.enterText(
      within('exercise_name', find.byType(TextField)),
      'Row',
    );
    for (final typed in ['1', '15']) {
      await tester.enterText(
        within('target_max', find.byType(TextField)),
        typed,
      );
      await tester.pumpAndSettle();
    }
    expect(numberIn(tester, 'target_min'), '8');
    // The number of sets changes nothing else.
    await step(tester, 'target_sets');
    await tap(tester, 'exercise_save');
    final body = server.changes.single.body as Map<String, dynamic>;
    expect(body['target'], {'sets': 4, 'min': 8, 'max': 15});
  });

  testWidgets('an exercise shows its progress and can be deleted', (
    tester,
  ) async {
    serveUsual();
    server.bodies['/exercises/up/results'] = {
      'items': [
        for (var day = 19; day > 7; day--)
          {
            'day': isoDay(december(day)),
            'workout_name': 'Push',
            'unit': 'reps',
            'per_side': false,
            'sets': 3,
            'amount': day == 15 ? 14 : 8,
            'note': day == 19 ? 'Tired' : null,
          },
      ],
    };
    await open(tester);
    await tap(tester, 'workouts_manage');
    await tap(tester, 'manage_exercise_up');
    expect(find.text('Best'), findsOneWidget);
    expect(find.text('3 × 14'), findsNWidgets(2));
    expect(find.text('Tired'), findsOneWidget);
    expect(find.text('8 Dec'), findsNothing);
    await tap(tester, 'exercise_all_results');
    expect(find.text('8 Dec'), findsOneWidget);

    await tap(tester, 'exercise_edit');
    await tap(tester, 'exercise_delete');
    await tap(tester, 'workout_loss_confirm');
    expect(server.changes.single.call, 'DELETE /exercises/up');
    expect(find.text('Manage workouts'), findsOneWidget);
  });

  testWidgets('a failed load can be tried again', (tester) async {
    server.failures['/workouts'] = 'Server is away';
    await open(tester);
    expect(find.text('Server is away'), findsOneWidget);
    expect(find.text('No workouts yet'), findsNothing);
    server.failures.clear();
    serveUsual();
    await tap(tester, 'workouts_retry');
    expect(find.text('Start training'), findsOneWidget);
  });

  for (final language in AppLanguage.values) {
    testWidgets('every page fits 320x640 with text scale 2.0 in $language', (
      tester,
    ) async {
      appLanguage.value = language;
      serve(
        workouts: [
          workoutJson(
            'push',
            'Upper body and everything around it',
            weekdays: [1, 3, 5, 6],
            exercises: {'up': null, 'side': (3, 45, 60)},
            remind: '17:00',
          ),
          workoutJson('pull', 'Pull', weekdays: [2], exercises: {'up': null}),
        ],
        exercises: [
          exerciseJson(
            'up',
            'Bulgarian split squat with a chair',
            note: 'Slowly',
          ),
          exerciseJson(
            'side',
            'Side plank',
            unit: 'seconds',
            perSide: true,
            target: (3, 45, 60),
            muscles: ['core', 'shoulders', 'full_body'],
          ),
        ],
        sessions: [
          for (var day = 24; day > 17; day--)
            sessionJson('s$day', 'pull', 'Pull', december(day), [
              ('up', 'Bulgarian split squat with a chair', 3, 12),
            ]),
        ],
      );
      server.bodies['/exercises/side/results'] = {
        'items': [
          {
            'day': '2025-02-24',
            'unit': 'seconds',
            'per_side': true,
            'sets': 10,
            'amount': 3600,
            'note': 'Tired today',
          },
        ],
      };
      await open(tester, size: const Size(320, 640), scale: 2);
      Future<void> goToTop() async {
        await tester.drag(
          find.byType(Scrollable).first,
          const Offset(0, 5000),
          warnIfMissed: false,
        );
        await tester.pumpAndSettle();
      }

      Future<void> look() async {
        expect(tester.takeException(), isNull);
        for (var i = 0; i < 6; i++) {
          await tester.drag(
            find.byType(Scrollable).first,
            const Offset(0, -500),
            warnIfMissed: false,
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
        await goToTop();
      }

      Future<void> back() async {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        await goToTop();
      }

      await look();
      await tap(tester, 'workout_start_push');
      await look();
      await tap(tester, 'session_fold_side');
      await look();
      await back();
      await tap(tester, 'workouts_manage');
      await look();
      await tap(tester, 'manage_workout_push');
      await look();
      await tap(tester, 'workout_exercise_side');
      expect(tester.takeException(), isNull);
      await back();
      await tap(tester, 'workout_add_exercises');
      await look();
      await back();
      await back();
      await tap(tester, 'manage_exercise_side');
      await look();
      await tap(tester, 'exercise_edit');
      await look();
      await back();
      await back();
      await back();
      await tap(tester, 'session_s24');
      await look();
      await back();
      await tap(tester, 'workouts_history');
      await look();
      await back();
      serve();
      await open(tester, size: const Size(320, 640), scale: 2);
      await look();
      await tap(tester, 'workouts_example');
      await look();
    });
  }
}
