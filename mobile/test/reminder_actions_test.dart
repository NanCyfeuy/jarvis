import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_actions.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/features/tasks/tasks_controller.dart';

const _channel = MethodChannel('dexterous.com/flutter/local_notifications');
// Far ahead: the plugin compares alarms with the real clock.
final _now = DateTime.utc(2099, 12, 26, 8);

ReminderItem _reminder(String id, DateTime at, {String status = 'scheduled'}) =>
    ReminderItem(
      id: id,
      taskId: null,
      title: 'Pay\nrent',
      remindAt: at,
      status: status,
      recurrenceRule: null,
      createdAt: _now,
      updatedAt: _now,
    );

NotificationResponse _tap(String actionId, String payload) =>
    NotificationResponse(
      notificationResponseType:
          NotificationResponseType.selectedNotificationAction,
      actionId: actionId,
      payload: payload,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('notification buttons', () {
    final alarms = <int, Map<Object?, Object?>>{};
    final removed = <Object?>[];
    late LocalReminderNotificationService service;
    late MemoryTokenStorage store;

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      alarms.clear();
      removed.clear();
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, (call) async {
            final args = call.arguments;
            switch (call.method) {
              case 'initialize':
                expect((args as Map)['callback_handle'], isNotNull);
                return true;
              case 'areNotificationsEnabled':
              case 'canScheduleExactNotifications':
                return true;
              case 'zonedSchedule':
                alarms[(args as Map)['id'] as int] = args;
              case 'cancel':
                alarms.remove((args as Map)['id']);
                removed.add(args['id']);
              case 'cancelAll':
                alarms.clear();
                removed.add('all');
              case 'pendingNotificationRequests':
                return [
                  for (final alarm in alarms.values)
                    {'id': alarm['id'], 'payload': alarm['payload']},
                ];
            }
            return null;
          });
      service = LocalReminderNotificationService();
      store = MemoryTokenStorage();
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, null);
    });

    Future<void> snooze(String id) => handleReminderAction(
      _tap(
        kReminderSnoozeActionId,
        ReminderPayload(reminderId: id, title: 'Pay\nrent').encode(),
      ),
      service,
      store,
      _now,
    );

    test('a reminder offers Done and Snooze', () async {
      final soon = _now.add(const Duration(hours: 1));
      await service.scheduleReminder(_reminder('r1', soon), now: _now);

      final alarm = alarms.values.single;
      final android = alarm['platformSpecifics']! as Map;
      expect(
        [for (final action in android['actions'] as List) action['id']],
        [kReminderDoneActionId, kReminderSnoozeActionId],
      );
      final payload = ReminderPayload.parse(alarm['payload'] as String)!;
      expect(payload.reminderId, 'r1');
      expect(payload.title, 'Pay\nrent');
      expect(payload.isSnoozed, isFalse);
    });

    test('Snooze rings again ten minutes later with the same title', () async {
      await snooze('r1');

      final alarm = alarms[reminderSnoozeId('r1')]!;
      expect(alarm['title'], 'Pay\nrent');
      expect(alarm['scheduledDateTime'], '2099-12-26T08:10:00');
      expect(await store.readFinishedReminders(), isEmpty);

      // The button of the second notification works like the first.
      await handleReminderAction(
        _tap(kReminderSnoozeActionId, alarm['payload']! as String),
        service,
        store,
        _now.add(const Duration(minutes: 10)),
      );
      expect(alarms.keys, [reminderSnoozeId('r1')]);
      expect(alarms.values.single['scheduledDateTime'], '2099-12-26T08:20:00');
    });

    test('a sync keeps a snoozed reminder that is still open', () async {
      await snooze('r1');
      final next = _reminder('r2', _now.add(const Duration(hours: 1)));

      await service.syncReminders([_reminder('r1', _now), next], now: _now);
      expect(alarms.keys, contains(reminderSnoozeId('r1')));

      await service.syncReminders([_reminder('r1', _now)], now: _now);
      expect(alarms.keys, [reminderSnoozeId('r1')]);
    });

    test('a sync leaves a reminder that just rang on the screen', () async {
      final rang = _reminder('r1', _now);
      final next = _reminder('r2', _now.add(const Duration(hours: 1)));
      await service.scheduleReminder(
        rang,
        now: _now.subtract(const Duration(minutes: 1)),
      );
      alarms.clear();
      removed.clear();

      await service.syncReminders([rang], now: _now);
      await service.syncReminders([rang, next], now: _now);
      await service.syncReminders([rang], now: _now);
      expect(removed, isNot(contains(reminderNotificationId('r1'))));
      expect(removed, isNot(contains('all')));
      expect(removed, contains(reminderNotificationId('r2')));
      expect(alarms, isEmpty);

      await service.syncReminders([
        _reminder('r1', _now, status: 'completed'),
      ], now: _now);
      expect(removed, contains(reminderNotificationId('r1')));
    });

    test('finishing, deleting, or signing out stops a snooze', () async {
      await snooze('r1');
      await service.syncReminders([
        _reminder('r1', _now, status: 'completed'),
      ], now: _now);
      expect(alarms, isEmpty);

      await snooze('r1');
      await service.cancelReminder('r1');
      expect(alarms, isEmpty);

      await snooze('r1');
      await service.cancelAllReminders();
      expect(alarms, isEmpty);
    });

    test('Done is stored, also from an alarm of an older version', () async {
      for (final payload in ['r1\nTitle', 'r2']) {
        await handleReminderAction(
          _tap(kReminderDoneActionId, payload),
          service,
          store,
          _now,
        );
      }
      expect(await store.readFinishedReminders(), {'r1': _now, 'r2': _now});
      expect(alarms, isEmpty);
    });
  });

  group('telling the server', () {
    late Map<String, Map<String, dynamic>> reminders;
    late List<String> patched;
    late MemoryTokenStorage store;
    var online = true;

    JarvisApiClient client() => JarvisApiClient(
      storage: store,
      httpClient: MockClient((request) async {
        if (!online) {
          throw http.ClientException('offline');
        }
        http.Response json(Object body, [int status = 200]) => http.Response(
          jsonEncode(body),
          status,
          headers: {'content-type': 'application/json'},
        );
        final path = request.url.path;
        if (path == '/api/v1/tasks') {
          return json({'items': <Object>[], 'total': 0});
        }
        if (path == '/api/v1/reminders') {
          return json({
            'items': reminders.values.toList(),
            'total': reminders.length,
          });
        }
        final id = path.split('/').last;
        final reminder = reminders[id];
        if (reminder == null) {
          return json({
            'error': {'code': 'REMINDER_NOT_FOUND', 'message': 'x'},
          }, 404);
        }
        if (request.method == 'PATCH') {
          patched.add(id);
          reminder.addAll((jsonDecode(request.body) as Map).cast());
        }
        return json(reminder);
      }),
    );

    Map<String, dynamic> reminder(String id, DateTime at, String status) => {
      'id': id,
      'title': id,
      'remind_at': at.toIso8601String(),
      'status': status,
      'created_at': _now.toIso8601String(),
      'updated_at': _now.toIso8601String(),
    };

    setUp(() async {
      online = true;
      patched = [];
      store = MemoryTokenStorage(
        initialServerUrl: 'http://127.0.0.1:1',
        initialAccessToken: 'a',
        initialRefreshToken: 'r',
      );
      reminders = {
        'due': reminder('due', _now, 'scheduled'),
        'moved': reminder(
          'moved',
          _now.add(const Duration(days: 1)),
          'scheduled',
        ),
        'closed': reminder('closed', _now, 'dismissed'),
      };
      for (final id in ['due', 'moved', 'closed', 'deleted']) {
        await store.addFinishedReminder(
          id,
          _now.add(const Duration(minutes: 1)),
        );
      }
    });

    test(
      'only a reminder that was due and is still open is finished',
      () async {
        expect(await applyFinishedReminders(store, client()), isTrue);
        expect(patched, ['due']);
        expect(await store.readFinishedReminders(), isEmpty);
        expect(await applyFinishedReminders(store, client()), isFalse);
      },
    );

    test('without a connection it is kept for later', () async {
      online = false;
      expect(await applyFinishedReminders(store, client()), isFalse);
      expect(await store.readFinishedReminders(), hasLength(4));
    });

    test('opening and returning to the app show the new state', () async {
      var mutations = 0;
      final tasks = TasksController(
        apiClient: client(),
        notificationScheduler: InMemoryReminderNotificationScheduler(),
        onWorkspaceMutated: () => mutations++,
      );
      addTearDown(tasks.dispose);
      await tasks.load();
      expect(mutations, 1);
      String status(String id) =>
          tasks.reminders.firstWhere((r) => r.id == id).status;
      expect(status('due'), 'completed');

      reminders['due']!['status'] = 'scheduled';
      await store.addFinishedReminder('due', _now);
      await tasks.refreshNotificationSync();
      expect(mutations, 2);
      expect(patched, ['due', 'due']);
      expect(status('due'), 'completed');

      await tasks.refreshNotificationSync();
      expect(mutations, 2);
    });
  });
}
