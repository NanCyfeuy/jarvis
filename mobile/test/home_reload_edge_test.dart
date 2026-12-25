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
import 'package:jarvis_mobile/features/home/home_controller.dart';
import 'package:jarvis_mobile/features/home/home_screen.dart';
import 'package:jarvis_mobile/features/tasks/tasks_controller.dart';

const _stamp = '2026-12-01T00:00:00Z';

Map<String, dynamic> _routine({bool enabled = true}) => {
  'id': 'r-1',
  'name': 'Morning Kickoff',
  'trigger_type': 'manual',
  'steps': <Object>[],
  'is_enabled': enabled,
  'created_at': _stamp,
  'updated_at': _stamp,
};

class _Server {
  final Map<String, Object> bodies = {
    '/briefings/today': {
      'id': 'b-1',
      'summary_text': 'Two meetings',
      'highlights': <Object>[],
      'insights': <Object>[],
      'generated_by': 'llm',
    },
    '/calendar/events': {'connected': true, 'items': <Object>[], 'total': 0},
    '/finance/summary': {'month': '2026-12', 'total_expense': 1},
    '/routines': {
      'items': [_routine()],
    },
    'PATCH /routines/r-1': _routine(enabled: false),
  };
  final Set<String> failing = {};

  /// Replies sent as written, for values that `jsonEncode` cannot produce.
  final Map<String, String> raw = {};
  final Map<String, Completer<void>> gates = {};

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path.replaceFirst('/api/v1', '');
    final fails = failing.contains(path);
    final body =
        bodies['${request.method} $path'] ??
        bodies[path] ??
        {'items': <Object>[], 'total': 0};
    final text = jsonEncode(
      fails
          ? {
              'error': {'code': 'DOWN', 'message': '$path is down'},
            }
          : body,
    );
    await gates.remove(path)?.future;
    return http.Response(
      raw[path] ?? text,
      fails ? 503 : 200,
      headers: {'content-type': 'application/json'},
    );
  }
}

class _Scheduler extends InMemoryReminderNotificationScheduler {
  ReminderNotificationPermissionStatus status =
      ReminderNotificationPermissionStatus.denied;

  @override
  ReminderNotificationPermissionStatus get permissionStatus => status;

  @override
  Future<bool> requestPermissionOrOpenSettings() async {
    status = ReminderNotificationPermissionStatus.granted;
    return true;
  }
}

