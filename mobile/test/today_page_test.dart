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
        theme: JarvisTheme.light(),
        home: TodayPage(api: api, home: home, onOpen: opened.add),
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
