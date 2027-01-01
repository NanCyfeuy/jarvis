import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/models/event_item.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/calendar/calendar_week_controller.dart';
import 'package:jarvis_mobile/features/calendar/calendar_week_screen.dart';
import 'package:jarvis_mobile/features/classes/class_form_screen.dart';
import 'package:jarvis_mobile/features/classes/classes_controller.dart';
import 'package:jarvis_mobile/features/events/event_form_screen.dart';
import 'package:jarvis_mobile/features/events/events_controller.dart';

import 'support/fake_server.dart';

void main() {
  // A Friday.
  final now = DateTime(2026, 12, 25, 12, 20);
  late FakeServer server;

  setUp(() => server = FakeServer());

  Finder key(String name) => find.byKey(Key(name));

  void setView(WidgetTester tester, Size size, double scale) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<EventsController> openForm(
    WidgetTester tester, {
    Map<String, dynamic>? item,
    DateTime? day,
    Size size = const Size(390, 1400),
    double scale = 1,
    VoidCallback? onChanged,
  }) async {
    setView(tester, size, scale);
    final controller = EventsController(
      apiClient: server.client(),
      onChanged: onChanged,
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => EventFormScreen(
                  controller: controller,
                  item: item == null ? null : EventItem.fromJson(item),
                  day: day,
                  now: () => now,
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return controller;
  }

  Future<void> choose(WidgetTester tester, String row, String option) async {
    await tap(tester, key(row));
    await tap(tester, find.text(option).last);
  }

  group('the form', () {
    testWidgets('stores a new activity at the next hour', (tester) async {
      var changes = 0;
      await openForm(tester, onChanged: () => changes++);
      expect(find.text('Today'), findsOneWidget);
      await tap(tester, key('event_save'));
      expect(find.text('Give it a name.'), findsOneWidget);
      expect(server.changes, isEmpty);

      await tester.enterText(key('event_title'), ' Futsal ');
      await tester.enterText(key('event_place'), 'Hall');
      await choose(tester, 'event_repeat', 'Every 2 weeks');
      await choose(tester, 'event_reminder', '2 hours before');
      await tap(tester, key('event_save'));
      final change = server.changes.single;
      expect(change.call, 'POST /events');
      expect(change.body, {
        'title': 'Futsal',
        'day': '2026-12-25',
        'end_day': '2026-12-25',
        'start_time': '13:00',
        'end_time': '14:00',
        'place': 'Hall',
        'note': '',
        'remind_minutes': 120,
        'repeat': 'weekly',
        'repeat_every': 2,
        'repeat_until': null,
      });
      expect(changes, 1);
      expect(find.byType(EventFormScreen), findsNothing);
    });

    testWidgets('of another day starts in the morning', (tester) async {
      await openForm(tester, day: DateTime(2026, 12, 28));
      expect(find.text('09:00'), findsOneWidget);
      expect(find.text('10:00'), findsOneWidget);
    });

    testWidgets('all day has no times, and rings in the morning', (
      tester,
    ) async {
      await openForm(tester);
      await tester.enterText(key('event_title'), 'Holiday');
      await tap(tester, key('event_all_day'));
      expect(key('event_start'), findsNothing);
      expect(key('event_last_day'), findsOneWidget);
      expect(find.text('On the day at 08:00'), findsOneWidget);
      await tap(tester, key('event_save'));
      final body = server.changes.single.body as Map;
      expect(body['start_time'], isNull);
      expect(body['end_time'], isNull);
      expect(body['remind_minutes'], 0);
    });

    testWidgets('keeps a night and what it cannot offer itself', (
      tester,
    ) async {
      final event = eventJson(
        'e',
        'Night shift',
        DateTime(2026, 12, 28),
        endDay: DateTime(2026, 12, 29),
        start: '22:00',
        end: '02:00',
        remind: 45,
        repeat: 'weekly',
        every: 3,
        until: DateTime(2027, 2, 1),
        sync: 'refused',
        syncError: 'No access',
      );
      await openForm(tester, item: event);
      expect(find.text('Ends on the next day'), findsOneWidget);
      expect(find.text('Every 3 weeks'), findsOneWidget);
      expect(find.textContaining('No access'), findsOneWidget);
      await tap(tester, key('event_save'));
      final change = server.changes.single;
      expect(change.call, 'PATCH /events/e');
      final body = change.body as Map;
      for (final field in [
        'day',
        'end_day',
        'start_time',
        'end_time',
        'remind_minutes',
        'repeat',
        'repeat_every',
        'repeat_until',
      ]) {
        expect(body[field], event[field], reason: field);
      }
    });

    testWidgets('one that repeats no longer has no end', (tester) async {
      await openForm(
        tester,
        item: eventJson(
          'e',
          'Class of art',
          DateTime(2026, 12, 28),
          repeat: 'daily',
          until: DateTime(2027, 1, 5),
        ),
      );
      expect(key('event_until'), findsOneWidget);
      await choose(tester, 'event_repeat', 'Once');
      expect(key('event_until'), findsNothing);
      await tap(tester, key('event_save'));
      final body = server.changes.single.body as Map;
      expect(body['repeat'], isNull);
      expect(body['repeat_until'], isNull);
    });

    testWidgets('asks before it deletes', (tester) async {
      await openForm(
        tester,
        item: eventJson(
          'e',
          'Futsal',
          DateTime(2026, 12, 28),
          repeat: 'weekly',
        ),
      );
      await tap(tester, key('event_delete'));
      expect(server.changes, isEmpty);
      expect(find.textContaining('with all of its times'), findsOneWidget);
      await tap(tester, find.text('Delete').last);
      expect(server.changes.single.call, 'DELETE /events/e');
      expect(find.byType(EventFormScreen), findsNothing);
    });

    testWidgets('stays open with the reason when it was not stored', (
      tester,
    ) async {
      server.failures['/events'] = 'No room';
      await openForm(tester);
      await tester.enterText(key('event_title'), 'Futsal');
      await tap(tester, key('event_save'));
      expect(find.text('No room'), findsOneWidget);
      expect(find.byType(EventFormScreen), findsOneWidget);
    });

    testWidgets('fits a small screen with large text', (tester) async {
      await openForm(
        tester,
        size: const Size(320, 568),
        scale: 2,
        item: eventJson(
          'e',
          'A long name of an activity that takes some lines',
          DateTime(2026, 12, 28),
          endDay: DateTime(2026, 12, 30),
          remind: 1440,
          repeat: 'monthly',
          every: 12,
          until: DateTime(2030, 1, 5),
          sync: 'waiting',
        ),
      );
      await tester.scrollUntilVisible(
        key('event_sync'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('the calendar page', () {
    Map<String, dynamic> entry(Map<String, dynamic> event, DateTime start) => {
      'id': '${event['id']}_1',
      'summary': event['title'],
      'location': event['place'],
      'start': start.toUtc().toIso8601String(),
      'end': start.add(const Duration(hours: 1)).toUtc().toIso8601String(),
      'all_day': false,
      'source': 'jarvis',
      'event': event,
    };

    Future<void> openCalendar(WidgetTester tester, {double scale = 1}) async {
      setView(tester, const Size(390, 1600), scale);
      final api = server.client();
      final classes = ClassesController(
        apiClient: api,
        notificationScheduler: InMemoryReminderNotificationScheduler(),
        clock: () => now,
      );
      final events = EventsController(apiClient: api);
      addTearDown(classes.dispose);
      addTearDown(events.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: CalendarWeekScreen(
            apiClient: api,
            span: CalendarSpan.month,
            classesController: classes,
            eventsController: events,
            now: () => now,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    setUp(() {
      final event = eventJson(
        'e',
        'Futsal',
        DateTime(2026, 12, 25),
        start: '16:00',
        end: '17:00',
        sync: 'waiting',
      );
      server.bodies['/calendar/events'] = <String, Object?>{
        'connected': true,
        'auth_type': 'oauth2',
        'items': [entry(event, DateTime(2026, 12, 25, 16))],
        'total': 1,
        'warning': 'Upstream',
        'warning_code': 'CALENDAR_UPSTREAM_UNAVAILABLE',
      };
    });

    testWidgets('adds an activity to the chosen day, or a class', (
      tester,
    ) async {
      await openCalendar(tester);
      await tap(tester, key('calendar_cell_2026-12-28'));
      await tap(tester, key('calendar_add'));
      await tap(tester, key('calendar_add_event'));
      expect(find.text('Mon 28 Dec'), findsWidgets);
      await tester.enterText(key('event_title'), 'Meeting');
      await tap(tester, key('event_save'));
      expect((server.changes.single.body as Map)['day'], '2026-12-28');
      expect(find.byType(EventFormScreen), findsNothing);

      await tap(tester, key('calendar_add'));
      await tap(tester, key('calendar_add_lesson'));
      expect(find.byType(ClassFormScreen), findsOneWidget);
    });

    testWidgets('opens an own activity to change it', (tester) async {
      await openCalendar(tester);
      expect(find.text('Not in Google Calendar yet'), findsOneWidget);
      expect(find.textContaining('cannot be reached now'), findsOneWidget);
      await tap(tester, find.text('Futsal'));
      expect(find.byType(EventFormScreen), findsOneWidget);
      expect(find.text('Edit activity'), findsOneWidget);
    });

    testWidgets('lists the activities without a connected calendar', (
      tester,
    ) async {
      (server.bodies['/calendar/events']! as Map)
        ..['connected'] = false
        ..['warning'] = null
        ..['warning_code'] = null;
      await openCalendar(tester);
      expect(find.text('Futsal'), findsOneWidget);
    });
  });

  test('the answer with only own activities replaces only those', () {
    CalendarEventItem item(String id, {bool isOwn = false}) =>
        CalendarEventItem.fromJson({
          'id': id,
          'summary': id,
          'start': '2026-12-25T10:00:00Z',
          'end': '2026-12-25T11:00:00Z',
          if (isOwn) 'event': eventJson(id, id, DateTime(2026, 12, 25)),
        });
    final snapshot = CalendarEventsSnapshot(
      connected: true,
      authType: null,
      items: [item('google'), item('old', isOwn: true)],
      total: 2,
      warning: null,
    ).withOwn([item('new', isOwn: true)]);
    expect(snapshot.items.map((item) => item.id), ['google', 'new']);
  });
}
