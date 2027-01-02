import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/models/workout_models.dart';
import 'package:jarvis_mobile/core/notifications/notification_sounds.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/notifications/sound_settings.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/features/notification_sounds/notification_sounds_page.dart';
import 'package:jarvis_mobile/features/workouts/example_plan.dart';
import 'package:jarvis_mobile/features/workouts/session_detail_screen.dart';
import 'package:jarvis_mobile/features/workouts/training_bar.dart';
import 'package:jarvis_mobile/features/workouts/warm_up_lists.dart';
import 'package:jarvis_mobile/features/workouts/workout_form_screen.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/workouts/session_draft.dart';
import 'package:jarvis_mobile/features/workouts/session_screen.dart';
import 'package:jarvis_mobile/features/workouts/session_timer.dart';
import 'package:jarvis_mobile/features/workouts/timer_settings_page.dart';
import 'package:jarvis_mobile/features/workouts/workout_timer.dart';
import 'package:jarvis_mobile/features/workouts/workouts_controller.dart';
import 'package:timezone/data/latest.dart' as tz_data;

import 'support/fake_channels.dart';
import 'support/fake_server.dart';

void main() {
  tz_data.initializeTimeZones();

  group('sets and timer', () {
    late DateTime now;
    late TimerSettings settings;
    late SessionDraft draft;
    late SessionTimer timer;

    DraftRow row(
      String id, {
      int sets = 2,
      int amount = 10,
      ExerciseUnit unit = ExerciseUnit.reps,
      bool perSide = false,
    }) => DraftRow(
      exerciseId: id,
      name: id,
      unit: unit,
      perSide: perSide,
      sets: sets,
      amount: amount,
    );

    void start(List<DraftRow> rows, {int? high}) {
      draft = SessionDraft(
        workoutId: 'w',
        origin: DateTime(2026, 12, 26),
        rows: rows,
      );
      timer = SessionTimer(
        draft: () => draft,
        clock: () => now,
        settings: () => settings,
        restOf: (_) => settings.restSeconds,
        movesOf: (_) => const [],
        lengthOf: (row) => (low: row.amount, high: high ?? row.amount),
      );
    }

    void wait(int seconds) => now = now.add(Duration(seconds: seconds));

    setUp(() {
      now = DateTime(2026, 12, 26, 9);
      settings = const TimerSettings();
    });

    test('a rest leads to the next set and ends by the clock', () {
      start([row('a'), row('b', sets: 1)]);
      final a = draft.rows.first;
      timer.mark(a, 0);
      expect(draft.nextOpen(a, 0), (row: a, set: 1));
      expect((draft.timer! as RestTimer).left(now).inSeconds, 90);
      timer.adjustRest(15);
      expect((draft.timer! as RestTimer).left(now).inSeconds, 105);
      timer.adjustRest(-15);
      timer.adjustRest(-15);
      expect((draft.timer! as RestTimer).left(now).inSeconds, 75);
      wait(74);
      expect(timer.advance(), isNull);
      wait(30);
      expect(timer.advance()!.at, DateTime(2026, 12, 26, 9, 1, 15));
      expect((draft.timer! as RestTimer).isOver, isTrue);

      timer.mark(a, 1);
      expect(draft.nextOpen(a, 1)!.row.key, 'b');
      timer.unmark(a, 1);
      expect(draft.timer, isNull);
      timer.mark(a, 1);
      timer.stop();
      expect(draft.timer, isNull);
      timer.mark(draft.rows.last, 0);
      // Nothing is left to do, so there is nothing to rest for.
      expect(draft.timer, isNull);
    });

    test('a rest can wait to be started, or be none', () {
      settings = const TimerSettings(startsRest: false);
      start([row('a')]);
      timer.mark(draft.rows.first, 0);
      expect((draft.timer! as RestTimer).isWaiting, isTrue);
      timer.startRest();
      expect((draft.timer! as RestTimer).endsAt, isNotNull);
      settings = const TimerSettings(restSeconds: 0);
      start([row('a')]);
      timer.mark(draft.rows.first, 0);
      expect(draft.timer, isNull);
    });

    test('a hold counts down, pauses, and marks its set at the target', () {
      start([row('p', amount: 45, unit: ExerciseUnit.seconds)]);
      final plank = draft.rows.first;
      timer.startHold(plank, 0);
      expect((draft.timer! as HoldTimer).lead(now).inSeconds, 3);
      wait(13);
      timer.pause();
      wait(100);
      expect(timer.advance(), isNull);
      timer.resume();
      wait(40);
      expect(timer.advance(), isNotNull);
      expect(plank.doneSets, {0});
      expect(plank.held, {0: 45});
      expect(draft.timer, isA<RestTimer>());
    });

    test('a hold ended early stores the shortest time', () {
      start([row('p', sets: 3, amount: 45, unit: ExerciseUnit.seconds)]);
      final plank = draft.rows.first;
      timer.startHold(plank, 0);
      timer.done();
      // Nothing was held during the count down.
      expect(plank.doneSets, isEmpty);
      for (final (set, seconds) in [(0, 40), (1, 31)]) {
        timer.startHold(plank, set);
        wait(3 + seconds);
        timer.done();
      }
      expect(plank.amount, 45);
      final entry =
          (draft.toRequest((_) => true)['entries'] as List).single as Map;
      expect((entry['sets'], entry['amount']), (2, 31));
    });

    test('a range signals at its lower end and ends at the upper one', () {
      start([row('p', amount: 30, unit: ExerciseUnit.seconds)], high: 45);
      final plank = draft.rows.first;
      timer.startHold(plank, 0);
      wait(33);
      expect(timer.advance(), isNotNull);
      expect(plank.doneSets, isEmpty);
      expect(timer.advance(), isNull);
      wait(15);
      expect(timer.advance(), isNotNull);
      expect(plank.held, {0: 45});
    });

    test('going on after the target counts until done', () {
      settings = const TimerSettings(goesOn: true, countsDown: false);
      start([row('p', amount: 20, unit: ExerciseUnit.seconds)]);
      final plank = draft.rows.first;
      timer.startHold(plank, 0);
      wait(21);
      expect(timer.advance(), isNotNull);
      wait(9);
      expect(timer.advance(), isNull);
      timer.done();
      expect(plank.held, {0: 30});
    });

    test('both sides make one set, with the shorter time', () {
      start([
        row('s', amount: 30, unit: ExerciseUnit.seconds, perSide: true),
      ]);
      final side = draft.rows.first;
      timer.startHold(side, 0);
      wait(3 + 25);
      timer.done();
      final hold = draft.timer! as HoldTimer;
      expect((hold.side, hold.lead(now).inSeconds), (1, 5));
      expect(side.doneSets, isEmpty);
      wait(5 + 30);
      expect(timer.advance(), isNotNull);
      expect(side.doneSets, {0});
      expect(side.held, {0: 25});
    });

    test('a draft keeps marks and timer, and drops what is past its end', () {
      start([row('a', sets: 3)]);
      timer.mark(draft.rows.first, 2);
      final stored = draft.toJson();
      start([row('a', sets: 3)]);
      final restored = SessionDraft.restore(stored, draft);
      expect(restored.rows.single.doneSets, {2});
      expect(restored.timer, isA<RestTimer>());
      wait(200);
      draft = restored;
      timer.dropStale();
      expect(draft.timer, isNull);
    });

    test('a draft of before the set marks opens with all sets marked', () {
      start([row('a', sets: 1)]);
      final restored = SessionDraft.restore({
        'day': '2026-12-26',
        'rows': [
          {'exercise_id': 'a', 'sets': 3, 'amount': 9, 'done': true},
        ],
      }, draft);
      expect(restored.rows.single.doneSets, {0, 1, 2});
    });

    test('settings are read back, and what is odd has the default', () {
      const chosen = TimerSettings(
        layout: TrainingLayout.full,
        restSeconds: 0,
        startsRest: false,
        goesOn: true,
      );
      expect(TimerSettings.read(chosen.encode()), chosen);
      expect(TimerSettings.read('{"rest":9999,"layout":"x"}'),
          const TimerSettings());
      expect(TimerSettings.read('nonsense'), const TimerSettings());
    });
  });

  testWidgets('the settings name the sound of the timer and open its page', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: TimerSettingsPage(
          sounds: SoundSettings(
            storage: MemoryTokenStorage(),
            device: FakeSoundDevice(),
          ),
        ),
      ),
    );
    await tester.ensureVisible(find.byKey(const Key('timer_sound')));
    expect(find.text(NotificationSound.standard.label), findsOneWidget);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('timer_sound')));
    await tester.pumpAndSettle();
    expect(find.byType(SoundChoicePage), findsOneWidget);
    expect(find.text('Training timer'), findsOneWidget);
  });

  group('page', () {
    final day = DateTime(2026, 12, 26);
    late DateTime now;
    late FakeServer server;
    late InMemoryReminderNotificationScheduler alarms;
    late WorkoutsController controller;
    final calls = <MethodCall>[];

    setUp(() {
      now = DateTime(2026, 12, 26, 9);
      server = FakeServer();
      alarms = InMemoryReminderNotificationScheduler();
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('jarvis/device'), (
            call,
          ) async {
            calls.add(call);
            return null;
          });
    });
    tearDown(() {
      appLanguage.value = AppLanguage.en;
      timerSettings.value = const TimerSettings();
    });

    Future<void> open(
      WidgetTester tester,
      TrainingLayout layout, {
      Map<String, (int, int, int?)?> exercises = const {
        'squat': null,
        'plank': null,
      },
      List<Map<String, dynamic>>? library,
      Size size = const Size(390, 900),
      double scale = 1,
      ThemeData? theme,
      bool inApp = false,
      List<Map<String, Object>>? warmUp,
      List<Map<String, Object>>? coolDown,
    }) async {
      timerSettings.value = TimerSettings(layout: layout);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      server.bodies['/workouts'] = {
        'timezone': 'Asia/Makassar',
        'items': [
          {
            ...workoutJson('w', 'Upper', exercises: exercises),
            'warm_up': warmUp,
            'cool_down': coolDown,
          },
        ],
      };
      server.bodies['/exercises'] = {
        'items':
            library ??
            [
              exerciseJson('squat', 'Squat', target: (2, 8, 12)),
              exerciseJson(
                'plank',
                'Plank',
                unit: 'seconds',
                target: (2, 45, null),
              ),
            ],
      };
      server.bodies['/workout-sessions'] = {'items': [], 'total': 0};
      controller = WorkoutsController(
        apiClient: server.client(),
        notificationScheduler: alarms,
        clock: () => now,
      );
      addTearDown(controller.dispose);
      await controller.load();
      final page = SessionScreen(
        controller: controller,
        workout: controller.workouts.single,
        day: day,
      );
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          theme: theme ?? JarvisTheme.dark(),
          navigatorObservers: [if (inApp) trainingRoutes],
          builder: inApp
              ? (context, child) => TrainingBarHost(child: child!)
              : null,
          home: inApp ? _Menu(controller) : page,
        ),
      );
      await tester.pumpAndSettle();
      if (inApp) {
        trainingRoutes.pages!.push(
          MaterialPageRoute<void>(builder: (_) => page),
        );
        await tester.pumpAndSettle();
      }
    }

    Future<void> tap(WidgetTester tester, String key) async {
      final target = find.byKey(Key(key));
      await tester.ensureVisible(target);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(target);
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> wait(WidgetTester tester, int seconds) async {
      now = now.add(Duration(seconds: seconds));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> leave(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      // It would go on after the test.
      controller.runner.stop();
      await tester.pumpAndSettle();
    }

    String shown(WidgetTester tester) =>
        tester.widget<Text>(find.byKey(const Key('timer_time'))).data!;

    List<Object?> device(String method) => [
      for (final call in calls)
        if (call.method == method) call.arguments,
    ];

    Future<void> push(WidgetTester tester) async {
      trainingRoutes.pages!.push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: const Text('Elsewhere'),
            bottomNavigationBar: FilledButton(
              key: const Key('own_button'),
              onPressed: () {},
              child: const Text('Own'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> back(WidgetTester tester) async {
      await trainingRoutes.pages!.maybePop();
      await tester.pumpAndSettle();
    }

    final bar = find.byKey(const Key('training_bar'));

    testWidgets('the rest goes on after the page, under a bar that leads back', (
      tester,
    ) async {
      await open(tester, TrainingLayout.list, inApp: true);
      expect(bar, findsNothing);
      await tap(tester, 'set_squat_0');
      // The page of the training has its own card.
      expect(bar, findsNothing);
      await back(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(bar, findsOneWidget);
      expect(find.text('1:30 · Upper'), findsOneWidget);
      expect(alarms.restStatus, isNotNull);
      await wait(tester, 30);
      expect(find.text('1:00 · Upper'), findsOneWidget);
      await push(tester);
      expect(bar, findsOneWidget);
      // Above it, the page keeps its own button.
      expect(
        tester.getBottomLeft(find.byKey(const Key('own_button'))).dy,
        lessThanOrEqualTo(tester.getTopLeft(bar).dy),
      );
      await tap(tester, 'training_bar_open');
      await tester.pumpAndSettle();
      expect(shown(tester), '1:00');
      expect(find.text('1 of 4 sets'), findsOneWidget);
      expect(bar, findsNothing);
      await leave(tester);
    });

    testWidgets('a rest that ends on another page rings once', (tester) async {
      await open(tester, TrainingLayout.list, inApp: true);
      await tap(tester, 'set_squat_0');
      await back(tester);
      await wait(tester, 90);
      await wait(tester, 5);
      expect(device('timerSignal'), hasLength(1));
      expect(find.text('Rest is over'), findsOneWidget);
      expect(alarms.restStatus, isNull);
      expect(alarms.restAlerts, isEmpty);
      await tap(tester, 'training_bar_action');
      await tester.pumpAndSettle();
      expect(bar, findsNothing);
      await leave(tester);
    });

    testWidgets('a hold reaches its target while the page is closed', (
      tester,
    ) async {
      await open(tester, TrainingLayout.list, inApp: true);
      await tap(tester, 'set_plank_0');
      await back(tester);
      await wait(tester, 13);
      expect(find.text('Plank, set 1'), findsOneWidget);
      await tap(tester, 'training_bar_action');
      await wait(tester, 100);
      expect(find.text('0:10 · Upper'), findsOneWidget);
      await tap(tester, 'training_bar_action');
      await wait(tester, 35);
      expect(device('timerSignal'), hasLength(1));
      expect(find.text('Rest'), findsOneWidget);
      final rows = controller.draftOf('w', day)!['rows'] as List;
      expect((rows.last as Map)['done_sets'], [0]);
      expect(device('keepScreenOn'), [true, false]);
      await leave(tester);
    });

    const parts = (
      warmUp: [
        {'name': 'Arm circles', 'seconds': 30, 'per_side': false},
        {'name': 'Leg swings', 'seconds': 20, 'per_side': true},
      ],
      coolDown: [
        {'name': 'Chest stretch', 'seconds': 30, 'per_side': false},
      ],
    );

    for (final layout in TrainingLayout.values) {
      testWidgets('the warm-up runs through its moves in $layout', (
        tester,
      ) async {
        await open(tester, layout, warmUp: parts.warmUp);
        expect(find.text('2 moves · 1 min'), findsOneWidget);
        await tap(tester, 'part_start_warm_up');
        expect(find.text('Warm-up: Arm circles'), findsOneWidget);
        expect(shown(tester), '0:30');
        await wait(tester, 10);
        await tap(tester, 'timer_pause');
        await wait(tester, 60);
        expect(shown(tester), '0:20');
        await tap(tester, 'timer_pause');
        await wait(tester, 20);
        // The gap before the next move, then its two sides.
        expect(find.text('Warm-up: Leg swings'), findsOneWidget);
        expect(shown(tester), '5');
        await wait(tester, 5);
        expect(shown(tester), '0:20');
        await tap(tester, 'timer_next');
        expect(find.textContaining('Right'), findsOneWidget);
        expect(device('timerSignal'), isEmpty);
        await wait(tester, 25);
        expect(find.byKey(const Key('timer_card')), findsNothing);
        expect(device('timerSignal'), hasLength(1));
        final tick = tester.widget<Checkbox>(
          find.byKey(const Key('part_tick_warm_up')),
        );
        expect(tick.value, isTrue);
        await leave(tester);
      });
    }

    testWidgets('a part can be stopped, skipped and ticked, and is saved', (
      tester,
    ) async {
      await open(
        tester,
        TrainingLayout.list,
        warmUp: parts.warmUp,
        coolDown: parts.coolDown,
      );
      await tap(tester, 'part_start_warm_up');
      await tap(tester, 'timer_stop');
      expect(controller.runner.timer, isNull);
      await tap(tester, 'part_skip_warm_up');
      expect(find.textContaining('Skipped'), findsOneWidget);
      await tap(tester, 'part_tick_warm_up');
      // A part alone is not a training.
      expect(controller.runner.draft, isNull);
      await tap(tester, 'set_squat_0');
      expect(controller.runner.timer, isA<RestTimer>());
      await tap(tester, 'part_start_cool_down');
      expect(controller.runner.timer, isA<MoveTimer>());
      await tap(tester, 'timer_stop');
      await tap(tester, 'session_save');
      await tester.pumpAndSettle();
      final body = server.changes.last.body! as Map;
      expect(
        (body['warm_up_done'], body['cool_down_done']),
        (true, false),
      );
      expect((body['entries'] as List), hasLength(1));
      await leave(tester);
    });

    testWidgets('after the last set the cool-down is offered, not started', (
      tester,
    ) async {
      await open(tester, TrainingLayout.list, coolDown: parts.coolDown);
      expect(find.textContaining('All sets done'), findsNothing);
      await tap(tester, 'session_mark_all');
      expect(find.textContaining('All sets done'), findsOneWidget);
      expect(controller.runner.timer, isNull);
      await leave(tester);
    });

    testWidgets('a part goes on under the bar and after the app was closed', (
      tester,
    ) async {
      await open(
        tester,
        TrainingLayout.list,
        warmUp: parts.warmUp,
        inApp: true,
      );
      await tap(tester, 'part_start_warm_up');
      await back(tester);
      expect(find.text('Warm-up: Arm circles'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      // One alarm, at the end of the part.
      expect(alarms.restAlerts.single.name, 'Warm-up done');
      expect(alarms.restStatus!.endsAt, now.add(const Duration(seconds: 80)));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      final stored = await controller.storage.readWorkoutDrafts();
      await leave(tester);

      for (final (seconds, isDone) in [(40, false), (200, true)]) {
        final next = WorkoutsController(
          apiClient: server.client(),
          notificationScheduler: alarms,
          clock: () => now.add(Duration(seconds: seconds)),
        );
        await next.storage.writeWorkoutDrafts(stored);
        await next.load();
        expect(next.runner.timer == null, isDone);
        final draft = next.draftOf('w', day)!;
        expect(draft['parts_done'] != null, isDone);
        next.runner.stop();
        next.dispose();
      }
    });

    testWidgets('a part fits 320x640 with text scale 2.0', (tester) async {
      appLanguage.value = AppLanguage.id;
      for (final layout in TrainingLayout.values) {
        await open(
          tester,
          layout,
          warmUp: parts.warmUp,
          size: const Size(320, 640),
          scale: 2,
        );
        await tap(tester, 'part_start_warm_up');
        expect(tester.takeException(), isNull, reason: '$layout');
        await leave(tester);
        await controller.dropDraft('w', day);
      }
    });

    testWidgets('the form fills in, changes and sends the warm-up', (
      tester,
    ) async {
      await open(tester, TrainingLayout.list);
      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: WorkoutFormScreen(
            controller: controller,
            workout: controller.workouts.single,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tap(tester, 'workout_fill_parts');
      await tester.pumpAndSettle();
      await tap(tester, 'move_warm_up_0');
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('move_name')), 'Walk');
      await tap(tester, 'move_more');
      await tap(tester, 'move_per_side');
      await tap(tester, 'move_use');
      await tester.pumpAndSettle();
      await tap(tester, 'move_cool_down_0');
      await tester.pumpAndSettle();
      await tap(tester, 'move_remove');
      await tester.pumpAndSettle();
      server.bodies['PATCH /workouts/w'] = {'id': 'w'};
      await tap(tester, 'workout_save');
      await tester.pumpAndSettle();
      final body = server.changes.single.body! as Map;
      // The exercises of the library train the chest.
      final warmUp = body['warm_up'] as List;
      expect(warmUp, hasLength(3));
      expect(warmUp.first, {
        'name': 'Walk',
        'seconds': 35,
        'per_side': true,
        'note': null,
      });
      expect(body['cool_down'], hasLength(2));
      await leave(tester);
    });

    testWidgets('the history ticks the parts that were done', (tester) async {
      await open(tester, TrainingLayout.list);
      server.bodies['/workout-sessions'] = {
        'items': [
          {
            'id': 's',
            'workout_id': 'w',
            'workout_name': 'Upper',
            'day': '2026-12-01',
            'entries': <Object>[],
            'warm_up_done': true,
            'cool_down_done': false,
          },
        ],
        'total': 1,
      };
      await controller.load();
      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: SessionDetailScreen(controller: controller, sessionId: 's'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('done_warm_up')), findsOneWidget);
      expect(find.byKey(const Key('done_cool_down')), findsNothing);
      await leave(tester);
    });

    test('ready lists follow the muscles', () {
      for (final muscles in [
        [Muscle.chest, Muscle.arms],
        [Muscle.legs],
        [Muscle.legs, Muscle.back],
        [Muscle.fullBody],
        <Muscle>[],
      ]) {
        final ready = readyMoves(muscles);
        for (final move in [...ready.warmUp, ...ready.coolDown]) {
          expect(move.seconds, inInclusiveRange(30, 60));
        }
        expect(ready.warmUp.length, inInclusiveRange(3, WorkoutMove.most));
        expect(ready.coolDown.length, inInclusiveRange(3, WorkoutMove.most));
      }
      String names(Muscle muscle) =>
          readyMoves([muscle]).warmUp.map((move) => move.name).join();
      expect(names(Muscle.chest), isNot(names(Muscle.legs)));
      final plan = examplePlanRequest()['workouts'] as List;
      expect(plan.every((item) => (item as Map)['warm_up'] != null), isTrue);
    });

    testWidgets('away from the app the target of a hold is an alarm', (
      tester,
    ) async {
      await open(tester, TrainingLayout.list, inApp: true);
      await tap(tester, 'set_plank_0');
      await back(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(alarms.restAlerts.single.name, 'Target reached');
      await wait(tester, 60);
      expect(device('timerSignal'), isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(device('timerSignal'), isEmpty);
      await leave(tester);
    });

    testWidgets('a timer is taken up again after the app was closed', (
      tester,
    ) async {
      await open(tester, TrainingLayout.list);
      await tap(tester, 'set_squat_0');
      final stored = await controller.storage.readWorkoutDrafts();
      await leave(tester);
      await controller.storage.writeWorkoutDrafts(stored);
      final next = WorkoutsController(
        apiClient: server.client(),
        notificationScheduler: alarms,
        clock: () => now,
      );
      await next.storage.writeWorkoutDrafts(stored);
      await next.load();
      now = now.add(const Duration(seconds: 20));
      final rest = next.runner.timer! as RestTimer;
      expect(rest.left(now).inSeconds, 70);
      next.dispose();
    });

    testWidgets('discard, save, a gone workout and a sign-out end the timer', (
      tester,
    ) async {
      await open(tester, TrainingLayout.list, inApp: true);
      await tap(tester, 'set_squat_0');
      await tap(tester, 'session_discard');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Discard').last);
      await tester.pumpAndSettle();
      expect(controller.runner.timer, isNull);
      expect(alarms.restStatus, isNull);
      expect(controller.draftOf('w', day), isNull);
      expect(bar, findsNothing);

      for (final end in ['save', 'sign out', 'gone']) {
        await open(tester, TrainingLayout.list, inApp: true);
        await tap(tester, 'set_squat_0');
        await back(tester);
        expect(controller.runner.timer, isNotNull, reason: end);
        switch (end) {
          case 'save':
            await controller.saveSession(controller.runner.draft!);
          case 'sign out':
            timerStops.value++;
          case 'gone':
            server.bodies['/workouts'] = {'timezone': 'UTC', 'items': []};
            await controller.load();
        }
        await tester.pumpAndSettle();
        expect(controller.runner.timer, isNull, reason: end);
        expect(alarms.restStatus, isNull, reason: end);
        expect(bar, findsNothing, reason: end);
        await controller.dropDraft('w', day);
      }
      await leave(tester);
    });

    testWidgets('another exercise does not stop the timer', (tester) async {
      for (final layout in [TrainingLayout.card, TrainingLayout.full]) {
        await open(tester, layout);
        await tap(tester, 'session_big');
        await tap(
          tester,
          layout == TrainingLayout.card
              ? 'session_line_plank'
              : 'session_next',
        );
        expect(controller.runner.timer, isA<RestTimer>());
        expect(find.byKey(const Key('timer_card')), findsNothing);
        expect(bar, findsOneWidget);
        await tap(tester, 'training_bar_open');
        expect(find.byKey(const Key('session_open_squat')), findsOneWidget);
        expect(find.byKey(const Key('timer_card')), findsOneWidget);
        expect(bar, findsNothing);
        await leave(tester);
        await controller.dropDraft('w', day);
      }
    });

    testWidgets('the bar fits 320x640 with text scale 2.0', (tester) async {
      appLanguage.value = AppLanguage.id;
      for (final set in ['set_squat_0', 'set_plank_0']) {
        await open(
          tester,
          TrainingLayout.list,
          inApp: true,
          size: const Size(320, 640),
          scale: 2,
        );
        await tap(tester, set);
        await back(tester);
        expect(bar, findsOneWidget);
        await push(tester);
        expect(tester.takeException(), isNull);
        expect(
          tester.getSize(find.byKey(const Key('training_bar_action'))).height,
          greaterThanOrEqualTo(48),
        );
        await leave(tester);
        await controller.dropDraft('w', day);
      }
    });


    testWidgets('the list marks sets, rests and signals', (tester) async {
      await open(tester, TrainingLayout.list);
      await tap(tester, 'set_squat_0');
      expect(shown(tester), '1:30');
      expect(find.text('Next: Squat, set 2'), findsOneWidget);
      expect(find.text('1 of 4 sets'), findsOneWidget);
      expect(alarms.restStatus!.text, 'Next: Squat, set 2');
      // In front the app rings itself.
      expect(alarms.restAlerts, isEmpty);
      await tap(tester, 'timer_plus');
      expect(shown(tester), '1:45');
      await wait(tester, 105);
      expect(find.text('Rest is over'), findsOneWidget);
      expect(device('timerSignal'), hasLength(1));
      await tap(tester, 'set_squat_1');
      expect(find.text('Next: Plank, set 1'), findsOneWidget);
      await tap(tester, 'timer_skip');
      expect(find.byKey(const Key('timer_card')), findsNothing);
      expect(alarms.restStatus, isNull);
      await leave(tester);
    });

    testWidgets('away from the app the end of a rest is an alarm', (
      tester,
    ) async {
      await open(tester, TrainingLayout.list);
      await tap(tester, 'set_squat_0');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(alarms.restAlerts.single.payload, 'rest:w');
      expect(alarms.restAlerts.single.body, 'Next: Squat, set 2');
      await wait(tester, 100);
      // The alarm is ringing, so it stays, and the app is silent.
      expect(alarms.restAlerts, hasLength(1));
      expect(device('timerSignal'), isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(alarms.restAlerts, isEmpty);
      expect(find.text('Rest is over'), findsOneWidget);
      await leave(tester);
    });

    testWidgets('a timer outlives the page that was closed with it', (
      tester,
    ) async {
      await open(tester, TrainingLayout.list);
      await tap(tester, 'set_squat_0');
      final stored = controller.draftOf('w', day)!;
      expect((stored['timer'] as Map)['kind'], 'rest');
      now = now.add(const Duration(seconds: 30));
      await tester.pumpWidget(const SizedBox());
      expect(alarms.restStatus, isNotNull);
      await leave(tester);
    });

    testWidgets('one open card goes on to the next exercise', (tester) async {
      await open(tester, TrainingLayout.card);
      expect(find.byKey(const Key('session_open_squat')), findsOneWidget);
      expect(find.byKey(const Key('session_line_plank')), findsOneWidget);
      await tap(tester, 'session_big');
      expect(find.byKey(const Key('session_big')), findsNothing);
      await tap(tester, 'timer_skip');
      await tap(tester, 'session_big');
      expect(find.byKey(const Key('session_open_plank')), findsOneWidget);
      expect(find.text('Start set 1'), findsNothing);
      await tap(tester, 'timer_skip');
      expect(find.text('Start set 1'), findsOneWidget);
      await tap(tester, 'session_big');
      expect(shown(tester), '3');
      expect(device('keepScreenOn'), [true]);
      await wait(tester, 3 + 45);
      expect(device('keepScreenOn'), [true, false]);
      await tap(tester, 'timer_skip');
      await tap(tester, 'set_plank_1');
      await wait(tester, 3 + 45);
      expect(find.text('All sets done'), findsOneWidget);
      await tap(tester, 'session_line_squat');
      await tap(tester, 'session_edit');
      expect(find.byKey(const Key('session_sets_squat')), findsOneWidget);
      await leave(tester);
    });

    testWidgets('the full screen shows one exercise', (tester) async {
      await open(tester, TrainingLayout.full);
      expect(find.text('Set 1 of 2'), findsOneWidget);
      expect(find.text('8–12'), findsOneWidget);
      await tap(tester, 'session_big');
      expect(shown(tester), '1:30');
      expect(find.byKey(const Key('session_goal')), findsNothing);
      await tap(tester, 'session_next');
      expect(find.byKey(const Key('session_open_plank')), findsOneWidget);
      // The rest goes on, as a line.
      expect(find.byKey(const Key('timer_card')), findsNothing);
      expect(find.byKey(const Key('training_bar')), findsOneWidget);
      await tap(tester, 'session_big');
      await wait(tester, 10);
      await tap(tester, 'timer_pause');
      expect(find.text('Resume'), findsOneWidget);
      await tap(tester, 'timer_done');
      expect(controller.draftOf('w', day), isNotNull);
      await leave(tester);
    });

    testWidgets('a change of the layout keeps the rest, the classic ends it', (
      tester,
    ) async {
      await open(tester, TrainingLayout.list);
      await tap(tester, 'set_squat_0');
      for (final layout in [TrainingLayout.card, TrainingLayout.full]) {
        timerSettings.value = TimerSettings(layout: layout);
        await tester.pump(const Duration(milliseconds: 300));
        expect(shown(tester), '1:30');
      }
      timerSettings.value = const TimerSettings(
        layout: TrainingLayout.classic,
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('timer_card')), findsNothing);
      expect(find.text('0 of 2 done'), findsOneWidget);
      expect(find.byKey(const Key('set_squat_0')), findsNothing);
      await leave(tester);
    });

    testWidgets('the classic page times a hold and rests not', (tester) async {
      await open(tester, TrainingLayout.classic);
      expect(find.byKey(const Key('session_start_squat')), findsNothing);
      expect(find.text('Start set 1 of 2'), findsOneWidget);
      await tap(tester, 'session_start_plank');
      await wait(tester, 3 + 45);
      expect(find.byKey(const Key('timer_card')), findsNothing);
      expect(find.text('Start set 2 of 2'), findsOneWidget);
      await tap(tester, 'session_start_plank');
      await wait(tester, 3 + 45);
      expect(find.text('1 of 2 done'), findsOneWidget);
      await leave(tester);
    });

    testWidgets('an own exercise in seconds takes the target of the workout, '
        'also a range', (tester) async {
      await open(
        tester,
        TrainingLayout.list,
        exercises: {'hang': (1, 30, 45), 'sit': null},
        library: [
          exerciseJson('hang', 'Bar hang', unit: 'seconds', target: (3, 10, 20)),
          exerciseJson('sit', 'Wall sit', unit: 'seconds', target: (1, 50, null)),
        ],
      );
      await tap(tester, 'set_hang_0');
      await wait(tester, 3);
      expect(find.text('Target 30–45 sec'), findsOneWidget);
      await wait(tester, 30);
      expect(device('timerSignal'), hasLength(1));
      expect(shown(tester), '0:30');
      await wait(tester, 15);
      expect(device('timerSignal'), hasLength(2));
      await tap(tester, 'set_sit_0');
      await wait(tester, 3);
      expect(find.text('Target 50 sec'), findsOneWidget);
      await leave(tester);
    });

    testWidgets('a hold can be marked without the timer', (tester) async {
      await open(tester, TrainingLayout.list);
      await tester.ensureVisible(find.byKey(const Key('set_plank_0')));
      await tester.longPress(find.byKey(const Key('set_plank_0')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('1 of 4 sets'), findsOneWidget);
      expect(shown(tester), '1:30');
      await leave(tester);
    });

    testWidgets('the settings are four layouts and their switches', (
      tester,
    ) async {
      await open(tester, TrainingLayout.card);
      await tap(tester, 'session_timer_settings');
      await tester.pumpAndSettle();
      await tap(tester, 'training_layout_list');
      await tap(tester, 'rest_120');
      await tap(tester, 'timer_set_auto');
      expect(timerSettings.value.layout, TrainingLayout.list);
      expect(timerSettings.value.restSeconds, 120);
      expect(timerSettings.value.startsRest, isFalse);
      await leave(tester);
    });

    for (final language in AppLanguage.values) {
      testWidgets('fits 320x640 with text scale 2.0 in $language', (
        tester,
      ) async {
        appLanguage.value = language;
        final ids = [for (var i = 0; i < 9; i++) 'e$i'];
        for (final layout in TrainingLayout.values) {
          await open(
            tester,
            layout,
            exercises: {for (final id in ids) id: null},
            library: [
              for (final id in ids)
                exerciseJson(
                  id,
                  'Incline dumbbell press $id',
                  unit: id == 'e0' ? 'seconds' : 'reps',
                  target: (6, 8, 12),
                ),
            ],
            size: const Size(320, 640),
            scale: 2,
            theme: language == AppLanguage.en
                ? JarvisTheme.light()
                : JarvisTheme.dark(),
          );
          expect(tester.takeException(), isNull, reason: '$layout');
          final first = switch (layout) {
            TrainingLayout.classic => 'session_start_e0',
            TrainingLayout.full => 'session_big',
            _ => 'set_e0_0',
          };
          await tap(tester, first);
          expect(tester.takeException(), isNull, reason: '$layout hold');
          await wait(tester, 60);
          expect(tester.takeException(), isNull, reason: '$layout rest');
          await leave(tester);
          await controller.dropDraft('w', day);
        }
        await tester.pumpWidget(
          MaterialApp(
            theme: JarvisTheme.dark(),
            home: const TimerSettingsPage(),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  });
}

/// Stands for the page with the main menu, which has the bar above the menu.
class _Menu extends StatefulWidget {
  const _Menu(this.controller);

  final WorkoutsController controller;

  @override
  State<_Menu> createState() => _MenuState();
}

class _MenuState extends State<_Menu> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    trainingRoutes.menu = ModalRoute.of(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: const Text('Home'),
    bottomNavigationBar: TrainingBar(
      runner: widget.controller.runner,
      onOpen: () => trainingRoutes.open(widget.controller.runner),
    ),
  );
}
