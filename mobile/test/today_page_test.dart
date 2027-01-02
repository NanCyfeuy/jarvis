import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/motion.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/core/utils/currency_formatter.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/home/home_controller.dart';
import 'package:jarvis_mobile/features/home/today_sections.dart';
import 'package:jarvis_mobile/features/home/today_widgets.dart';
import 'package:jarvis_mobile/features/profile/today_page_settings.dart';

import 'support/fake_server.dart';
import 'support/today_page.dart';

void main() {
  tearDown(() {
    appMotion.value = MotionLevel.full;
    amountsHidden.value = false;
  });

  test('a stored order keeps new sections in place and skips unknown ones', () {
    final read = TodayArrangement.read(
      'habits,later,schedule,tasks',
      'later,week',
    );
    expect(read.order, [
      TodaySection.habits,
      TodaySection.spending,
      TodaySection.week,
      TodaySection.schedule,
      TodaySection.tasks,
      TodaySection.todos,
      TodaySection.workout,
    ]);
    expect(read.hidden, {TodaySection.week});
    expect(TodayArrangement.read(null, null).order, TodaySection.values);
  });

  FakeServer server() {
    final now = DateTime.now();
    final server = FakeServer();
    server.bodies['/tasks'] = {
      'items': [
        taskJson('milk', 'Buy milk', kind: 'todo'),
        taskJson('post', 'Post the letter', kind: 'todo'),
      ],
    };
    server.bodies['/finance/stats'] = {
      'currency': 'IDR',
      'trend': [
        {
          'bucket': DateTime(
            now.year,
            now.month,
            now.day,
          ).toIso8601String().substring(0, 10),
          'income': 0,
          'expense': 25000,
          'net': -25000,
        },
      ],
    };
    return server;
  }

  Future<List<String>> open(
    WidgetTester tester,
    FakeServer server, {
    Size size = const Size(390, 1500),
    double scale = 1,
    TodayArrangement arrangement = const TodayArrangement(),
    ThemeData? theme,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final api = server.client();
    final home = HomeController(apiClient: api);
    addTearDown(home.dispose);
    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? JarvisTheme.light(),
        home: TodayPage(
          key: UniqueKey(),
          api: api,
          home: home,
          onOpen: opened.add,
          arrangement: arrangement,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return opened;
  }

  testWidgets('spending of the week obeys the eye that hides amounts', (
    tester,
  ) async {
    await open(tester, server());
    final total = formatMoney(25000, 'IDR');
    expect(find.text('7 days: $total'), findsOneWidget);

    amountsHidden.value = true;
    await tester.pumpAndSettle();
    expect(find.textContaining(total), findsNothing);
    expect(
      find.bySemanticsLabel(RegExp('amounts are hidden')),
      findsOneWidget,
    );
  });

  testWidgets('a finished to-do that leaves the list slides away', (
    tester,
  ) async {
    final fake = server();
    fake.bodies['/tasks'] = {
      'items': [
        for (var i = 1; i <= 5; i++) taskJson('t$i', 'Errand $i', kind: 'todo'),
      ],
    };
    // The newest stands first, so this one is shown and then moves out.
    fake.bodies['PATCH /tasks/t5'] = taskJson(
      't5',
      'Errand 5',
      kind: 'todo',
      status: 'done',
      completed: DateTime.now(),
    );
    await open(tester, fake);
    await tester.tap(find.byKey(const Key('todo_check_t5')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Errand 5'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.text('Errand 5'), findsNothing);
    expect(find.text('Errand 1'), findsOneWidget);
  });

  testWidgets('fits 320 wide with large text, without animations', (
    tester,
  ) async {
    appMotion.value = MotionLevel.off;
    await open(tester, server(), size: const Size(320, 640), scale: 2);
    await tester.scrollUntilVisible(
      find.byType(SpendingSection),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.takeException(), isNull);
    expect(tester.hasRunningAnimations, isFalse);
  });

  /// A late task, two habits with a time, and a to-do without one.
  FakeServer dayServer() {
    final now = DateTime.now();
    final fake = server();
    fake.bodies['/tasks'] = {
      'items': [
        taskJson(
          'late',
          'Quiz',
          due: DateTime(now.year, now.month, now.day - 1),
        ),
        taskJson('milk', 'Buy milk', kind: 'todo'),
      ],
    };
    fake.bodies['/habits'] = {
      'timezone': 'UTC',
      'items': [
        {...habitJson('sleep', 'Sleep'), 'remind_time': '23:59'},
        {...habitJson('run', 'Run'), 'remind_time': '00:00'},
      ],
    };
    return fake;
  }

  const tiles = TodayArrangement(layout: TodayLayout.tiles);
  const line = TodayArrangement(layout: TodayLayout.line);

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  testWidgets('the layout is stored, and an unknown one is the list', (
    tester,
  ) async {
    final storage = MemoryTokenStorage();
    AuthController controller() {
      final auth = AuthController(
        apiClient: server().client(),
        storage: storage,
      );
      addTearDown(auth.dispose);
      return auth;
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        home: TodayPageSettings(authController: controller()),
      ),
    );
    await tap(tester, 'layout_line');
    expect(find.text('The order follows the clock.'), findsOneWidget);
    expect(find.byType(Switch), findsNothing);
    final kept = jsonDecode((await storage.readLook())!) as Map;
    final values = (kept['values'] as Map).cast<String, String>();
    expect(
      TodayArrangement.read(null, null, values['today_layout']).layout,
      TodayLayout.line,
    );
    expect(
      TodayArrangement.read(null, null, 'rings').layout,
      TodayLayout.list,
    );
    await tap(tester, 'today_reset');
    expect(find.byType(Switch), findsWidgets);
  });

  testWidgets('half tiles share a row, and are wide when alone or large', (
    tester,
  ) async {
    Rect rect(String key) => tester.getRect(find.byKey(Key(key)));
    await open(tester, dayServer(), arrangement: tiles);
    expect(rect('tile_deadline').top, rect('tile_habits').top);
    expect(rect('tile_deadline').width, lessThan(200));

    await open(tester, dayServer(), arrangement: tiles, scale: 1.5);
    expect(rect('tile_deadline').width, greaterThan(300));

    await open(
      tester,
      dayServer(),
      arrangement: const TodayArrangement(
        layout: TodayLayout.tiles,
        hidden: {TodaySection.habits},
      ),
    );
    expect(find.byKey(const Key('tile_habits')), findsNothing);
    expect(rect('tile_deadline').width, greaterThan(300));
  });

  testWidgets('habits and to-dos are ticked in tiles and on the line', (
    tester,
  ) async {
    for (final arrangement in [tiles, line]) {
      final fake = dayServer();
      await open(tester, fake, arrangement: arrangement);
      await tap(tester, 'home_habit_run');
      expect(fake.changes, hasLength(1));
      await tap(tester, 'todo_check_milk');
      expect(fake.changes.last.body, {'status': 'done'});
    }
  });

  testWidgets('the line has late, then by the clock, then what has no time', (
    tester,
  ) async {
    await open(tester, dayServer(), arrangement: line);
    double top(Finder finder) => tester.getTopLeft(finder).dy;
    final order = [
      find.text('Quiz'),
      find.text('Run'),
      find.byKey(const Key('line_now')),
      find.text('Sleep'),
      find.text('No time'),
      find.text('Buy milk'),
    ];
    for (var i = 1; i < order.length; i++) {
      expect(top(order[i - 1]), lessThan(top(order[i])), reason: '$i');
    }
    expect(find.text('Task · late'), findsOneWidget);

    await open(
      tester,
      dayServer(),
      arrangement: const TodayArrangement(
        layout: TodayLayout.line,
        hidden: {TodaySection.habits, TodaySection.tasks},
      ),
    );
    expect(find.text('Run'), findsNothing);
    expect(find.text('Quiz'), findsNothing);
    expect(find.text('Buy milk'), findsOneWidget);
  });

  /// [count] habits with a symbol of their own, and an online event.
  FakeServer manyHabits(int count) {
    final fake = dayServer();
    fake.bodies['/habits'] = {
      'timezone': 'UTC',
      'items': [for (var i = 0; i < count; i++) habitJson('h$i', 'Habit $i')],
    };
    return fake;
  }

  testWidgets('nine habits are three pages in a half tile', (tester) async {
    Rect rect(String key) => tester.getRect(find.byKey(Key(key)));
    final fake = manyHabits(9);
    fake.bodies['/habits'] = {
      'timezone': 'UTC',
      'items': [
        habitJson('done', 'Done', done: [DateTime.now()]),
        for (var i = 0; i < 8; i++) habitJson('h$i', 'Habit $i'),
      ],
    };
    await open(tester, fake, arrangement: tiles);
    expect(rect('tile_habits').width, lessThan(200));
    expect(rect('tile_habits').height, rect('tile_deadline').height);
    final all = find.byWidgetPredicate(
      (widget) => '${widget.key}'.contains('home_habit_'),
      skipOffstage: false,
    );
    expect(all, findsNWidgets(9));
    final height = rect('tile_habits').height;
    // Open ones come first, so the done one is last.
    for (var page = 0; page < 2; page++) {
      await tester.drag(
        find.byKey(Key('home_habit_h${page * 4}')),
        const Offset(-150, 0),
      );
      await tester.pumpAndSettle();
    }
    expect(find.byKey(const Key('home_habit_done')).hitTestable(), findsOne);
    expect(rect('tile_habits').height, height);

    await open(tester, fake, arrangement: tiles, scale: 1.5);
    expect(rect('tile_habits').width, greaterThan(300));
    expect(rect('home_habit_h0').width, greaterThanOrEqualTo(48));
    expect(rect('home_habit_done').top, rect('home_habit_h4').top);
  });

  testWidgets('a tick does not move the habits of a page', (tester) async {
    final fake = manyHabits(9);
    fake.bodies['PUT /habits/h0/days/${isoDay(DateTime.now())}'] = habitJson(
      'h0',
      'Habit 0',
      done: [DateTime.now()],
    );
    await open(tester, fake, arrangement: tiles);
    final before = tester.getTopLeft(find.byKey(const Key('home_habit_h0')));
    await tap(tester, 'home_habit_h0');
    expect(tester.getTopLeft(find.byKey(const Key('home_habit_h0'))), before);
  });

  testWidgets('rows without a time share one left edge', (tester) async {
    final fake = manyHabits(2);
    fake.bodies['/calendar/events'] = {
      'connected': true,
      'items': [
        {
          'id': 'fair',
          'summary': 'Fair',
          'start': isoDay(DateTime.now()),
          'end': isoDay(DateTime.now().add(const Duration(days: 1))),
          'all_day': true,
        },
      ],
    };
    await open(tester, fake, arrangement: line);
    final left = tester.getTopLeft(find.text('Buy milk')).dx;
    expect(tester.getTopLeft(find.text('Habit 0')).dx, left);
    expect(tester.getTopLeft(find.text('Fair')).dx, left);
  });

  testWidgets('a place that is a link shows its host', (tester) async {
    final soon = DateTime.now().add(const Duration(minutes: 5));
    for (final layout in TodayLayout.values) {
      final fake = dayServer();
      fake.bodies['/calendar/events'] = {
        'connected': true,
        'items': [
          {
            'id': 'call',
            'summary': 'Call',
            'start': soon.toIso8601String(),
            'end': soon.add(const Duration(hours: 1)).toIso8601String(),
            'location': 'https://meet.example.com/j/abc?x=1',
          },
        ],
      };
      await open(tester, fake, arrangement: TodayArrangement(layout: layout));
      expect(find.textContaining('meet.example.com'), findsOneWidget);
      expect(find.textContaining('https://'), findsNothing);
    }
  });

  testWidgets('tiles and line fit 320 wide with large text', (tester) async {
    for (final theme in [JarvisTheme.light(), JarvisTheme.dark()]) {
      for (final arrangement in [tiles, line]) {
        await open(
          tester,
          manyHabits(9),
          arrangement: arrangement,
          theme: theme,
          size: const Size(320, 640),
          scale: 2,
        );
        expect(tester.takeException(), isNull);
        await tester.drag(find.byType(ListView).first, const Offset(0, -2000));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('sections are hidden, moved and reset; motion is kept', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final storage = MemoryTokenStorage();
    final auth = AuthController(
      apiClient: server().client(),
      storage: storage,
    );
    addTearDown(auth.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        home: TodayPageSettings(authController: auth),
      ),
    );
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('today_show_schedule')));
    await tester.pumpAndSettle();
    expect(auth.todayArrangement.hidden, {TodaySection.schedule});

    // A screen reader moves a section without the grip.
    final handle = tester.ensureSemantics();
    expect(
      find.semantics.byAction(SemanticsAction.customAction),
      findsWidgets,
    );
    handle.dispose();
    final drag = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('today_grip_schedule'))),
    );
    for (var step = 0; step < 10; step++) {
      await drag.moveBy(const Offset(0, 20));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await drag.up();
    await tester.pumpAndSettle();
    expect(auth.todayArrangement.order.first, isNot(TodaySection.schedule));

    await tester.scrollUntilVisible(
      find.byKey(const Key('today_reset')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.byKey(const Key('motion_off')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('motion_off')));
    await tester.pumpAndSettle();
    expect(appMotion.value, MotionLevel.off);
    final kept = jsonDecode((await storage.readLook())!) as Map;
    expect((kept['values'] as Map)['motion'], 'off');

    await tester.ensureVisible(find.byKey(const Key('today_reset')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('today_reset')));
    await tester.pumpAndSettle();
    expect(auth.todayArrangement.order, TodaySection.values);
    expect(auth.todayArrangement.hidden, isEmpty);
    expect(appMotion.value, MotionLevel.full);
  });
}
