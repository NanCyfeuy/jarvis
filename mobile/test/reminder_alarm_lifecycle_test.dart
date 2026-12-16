import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/tasks/tasks_controller.dart';

const _channel = MethodChannel('dexterous.com/flutter/local_notifications');

/// Alarms belong to Android, so they outlive the Dart objects that set them.
class _FakeAndroid {
  bool enabled = true;
  bool pendingQueryFails = false;
  final Map<int, Map<Object?, Object?>> alarms = {};

  Future<Object?> handle(MethodCall call) async {
    final args = call.arguments;
    switch (call.method) {
      case 'initialize':
      case 'canScheduleExactNotifications':
        return true;
      case 'areNotificationsEnabled':
      case 'requestNotificationsPermission':
        return enabled;
      case 'zonedSchedule':
        final map = args as Map<Object?, Object?>;
        alarms[map['id']! as int] = map;
        return null;
      case 'cancel':
        alarms.remove((args as Map<Object?, Object?>)['id']);
        return null;
      case 'cancelAll':
      case 'cancelAllPendingNotifications':
        alarms.clear();
        return null;
      case 'pendingNotificationRequests':
        if (pendingQueryFails) {
          throw PlatformException(code: 'pending_failed');
        }
        return [
          for (final entry in alarms.entries)
            {
              'id': entry.key,
              'title': entry.value['title'],
              'body': entry.value['body'],
              'payload': entry.value['payload'],
            },
        ];
    }
    return null;
  }
}

ReminderItem _reminder(String id) => ReminderItem(
  id: id,
  taskId: null,
  title: 'Reminder $id',
  remindAt: DateTime.utc(2099, 12, 6, 10),
  status: 'scheduled',
  recurrenceRule: null,
  createdAt: DateTime.utc(2026, 12, 5),
  updatedAt: DateTime.utc(2026, 12, 5),
);

Map<String, dynamic> _reminderJson(String id) => {
  'id': id,
  'user_id': 'u1',
  'task_id': null,
  'title': 'Reminder $id',
  'remind_at': '2099-12-06T10:00:00Z',
  'status': 'scheduled',
  'recurrence_rule': null,
  'created_at': '2026-12-05T00:00:00Z',
  'updated_at': '2026-12-05T00:00:00Z',
};

