import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/models/class_item.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/notifications/routine_alerts.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/calendar/calendar_week_controller.dart';
import 'package:jarvis_mobile/features/calendar/calendar_week_screen.dart';
import 'package:jarvis_mobile/features/classes/classes_controller.dart';
import 'package:jarvis_mobile/features/classes/classes_screen.dart';
import 'package:jarvis_mobile/features/home/home_controller.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';
import 'package:jarvis_mobile/features/tasks/task_labels.dart';
import 'package:jarvis_mobile/features/tasks/tasks_controller.dart';
import 'package:timezone/data/latest.dart' as tz_data;

import 'support/fake_server.dart';
import 'support/today_page.dart';

void main() {
  tz_data.initializeTimeZones();
  // A Saturday.
  final now = DateTime(2026, 12, 26, 9);
  late FakeServer server;
  late InMemoryReminderNotificationScheduler alarms;

  setUp(() {
    server = FakeServer();
    alarms = InMemoryReminderNotificationScheduler();
  });

  void classes(
    List<Map<String, dynamic>> items, {
    List<Map<String, dynamic>> semesters = const [],
  }) => server.bodies['/classes'] = {
    'timezone': 'Asia/Makassar',
    'semesters': semesters,
    'items': items,
  };

  final coming = semesterJson(
    's6',
    'Semester 6',
    DateTime(2027, 2, 8),
    DateTime(2027, 6, 18),
    remind: 30,
  );
  final over = semesterJson(
    's5',
    'Semester 5',
    DateTime(2026, 8, 31),
    DateTime(2026, 12, 18),
  );
  Map<String, dynamic> inComing(String id, String course, int weekday) =>
      classJson(
        id,
        course,
        weekday,
        remind: 30,
        since: DateTime(2027, 2, 8),
        until: DateTime(2027, 6, 18),
        semester: 's6',
        follows: true,
      );
  Map<String, dynamic> inOver(String id, String course, int weekday) =>
      classJson(
        id,
        course,
        weekday,
        since: DateTime(2026, 8, 31),
        until: DateTime(2026, 12, 18),
        semester: 's5',
      );

  ClassesController controller({List<String> taskCourses = const []}) {
    final controller = ClassesController(
      apiClient: server.client(),
      notificationScheduler: alarms,
      taskCourses: () => taskCourses,
      clock: () => now,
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

  Future<ClassesController> open(
    WidgetTester tester, {
    Size size = const Size(390, 1100),
    double scale = 1,
    List<String> taskCourses = const [],
    Widget Function(ClassesController controller)? page,
  }) async {
    setView(tester, size, scale);
    final opened = controller(taskCourses: taskCourses);
    await opened.load();
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: page?.call(opened) ?? ClassesScreen(controller: opened),
      ),
    );
    await tester.pumpAndSettle();
    return opened;
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final target = find.byKey(Key(key));
    if (target.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        target,
        200,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  group('reminders', () {
    // 09:00 on Saturday in Makassar.
    final moment = DateTime.utc(2026, 12, 26, 1);

    List<RepeatingAlert> plan(List<Map<String, dynamic>> items) =>
        planClassAlerts(
          items.map(ClassItem.fromJson).toList(),
          'Asia/Makassar',
          moment,
        );

    test('ring every week, minutes before the start', () {
      final alert = plan([
        classJson('c', 'Physics', DateTime.monday, remind: 15),
        classJson('quiet', 'Ethics', DateTime.monday),
      ]).single;
      expect(alert.repeats, isTrue);
      expect(alert.weekday, DateTime.monday);
      expect(alert.firstTime.toUtc(), DateTime.utc(2026, 12, 27, 23, 45));
      expect(alert.payload, 'class:c');
      expect(alert.body, 'Starts at 08:00');
    });

    test('can ring on the evening before', () {
      final alert = plan([
        classJson(
          'c',
          'Physics',
          DateTime.sunday,
          start: '00:20',
          end: '02:00',
          remind: 30,
        ),
      ]).single;
      expect(alert.weekday, DateTime.saturday);
      expect(alert.firstTime.toUtc(), DateTime.utc(2026, 12, 26, 15, 50));
    });

    test('skip a time that has passed today', () {
      // The class starts at 09:10, its reminder was at 08:55.
      final alert = plan([
        classJson(
          'c',
          'Physics',
          DateTime.saturday,
          start: '09:10',
          remind: 15,
        ),
      ]).single;
      expect(alert.firstTime.toUtc(), DateTime.utc(2027, 1, 2, 0, 55));
    });

    test('begin with the first day of the semester', () {
      final alerts = plan([
        inComing('c', 'Physics', DateTime.wednesday),
        inOver('old', 'Ethics', DateTime.monday),
      ]);
      expect(alerts.every((alert) => alert.payload == 'class:c'), isTrue);
      expect(alerts.first.firstTime.toUtc(), DateTime.utc(2027, 2, 9, 23, 30));
      expect(alerts.last.firstTime.isBefore(DateTime.utc(2027, 6, 18)), isTrue);
    });

    test('never ring after the last day', () {
      final alerts = plan([
        classJson(
          'c',
          'Physics',
          DateTime.monday,
          remind: 0,
          until: DateTime(2027, 1, 11),
        ),
      ]);
      expect(alerts.any((alert) => alert.repeats), isFalse);
      expect(alerts.map((alert) => alert.firstTime.day), [28, 4, 11]);

      expect(
        plan([
          classJson(
            'c',
            'Physics',
            DateTime.monday,
            remind: 0,
            until: DateTime(2026, 12, 27),
          ),
        ]),
        isEmpty,
      );
    });

    test('are limited to the nearest ones, but weekly ones always ring', () {
      final alerts = plan([
        for (var weekday = 1; weekday <= 5; weekday++)
          classJson(
            'c$weekday',
            'Course $weekday',
            weekday,
            remind: 10,
            until: DateTime(2028),
          ),
        classJson('weekly', 'Physics', DateTime.sunday, remind: 10),
      ]);
      expect(alerts, hasLength(kMaxDatedClassAlerts + 1));
      expect(alerts.first.payload, 'class:weekly');
      // Five a week, so the limit is reached after twelve weeks.
      expect(alerts.last.firstTime.isBefore(DateTime.utc(2027, 3, 22)), isTrue);
    });

    test('are set with every load, and kept when a load fails', () async {
      classes([classJson('c', 'Physics', DateTime.monday, remind: 10)]);
      final opened = controller();
      await opened.load();
      expect(alarms.classAlerts.single.name, 'Physics');

      server.failures['/classes'] = 'Offline';
      await opened.load();
      expect(alarms.classAlerts, hasLength(1));
      expect(opened.classes, hasLength(1));
      expect(opened.errorMessage, 'Offline');
    });
  });

  test('courses of tasks and classes are offered once', () {
    expect(distinctCourses(['physics', ' Ethics', 'Physics', '', 'Algebra']), [
      'Algebra',
      'Ethics',
      'physics',
    ]);
  });

  testWidgets('classes are grouped by day and ended ones come last', (
    tester,
  ) async {
    classes([
      classJson('mon', 'Calculus', DateTime.monday, place: 'Room 201'),
      classJson('sat', 'Physics', DateTime.saturday),
      classJson(
        'old',
        'Ethics',
        DateTime.monday,
        until: DateTime(2026, 12, 25),
      ),
    ]);
    await open(tester);
    Finder inDay(int weekday, String text) => find.descendant(
      of: find.byKey(Key('classes_day_$weekday')),
      matching: find.text(text),
    );
    expect(inDay(1, 'Calculus'), findsOneWidget);
    expect(inDay(1, 'Room 201'), findsOneWidget);
    // The end stands below the start.
    expect(inDay(1, '08:00'), findsOneWidget);
    expect(inDay(1, '09:40'), findsOneWidget);
    expect(inDay(1, 'Today'), findsNothing);
    expect(inDay(6, 'Today'), findsOneWidget);
    expect(inDay(1, 'Ethics'), findsNothing);
    expect(find.text('Monday, until 25 Dec'), findsOneWidget);
  });

  testWidgets('a new class is stored for several days', (tester) async {
    classes([
      classJson(
        'mon',
        'Calculus',
        DateTime.monday,
        remind: 15,
        until: DateTime(2027, 1, 31),
      ),
    ]);
    await open(tester, taskCourses: ['Physics', 'calculus']);
    await tap(tester, 'classes_add');
    await tap(tester, 'class_save');
    expect(find.text('Choose the course.'), findsOneWidget);

    await tap(tester, 'class_course');
    expect(find.byKey(const Key('course_calculus')), findsNothing);
    await tap(tester, 'course_Physics');
    await tap(tester, 'class_save');
    expect(find.text('Choose at least one day.'), findsOneWidget);

    await tap(tester, 'class_weekday_4');
    expect(find.byKey(const Key('class_overlap')), findsNothing);
    await tap(tester, 'class_weekday_1');
    expect(
      find.text('Overlaps with Calculus, Monday 08:00–09:40'),
      findsOneWidget,
    );
    // The reminder and the last day follow the other class.
    expect(find.text('15 min before'), findsOneWidget);
    await tap(tester, 'class_reminder');
    await tap(tester, 'option_30');
    await tester.enterText(find.byKey(const Key('class_place')), ' Lab 2 ');
    await tester.pump();
    await tap(tester, 'class_save');

    final sent = server.changes.single;
    expect(sent.call, 'POST /classes');
    expect(sent.body, {
      'course': 'Physics',
      'weekdays': [1, 4],
      'start_time': '08:00',
      'end_time': '09:40',
      'place': 'Lab 2',
      'note': '',
      'remind_minutes': 30,
      'until': '2027-01-31',
      'semester_id': null,
      'follows_semester': false,
    });
    expect(find.byKey(const Key('classes_add')), findsOneWidget);
  });

  testWidgets('one semester is shown at a time, the next one first', (
    tester,
  ) async {
    classes(
      [
        inComing('new', 'Physics', DateTime.saturday),
        inOver('old', 'Ethics', DateTime.monday),
      ],
      semesters: [coming, over],
    );
    final opened = await open(tester);
    expect(find.text('Physics'), findsOneWidget);
    expect(find.text('Ethics'), findsNothing);
    expect(find.textContaining('Starts on Monday, 8 Feb'), findsOneWidget);
    expect(opened.current.single.isOn(now), isFalse, reason: 'not yet');

    await tap(tester, 'classes_semester');
    expect(find.textContaining('Coming · 8 Feb – 18 Jun'), findsOneWidget);
    await tap(tester, 'semester_s5');
    expect(find.text('Ethics'), findsOneWidget);
    expect(find.text('Physics'), findsNothing);
    expect(find.textContaining('Over. Its classes'), findsOneWidget);
  });

  testWidgets('a class follows its semester, or has its own reminder', (
    tester,
  ) async {
    classes(
      [
        inComing('new', 'Physics', DateTime.monday),
        inOver('old', 'Ethics', DateTime.monday),
      ],
      semesters: [coming, over],
    );
    await open(tester, taskCourses: ['Algebra']);
    await tap(tester, 'classes_add');
    await tap(tester, 'class_course');
    await tap(tester, 'course_Algebra');
    await tap(tester, 'class_weekday_1');
    expect(find.text('As the semester'), findsOneWidget);
    expect(find.byKey(const Key('class_until')), findsNothing);
    // Only classes of the same semester can overlap.
    expect(find.textContaining('Overlaps with Physics'), findsOneWidget);
    expect(find.textContaining('Ethics'), findsNothing);
    await tap(tester, 'class_save');
    expect(
      server.changes.last.body,
      allOf(
        containsPair('semester_id', 's6'),
        containsPair('follows_semester', true),
        containsPair('until', null),
      ),
    );

    await tap(tester, 'class_new');
    await tap(tester, 'class_reminder');
    expect(find.text('As the semester: 30 min before'), findsOneWidget);
    await tap(tester, 'option_10');
    await tap(tester, 'class_save');
    expect(
      server.changes.last.body,
      allOf(
        containsPair('follows_semester', false),
        containsPair('remind_minutes', 10),
      ),
    );
  });

  testWidgets('a semester is made from the empty page and then shown', (
    tester,
  ) async {
    classes([]);
    await open(tester);
    await tap(tester, 'classes_first_semester');
    await tap(tester, 'semester_save');
    expect(find.text('Give the semester a name.'), findsOneWidget);
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('semester_name')),
        matching: find.byType(TextField),
      ),
      ' Semester 6 ',
    );
    await tap(tester, 'semester_save');
    expect(find.text('Choose the first and the last day.'), findsOneWidget);

    Future<void> chooseDay(String key, String day, {int months = 0}) async {
      await tap(tester, key);
      for (var i = 0; i < months; i++) {
        await tester.tap(find.byIcon(Icons.chevron_right));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text(day));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
    }

    await chooseDay('semester_start', '8', months: 2);
    await chooseDay('semester_end', '7');
    await tap(tester, 'semester_save');
    expect(
      find.text('The last day must come after the first.'),
      findsOneWidget,
    );
    await chooseDay('semester_end', '18', months: 4);
    server.bodies['POST /semesters'] = coming;
    classes([], semesters: [coming]);
    await tap(tester, 'semester_save');
    expect(server.changes.single.call, 'POST /semesters');
    expect(server.changes.single.body, {
      'name': 'Semester 6',
      'start_day': '2027-02-08',
      'end_day': '2027-06-18',
      'remind_minutes': 30,
    });
    expect(find.text('Semester 6'), findsOneWidget);
    expect(find.text('No classes yet'), findsOneWidget);
  });

  testWidgets('deleting a semester names how many classes go with it', (
    tester,
  ) async {
    classes(
      [inOver('old', 'Ethics', DateTime.monday)],
      semesters: [coming, over],
    );
    await open(tester);
    await tap(tester, 'classes_semester');
    await tap(tester, 'semester_edit_s5');
    await tap(tester, 'semester_delete');
    expect(find.textContaining('Semester 5 with 1 class'), findsOneWidget);
    classes([], semesters: [coming]);
    await tap(tester, 'confirm_delete_button');
    expect(server.changes.single.call, 'DELETE /semesters/s5');
    expect(find.byKey(const Key('semester_s5')), findsNothing);
    expect(find.byKey(const Key('semester_s6')), findsOneWidget);
  });

  testWidgets('the end follows a new start, and must come after it', (
    tester,
  ) async {
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
    classes([classJson('mon', 'Calculus', DateTime.monday)]);
    await open(tester);
    await tap(tester, 'class_mon');

    Future<void> chooseTime(String key, String hour, String minute) async {
      await tap(tester, key);
      await tester.tap(find.byIcon(Icons.keyboard_outlined));
      await tester.pumpAndSettle();
      final fields = find.descendant(
        of: find.byType(TimePickerDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(fields.first, hour);
      await tester.enterText(fields.last, minute);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
    }

    await chooseTime('class_start', '10', '30');
    expect(find.text('10:30'), findsOneWidget);
    expect(find.text('12:10'), findsOneWidget);

    await chooseTime('class_end', '9', '00');
    await tap(tester, 'class_save');
    expect(find.text('The class must end after it starts.'), findsOneWidget);
    expect(server.changes, isEmpty);
  });

  testWidgets('a class moves to one other day, and can be deleted', (
    tester,
  ) async {
    classes([classJson('mon', 'Calculus', DateTime.monday)]);
    await open(tester);
    await tap(tester, 'class_mon');
    await tap(tester, 'class_weekday_3');
    server.failures['PATCH /classes/mon'] = 'Disk is full';
    await tap(tester, 'class_save');
    expect(server.changes.single.body, containsPair('weekday', 3));
    expect(find.byKey(const Key('class_problem')), findsOneWidget);

    await tap(tester, 'class_delete');
    expect(find.textContaining('Calculus, Monday 08:00'), findsOneWidget);
    classes([]);
    await tap(tester, 'confirm_delete_button');
    expect(server.changes.last.call, 'DELETE /classes/mon');
    expect(find.text('No classes yet'), findsOneWidget);
  });

  testWidgets('the week shows classes between the events', (tester) async {
    classes([
      classJson(
        'late',
        'Physics',
        DateTime.monday,
        start: '13:00',
        end: '14:40',
      ),
      classJson(
        'early',
        'Calculus',
        DateTime.monday,
        until: DateTime(2026, 12, 28),
      ),
    ]);
    server.bodies['/calendar/events'] = {
      'connected': true,
      'items': [
        {
          'id': 'e',
          'summary': 'Study group',
          'start': DateTime(2026, 12, 28, 10).toUtc().toIso8601String(),
          'end': DateTime(2026, 12, 28, 11).toUtc().toIso8601String(),
        },
      ],
    };
    final api = server.client();
    Widget week(ClassesController controller) => CalendarWeekScreen(
      span: CalendarSpan.week,
      apiClient: api,
      classesController: controller,
      now: () => now,
    );
    await open(tester, size: const Size(390, 1600), page: week);
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('Calculus'), lessThan(top('Study group')));
    expect(top('Study group'), lessThan(top('Physics')));
    expect(find.text('2 a week'), findsOneWidget);
    expect(find.text('No events'), findsNWidgets(6));
    await tap(tester, 'calendar_week_next');
    expect(find.text('Physics'), findsOneWidget);
    expect(find.text('Calculus'), findsNothing, reason: 'the term is over');
    await tap(tester, 'calendar_classes');
    expect(find.byType(ClassesScreen), findsOneWidget);
  });

  testWidgets('the month shows classes, events and deadlines of a day', (
    tester,
  ) async {
    classes([
      classJson('c', 'Physics', DateTime.monday, until: DateTime(2026, 12, 28)),
    ]);
    server.bodies['/calendar/events'] = {
      'connected': true,
      'items': [
        {
          'id': 'e',
          'summary': 'Study group',
          'start': DateTime(2026, 12, 28, 10).toUtc().toIso8601String(),
          'end': DateTime(2026, 12, 28, 11).toUtc().toIso8601String(),
        },
      ],
    };
    Map<String, dynamic> task(String id, String title, String status) => {
      'id': id,
      'title': title,
      'status': status,
      'due_at': DateTime(2026, 12, 28, 23, 59).toUtc().toIso8601String(),
    };
    server.bodies['/tasks'] = {
      'items': [task('t', 'Essay', 'todo'), task('d', 'Old essay', 'done')],
    };
    final api = server.client();
    final tasks = TasksController(
      apiClient: api,
      notificationScheduler: InMemoryReminderNotificationScheduler(),
    );
    addTearDown(tasks.dispose);
    await tasks.load();
    TaskItem? opened;
    await open(
      tester,
      size: const Size(390, 1600),
      page: (controller) => CalendarWeekScreen(
        apiClient: api,
        classesController: controller,
        tasksController: tasks,
        onOpenTask: (task) => opened = task,
        now: () => now,
      ),
    );
    expect(find.text('December 2026'), findsOneWidget);
    expect(find.text('Today · Sat 26 Dec'), findsOneWidget);
    expect(find.text('Physics'), findsNothing);

    await tap(tester, 'calendar_cell_2026-12-28');
    for (final text in ['Physics', 'Study group', 'Essay']) {
      expect(find.text(text), findsOneWidget);
    }
    expect(find.text('Old essay'), findsNothing);
    await tap(tester, 'calendar_task_t');
    expect(opened?.title, 'Essay');

    await tap(tester, 'calendar_week_next');
    expect(find.text('January 2027'), findsOneWidget);
    expect(find.text('Fri 1 Jan'), findsOneWidget);
    await tap(tester, 'calendar_week_today');
    expect(find.text('Today · Sat 26 Dec'), findsOneWidget);
    await tap(tester, 'calendar_span_week');
    expect(find.text('Physics'), findsOneWidget);
  });

  testWidgets('the week shows classes without a calendar', (tester) async {
    classes([classJson('c', 'Physics', DateTime.monday)]);
    server.bodies['/calendar/events'] = {
      'connected': false,
      'items': <Object>[],
    };
    final api = server.client();
    await open(
      tester,
      size: const Size(390, 1600),
      page: (controller) => CalendarWeekScreen(
        span: CalendarSpan.week,
        apiClient: api,
        classesController: controller,
        now: () => now,
      ),
    );
    expect(find.text('Physics'), findsOneWidget);
    expect(find.text('No classes'), findsNWidgets(6));
    expect(find.text('No calendar connected'), findsOneWidget);
  });

  group('Today', () {
    final today = DateTime.now();

    Future<void> openToday(
      WidgetTester tester, {
      Size size = const Size(390, 1500),
      double scale = 1,
    }) async {
      setView(tester, size, scale);
      final api = server.client();
      final home = HomeController(apiClient: api);
      addTearDown(home.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          home: TodayPage(api: api, home: home, scheduler: alarms),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('lists classes and events by time', (tester) async {
      classes([
        classJson('b', 'Physics', today.weekday, start: '13:00', end: '23:59'),
        classJson(
          'a',
          'Calculus',
          today.weekday,
          start: '00:00',
          end: '00:01',
          place: 'Room 201',
        ),
        classJson('other', 'Ethics', today.weekday % 7 + 1),
      ]);
      DateTime at(int hour) =>
          DateTime(today.year, today.month, today.day, hour);
      server.bodies['/calendar/events'] = {
        'connected': true,
        'items': [
          {
            'id': 'e',
            'summary': 'Study group',
            'start': at(10).toUtc().toIso8601String(),
            'end': at(11).toUtc().toIso8601String(),
          },
        ],
      };
      await openToday(tester);
      double top(String text) => tester.getTopLeft(find.text(text)).dy;
      expect(top('Calculus'), lessThan(top('Study group')));
      expect(top('Study group'), lessThan(top('Physics')));
      expect(find.text('Room 201'), findsOneWidget);
      expect(find.text('Ethics'), findsNothing);
      Color? colour(String text) =>
          tester.widget<Text>(find.text(text)).style?.color;
      expect(colour('Calculus'), JarvisTokens.light.textSecondary);
      expect(colour('Physics'), isNot(JarvisTokens.light.textSecondary));
      await tap(tester, 'home_class_a');
      expect(find.text('Edit class'), findsOneWidget);
    });

    testWidgets('keeps the classes when the calendar fails', (tester) async {
      classes([classJson('a', 'Calculus', today.weekday)]);
      server.failures['/calendar/events'] = 'Calendar is down';
      await openToday(tester);
      expect(find.text('Calculus'), findsOneWidget);
      expect(find.byKey(const Key('home_error_calendar')), findsOneWidget);
    });

    testWidgets('leads to the classes when there is nothing to show', (
      tester,
    ) async {
      server.bodies['/calendar/events'] = {
        'connected': false,
        'items': <Object>[],
      };
      await openToday(tester);
      await tap(tester, 'home_add_classes');
      expect(find.text('No classes yet'), findsOneWidget);
    });

    testWidgets('comes up after a touch on the notification of a class', (
      tester,
    ) async {
      setView(tester, const Size(390, 844), 1);
      classes([classJson('a', 'Calculus', today.weekday)]);
      final api = server.client();
      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          home: JarvisShell(
            authController: AuthController(
              apiClient: api,
              storage: MemoryTokenStorage(),
            ),
            notificationScheduler: alarms,
          ),
        ),
      );
      await tester.pumpAndSettle();
      int tab() => tester
          .widget<NavigationBar>(find.byType(NavigationBar))
          .selectedIndex;
      void touch(String payload) => onNotificationOpened(
        NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotification,
          payload: payload,
        ),
      );
      await tap(tester, 'nav_tasks');
      await tap(tester, 'tasks_add');
      await tap(tester, 'task_course');
      expect(find.byKey(const Key('course_Calculus')), findsOneWidget);
      touch('habit:h');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('course_Calculus')), findsOneWidget);
      touch('class:a');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('course_Calculus')), findsNothing);
      expect(tab(), 0);
      expect(find.byKey(const Key('home_class_a')), findsOneWidget);
    });
  });

  for (final language in AppLanguage.values) {
    testWidgets('pages fit 320x640 with text scale 2.0 in ${language.name}', (
      tester,
    ) async {
      appLanguage.value = language;
      addTearDown(() => appLanguage.value = AppLanguage.en);
      classes([
        classJson(
          'a',
          'Introduction to thermodynamics and heat',
          DateTime.monday,
          place: 'Building B, third floor, room 301',
          remind: 60,
          until: DateTime(2027, 1, 31),
        ),
        classJson('b', 'Physics', DateTime.monday),
        classJson(
          'old',
          'Ethics',
          DateTime.monday,
          until: DateTime(2026, 1, 5),
        ),
      ]);
      const small = Size(320, 640);
      // To the end of the page and back.
      Future<void> scroll() async {
        for (var i = 0; i < 12; i++) {
          await tester.drag(
            find.byType(Scrollable).first,
            Offset(0, i < 6 ? -350 : 350),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      }

      final api = server.client();
      await open(
        tester,
        size: small,
        scale: 2,
        page: (controller) => CalendarWeekScreen(
          span: CalendarSpan.week,
          apiClient: api,
          classesController: controller,
          now: () => now,
        ),
      );
      await scroll();
      await tester.pumpWidget(const SizedBox());
      await open(tester, size: small, scale: 2);
      await scroll();
      await tap(tester, 'class_a');
      await scroll();
      await tap(tester, 'class_reminder');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());

      classes(
        [
          inComing('new', 'Introduction to thermodynamics', DateTime.monday),
          classJson('b', 'Physics', DateTime.monday),
        ],
        semesters: [coming, over],
      );
      await open(tester, size: small, scale: 2);
      await scroll();
      await tap(tester, 'class_new');
      await scroll();
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      await tap(tester, 'classes_semester');
      await scroll();
      await tap(tester, 'semester_edit_s6');
      await scroll();
    });
  }
}
