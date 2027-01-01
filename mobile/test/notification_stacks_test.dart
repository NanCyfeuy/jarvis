import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/notifications/routine_alerts.dart';
import 'package:jarvis_mobile/features/focus/focus_controller.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import 'support/fake_channels.dart';
import 'support/fake_server.dart';

const _status = MethodChannel('jarvis/focus_status');

final _first = DateTime.utc(2099, 12, 6, 7);

ReminderItem _reminder({List<DateTime> next = const []}) => ReminderItem(
  id: 'r1',
  taskId: null,
  title: 'Water the plants',
  remindAt: _first,
  status: 'scheduled',
  recurrenceRule: next.isEmpty ? null : 'FREQ=DAILY',
  createdAt: _first,
  updatedAt: _first,
  nextOccurrences: next,
);

RepeatingAlert _alert(String prefix, {required bool repeats}) => RepeatingAlert(
  payload: '${prefix}x',
  name: 'x',
  weekday: null,
  firstTime: tz.TZDateTime.from(_first, tz.UTC),
  repeats: repeats,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tz_data.initializeTimeZones();

  late FakeChannels android;
  late LocalReminderNotificationService service;
  late List<MethodCall> status;

  setUp(() {
    android = FakeChannels()..install();
    service = LocalReminderNotificationService();
    status = [];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_status, (call) async {
      status.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_status, null));
  });

  List<Map<Object?, Object?>> details() => [
    for (final alarm in android.alarms.values) FakeChannels.detailsOf(alarm),
  ];

  test('a reminder is stacked with its kind and tells its time', () async {
    await service.syncReminders([_reminder()]);

    final alarm = android.alarms.values.single;
    expect(alarm['body'], startsWith('At '));
    expect(details().single['groupKey'], 'jarvis_group_tasks');
    expect(details().single['when'], _first.millisecondsSinceEpoch);
    expect(details().single['timeoutAfter'], isNull);
  });

  test('a repeating reminder leaves when its next time comes', () async {
    await service.syncReminders([
      _reminder(next: [_first, _first.add(const Duration(days: 1))]),
    ]);

    expect(
      [for (final detail in details()) detail['timeoutAfter']],
      [const Duration(days: 1).inMilliseconds, null],
    );
  });

  test('an alert has a fixed time only when it rings once', () async {
    await service.setHabitAlerts([
      _alert(kHabitAlertPayloadPrefix, repeats: true),
    ]);
    await service.setClassAlerts([
      _alert(kClassAlertPayloadPrefix, repeats: false),
    ]);

    final [habit, lesson] = details();
    expect(habit['groupKey'], 'jarvis_group_habits');
    expect(habit['when'], isNull);
    expect(habit['timeoutAfter'], const Duration(days: 1).inMilliseconds);
    expect(lesson['when'], _first.millisecondsSinceEpoch);
  });

  group('the focus session', () {
    final now = DateTime(2099, 12, 6, 9);
    late FakeServer server;
    late FocusController focus;

    setUp(() {
      server = FakeServer();
      focus = FocusController(
        apiClient: server.client(),
        notificationScheduler: service,
        clock: () => now,
      );
      addTearDown(focus.dispose);
    });

    Map<Object?, Object?> shown() =>
        status.last.arguments as Map<Object?, Object?>;

    test('is shown with its end, paused without one, then taken away', () async {
      server.bodies['/focus/start'] = focusJson(
        now: now,
        session: 'focus',
        title: 'Report',
      );
      server.bodies['/focus/pause'] = focusJson(
        now: now,
        session: 'focus',
        left: const Duration(minutes: 7),
        isPaused: true,
      );
      server.bodies['/focus/resume'] = server.bodies['/focus/start']!;
      server.bodies['/focus/stop'] = focusJson(now: now);
      final end = now.add(const Duration(minutes: 25)).millisecondsSinceEpoch;

      await focus.startFocus();
      expect(status.last.method, 'show');
      expect(shown()['title'], 'Report');
      expect(shown()['endsAt'], end);
      expect(shown()['payload'], '${kFocusAlertPayloadPrefix}f1');

      await focus.pause();
      expect(shown()['endsAt'], isNull);
      expect(shown()['text'], 'Paused, 7:00 left');

      await focus.resume();
      expect(shown()['endsAt'], end);

      await focus.stop();
      expect(status.last.method, 'cancel');
    });

    test('is shown again when the app is opened during it', () async {
      server.bodies['/focus'] = focusJson(
        now: now,
        session: 'break',
        left: const Duration(minutes: 3),
      );
      await focus.load();

      expect(shown()['title'], 'Break');
      expect(
        shown()['endsAt'],
        now.add(const Duration(minutes: 3)).millisecondsSinceEpoch,
      );
    });

    test('is taken away at the sign-out', () async {
      server.bodies['/focus'] = focusJson(now: now, session: 'focus');
      await focus.load();
      await service.cancelAllReminders();

      expect(status.last.method, 'cancel');
    });
  });
}
