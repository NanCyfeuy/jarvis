import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/background/proactive_sync_service.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/models/weekly_summary.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/notifications/routine_alerts.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/core/utils/currency_formatter.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/home/home_controller.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';
import 'package:jarvis_mobile/features/weekly_summary/weekly_summary_controller.dart';
import 'package:jarvis_mobile/features/weekly_summary/weekly_summary_screen.dart';
import 'package:timezone/data/latest.dart' as tz_data;

import 'support/fake_server.dart';
import 'support/today_page.dart';

void main() {
  tz_data.initializeTimeZones();
  late FakeServer server;
  late InMemoryReminderNotificationScheduler alarms;
  // A Saturday.
  var now = DateTime(2026, 12, 26, 9);

  setUp(() {
    server = FakeServer();
    alarms = InMemoryReminderNotificationScheduler();
    now = DateTime(2026, 12, 26, 9);
  });
  tearDown(() => appLanguage.value = AppLanguage.en);

  WeeklySummaryController build() {
    final controller = WeeklySummaryController(
      apiClient: server.client(),
      notificationScheduler: alarms,
      clock: () => now,
    );
    addTearDown(controller.dispose);
    return controller;
  }

  Future<void> pump(
    WidgetTester tester,
    WeeklySummaryController controller,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        home: WeeklySummaryScreen(controller: controller),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Weeks that were asked for, null for the present one.
  List<String?> weeks() => [
    for (final uri in server.reads)
      if (uri.path.endsWith('/weekly-summary')) uri.queryParameters['week'],
  ];

  /// The sentence the page starts with.
  String story(WidgetTester tester) => tester
      .widget<Text>(find.byKey(const Key('week_story')))
      .textSpan!
      .toPlainText()
      .replaceAll('\u00a0', ' ');

  group('the page', () {
    testWidgets('tells what was done and what comes', (tester) async {
      server.bodies['/weekly-summary'] = weekJson();
      final controller = build()..showPresentWeek();
      await pump(tester, controller);
      for (final text in [
        '21 Dec – 27 Dec 2026',
        '2 due next week',
        '2 of 3',
        'Missed: Pull',
        '86%',
        'Most regular: Read',
        'IDR 312,000',
        'Most on Saturday. Largest category: Food',
        'Lab report',
        'Tuesday',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(
        story(tester),
        endsWith(
          'ou finished 9 tasks, trained 2 times, and kept 86% of your habits.',
        ),
      );
      final saturday = find.byTooltip('Saturday: IDR 180,000');
      await tester.ensureVisible(saturday);
      await tester.pumpAndSettle();
      await tester.tap(saturday);
      await tester.pump();
      expect(find.text('Saturday: IDR 180,000'), findsOneWidget);
    });

    testWidgets('hides the amounts, also those of the bars', (tester) async {
      addTearDown(() => amountsHidden.value = false);
      amountsHidden.value = true;
      server.bodies['/weekly-summary'] = weekJson();
      await pump(tester, build()..showPresentWeek());
      // The total and the scale of the bars.
      expect(find.text('IDR $hiddenAmount'), findsNWidgets(2));
      expect(
        find.byTooltip('Saturday: IDR $hiddenAmount', skipOffstage: false),
        findsOneWidget,
      );
      expect(find.textContaining(RegExp(r'IDR -?\d')), findsNothing);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Tooltip &&
              (widget.message ?? '').contains(RegExp(r'IDR -?\d')),
        ),
        findsNothing,
      );
    });

    testWidgets('leaves out what has no data', (tester) async {
      server.bodies['/weekly-summary'] = weekJson(
        tasks: null,
        habits: null,
        expenses: null,
        nextWeek: const [],
        workouts: {'done': 0, 'planned': 0, 'extra': 2, 'missed': <String>[]},
      );
      await pump(tester, build()..showPresentWeek());
      expect(find.text('Workouts'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(story(tester), endsWith('ou trained 2 times.'));
      for (final text in ['Tasks finished', 'Habits', 'Expenses']) {
        expect(find.text(text), findsNothing);
      }
      expect(find.text('Next week'), findsNothing);
    });

    testWidgets('greets someone who has nothing yet', (tester) async {
      server.bodies['/weekly-summary'] = emptyWeekJson();
      await pump(tester, build()..showPresentWeek());
      expect(find.text('Nothing here yet'), findsOneWidget);
      server.bodies['/weekly-summary'] = emptyWeekJson(
        start: DateTime(2026, 12, 14),
      );
      await tester.tap(find.byKey(const Key('week_previous')));
      await tester.pumpAndSettle();
      expect(find.text('Nothing was recorded'), findsOneWidget);
    });

    testWidgets('goes to earlier weeks and back', (tester) async {
      server.bodies['/weekly-summary'] = weekJson();
      await pump(tester, build()..showPresentWeek());
      IconButton next() => tester.widget(find.byKey(const Key('week_next')));
      expect(next().onPressed, isNull);

      server.bodies['/weekly-summary'] = weekJson(
        start: DateTime(2026, 12, 14),
      );
      await tester.tap(find.byKey(const Key('week_previous')));
      await tester.pumpAndSettle();
      expect(find.text('14 Dec – 20 Dec 2026'), findsOneWidget);
      // The week after it is the present one.
      expect(find.text('2 due this week'), findsOneWidget);
      expect(find.text('This week'), findsOneWidget);
      expect(next().onPressed, isNotNull);

      await tester.tap(find.byKey(const Key('week_pick')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('10'));
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(weeks(), [null, '2026-12-14', '2026-12-07']);
    });

    testWidgets('says what failed and tries again', (tester) async {
      server.failures['/weekly-summary'] = 'Down for a moment';
      await pump(tester, build()..showPresentWeek());
      expect(find.text('Down for a moment'), findsOneWidget);
      server.failures.clear();
      server.bodies['/weekly-summary'] = weekJson();
      await tester.tap(find.byKey(const Key('week_retry')));
      await tester.pumpAndSettle();
      expect(find.text('Tasks finished'), findsOneWidget);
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
        for (final body in [weekJson(), emptyWeekJson()]) {
          server.bodies['/weekly-summary'] = body;
          await pump(tester, build()..showPresentWeek());
          await tester.drag(
            find.byType(Scrollable).first,
            const Offset(0, -2000),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      });
    }
  });

  test('last week is the one of the latest Sunday', () async {
    server.bodies['/weekly-summary'] = weekJson();
    final controller = build();
    for (final (day, monday) in [
      (26, '2026-12-14'),
      (27, '2026-12-21'),
      (28, '2026-12-21'),
    ]) {
      now = DateTime(2026, 12, day, 9);
      await controller.showLastWeek();
      expect(weeks().last, monday);
    }
  });

  test('only the answer for the week chosen last counts', () async {
    server.bodies['/weekly-summary'] = weekJson();
    final controller = build();
    final first = controller.showPresentWeek();
    await controller.showWeekOf(DateTime(2026, 12, 16));
    await first;
    expect(controller.summary, isNotNull);
    expect(weeks(), hasLength(2));
  });

  test('a week is read from the server as it is', () {
    final week = WeeklySummary.fromJson(weekJson());
    expect((week.tasks?.done, week.tasks?.dueNext), (9, 2));
    expect(week.expenses?.days, hasLength(7));
    expect(week.isPresent, isTrue);
    expect(week.isEmpty, isFalse);
    expect(WeeklySummary.fromJson(emptyWeekJson()).isEmpty, isTrue);
  });

  for (final (day, isShown) in [(26, false), (27, true), (28, true)]) {
    testWidgets(
      'Today ${isShown ? 'leads' : 'does not lead'} there on the $day',
      (tester) async {
        final api = server.client();
        final home = HomeController(apiClient: api);
        addTearDown(home.dispose);
        final opened = <String>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: JarvisTheme.light(),
            home: TodayPage(
              api: api,
              home: home,
              onOpen: opened.add,
              clock: () => DateTime(2026, 12, day, 9),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final row = find.byKey(const Key('home_week'), skipOffstage: false);
        expect(row, isShown ? findsOneWidget : findsNothing);
        if (isShown) {
          await tester.ensureVisible(row);
          await tester.pumpAndSettle();
          await tester.tap(row);
          expect(opened, ['week']);
        }
      },
    );
  }

  group('the notification', () {
    test('is off until the user wants it, and stays on', () async {
      final api = server.client();
      final first = WeeklySummaryController(
        apiClient: api,
        notificationScheduler: alarms,
        clock: () => now,
      );
      addTearDown(first.dispose);
      await first.useTimezone('Asia/Jakarta');
      expect(first.isNoticeOn, isFalse);
      expect(alarms.weeklyAlerts, isEmpty);

      await first.setNotice(true);
      final alert = alarms.weeklyAlerts.single;
      expect(alert.weekday, DateTime.sunday);
      expect(alert.repeats, isTrue);
      expect(alert.firstTime.location.name, 'Asia/Jakarta');
      expect((alert.firstTime.day, alert.firstTime.hour), (27, 17));

      // As after a new start of the app.
      alarms.weeklyAlerts = const [];
      final second = WeeklySummaryController(
        apiClient: api,
        notificationScheduler: alarms,
        clock: () => now,
      );
      addTearDown(second.dispose);
      await second.useTimezone('Asia/Tokyo');
      expect(second.isNoticeOn, isTrue);
      expect(alarms.weeklyAlerts.single.firstTime.location.name, 'Asia/Tokyo');

      await second.setNotice(false);
      expect(alarms.weeklyAlerts, isEmpty);
    });

    test('skips a Sunday on which it is past five', () {
      final alert = planWeeklyAlert('UTC', DateTime.utc(2026, 12, 27, 17));
      expect(alert.firstTime, DateTime.utc(2027, 1, 3, 17));
    });

    testWidgets('is switched on at the end of the page', (tester) async {
      server.bodies['/weekly-summary'] = weekJson();
      final controller = build()..showPresentWeek();
      await pump(tester, controller);
      final notice = find.byKey(const Key('week_notice'));
      await tester.scrollUntilVisible(notice, 200);
      await tester.tap(notice);
      await tester.pumpAndSettle();
      expect(controller.isNoticeOn, isTrue);
      expect(alarms.weeklyAlerts, hasLength(1));
    });

    testWidgets('opens the page when it is touched', (tester) async {
      server.bodies['/weekly-summary'] = weekJson();
      final api = server.client();
      final auth = AuthController(
        apiClient: api,
        storage: api.storage,
        notificationScheduler: alarms,
        backgroundSyncScheduler: InMemoryBackgroundSyncScheduler(),
      );
      addTearDown(auth.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          home: JarvisShell(authController: auth),
        ),
      );
      await tester.pumpAndSettle();
      weeklySummaryIsWanted.value = true;
      await tester.pumpAndSettle();
      expect(find.byType(WeeklySummaryScreen), findsOneWidget);
    });
  });
}
