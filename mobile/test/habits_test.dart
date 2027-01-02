import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/models/habit_item.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/notifications/routine_alerts.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/habits/habit_labels.dart';
import 'package:jarvis_mobile/features/habits/habits_controller.dart';
import 'package:jarvis_mobile/features/habits/habits_screen.dart';
import 'package:jarvis_mobile/features/workouts/workouts_controller.dart';
import 'package:timezone/data/latest.dart' as tz_data;

import 'support/fake_server.dart';

void main() {
  tz_data.initializeTimeZones();
  // A Saturday.
  final now = DateTime(2026, 12, 26, 9);
  late FakeServer server;
  late InMemoryReminderNotificationScheduler alarms;

  setUp(() {
    server = FakeServer();
    alarms = InMemoryReminderNotificationScheduler();
  });

  void habits(List<Map<String, dynamic>> items) =>
      server.bodies['/habits'] = {'timezone': 'Asia/Makassar', 'items': items};

  HabitItem item({
    List<int> weekdays = const [1, 2, 3, 4, 5, 6, 7],
    List<DateTime> done = const [],
    String? remind,
  }) => HabitItem.fromJson(
    habitJson('h', 'Run', weekdays: weekdays, done: done, remind: remind),
  );

  Future<HabitsController> open(
    WidgetTester tester, {
    Size size = const Size(390, 1100),
    double scale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final controller = HabitsController(
      apiClient: server.client(),
      notificationScheduler: alarms,
      clock: () => now,
    );
    addTearDown(controller.dispose);
    final workouts = WorkoutsController(
      apiClient: server.client(),
      notificationScheduler: alarms,
      clock: () => now,
    );
    addTearDown(workouts.dispose);
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: Scaffold(
          body: HabitsScreen(
            controller: controller,
            workoutsController: workouts,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  group('reminders', () {
    // 09:00 on Saturday in Makassar.
    final moment = DateTime.utc(2026, 12, 26, 1);

    test('ring every day, or on each chosen weekday', () {
      final daily = planHabitAlerts(
        [item(remind: '18:00')],
        'Asia/Makassar',
        moment,
      ).single;
      expect(daily.weekday, isNull);
      expect(daily.firstTime.toUtc(), DateTime.utc(2026, 12, 26, 10));
      expect(daily.payload, startsWith(kHabitAlertPayloadPrefix));

      final weekly = planHabitAlerts(
        [
          item(remind: '06:00', weekdays: [1, 6]),
        ],
        'Asia/Makassar',
        moment,
      );
      expect(weekly.map((alert) => alert.weekday), [1, 6]);
      expect(weekly.map((alert) => alert.firstTime.day), [28, 2]);
    });

    test('stay quiet for a day that is done, and without a time', () {
      final done = planHabitAlerts(
        [
          item(remind: '18:00', done: [DateTime(2026, 12, 26)]),
        ],
        'Asia/Makassar',
        moment,
      );
      expect(done.map((alert) => alert.firstTime.day).toSet(), {27});
      expect(planHabitAlerts([item()], 'UTC', moment), isEmpty);
    });
  });

  test('the month counts due days since the first sign of the habit', () {
    final habit = item(
      weekdays: [1, 3, 5],
      done: [DateTime(2026, 11, 30), DateTime(2026, 12, 2)],
    );
    final december = monthProgress(habit, DateTime(2026, 12), now);
    expect(december, (done: 1, due: 11));
    expect(monthProgress(habit, DateTime(2026, 11), now), (done: 1, due: 1));
  });

  test('the ring of a day counts the habits that were due on it', () {
    final daily = item(done: [DateTime(2026, 12, 21), DateTime(2026, 12, 22)]);
    final tuesdays = item(weekdays: [2], done: [DateTime(2026, 12, 15)]);
    final late = HabitItem.fromJson(
      habitJson(
        'l',
        'Read',
        start: DateTime(2026, 12, 24),
        done: [DateTime(2026, 12, 24)],
      ),
    );
    final all = [daily, tuesdays, late];
    expect(dayProgress(all, DateTime(2026, 12, 21)), (done: 1, due: 1));
    expect(dayProgress(all, DateTime(2026, 12, 22)), (done: 1, due: 2));
    expect(dayProgress(all, DateTime(2026, 12, 24)), (done: 1, due: 2));
    expect(dayProgress(const [], DateTime(2026, 12, 24)), (done: 0, due: 0));
  });

  test('weekdays are named as a range or one by one', () {
    expect(formatWeekdays([1, 2, 3, 4, 5, 6, 7]), 'Every day');
    expect(formatWeekdays([4, 1, 3, 2]), 'Monday to Thursday');
    expect(formatWeekdays([1, 3, 5]), 'Mon, Wed, Fri');
    expect(formatWeekdays([7]), 'Sunday');
  });

  test('an answer that was asked for before a mark does not undo it', () async {
    habits([habitJson('h', 'Run')]);
    final controller = HabitsController(
      apiClient: server.client(),
      notificationScheduler: alarms,
      clock: () => now,
    );
    addTearDown(controller.dispose);
    await controller.load();
    server.bodies['PUT /habits/h/days/2026-12-26'] = habitJson(
      'h',
      'Run',
      current: 1,
      best: 1,
    );
    final reload = controller.load();
    await controller.toggleDay('h', now);
    await reload;
    expect(controller.habits.single.isDoneOn(now), isTrue);
    expect(controller.habits.single.currentStreak, 1);
  });

  testWidgets('an earlier day of the week can be marked', (tester) async {
    habits([
      habitJson('run', 'Run', done: [now], current: 1),
      habitJson('notes', 'Notes', weekdays: [1, 2]),
    ]);
    server.bodies['PUT /habits/run/days/2026-12-25'] = habitJson(
      'run',
      'Run',
      current: 2,
    );
    await open(tester);
    expect(find.text('1 of 1 done'), findsOneWidget);
    expect(find.text('Day off'), findsOneWidget);

    await tap(tester, 'habits_day_7');
    expect(find.text('1 of 1 done'), findsOneWidget, reason: 'still to come');
    await tap(tester, 'habits_day_5');
    expect(find.text('0 of 1 done'), findsOneWidget);
    await tap(tester, 'habit_check_run');
    expect(server.changes.single.call, 'PUT /habits/run/days/2026-12-25');
    expect(find.text('2 days in a row'), findsOneWidget);
  });

  testWidgets('a new habit is stored with its days, time and icon', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('No habits yet'), findsOneWidget);
    await tap(tester, 'habits_add');
    await tester.enterText(find.byKey(const Key('habit_name')), ' Read ');
    await tester.pump();
    await tap(tester, 'habit_icon_book');
    await tap(tester, 'habit_color_red');
    await tap(tester, 'habit_weekday_6');
    await tap(tester, 'habit_weekday_7');
    habits([habitJson('new', 'Read')]);
    await tap(tester, 'habit_save');

    final sent = server.changes.single;
    expect(sent.call, 'POST /habits');
    expect(sent.body, containsPair('name', 'Read'));
    expect(sent.body, containsPair('icon', 'book'));
    expect(sent.body, containsPair('color', 'red'));
    expect(sent.body, containsPair('weekdays', [1, 2, 3, 4, 5]));
    expect(sent.body, containsPair('share_with_ai', true));
    expect(find.byKey(const Key('habit_new')), findsOneWidget);
  });

  testWidgets('hidden habits are named and can be shared at once', (
    tester,
  ) async {
    Map<String, dynamic> shared(String id, String name) => {
      ...habitJson(id, name),
      'share_with_ai': true,
    };
    habits([habitJson('a', 'Read'), shared('b', 'Run'), habitJson('c', 'Pray')]);
    await open(tester);
    expect(find.text('2 habits are hidden from JARVIS'), findsOneWidget);

    habits([shared('a', 'Read'), shared('b', 'Run'), shared('c', 'Pray')]);
    await tap(tester, 'habits_share_all');
    expect(server.changes.map((change) => change.call), [
      'PATCH /habits/a',
      'PATCH /habits/c',
    ]);
    expect(server.changes.last.body, {'share_with_ai': true});
    expect(find.byKey(const Key('habits_share_all')), findsNothing);
  });

  testWidgets('a habit shows the colour the user gave it', (tester) async {
    habits([
      {...habitJson('run', 'Run'), 'color': 'cyan'},
      habitJson('read', 'Read'),
    ]);
    await open(tester);
    Color? colorIn(String key) => tester
        .widget<Icon>(
          find.descendant(
            of: find.byKey(Key(key)),
            matching: find.byIcon(habitIconOf('run').icon),
          ),
        )
        .color;
    final context = tester.element(find.byKey(const Key('habit_run')));
    expect(colorIn('habit_run'), JarvisHue.cyan.foreground(context));
    expect(colorIn('habit_read'), JarvisHue.orange.foreground(context));
  });

  testWidgets('a mixed colour is stored, shown and chosen again', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, 'habits_add');
    await tester.enterText(find.byKey(const Key('habit_name')), 'Read');
    await tester.pump();
    await tap(tester, 'habit_color_own');
    expect(find.byKey(const Key('hue_preview_light')), findsOneWidget);
    expect(find.byKey(const Key('hue_preview_dark')), findsOneWidget);
    await tap(tester, 'accent_save');
    expect(
      tester
          .widget<IconButton>(find.byKey(const Key('habit_color_own')))
          .isSelected,
      isTrue,
    );
    habits([
      {...habitJson('new', 'Read'), 'color': 'custom:200:80'},
    ]);
    await tap(tester, 'habit_save');
    expect(server.changes.single.body, containsPair('color', 'custom:200:80'));
    final context = tester.element(find.byKey(const Key('habit_new')));
    expect(
      tester
          .widgetList<Icon>(
            find.descendant(
              of: find.byKey(const Key('habit_new')),
              matching: find.byType(Icon),
            ),
          )
          .map((icon) => icon.color),
      contains(const CustomHue(200, 80).foreground(context)),
    );
  });

  test('an unknown colour falls back to that of the symbol', () {
    for (final color in [null, 'plaid', 'custom:999:1', 'custom:1']) {
      final habit = HabitItem.fromJson({
        ...habitJson('run', 'Run'),
        'color': color,
      });
      expect(habitHue(habit), habitIconOf(habit.icon).hue, reason: '$color');
    }
    expect(habitColorOf('teal'), ExtraHue.teal);
    expect(habitColorOf('custom:12:34'), const CustomHue(12, 34));
  });

  test('every habit colour is readable and unlike the others', () {
    double ratio(Color a, Color b) {
      final l = [a.computeLuminance(), b.computeLuminance()]..sort();
      return (l[1] + 0.05) / (l[0] + 0.05);
    }

    final presets = <AppHue>[...JarvisHue.values, ...ExtraHue.values];
    for (final brightness in Brightness.values) {
      final tokens = brightness == Brightness.dark
          ? JarvisTokens.dark
          : JarvisTokens.light;
      for (final hue in <AppHue>[
        ...ExtraHue.values,
        for (var at = 0; at <= 360; at += 15)
          for (final strength in [0, 50, 100]) CustomHue(at, strength),
      ]) {
        final color = hue.foregroundIn(brightness);
        for (final ground in [tokens.bgSurface, tokens.bgCanvas]) {
          expect(ratio(color, ground), greaterThanOrEqualTo(4.5));
        }
      }
      expect(
        {for (final hue in presets) hue.foregroundIn(brightness)},
        hasLength(13),
      );
    }
  });

  testWidgets('a refused habit keeps the form and says why', (tester) async {
    server.failures['POST /habits'] = 'Name is taken';
    await open(tester);
    await tap(tester, 'habits_add');
    await tester.enterText(find.byKey(const Key('habit_name')), 'Read');
    await tester.pump();
    await tap(tester, 'habit_save');
    expect(find.text('Name is taken'), findsOneWidget);
    expect(find.byKey(const Key('habit_name')), findsOneWidget);
  });

  testWidgets('the calendar shows earlier months and marks a day', (
    tester,
  ) async {
    habits([habitJson('run', 'Run', start: DateTime(2026, 11, 1), best: 9)]);
    server.bodies['PUT /habits/run/days/2026-11-30'] = habitJson('run', 'Run');
    await open(tester);
    await tap(tester, 'habit_run');
    expect(find.text('December 2026'), findsOneWidget);
    await tap(tester, 'habit_month_before');
    expect(find.text('November 2026'), findsOneWidget);
    await tap(tester, 'habit_day_30');
    expect(server.changes.single.call, 'PUT /habits/run/days/2026-11-30');
  });

  testWidgets('a deleted habit leaves the list', (tester) async {
    habits([habitJson('run', 'Run')]);
    await open(tester);
    await tap(tester, 'habit_run');
    await tap(tester, 'habit_edit');
    await tap(tester, 'habit_delete');
    habits([]);
    await tap(tester, 'habit_delete_confirm');
    expect(server.changes.single.call, 'DELETE /habits/run');
    expect(find.text('No habits yet'), findsOneWidget);
  });

  testWidgets('every page fits 320x640 with text scale 2.0', (tester) async {
    habits([
      habitJson(
        'run',
        'Run around the lake before breakfast',
        weekdays: [1, 3, 5, 6],
        remind: '06:00',
        current: 12,
        best: 21,
      ),
      habitJson('notes', 'Notes', weekdays: [1, 2]),
    ]);
    await open(tester, size: const Size(320, 640), scale: 2);
    expect(tester.takeException(), isNull);
    await tap(tester, 'habit_run');
    expect(tester.takeException(), isNull);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tap(tester, 'habit_edit');
    expect(tester.takeException(), isNull);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -1500));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
