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
import 'package:jarvis_mobile/features/calendar/calendar_week_controller.dart';
import 'package:jarvis_mobile/features/calendar/calendar_week_screen.dart';
import 'package:jarvis_mobile/features/classes/timetable.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';

const _events = '/calendar/events';
const _conflicts = '/calendar/conflicts';

Map<String, dynamic> _timed(
  String id,
  String title,
  DateTime start,
  DateTime end, {
  String? description,
  String? location,
}) => {
  'id': id,
  'summary': title,
  'description': description,
  'location': location,
  'start': start.toUtc().toIso8601String(),
  'end': end.toUtc().toIso8601String(),
  'all_day': false,
  'source': 'google_calendar',
};

/// An all-day event as the server sends it: midnight in the zone of the user
/// preferences, which may differ from the zone of the device.
Map<String, dynamic> _allDay(
  String id,
  String title,
  String firstDate,
  String endDate,
  String offset,
) => {
  'id': id,
  'summary': title,
  'start': '${firstDate}T00:00:00$offset',
  'end': '${endDate}T00:00:00$offset',
  'all_day': true,
  'source': 'google_calendar',
};

Map<String, dynamic> _list(List<Map<String, dynamic>> items) => {
  'connected': true,
  'auth_type': 'ics_url',
  'items': items,
  'total': items.length,
};

Map<String, dynamic> _overlaps(List<Map<String, dynamic>> items) => {
  'connected': true,
  'has_conflicts': items.isNotEmpty,
  'conflicts': items,
  'total': items.length,
};

class _Server {
  final Map<String, Object> bodies = {
    _events: _list([]),
    _conflicts: _overlaps([]),
    '/dashboard/summary': {
      'today_tasks': <Object>[],
      'overdue_count': 0,
      'upcoming_reminders': <Object>[],
      'pending_approvals_count': 0,
      'active_memories_count': 0,
    },
  };
  final Map<String, String> failures = {};

  /// The next request to a path waits here. Its answer is the one that was
  /// current when the request arrived.
  final Map<String, Completer<void>> gates = {};
  final List<Uri> requests = [];

  List<Uri> to(String path) => requests
      .where((uri) => uri.path == '/api/v1$path')
      // What JARVIS keeps is asked for on its own too, for a quick start.
      .where((uri) => !uri.queryParameters.containsKey('only_own'))
      .toList();