TokenStorage _signedInStorage() => MemoryTokenStorage(
  initialServerUrl: 'http://127.0.0.1:8000',
  initialAccessToken: 'a',
  initialRefreshToken: 'r',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakeAndroid android;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    android = _FakeAndroid();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, android.handle);
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  /// Sets alarms through a service that is then thrown away, like a restart.
  Future<void> alarmsFromEarlierRun(List<String> ids) async {
    await LocalReminderNotificationService().syncReminders([
      for (final id in ids) _reminder(id),
    ]);
    expect(android.alarms.length, ids.length, reason: 'setup');
  }

  test('sync after a restart removes alarms that are no longer listed', () async {
    await alarmsFromEarlierRun(['keep', 'deleted']);
    final service = LocalReminderNotificationService();
    await service.syncReminders([_reminder('keep')]);
    expect(android.alarms.keys, {reminderNotificationId('keep')});
    expect(service.syncedCount, 1);
  });

  test('an empty list after a restart removes every alarm', () async {
    await alarmsFromEarlierRun(['a', 'b']);
    await LocalReminderNotificationService().syncReminders(const []);
    expect(android.alarms, isEmpty);
  });

  test('blocked notifications after a restart leave no alarm behind', () async {
    await alarmsFromEarlierRun(['a', 'b']);
    android.enabled = false;
    final service = LocalReminderNotificationService();
    await service.syncReminders([_reminder('a')]);
    expect(android.alarms, isEmpty);
    expect(service.syncedCount, 0);
  });

  test('a failing pending query does not stop scheduling', () async {
    android.pendingQueryFails = true;
    final service = LocalReminderNotificationService();
    await service.syncReminders([_reminder('a')]);
    expect(android.alarms.keys, {reminderNotificationId('a')});
    expect(service.syncedCount, 1);
  });

  for (final serverReachable in [true, false]) {
    test('sign out removes alarms, server reachable=$serverReachable', () async {
      await alarmsFromEarlierRun(['a', 'b']);
      final storage = _signedInStorage();
      final api = JarvisApiClient(
        storage: storage,
        httpClient: MockClient((request) async {
          if (!serverReachable) {
            throw http.ClientException('offline');
          }
          return http.Response('{}', 200);
        }),
      );
      final auth = AuthController(apiClient: api, storage: storage);
      await auth.logout();
      expect(auth.phase, AuthPhase.unauthenticated);
      expect(android.alarms, isEmpty);
    });
  }

  test('a load that ends after sign out does not set alarms again', () async {
    final storage = _signedInStorage();
    final release = Completer<void>();
    final api = JarvisApiClient(
      storage: storage,
      httpClient: MockClient((request) async {
        if (request.url.path.endsWith('/auth/logout')) {
          return http.Response('{}', 200);
        }
        await release.future;
        final items = request.url.path.endsWith('/reminders')
            ? [_reminderJson('a')]
            : const <Object>[];
        return http.Response(
          jsonEncode({'items': items, 'total': items.length}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    final auth = AuthController(apiClient: api, storage: storage);
    final tasks = TasksController(apiClient: api);
    final loading = tasks.load();
    await Future<void>.delayed(Duration.zero);
    await auth.logout();
    tasks.dispose();
    release.complete();
    await loading;
    expect(android.alarms, isEmpty);
  });

  test('an expired session keeps the alarms', () async {
    await alarmsFromEarlierRun(['a']);
    final storage = _signedInStorage();
    final api = JarvisApiClient(
      storage: storage,
      httpClient: MockClient((_) async => http.Response('{}', 200)),
    );
    AuthController(apiClient: api, storage: storage).handleSessionExpired();
    await Future<void>.delayed(Duration.zero);
    expect(android.alarms.length, 1);
  });

  /// Serves one active reminder; `/auth/logout` waits for [logoutReply].
  JarvisApiClient apiWithReminder(
    TokenStorage storage, {
    Future<void>? logoutReply,
  }) => JarvisApiClient(
    storage: storage,
    requestTimeout: const Duration(milliseconds: 200),
    httpClient: MockClient((request) async {
      if (request.url.path.endsWith('/auth/logout')) {
        await logoutReply;
        return http.Response('{}', 200);
      }
      final items = request.url.path.endsWith('/reminders')
          ? [_reminderJson('a')]
          : const <Object>[];
      return http.Response(
        jsonEncode({'items': items, 'total': items.length}),
        200,
        headers: {'content-type': 'application/json'},
      );
    }),
  );

  test('sign out removes alarms before a slow server replies', () async {
    await alarmsFromEarlierRun(['a']);
    final reply = Completer<void>();
    final storage = _signedInStorage();
    final api = apiWithReminder(storage, logoutReply: reply.future);
    final signingOut = AuthController(apiClient: api, storage: storage).logout();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(android.alarms, isEmpty);
    reply.complete();
    await signingOut;
  });

  test('a sync started while the server is slow to sign out leaves no alarm', () async {
    final reply = Completer<void>();
    final storage = _signedInStorage();
    final api = apiWithReminder(storage, logoutReply: reply.future);
    final tasks = TasksController(apiClient: api);
    await tasks.load();
    expect(android.alarms, hasLength(1), reason: 'setup');
    final signingOut = AuthController(apiClient: api, storage: storage).logout();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await tasks.refreshNotificationSync();
    reply.complete();
    await signingOut;
    tasks.dispose();
    expect(android.alarms, isEmpty);
  });

  test('signing in again after sign out sets alarms', () async {
    final storage = _signedInStorage();
    final api = apiWithReminder(storage);
    final first = TasksController(apiClient: api);
    await first.load();
    await AuthController(apiClient: api, storage: storage).logout();
    first.dispose();
    expect(android.alarms, isEmpty);
    await storage.saveTokens(accessToken: 'a2', refreshToken: 'r2');
    final second = TasksController(apiClient: api);
    await second.load();
    expect(android.alarms.keys, {reminderNotificationId('a')});
    second.dispose();
  });

  test('sign out finishes when the server never replies', () async {
    final storage = _signedInStorage();
    final api = apiWithReminder(storage, logoutReply: Completer<void>().future);
    final auth = AuthController(apiClient: api, storage: storage);
    await auth.logout().timeout(const Duration(seconds: 5));
    expect(auth.phase, AuthPhase.unauthenticated);
    expect(await storage.readAccessToken(), isNull);
  });
}
