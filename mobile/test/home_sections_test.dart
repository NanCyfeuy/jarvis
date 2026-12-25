import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/home/home_controller.dart';
import 'package:jarvis_mobile/features/home/home_screen.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';

const _stamp = '2026-12-01T00:00:00Z';
const _sections = ['briefing', 'calendar', 'finance', 'routines'];

Map<String, dynamic> _briefing(String text, {int highlights = 2}) => {
  'id': 'b-1',
  'briefing_date': '2026-12-01',
  'summary_text': text,
  'highlights': [for (var i = 1; i <= highlights; i++) 'Highlight $i'],
  'insights': <Object>[],
  'generated_by': 'llm',
  'created_at': _stamp,
  'updated_at': _stamp,
};

Map<String, dynamic> _calendar(String title) => {
  'connected': true,
  'read_only': true,
  'items': [
    {
      'id': 'e-1',
      'summary': title,
      'start': '2026-12-01T02:00:00Z',
      'end': '2026-12-01T03:00:00Z',
      'all_day': false,
      'source': 'ics',
    },
  ],
  'total': 1,
};

Map<String, dynamic> _finance(int expense) => {
  'month': '2026-12',
  'currency': 'IDR',
  'total_expense': expense,
  'total_income': 0,
  'net_cashflow': -expense,
  'budgets': <Object>[],
  'goals': <Object>[],
};

Map<String, dynamic> _routine(String name) => {
  'id': 'r-1',
  'name': name,
  'slug': null,
  'trigger_type': 'manual',
  'steps': <Object>[],
  'is_enabled': true,
  'is_preset': false,
  'created_at': _stamp,
  'updated_at': _stamp,
};

class _Server {
  final Map<String, Object> bodies = {
    '/dashboard/summary': _summary(),
    '/briefings/today': _briefing('Two meetings today'),
    '/calendar/events': _calendar('Product Sync'),
    '/finance/summary': _finance(50000),
    '/routines': {
      'items': [_routine('Morning Kickoff')],
      'total': 1,
    },
    '/routines/presets': {
      'items': [
        {
          'slug': 'evening-review',
          'name': 'Evening Review',
          'description': '',
          'trigger_type': 'manual',
          'steps': <Object>[],
        },
      ],
    },
  };

  static Map<String, dynamic> _summary({
    List<Object> tasks = const [],
    List<Object> reminders = const [],
  }) => {
    'today_tasks': tasks,
    'overdue_count': tasks.length,
    'upcoming_reminders': reminders,
    'pending_approvals_count': 0,
    'active_memories_count': 0,
  };

  /// Paths that answer with 503 and this message.
  final Map<String, String> failures = {};

  /// The next request to a path waits here before it is answered. The answer is
  /// the one that was current when the request arrived.
  final Map<String, Completer<void>> gates = {};
  final List<String> calls = [];

  int count(String call) => calls.where((item) => item == call).length;

  void failSections() {
    failures['/briefings/today'] = 'Briefing is down';
    failures['/calendar/events'] = 'Calendar is down';
    failures['/finance/summary'] = 'Finance is down';
    failures['/routines'] = 'Routines are down';
  }

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path.replaceFirst('/api/v1', '');
    calls.add('${request.method} $path');
    final failure = failures[path];
    final body =
        bodies['${request.method} $path'] ??
        bodies[path] ??
        {'items': <Object>[], 'total': 0};
    final text = jsonEncode(
      failure == null
          ? body
          : {
              'error': {'code': 'DOWN', 'message': failure, 'details': {}},
            },
    );
    await gates.remove(path)?.future;
    return http.Response(
      text,
      failure == null ? 200 : 503,
      headers: {'content-type': 'application/json'},
    );
  }
}

