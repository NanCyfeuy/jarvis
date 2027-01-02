import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/alarms/alarms_screen.dart';
import 'package:jarvis_mobile/features/achievements/achievements_screen.dart';
import 'package:jarvis_mobile/features/all_features/all_features_screen.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/app_lock/app_lock_page.dart';
import 'package:jarvis_mobile/features/calendar/calendar_week_screen.dart';
import 'package:jarvis_mobile/features/cards/decks_screen.dart';
import 'package:jarvis_mobile/features/debts/debts_screen.dart';
import 'package:jarvis_mobile/features/subscriptions/subscriptions_screen.dart';
import 'package:jarvis_mobile/features/finance/finance_shell.dart';
import 'package:jarvis_mobile/features/focus/focus_screen.dart';
import 'package:jarvis_mobile/features/grades/grades_screen.dart';
import 'package:jarvis_mobile/features/habits/habits_screen.dart';
import 'package:jarvis_mobile/features/health/health_screen.dart';
import 'package:jarvis_mobile/features/journal/journal_screen.dart';
import 'package:jarvis_mobile/features/notes/notes_screen.dart';
import 'package:jarvis_mobile/features/search/search_screen.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';
import 'package:jarvis_mobile/features/statistics/statistics_overview_screen.dart';
import 'package:jarvis_mobile/features/tasks/tasks_screen.dart';
import 'package:jarvis_mobile/features/weekly_summary/weekly_summary_screen.dart';

import 'support/fake_server.dart';

