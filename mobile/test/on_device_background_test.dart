import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/background/proactive_sync_service.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/on_device/on_device_server.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';

class _FakeServer implements OnDeviceServer {
  int starts = 0;
  bool fails = false;

  @override
  bool get isSupported => true;

  @override
  Future<OnDeviceAddress> start() async {
    starts++;
    if (fails) {
      throw const OnDeviceStartException('no');
    }
    return const OnDeviceAddress(url: 'http://127.0.0.1:4000', appKey: 'k1');
  }

  @override
  Future<void> restartApp() async {}
}

void main() {
  final now = DateTime.utc(2026, 12, 23, 1);
  final wakeUp = DateTime.utc(2026, 12, 23, 17);
  late _FakeServer server;
  late MemoryTokenStorage storage;
  late InMemoryReminderNotificationScheduler alarms;
  late List<String> calls;
  late bool remindersFail;

  Future<ProactiveSyncOutcome> sync([DateTime? at]) {
    final client = JarvisApiClient(
      storage: storage,
      httpClient: MockClient((request) async {
        calls.add(request.url.path);
        expect(request.headers['X-Jarvis-App-Key'], 'k1');
        http.Response json(Object body) => http.Response(jsonEncode(body), 200);
        if (request.url.path == '/api/v1/auth/on-device') {
          return json({'access_token': 'new', 'refresh_token': 'r'});
        }
        if (request.headers['Authorization'] != 'Bearer new') {
          return http.Response('{}', 401);
        }
        return switch (request.url.path) {
          '/api/v1/routines/device-work' => json({
            'next_wake_up_at': wakeUp.toIso8601String(),
          }),
          '/api/v1/reminders' when !remindersFail => json({
            'items': [
              {
                'id': 'r1',
                'title': 'Call',
                'remind_at': now
                    .add(const Duration(hours: 3))
                    .toIso8601String(),
                'status': 'scheduled',
                'created_at': now.toIso8601String(),
                'updated_at': now.toIso8601String(),
              },
            ],
          }),
          '/api/v1/briefings/today' => json({
            'id': 'b1',
            'briefing_date': '2026-12-23',
            'summary_text': 'One reminder today.',
            'proactivity_level': 'balanced',
            'quiet_hours_active': false,
          }),
          _ => http.Response('{}', 500),
        };
      }),
    );
    return runProactiveBackgroundSync(
      storage: storage,
      apiClient: client,
      notificationScheduler: alarms,
      onDeviceServer: server,
      now: at ?? now,
    );
  }

  setUp(() {
    server = _FakeServer();
    storage = MemoryTokenStorage(
      initialServerMode: ServerMode.onDevice,
      initialServerUrl: 'http://127.0.0.1:3999',
    );
    alarms = InMemoryReminderNotificationScheduler();
    calls = [];
    remindersFail = false;
  });

  test('the closed app starts the server and does what is due', () async {
    final outcome = await sync();
    expect(outcome.succeeded, isTrue);
    expect(calls, contains('/api/v1/routines/device-work'));
    expect(alarms.syncedCount, 1);
    expect(outcome.briefingNotificationShown, isTrue);
    expect(await storage.readServerUrl(), 'http://127.0.0.1:4000');
    expect(await storage.readNextWakeUp(), wakeUp);
  });

  test('the server stays off until something is due', () async {
    await sync();
    final quiet = await sync(wakeUp.subtract(const Duration(minutes: 1)));
    expect(quiet.succeeded, isTrue);
    expect(quiet.briefingSkipReason, 'nothing_due');
    expect(server.starts, 1);
    await sync(wakeUp);
    expect(server.starts, 2);
  });

  test('a failed run is tried again', () async {
    remindersFail = true;
    expect((await sync()).succeeded, isFalse);
    expect(await storage.readNextWakeUp(), isNull);
    remindersFail = false;
    server.fails = true;
    expect((await sync()).succeeded, isFalse);
    server.fails = false;
    expect((await sync()).succeeded, isTrue);
  });

  test('a phone that uses another server does not start its own', () async {
    await storage.writeServerMode(ServerMode.remote);
    final outcome = await sync();
    expect(server.starts, 0);
    expect(outcome.skippedUnauthenticated, isTrue);
  });
}