void main() {
  late _Server server;
  late InMemoryReminderNotificationScheduler alarms;

  setUp(() {
    server = _Server();
    alarms = InMemoryReminderNotificationScheduler();
  });

  MemoryTokenStorage storage() => MemoryTokenStorage(
    initialServerUrl: 'http://192.168.1.5:8000',
    initialAccessToken: 'tok-1',
    initialRefreshToken: 'ref-1',
  );

  HomeController newController() {
    final controller = HomeController(
      apiClient: JarvisApiClient(
        storage: storage(),
        httpClient: MockClient(server.handle),
      ),
      // On the day of the calendar fixture, in any zone.
      clock: () => DateTime.utc(2026, 12, 1, 2).toLocal(),
    );
    addTearDown(controller.dispose);
    return controller;
  }

  void setView(WidgetTester tester, Size size, double scale) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  Future<HomeController> openHome(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double scale = 1,
  }) async {
    setView(tester, size, scale);
    final controller = newController();
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: Scaffold(body: HomeScreen(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  Future<void> openShell(
    WidgetTester tester, {
    ReminderNotificationScheduler? scheduler,
  }) async {
    setView(tester, const Size(390, 844), 1);
    final tokens = storage();
    final api = JarvisApiClient(
      storage: tokens,
      httpClient: MockClient(server.handle),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: JarvisShell(
          authController: AuthController(apiClient: api, storage: tokens),
          notificationScheduler: scheduler ?? alarms,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder errorCard(String section) => find.byKey(Key('home_error_$section'));

  Finder inCard(String section, String text) => find.descendant(
    of: errorCard(section),
    matching: find.textContaining(text),
  );

  Future<void> tapKey(WidgetTester tester, String key) async {
    final target = find.byKey(Key(key));
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('each part that fails says so and the others stay', (
    tester,
  ) async {
    server.failSections();
    final home = await openHome(tester);

    expect(inCard('briefing', 'Briefing is down'), findsOneWidget);
    expect(inCard('calendar', 'Calendar is down'), findsOneWidget);
    expect(inCard('finance', 'Finance is down'), findsOneWidget);
    expect(inCard('routines', 'Routines are down'), findsOneWidget);
    expect(find.text('No routines configured yet.'), findsNothing);
    expect(home.errorMessage, isNull);

    await tester.pumpWidget(const SizedBox());
    server.failures.clear();
    server.failures['/calendar/events'] = 'Calendar is down';
    await openHome(tester);
    expect(errorCard('calendar'), findsOneWidget);
    for (final section in ['briefing', 'finance', 'routines']) {
      expect(errorCard(section), findsNothing);
    }
    expect(find.text('Two meetings today'), findsOneWidget);
    expect(find.text('Morning Kickoff'), findsOneWidget);
  });

  testWidgets('a calendar that is not connected and no briefing are no errors', (
    tester,
  ) async {
    server.bodies['/calendar/events'] = {
      'connected': false,
      'items': <Object>[],
      'total': 0,
    };
    server.bodies['/briefings/today'] = _briefing('');
    await openHome(tester);

    expect(find.byKey(const Key('home_calendar_card')), findsNothing);
    expect(find.byKey(const Key('home_daily_briefing_card')), findsNothing);
    for (final section in _sections) {
      expect(errorCard(section), findsNothing);
    }
  });

  testWidgets('retry loads only the part that failed', (tester) async {
    server.failSections();
    await openHome(tester);
    server.failures.remove('/finance/summary');
    server.calls.clear();
    await tapKey(tester, 'home_retry_finance');

    expect(server.calls.toSet(), {
      'GET /finance/summary',
      'GET /finance/categories',
    });
    expect(errorCard('finance'), findsNothing);
    expect(find.byKey(const Key('home_finance_card')), findsOneWidget);
    expect(errorCard('calendar'), findsOneWidget);
  });

  testWidgets('a retry that is running cannot be started again', (
    tester,
  ) async {
    server.failSections();
    await openHome(tester);
    server.calls.clear();
    final gate = server.gates['/calendar/events'] = Completer<void>();
    final retry = find.byKey(const Key('home_retry_calendar'));
    await tester.ensureVisible(retry);
    await tester.pump();
    await tester.tap(retry);
    await tester.pump();
    await tester.tap(retry, warnIfMissed: false);
    await tester.pump();
    gate.complete();
    await tester.pumpAndSettle();

    expect(server.count('GET /calendar/events'), 1);
    expect(inCard('calendar', 'Calendar is down'), findsOneWidget);
  });

  testWidgets('a failed reload keeps what is on the screen', (tester) async {
    final home = await openHome(tester);
    server.failSections();
    await home.load();
    await tester.pumpAndSettle();

    expect(find.text('Two meetings today'), findsOneWidget);
    expect(find.text('Product Sync'), findsOneWidget);
    expect(find.byKey(const Key('home_finance_card')), findsOneWidget);
    expect(find.text('Morning Kickoff'), findsOneWidget);
    for (final section in _sections) {
      expect(errorCard(section), findsOneWidget);
    }

    server.failures.clear();
    await home.load();
    await tester.pumpAndSettle();
    for (final section in _sections) {
      expect(errorCard(section), findsNothing);
    }
  });

  testWidgets('a failing summary does not empty the other parts', (
    tester,
  ) async {
    server.failures['/dashboard/summary'] = 'Summary is down';
    final home = await openHome(tester);

    expect(home.errorMessage, 'Summary is down');
    expect(find.text('Two meetings today'), findsOneWidget);
    expect(find.text('Product Sync'), findsOneWidget);
    expect(find.text('Morning Kickoff'), findsOneWidget);
  });

  testWidgets('the same failure everywhere is told once', (tester) async {
    for (final path in [
      '/dashboard/summary',
      '/actions',
      '/briefings/today',
      '/calendar/events',
      '/finance/summary',
      '/finance/categories',
      '/routines',
      '/routines/presets',
    ]) {
      server.failures[path] = 'Database is down';
    }
    await openHome(tester);

    expect(find.textContaining('Database is down'), findsOneWidget);
    expect(find.text('No routines configured yet.'), findsNothing);
  });

  testWidgets('installing a preset keeps the list when its reload fails', (
    tester,
  ) async {
    await openHome(tester);
    server.failures['/routines'] = 'Routines are down';
    await tapKey(tester, 'home_routine_install_evening-review');

    expect(find.text('Morning Kickoff'), findsOneWidget);
    expect(inCard('routines', 'Routines are down'), findsOneWidget);
  });

  test('an older reload does not replace a newer one', () async {
    final home = newController();
    await home.load();
    final gate = server.gates['/finance/summary'] = Completer<void>();
    final older = home.load();
    await pumpEventQueue();
    server.bodies['/finance/summary'] = _finance(99000);
    await home.load();
    expect(home.financeSummary?.totalExpense, 99000);
    gate.complete();
    await older;

    expect(home.financeSummary?.totalExpense, 99000);
    expect(home.isLoading, isFalse);
  });

  test('a reload does not undo a refreshed briefing', () async {
    final home = newController();
    await home.load();
    server.bodies['POST /briefings/today/refresh'] = _briefing('Fresh text');
    final gate = server.gates['/briefings/today'] = Completer<void>();
    final reload = home.load();
    await pumpEventQueue();
    await home.refreshBriefing();
    expect(home.briefing?.summaryText, 'Fresh text');
    gate.complete();
    await reload;

    expect(home.briefing?.summaryText, 'Fresh text');
  });

  testWidgets('all highlights of the briefing can be read', (tester) async {
    server.bodies['/briefings/today'] = _briefing('Busy day', highlights: 5);
    await openHome(tester);
    expect(find.text('Highlight 3'), findsOneWidget);
    expect(find.text('Highlight 4'), findsNothing);

    expect(find.text('Show all (5)'), findsOneWidget);
    await tapKey(tester, 'home_briefing_highlights_toggle');
    expect(find.text('Highlight 5'), findsOneWidget);
    expect(find.text('Show less'), findsOneWidget);
    await tapKey(tester, 'home_briefing_highlights_toggle');
    expect(find.text('Highlight 4'), findsNothing);

    await tester.pumpWidget(const SizedBox());
    server.bodies['/briefings/today'] = _briefing('Calm day', highlights: 3);
    await openHome(tester);
    expect(
      find.byKey(const Key('home_briefing_highlights_toggle')),
      findsNothing,
    );
  });

  testWidgets('reminders and overdue tasks name their day', (tester) async {
    final now = DateTime.now();
    String at(int days, int hour, int minute) => DateTime(
      now.year,
      now.month,
      now.day + days,
      hour,
      minute,
    ).toUtc().toIso8601String();
    server.bodies['/dashboard/summary'] = _Server._summary(
      tasks: [
        {
          'id': 't-1',
          'title': 'Pay rent',
          'status': 'todo',
          'priority': 'high',
          'due_at': at(-1, 14, 5),
          'created_at': _stamp,
          'updated_at': _stamp,
        },
      ],
      reminders: [
        {
          'id': 'm-1',
          'title': 'Call mom',
          'remind_at': at(1, 8, 0),
          'status': 'scheduled',
          'next_occurrences': [at(1, 8, 0)],
          'created_at': _stamp,
          'updated_at': _stamp,
        },
      ],
    );
    await openHome(tester);

    expect(find.textContaining('Tomorrow 08:00'), findsOneWidget);
    expect(find.text('Overdue · Yesterday 14:05'), findsOneWidget);
    expect(find.textContaining('Local Sync'), findsNothing);
  });

  testWidgets('pulling Home down also reads the reminders for the alarms', (
    tester,
  ) async {
    await openShell(tester);
    final at = DateTime.now().toUtc().add(const Duration(hours: 5));
    server.bodies['/reminders'] = {
      'items': [
        {
          'id': 'm-9',
          'title': 'Added elsewhere',
          'remind_at': at.toIso8601String(),
          'status': 'scheduled',
          'next_occurrences': [at.toIso8601String()],
          'created_at': _stamp,
          'updated_at': _stamp,
        },
      ],
      'total': 1,
    };
    expect(alarms.scheduled, isEmpty);
    server.calls.clear();
    await tester.fling(
      find.byKey(const Key('home_daily_briefing_card')),
      const Offset(0, 400),
      1000,
    );
    await tester.pumpAndSettle();

    expect(alarms.scheduled.keys, ['m-9']);
    expect(server.count('GET /dashboard/summary'), 1);
    expect(server.count('GET /reminders'), 1);
  });

  testWidgets('Home tells whether alarms can ring', (tester) async {
    await openShell(tester);
    expect(find.text('Alarms on'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await openShell(tester, scheduler: _DeniedScheduler());
    expect(find.text('Notifications off'), findsOneWidget);
    expect(find.text('Alarms on'), findsNothing);
  });

  testWidgets('every button on Home is large enough to touch', (tester) async {
    server.bodies['/briefings/today'] = _briefing('Busy day', highlights: 5);
    server.failures['/calendar/events'] = 'Calendar is down';
    await openShell(tester);

    for (final key in [
      'home_slot_status_pill',
      'home_briefing_refresh_button',
      'home_briefing_highlights_toggle',
      'home_retry_calendar',
      'home_finance_budget_btn',
      'home_finance_add_btn',
      'home_finance_scan_btn',
      'home_finance_history_btn',
      'home_routines_new_btn',
      'home_routine_toggle_r-1',
      'home_routine_run_r-1',
      'home_routine_delete_r-1',
      'home_routine_install_evening-review',
    ]) {
      final size = tester.getSize(find.byKey(Key(key)));
      expect(size.height, greaterThanOrEqualTo(48), reason: key);
      expect(size.width, greaterThanOrEqualTo(48), reason: key);
    }
  });

  testWidgets('every failure fits 320x640 with text scale 2.0', (
    tester,
  ) async {
    final home = await openHome(tester, size: const Size(320, 640), scale: 2);
    server.failSections();
    server.failures['/dashboard/summary'] =
        'The database did not answer in time. ' * 4;
    await home.load();
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    for (final section in _sections) {
      final retry = find.byKey(Key('home_retry_$section'));
      await tester.ensureVisible(retry);
      await tester.pumpAndSettle();
      expect(tester.getRect(retry).right, lessThanOrEqualTo(320));
    }
    expect(tester.takeException(), isNull);
  });
}

class _DeniedScheduler extends InMemoryReminderNotificationScheduler {
  @override
  ReminderNotificationPermissionStatus get permissionStatus =>
      ReminderNotificationPermissionStatus.denied;
}