void main() {
  tearDown(() => appLanguage.value = AppLanguage.en);

  Future<(FakeServer, AuthController)> pump(
    WidgetTester tester, {
    Map<String, String> look = const {},
  }) async {
    final server = FakeServer()
      ..bodies['/preferences'] = {
        'timezone': 'Asia/Makassar',
        'look': look,
        'updated_at': '2026-12-30T10:00:00Z',
      }
      ..bodies['/tasks'] = {
        'items': [taskJson('t', 'Read chapter 4')],
        'total': 1,
      }
      ..bodies['/focus'] = focusJson(now: DateTime.now())
      ..bodies['/grades'] = gradesJson()
      ..bodies['/weekly-summary'] = emptyWeekJson();
    final client = server.client();
    final auth = AuthController(
      apiClient: client,
      storage: client.storage,
      notificationScheduler: InMemoryReminderNotificationScheduler(),
    );
    addTearDown(auth.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        home: JarvisShell(authController: auth),
      ),
    );
    await tester.pumpAndSettle();
    return (server, auth);
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  testWidgets('a hidden feature leaves the page and nothing else', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const results = ['week', 'alarms', 'achievements', 'statistics'];
    final (server, auth) = await pump(tester, look: {'accent': 'pink'});
    await tap(tester, 'home_open_features');
    await tap(tester, 'features_choose');
    await tap(tester, 'feature_tasks');
    for (final id in results) {
      await tap(tester, 'feature_$id');
    }
    await tap(tester, 'features_choose');
    expect(find.byKey(const Key('feature_tasks')), findsNothing);
    // A group without features has no heading.
    expect(find.text('Results'), findsNothing);
    expect(find.text('5 hidden'), findsOneWidget);
    expect(server.changes.map((change) => change.call).toSet(), {
      'PATCH /preferences',
    });
    expect(server.changes.last.body, {
      'look': {
        'accent': 'pink',
        'hidden_features': 'tasks,week,alarms,achievements,statistics',
      },
    });

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, 'nav_tasks');
    expect(find.text('Read chapter 4'), findsWidgets);

    await tap(tester, 'nav_today');
    await tap(tester, 'home_open_features');
    await tap(tester, 'features_hidden');
    for (final id in results) {
      await tap(tester, 'feature_$id');
    }
    await tap(tester, 'feature_tasks');
    await tap(tester, 'features_choose');
    expect(find.byKey(const Key('feature_tasks')), findsOneWidget);
    expect(find.byKey(const Key('features_hidden')), findsNothing);
    expect(auth.hiddenFeatures, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('everything can be hidden and shown again', (tester) async {
    const ids = [
      'focus', 'grades', 'notes', 'cards', 'calendar', 'tasks', 'classes', //
      'finance', 'debts', 'subscriptions', 'habits', 'workouts', 'journal',
      'health', 'lock', 'week', 'alarms', 'achievements', //
      'statistics',
    ];
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (server, auth) = await pump(
      tester,
      look: {'hidden_features': 'a_later_one,${ids.join(',')}'},
    );
    await tap(tester, 'home_open_features');
    expect(find.textContaining('Every feature is hidden'), findsOneWidget);
    await tap(tester, 'features_hidden');
    await tap(tester, 'feature_notes');
    expect(auth.hiddenFeatures, {'a_later_one', ...ids}..remove('notes'));

    // The next account does not get them.
    server.changes.clear();
    await auth.logout();
    expect(auth.hiddenFeatures, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('hidden achievements still open from the settings', (
    tester,
  ) async {
    await pump(tester, look: {'hidden_features': 'achievements'});
    await tap(tester, 'home_open_settings');
    await tap(tester, 'settings_achievements');
    expect(find.byType(AchievementsScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('every tile leads to its page', (tester) async {
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pump(tester);
    for (final (id, page) in [
      ('focus', FocusScreen),
      ('grades', GradesScreen),
      ('notes', NotesScreen),
      ('cards', DecksScreen),
      ('achievements', AchievementsScreen),
      ('calendar', CalendarWeekScreen),
      ('tasks', TasksScreen),
      ('finance', FinanceShell),
      ('debts', DebtsScreen),
      ('subscriptions', SubscriptionsScreen),
      ('habits', HabitsScreen),
      ('workouts', HabitsScreen),
      ('journal', JournalScreen),
      ('health', HealthScreen),
      ('lock', AppLockPage),
      ('week', WeeklySummaryScreen),
      ('alarms', AlarmsScreen),
      ('statistics', StatisticsOverviewScreen),
    ]) {
      await tester.tap(find.byKey(const Key('nav_today')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('home_open_features')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('feature_$id')));
      await tester.pumpAndSettle();
      expect(find.byType(page).hitTestable(), findsOneWidget, reason: id);
      while (find.byTooltip('Back').hitTestable().evaluate().isNotEmpty) {
        await tester.tap(find.byTooltip('Back').hitTestable().first);
        await tester.pumpAndSettle();
      }
    }
    await tester.pumpWidget(const SizedBox());
  });

  for (final language in AppLanguage.values) {
    testWidgets('fits a small phone with large text in ${language.name}', (
      tester,
    ) async {
      appLanguage.value = language;
      await pump(tester);
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      final date = tester.renderObject<RenderParagraph>(
        find.text(formatLongDay(DateTime.now())),
      );
      expect(date.didExceedMaxLines, isFalse);
      expect(date.maxLines, isNull);
      await tester.tap(find.byKey(const Key('home_open_features')));
      await tester.pumpAndSettle();
      expect(find.byType(AllFeaturesScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tap(tester, 'features_choose');
      await tap(tester, 'feature_focus');
      await tap(tester, 'features_choose');
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(ListView).last, const Offset(0, 2000));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('features_search')));
      await tester.pumpAndSettle();
      expect(find.byType(SearchScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('the tiles of a row are as high, with one size of text', (
    tester,
  ) async {
    await pump(tester);
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await tap(tester, 'home_open_features');
    final rows = find.byType(IntrinsicHeight);
    for (var i = 0; i < rows.evaluate().length; i++) {
      final tiles = find.descendant(
        of: rows.at(i),
        matching: find.byType(InkWell),
      );
      expect({
        for (var j = 0; j < tiles.evaluate().length; j++)
          tester.getSize(tiles.at(j)).height,
      }, hasLength(1));
    }
    expect(
      find.descendant(of: rows, matching: find.byType(FittedBox)),
      findsNothing,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('one switch hides all that is academic', (tester) async {
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (_, auth) = await pump(tester);
    await tap(tester, 'home_open_features');
    expect(find.text('Academic'), findsOneWidget);
    await tap(tester, 'features_choose');
    await tap(tester, 'features_academic');
    expect(auth.hiddenFeatures, {'classes', 'grades', 'cards'});
    await tap(tester, 'features_choose');
    expect(find.text('Academic'), findsNothing);
    expect(find.byKey(const Key('feature_notes')), findsOneWidget);
    await tap(tester, 'features_choose');
    await tap(tester, 'features_academic');
    expect(auth.hiddenFeatures, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });
}
