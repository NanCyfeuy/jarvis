import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/calendar/calendar_labels.dart';
import 'package:jarvis_mobile/features/calendar/calendar_week_controller.dart';
import 'package:jarvis_mobile/features/calendar/calendar_week_screen.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';

const _events = '/calendar/events';
const _conflicts = '/calendar/conflicts';

Map<String, dynamic> _event(
  String id,
  String title, {
  int hour = 15,
  int minutes = 60,
  String? link,
}) {
  final start = DateTime(2026, 12, 25, hour);
  return {
    'id': id,
    'summary': title,
    'start': start.toUtc().toIso8601String(),
    'end': start.add(Duration(minutes: minutes)).toUtc().toIso8601String(),
    'all_day': false,
    'html_link': link,
  };
}

class _Server {
  List<Map<String, dynamic>> events = [];
  List<Map<String, dynamic>> conflicts = [];
  final Map<String, String> failures = {};
  Completer<void>? gate;
  final List<String> requests = [];

  int count(String path) =>
      requests.where((item) => item == '/api/v1$path').length;

  Future<http.Response> handle(http.Request request) async {
    requests.add(request.url.path);
    final path = request.url.path.replaceFirst('/api/v1', '');
    final failure = failures[path];
    final body = failure != null
        ? {
            'error': {'code': 'DOWN', 'message': failure},
          }
        : switch (path) {
            _events => {'connected': true, 'items': events},
            _conflicts => {'connected': true, 'conflicts': conflicts},
            _ => {'items': <Object>[], 'total': 0},
          };
    await gate?.future;
    return http.Response(
      jsonEncode(body),
      failure == null ? 200 : 503,
      headers: {'content-type': 'application/json'},
    );
  }
}

JarvisApiClient _client(_Server server, MemoryTokenStorage storage) =>
    JarvisApiClient(storage: storage, httpClient: MockClient(server.handle));

MemoryTokenStorage _storage() => MemoryTokenStorage(
  initialServerUrl: 'http://localhost:8000',
  initialAccessToken: 'a',
  initialRefreshToken: 'r',
);

void main() {
  late _Server server;

  setUp(() => server = _Server());

  Future<void> open(
    WidgetTester tester, {
    Future<bool> Function(Uri)? openUrl,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: CalendarWeekScreen(
          span: CalendarSpan.week,
          apiClient: _client(server, _storage()),
          now: () => DateTime(2026, 12, 25, 12),
          openUrl: openUrl ?? (_) async => true,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  test('the days of a week are seven midnights in a row', () {
    for (var month = 1; month <= 12; month++) {
      final days = weekDays(DateTime(2027, month, 27));
      expect(days, hasLength(7));
      for (var i = 0; i < 7; i++) {
        expect(days[i], DateTime(2027, month, 27 + i));
        expect(days[i].hour, 0);
      }
    }
  });

  test('an event without duration is on its own day only', () {
    final moment = DateTime(2026, 12, 25);
    final event = CalendarEventItem.fromJson({
      'id': 'a',
      'start': moment.toIso8601String(),
      'end': moment.toIso8601String(),
    });
    expect(event.isOn(moment), isTrue);
    expect(event.isOn(DateTime(2026, 12, 24)), isFalse);
    expect(event.isOn(DateTime(2026, 12, 26)), isFalse);
    expect(dayTimeLabel(event, moment), '00:00');
  });

  testWidgets('a full answer says that only the first events are shown', (
    tester,
  ) async {
    server.events = [for (var i = 0; i < 250; i++) _event('$i', 'Event $i')];
    await open(tester);
    expect(find.text('Only the first 250 events are shown'), findsOneWidget);
  });

  testWidgets('more than three overlaps are counted', (tester) async {
    final main = _event('main', 'Main', hour: 9, minutes: 300);
    final others = [
      for (var i = 0; i < 5; i++) _event('$i', 'Other $i', hour: 10),
    ];
    server.events = [main];
    server.conflicts = [
      for (final other in others)
        {
          'event_a': main,
          'event_b': other,
          'overlap_start': other['start'],
          'overlap_end': other['end'],
          'overlap_minutes': 60,
        },
      {
        'event_a': main,
        'event_b': null,
        'overlap_start': main['start'],
        'overlap_end': main['end'],
        'overlap_minutes': 300,
      },
    ];
    await open(tester);
    expect(find.textContaining('Overlaps with'), findsNWidgets(3));
    expect(find.text('+2 more'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the same failure of both requests is told once', (tester) async {
    server.failures[_events] = 'Server is down';
    server.failures[_conflicts] = 'Server is down';
    await open(tester);
    expect(find.text('Server is down'), findsOneWidget);
    expect(find.byKey(const Key('calendar_conflicts_retry')), findsNothing);

    server.failures.clear();
    await tester.tap(find.byKey(const Key('calendar_events_retry')));
    await tester.pumpAndSettle();
    expect(find.text('Server is down'), findsNothing);
    // Each load asks for the own activities on their own too.
    expect(server.count(_events), 4);
    expect(server.count(_conflicts), 2);
  });

  testWidgets('a failed refresh keeps the events', (tester) async {
    server.events = [_event('a', 'Product sync')];
    await open(tester);
    server.failures[_events] = 'Feed is slow';
    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(find.text('Could not refresh calendar'), findsOneWidget);
    expect(find.text('Product sync'), findsOneWidget);
  });

  testWidgets('closing the screen while a request runs is safe', (
    tester,
  ) async {
    final gate = server.gate = Completer<void>();
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: CalendarWeekScreen(
          span: CalendarSpan.week,
          apiClient: _client(server, _storage()),
        ),
      ),
    );
    await tester.pump();
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    gate.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('only a web link can be opened, and a failure is told', (
    tester,
  ) async {
    server.events = [
      _event('a', 'Unsafe', link: 'javascript:alert(1)'),
      _event('b', 'Safe', hour: 17, link: 'https://calendar.example.com/b'),
    ];
    final opened = <Uri>[];
    await open(
      tester,
      openUrl: (uri) async {
        opened.add(uri);
        return false;
      },
    );

    await tester.tap(find.text('Unsafe'));
    await tester.pumpAndSettle();
    expect(find.text('Open in calendar'), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Safe'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open in calendar'));
    await tester.pumpAndSettle();
    expect(opened.single.toString(), 'https://calendar.example.com/b');
    expect(find.text('Could not open the calendar link'), findsOneWidget);
  });

  testWidgets('a double tap on Week opens one screen', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final storage = _storage();
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: JarvisShell(
          authController: AuthController(
            apiClient: _client(server, storage),
            storage: storage,
          ),
          notificationScheduler: InMemoryReminderNotificationScheduler(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final button = tester.widget<TextButton>(
      find.descendant(
        of: find.byKey(const Key('home_calendar_week')),
        matching: find.byType(TextButton),
      ),
    );
    button.onPressed!();
    button.onPressed!();
    await tester.pumpAndSettle();
    expect(find.byType(CalendarWeekScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(CalendarWeekScreen), findsNothing);
  });
}
