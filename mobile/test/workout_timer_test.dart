import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/models/workout_models.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/workouts/session_draft.dart';
import 'package:jarvis_mobile/features/workouts/session_screen.dart';
import 'package:jarvis_mobile/features/workouts/session_timer.dart';
import 'package:jarvis_mobile/features/workouts/timer_settings_page.dart';
import 'package:jarvis_mobile/features/workouts/workout_timer.dart';
import 'package:jarvis_mobile/features/workouts/workouts_controller.dart';
import 'package:timezone/data/latest.dart' as tz_data;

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
    }) async {
      timerSettings.value = TimerSettings(layout: layout);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      server.bodies['/workouts'] = {
        'timezone': 'Asia/Makassar',
        'items': [workoutJson('w', 'Upper', exercises: exercises)],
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
      await tester.pumpWidget(
        MaterialApp(
          theme: theme ?? JarvisTheme.dark(),
          home: SessionScreen(
            controller: controller,
            workout: controller.workouts.single,
            day: day,
          ),
        ),
      );
      await tester.pumpAndSettle();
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
      await tester.pumpAndSettle();
    }

    String shown(WidgetTester tester) =>
        tester.widget<Text>(find.byKey(const Key('timer_time'))).data!;

    List<Object?> device(String method) => [
      for (final call in calls)
        if (call.method == method) call.arguments,
    ];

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
      await leave(tester);
      expect(alarms.restStatus, isNull);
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
      expect(find.byKey(const Key('timer_card')), findsNothing);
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