  Future<http.Response> handle(http.Request request) async {
    requests.add(request.url);
    final path = request.url.path.replaceFirst('/api/v1', '');
    final failure = failures[path];
    final text = jsonEncode(
      failure == null
          ? bodies[path] ?? {'items': <Object>[], 'total': 0}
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

  setUp(() => server = _Server());

  MemoryTokenStorage storage() => MemoryTokenStorage(
    initialServerUrl: 'http://192.168.1.5:8000',
    initialAccessToken: 'tok-1',
    initialRefreshToken: 'ref-1',
  );

  void setView(WidgetTester tester, Size size, double scale) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  // Friday.
  final noon = DateTime(2026, 12, 25, 12);

  Future<void> openWeek(
    WidgetTester tester, {
    DateTime? now,
    Size size = const Size(390, 844),
    double scale = 1,
    bool settle = true,
  }) async {
    setView(tester, size, scale);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: CalendarWeekScreen(
          span: CalendarSpan.week,
          apiClient: JarvisApiClient(
            storage: storage(),
            httpClient: MockClient(server.handle),
          ),
          now: () => now ?? noon,
        ),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    }
  }

  Finder day(String date) => find.byKey(Key('calendar_day_$date'));

  Finder inDay(String date, String text) =>
      find.descendant(of: day(date), matching: find.textContaining(text));

  Future<void> tapKey(WidgetTester tester, String key) async {
    final target = find.byKey(Key(key));
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('seven days from today are listed, empty ones too', (
    tester,
  ) async {
    server.bodies[_events] = _list([
      _timed(
        'a',
        'Product sync',
        DateTime(2026, 12, 26, 9),
        DateTime(2026, 12, 26, 10, 30),
        location: 'Room 4',
      ),
    ]);
    await openWeek(tester);

    expect(find.text('25 Dec – 31 Dec 2026'), findsOneWidget);
    for (var d = 25; d <= 31; d++) {
      expect(day('2026-12-$d'), findsOneWidget);
    }
    expect(day('2027-01-01'), findsNothing);
    expect(inDay('2026-12-25', 'Today · Fri 25 Dec'), findsOneWidget);
    expect(inDay('2026-12-26', 'Tomorrow · Sat 26 Dec'), findsOneWidget);
    expect(inDay('2026-12-27', 'Sun 27 Dec'), findsOneWidget);
    expect(inDay('2026-12-25', 'Nothing planned'), findsOneWidget);
    expect(inDay('2026-12-26', 'Nothing planned'), findsNothing);
    expect(inDay('2026-12-26', 'Product sync'), findsOneWidget);
    // The end stands below the start.
    expect(inDay('2026-12-26', '09:00'), findsOneWidget);
    expect(inDay('2026-12-26', '10:30'), findsOneWidget);
    expect(inDay('2026-12-26', 'Room 4'), findsOneWidget);
  });

  testWidgets('a line marks the present time between the events', (
    tester,
  ) async {
    server.bodies[_events] = _list([
      _timed(
        'a',
        'Breakfast',
        DateTime(2026, 12, 25, 8),
        DateTime(2026, 12, 25, 9),
      ),
      _timed(
        'b',
        'Dinner',
        DateTime(2026, 12, 25, 18),
        DateTime(2026, 12, 25, 19),
      ),
    ]);
    await openWeek(tester);
    final line = find.byType(NowLine);
    expect(line, findsOneWidget);
    expect(inDay('2026-12-25', '12:00'), findsOneWidget);
    double top(Finder finder) => tester.getTopLeft(finder).dy;
    expect(top(line), greaterThan(top(find.text('Breakfast'))));
    expect(top(line), lessThan(top(find.text('Dinner'))));
  });

  testWidgets('both requests ask for local midnight to local midnight', (
    tester,
  ) async {
    await openWeek(tester);
    for (final path in [_events, _conflicts]) {
      final query = server.to(path).single.queryParameters;
      expect(
        DateTime.parse(query['time_min']!).toLocal(),
        DateTime(2026, 12, 25),
      );
      expect(
        DateTime.parse(query['time_max']!).toLocal(),
        DateTime(2027, 1, 1),
      );
    }
    expect(server.to(_events).single.queryParameters['max_results'], '250');
  });

  testWidgets('an all-day event stays on its own date in any zone', (
    tester,
  ) async {
    server.bodies[_events] = _list([
      _allDay('east', 'Eastern day', '2026-12-27', '2026-12-28', '+13:00'),
      _allDay('west', 'Western day', '2026-12-28', '2026-12-29', '-11:00'),
      _allDay('trip', 'Long trip', '2026-12-29', '2026-12-31', 'Z'),
    ]);
    await openWeek(tester);

    expect(find.textContaining('Eastern day'), findsOneWidget);
    expect(inDay('2026-12-27', 'Eastern day'), findsOneWidget);
    expect(inDay('2026-12-27', 'All day'), findsOneWidget);
    expect(find.textContaining('Western day'), findsOneWidget);
    expect(inDay('2026-12-28', 'Western day'), findsOneWidget);
    expect(find.textContaining('Long trip'), findsNWidgets(2));
    expect(inDay('2026-12-29', 'Long trip'), findsOneWidget);
    expect(inDay('2026-12-30', 'Long trip'), findsOneWidget);
  });

  testWidgets('an event over midnight is on each of its days', (tester) async {
    server.bodies[_events] = _list([
      _timed(
        'night',
        'Night train',
        DateTime(2026, 12, 26, 22),
        DateTime(2026, 12, 28, 6),
      ),
      _timed(
        'late',
        'Late shift',
        DateTime(2026, 12, 29, 20),
        DateTime(2026, 12, 30),
      ),
    ]);
    await openWeek(tester);

    expect(inDay('2026-12-26', 'From 22:00'), findsOneWidget);
    expect(inDay('2026-12-27', 'All day'), findsOneWidget);
    expect(inDay('2026-12-28', 'Until 06:00'), findsOneWidget);
    expect(find.textContaining('Night train'), findsNWidgets(3));
    expect(inDay('2026-12-29', '20:00'), findsOneWidget);
    expect(inDay('2026-12-29', '00:00'), findsOneWidget);
    expect(find.textContaining('Late shift'), findsOneWidget);
  });

  testWidgets('overlapping events name each other', (tester) async {
    final review = _timed(
      'a',
      'Design review',
      DateTime(2026, 12, 26, 9),
      DateTime(2026, 12, 26, 10),
    );
    final dentist = _timed(
      'b',
      'Dentist',
      DateTime(2026, 12, 26, 9, 30),
      DateTime(2026, 12, 26, 11),
    );
    server.bodies[_events] = _list([review, dentist]);
    server.bodies[_conflicts] = _overlaps([
      {
        'event_a': review,
        'event_b': dentist,
        'overlap_start': dentist['start'],
        'overlap_end': review['end'],
        'overlap_minutes': 30,
      },
    ]);
    await openWeek(tester);

    expect(
      inDay('2026-12-26', 'Overlaps with Dentist, 30 min'),
      findsOneWidget,
    );
    expect(
      inDay('2026-12-26', 'Overlaps with Design review, 30 min'),
      findsOneWidget,
    );
  });

  testWidgets('a failed overlap check keeps the events and can be repeated', (
    tester,
  ) async {
    server.bodies[_events] = _list([
      _timed(
        'a',
        'Product sync',
        DateTime(2026, 12, 25, 15),
        DateTime(2026, 12, 25, 16),
      ),
    ]);
    server.failures[_conflicts] = 'Feed is slow';
    await openWeek(tester);

    expect(find.text('Product sync'), findsOneWidget);
    expect(find.textContaining('Could not check for overlaps'), findsOneWidget);

    server.failures.clear();
    await tapKey(tester, 'calendar_conflicts_retry');
    expect(find.textContaining('Could not check for overlaps'), findsNothing);
    expect(server.to(_events), hasLength(1));
    expect(server.to(_conflicts), hasLength(2));
  });

  testWidgets('failed events show the message and can be repeated', (
    tester,
  ) async {
    server.failures[_events] = 'The calendar link did not return a calendar';
    await openWeek(tester);

    expect(
      find.textContaining('The calendar link did not return a calendar'),
      findsOneWidget,
    );
    expect(find.text('Nothing planned'), findsNothing);

    server.failures.clear();
    await tapKey(tester, 'calendar_events_retry');
    expect(find.textContaining('did not return a calendar'), findsNothing);
    expect(find.text('Nothing planned'), findsNWidgets(7));
  });

  testWidgets('weeks move by seven days and Today returns', (tester) async {
    await openWeek(tester);
    expect(find.byKey(const Key('calendar_week_today')), findsNothing);

    await tapKey(tester, 'calendar_week_next');
    expect(find.text('1 Jan – 7 Jan 2027'), findsOneWidget);
    expect(day('2027-01-07'), findsOneWidget);
    await tapKey(tester, 'calendar_week_today');
    expect(find.text('25 Dec – 31 Dec 2026'), findsOneWidget);
    await tapKey(tester, 'calendar_week_previous');
    expect(find.text('18 Dec – 24 Dec 2026'), findsOneWidget);
    expect(inDay('2026-12-24', 'Yesterday · Thu 24 Dec'), findsOneWidget);
  });

  testWidgets('a range over New Year names both years', (tester) async {
    await openWeek(tester, now: DateTime(2026, 12, 28, 8));
    expect(find.text('28 Dec 2026 – 3 Jan 2027'), findsOneWidget);
  });

  testWidgets('a late answer of another week is dropped', (tester) async {
    server.bodies[_events] = _list([
      _timed(
        'a',
        'Old week event',
        DateTime(2026, 12, 25, 15),
        DateTime(2026, 12, 25, 16),
      ),
    ]);
    final gate = Completer<void>();
    server.gates[_events] = gate;
    await openWeek(tester, settle: false);
    await tester.pump();

    server.bodies[_events] = _list([
      _timed(
        'b',
        'New week event',
        DateTime(2027, 1, 2, 15),
        DateTime(2027, 1, 2, 16),
      ),
    ]);
    await tester.tap(find.byKey(const Key('calendar_week_next')));
    await tester.pumpAndSettle();
    expect(find.text('New week event'), findsOneWidget);

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('New week event'), findsOneWidget);
    expect(find.text('Old week event'), findsNothing);
  });

  testWidgets('without a connection it says where to connect', (tester) async {
    server.bodies[_events] = {
      'connected': false,
      'items': <Object>[],
      'total': 0,
    };
    server.bodies[_conflicts] = {
      'connected': false,
      'has_conflicts': false,
      'conflicts': <Object>[],
      'total': 0,
    };
    await openWeek(tester);
    expect(find.text('No calendar connected'), findsOneWidget);
    expect(find.textContaining('Profile'), findsOneWidget);
    expect(find.text('Nothing planned'), findsNWidgets(7));
  });

  testWidgets('a tap shows the notes of the event', (tester) async {
    server.bodies[_events] = _list([
      _timed(
        'a',
        'Product sync',
        DateTime(2026, 12, 25, 15),
        DateTime(2026, 12, 25, 16),
        description: 'Bring the numbers',
      ),
    ]);
    await openWeek(tester);
    expect(find.textContaining('Bring the numbers'), findsNothing);
    await tester.tap(find.text('Product sync'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Bring the numbers'), findsOneWidget);
  });

  testWidgets('small screen with large text has no overflow and big targets', (
    tester,
  ) async {
    final long = 'Quarterly planning with everybody from three offices ' * 2;
    final a = _timed(
      'a',
      long,
      DateTime(2026, 12, 25, 9),
      DateTime(2026, 12, 26, 10),
      location: long,
    );
    server.bodies[_events] = _list([a]);
    server.bodies[_conflicts] = _overlaps([
      {
        'event_a': a,
        'event_b': a,
        'overlap_start': a['start'],
        'overlap_end': a['end'],
        'overlap_minutes': 1500,
      },
    ]);
    await openWeek(tester, size: const Size(320, 640), scale: 2);
    expect(tester.takeException(), isNull);
    for (final key in ['calendar_week_previous', 'calendar_week_next']) {
      final size = tester.getSize(find.byKey(Key(key)));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }
  });

  testWidgets('a day of the month can be chosen on a small phone with large '
      'text', (tester) async {
    await openWeek(tester, size: const Size(320, 640), scale: 2);
    await tester.ensureVisible(find.byKey(const Key('calendar_span_month')));
    await tester.tap(find.byKey(const Key('calendar_span_month')));
    await tester.pumpAndSettle();
    final day = find.byKey(const Key('calendar_cell_2026-12-26'));
    await tester.ensureVisible(day);
    await tester.tap(day);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  group('from Home', () {
    Future<void> openShell(WidgetTester tester) async {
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
            notificationScheduler: InMemoryReminderNotificationScheduler(),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('the calendar card opens the week', (tester) async {
      await openShell(tester);
      await tapKey(tester, 'home_calendar_week');
      expect(find.byType(CalendarWeekScreen), findsOneWidget);
    });

    testWidgets('the week closes when the session goes away', (tester) async {
      await openShell(tester);
      await tapKey(tester, 'home_calendar_week');
      await tester.pumpWidget(
        MaterialApp(theme: JarvisTheme.dark(), home: const Text('Signed out')),
      );
      await tester.pumpAndSettle();
      expect(find.byType(CalendarWeekScreen), findsNothing);
      expect(find.text('Signed out'), findsOneWidget);
    });

    testWidgets('today leaves out an all-day event of yesterday', (
      tester,
    ) async {
      String date(int offset) {
        final now = DateTime.now();
        return DateTime(
          now.year,
          now.month,
          now.day + offset,
        ).toIso8601String().substring(0, 10);
      }

      server.bodies[_events] = _list([
        _allDay('y', 'Yesterday holiday', date(-1), date(0), 'Z'),
        _allDay('t', 'Today holiday', date(0), date(1), 'Z'),
      ]);
      await openShell(tester);
      expect(find.text('Today holiday'), findsOneWidget);
      expect(find.text('Yesterday holiday'), findsNothing);
    });
  });
}
