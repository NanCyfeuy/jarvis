import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/all_features/all_features_screen.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/app_lock/app_lock_page.dart';
import 'package:jarvis_mobile/features/calendar/calendar_week_screen.dart';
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
import 'package:jarvis_mobile/features/tasks/tasks_screen.dart';
import 'package:jarvis_mobile/features/weekly_summary/weekly_summary_screen.dart';

import 'support/fake_server.dart';

void main() {
  tearDown(() => appLanguage.value = AppLanguage.en);

  Future<void> pump(WidgetTester tester) async {
    final server = FakeServer()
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
  }

  testWidgets('every tile leads to its page', (tester) async {
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pump(tester);
    for (final (id, page) in [
      ('focus', FocusScreen),
      ('grades', GradesScreen),
      ('notes', NotesScreen),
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
      await tester.tap(find.byKey(const Key('features_search')));
      await tester.pumpAndSettle();
      expect(find.byType(SearchScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