void main() {
  late _Server server;
  late DateTime now;

  setUp(() {
    server = _Server();
    now = DateTime(2026, 12, 1, 23, 0);
  });

  JarvisApiClient api() => JarvisApiClient(
    storage: MemoryTokenStorage(
      initialServerUrl: 'http://192.168.1.5:8000',
      initialAccessToken: 'tok-1',
      initialRefreshToken: 'ref-1',
    ),
    httpClient: MockClient(server.handle),
  );

  HomeController newController() {
    final controller = HomeController(apiClient: api(), clock: () => now);
    addTearDown(controller.dispose);
    return controller;
  }

  test(
    'a failed reload drops only an earlier day briefing and calendar',
    () async {
      final home = newController();
      await home.load();
      server.failing.addAll(['/briefings/today', '/calendar/events']);

      now = DateTime(2026, 12, 1, 23, 59);
      await home.load();
      expect(home.briefing?.summaryText, 'Two meetings');
      expect(home.calendarEvents, isNotNull);

      now = DateTime(2026, 12, 2, 0, 1);
      await home.load();
      expect(home.briefing, isNull);
      expect(home.calendarEvents, isNull);
      expect(home.hasData(HomePart.briefing), isFalse);
      expect(home.failureOf(HomePart.calendar), '/calendar/events is down');
    },
  );

  test('the calendar card lists all-day events first', () async {
    now = DateTime(2026, 12, 1, 9);
    Map<String, dynamic> event(String id, String start, String end, bool day) =>
        {'id': id, 'summary': id, 'start': start, 'end': end, 'all_day': day};
    server.bodies['/calendar/events'] = {
      'connected': true,
      'items': [
        event(
          'timed',
          DateTime(2026, 12, 1, 10).toUtc().toIso8601String(),
          DateTime(2026, 12, 1, 11).toUtc().toIso8601String(),
          false,
        ),
        event('day', '2026-12-01T00:00:00Z', '2026-12-02T00:00:00Z', true),
        event('past', '2026-11-30T00:00:00Z', '2026-12-01T00:00:00Z', true),
      ],
      'total': 3,
    };
    final home = newController();
    await home.load();

    expect(home.todayEvents.map((event) => event.id), ['day', 'timed']);
  });

  test('a category request that fails alone marks only finance', () async {
    server.failing.add('/finance/categories');
    final home = newController();
    await home.load();

    expect(home.financeSummary, isNotNull);
    expect(home.failureOf(HomePart.finance), '/finance/categories is down');
    expect(home.failureOf(HomePart.routines), isNull);
    expect(home.errorMessage, isNull);
  });

  test('an answer that cannot be read is a failure of its part', () async {
    // 1e999 is read as infinity, which has no whole number.
    server.raw['/routines'] =
        '{"items": [{"id": "r-1", "schedule_days": [1e999]}]}';
    final home = newController();
    await home.load();

    expect(home.failureOf(HomePart.routines), isNotNull);
    expect(home.hasRoutines, isFalse);
    expect(home.briefing, isNotNull);
    expect(home.errorMessage, isNull);
  });

  test('a newer load that fails is not replaced by an older answer', () async {
    final home = newController();
    await home.load();
    server.bodies['/finance/summary'] = {'total_expense': 2};
    final gate = server.gates['/finance/summary'] = Completer<void>();
    final older = home.load();
    await pumpEventQueue();
    server.failing.add('/finance/summary');
    await home.load();
    gate.complete();
    await older;

    expect(home.financeSummary?.totalExpense, 1);
    expect(home.failureOf(HomePart.finance), '/finance/summary is down');
    expect(home.isLoading, isFalse);
  });

  test('a retry overtaken by a full load is dropped', () async {
    server.failing.add('/finance/summary');
    final home = newController();
    await home.load();
    server.failing.clear();
    final gate = server.gates['/finance/summary'] = Completer<void>();
    final retry = home.retry(HomePart.finance);
    await pumpEventQueue();
    server.bodies['/finance/summary'] = {'total_expense': 3};
    await home.load();
    expect(home.isRetrying(HomePart.finance), isTrue);
    gate.complete();
    await retry;

    expect(home.financeSummary?.totalExpense, 3);
    expect(home.isRetrying(HomePart.finance), isFalse);
  });

  test('a retry does not undo a routine changed meanwhile', () async {
    final home = newController();
    await home.load();
    server.failing.add('/routines');
    await home.load();
    server.failing.clear();
    final gate = server.gates['/routines'] = Completer<void>();
    final retry = home.retry(HomePart.routines);
    await pumpEventQueue();
    await home.toggleRoutineEnabled(home.routines.single);
    gate.complete();
    await retry;

    expect(home.routines.single.isEnabled, isFalse);
  });

  test('disposing during a load notifies nobody', () async {
    final home = HomeController(apiClient: api(), clock: () => now);
    final gate = server.gates['/finance/summary'] = Completer<void>();
    final load = home.load();
    await pumpEventQueue();
    home.dispose();
    gate.complete();

    await expectLater(load, completes);
  });

  testWidgets('reloading while the server is unreachable shows no part cards', (
    tester,
  ) async {
    final home = HomeController(
      apiClient: JarvisApiClient(
        storage: MemoryTokenStorage(
          initialServerUrl: 'http://192.168.1.5:8000',
          initialAccessToken: 'tok-1',
          initialRefreshToken: 'ref-1',
        ),
        httpClient: MockClient((_) async {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          throw http.ClientException('No route');
        }),
      ),
    );
    addTearDown(home.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: Scaffold(body: HomeScreen(controller: home)),
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(home.errorMessage, isNotNull);
    expect(home.failureOf(HomePart.briefing), home.errorMessage);

    final reload = home.load();
    await tester.pump(const Duration(milliseconds: 50));
    for (final part in HomePart.values) {
      expect(find.byKey(Key('home_error_${part.name}')), findsNothing);
    }
    await tester.pump(const Duration(seconds: 2));
    await reload;
    await tester.pumpAndSettle();
    expect(home.errorMessage, isNotNull);
  });

  testWidgets('Home follows a permission granted while it is shown', (
    tester,
  ) async {
    final tasks = TasksController(
      apiClient: api(),
      notificationScheduler: _Scheduler(),
    );
    addTearDown(tasks.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: Scaffold(
          body: HomeScreen(controller: newController(), tasksController: tasks),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Notifications off'), findsOneWidget);

    await tasks.requestNotificationPermission();
    await tester.pumpAndSettle();

    expect(find.text('Alarms on'), findsOneWidget);
    expect(find.text('Notifications off'), findsNothing);
  });
}
