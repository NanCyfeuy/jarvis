import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/background/proactive_sync_service.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';

const _notifChannel = MethodChannel('dexterous.com/flutter/local_notifications');

class _RecordingReminderScheduler extends InMemoryReminderNotificationScheduler {
  final List<bool> allowPromptArgs = <bool>[];

  @override
  Future<void> syncReminders(
    List<ReminderItem> reminders, {
    DateTime? now,
    bool allowPermissionPrompt = true,
  }) async {
    allowPromptArgs.add(allowPermissionPrompt);
    await super.syncReminders(
      reminders,
      now: now,
      allowPermissionPrompt: allowPermissionPrompt,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final fixedNow = DateTime.utc(2026, 12, 22, 1, 0, 0);
  final futureRemindAt = fixedNow.add(const Duration(hours: 3)).toIso8601String();

  Map<String, dynamic> buildBriefingJson({
    String date = '2026-12-22',
    bool quietHoursActive = false,
    String proactivityLevel = 'balanced',
    String summaryText = 'Selamat pagi! Ada 1 pengingat hari ini.',
  }) {
    return {
      'id': 'b-1',
      'briefing_date': date,
      'timezone': 'Asia/Jakarta',
      'language': 'id',
      'summary_text': summaryText,
      'highlights': ['1 pengingat hari ini'],
      'insights': const <Map<String, dynamic>>[],
      'generated_by': 'llm',
      'cached': true,
      'quiet_hours_active': quietHoursActive,
      'proactivity_level': proactivityLevel,
      'created_at': fixedNow.toIso8601String(),
      'updated_at': fixedNow.toIso8601String(),
    };
  }

  Map<String, dynamic> buildRemindersJson() {
    return {
      'items': [
        {
          'id': 'rem-future-1',
          'task_id': null,
          'title': 'Telepon Budi',
          'remind_at': futureRemindAt,
          'status': 'scheduled',
          'recurrence_rule': null,
          'created_at': fixedNow.toIso8601String(),
          'updated_at': fixedNow.toIso8601String(),
        },
      ],
      'total': 1,
    };
  }

  test('runProactiveBackgroundSync skips network calls when unauthenticated', () async {
    var networkCalls = 0;
    final storage = MemoryTokenStorage();
    final api = JarvisApiClient(
      storage: storage,
      httpClient: MockClient((request) async {
        networkCalls++;
        return http.Response('{}', 200);
      }),
    );
    addTearDown(api.close);
    final scheduler = _RecordingReminderScheduler();

    final outcome = await runProactiveBackgroundSync(
      storage: storage,
      apiClient: api,
      notificationScheduler: scheduler,
      now: fixedNow,
    );

    expect(outcome.succeeded, isTrue);
    expect(outcome.skippedUnauthenticated, isTrue);
    expect(outcome.briefingNotificationShown, isFalse);
    expect(networkCalls, 0);
    expect(scheduler.syncedCount, 0);
  });

  test(
    'runProactiveBackgroundSync syncs upcoming reminders and shows daily briefing once per day',
    () async {
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'access-1',
        initialRefreshToken: 'refresh-1',
      );
      final api = JarvisApiClient(
        storage: storage,
        httpClient: MockClient((request) async {
          if (request.url.path == '/api/v1/reminders') {
            return http.Response(jsonEncode(buildRemindersJson()), 200);
          }
          if (request.url.path == '/api/v1/briefings/today') {
            return http.Response(jsonEncode(buildBriefingJson()), 200);
          }
          return http.Response('{}', 404);
        }),
      );
      addTearDown(api.close);
      final scheduler = _RecordingReminderScheduler();

      final first = await runProactiveBackgroundSync(
        storage: storage,
        apiClient: api,
        notificationScheduler: scheduler,
        now: fixedNow,
      );

      expect(first.succeeded, isTrue);
      expect(first.skippedUnauthenticated, isFalse);
      expect(first.syncedRemindersCount, 1);
      expect(first.briefingNotificationShown, isTrue);
      expect(first.briefingSkipReason, isNull);
      expect(scheduler.allowPromptArgs, [false]);
      expect(scheduler.shownBriefings, hasLength(1));
      expect(
        scheduler.shownBriefings.single.body,
        'Selamat pagi! Ada 1 pengingat hari ini.',
      );
      expect(await storage.readLastBriefingNotifiedDate(), '2026-12-22');

      final second = await runProactiveBackgroundSync(
        storage: storage,
        apiClient: api,
        notificationScheduler: scheduler,
        now: fixedNow.add(const Duration(minutes: 30)),
      );

      expect(second.succeeded, isTrue);
      expect(second.briefingNotificationShown, isFalse);
      expect(second.briefingSkipReason, 'already_notified_today');
      expect(scheduler.shownBriefings, hasLength(1));
    },
  );

  test(
    'runProactiveBackgroundSync suppresses briefing during quiet hours while still syncing reminders',
    () async {
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'access-1',
        initialRefreshToken: 'refresh-1',
      );
      final api = JarvisApiClient(
        storage: storage,
        httpClient: MockClient((request) async {
          if (request.url.path == '/api/v1/reminders') {
            return http.Response(jsonEncode(buildRemindersJson()), 200);
          }
          if (request.url.path == '/api/v1/briefings/today') {
            return http.Response(
              jsonEncode(buildBriefingJson(quietHoursActive: true)),
              200,
            );
          }
          return http.Response('{}', 404);
        }),
      );
      addTearDown(api.close);
      final scheduler = _RecordingReminderScheduler();

      final outcome = await runProactiveBackgroundSync(
        storage: storage,
        apiClient: api,
        notificationScheduler: scheduler,
        now: fixedNow,
      );

      expect(outcome.succeeded, isTrue);
      expect(outcome.syncedRemindersCount, 1);
      expect(outcome.briefingNotificationShown, isFalse);
      expect(outcome.briefingSkipReason, 'quiet_hours');
      expect(scheduler.shownBriefings, isEmpty);
      expect(await storage.readLastBriefingNotifiedDate(), isNull);
    },
  );

  test(
    'runProactiveBackgroundSync suppresses briefing when proactivity_level is quiet',
    () async {
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'access-1',
        initialRefreshToken: 'refresh-1',
      );
      final api = JarvisApiClient(
        storage: storage,
        httpClient: MockClient((request) async {
          if (request.url.path == '/api/v1/reminders') {
            return http.Response(jsonEncode(buildRemindersJson()), 200);
          }
          if (request.url.path == '/api/v1/briefings/today') {
            return http.Response(
              jsonEncode(buildBriefingJson(proactivityLevel: 'quiet')),
              200,
            );
          }
          return http.Response('{}', 404);
        }),
      );
      addTearDown(api.close);
      final scheduler = _RecordingReminderScheduler();

      final outcome = await runProactiveBackgroundSync(
        storage: storage,
        apiClient: api,
        notificationScheduler: scheduler,
        now: fixedNow,
      );

      expect(outcome.succeeded, isTrue);
      expect(outcome.syncedRemindersCount, 1);
      expect(outcome.briefingNotificationShown, isFalse);
      expect(outcome.briefingSkipReason, 'proactivity_quiet');
      expect(scheduler.shownBriefings, isEmpty);
    },
  );

  test(
    'runProactiveBackgroundSync handles expired session cleanly without retry loop',
    () async {
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'expired-access',
        initialRefreshToken: 'expired-refresh',
      );
      final api = JarvisApiClient(
        storage: storage,
        httpClient: MockClient((request) async {
          return http.Response(
            jsonEncode({
              'error': {'code': 'UNAUTHORIZED', 'message': 'Expired'},
            }),
            401,
          );
        }),
      );
      addTearDown(api.close);
      final scheduler = _RecordingReminderScheduler();

      final outcome = await runProactiveBackgroundSync(
        storage: storage,
        apiClient: api,
        notificationScheduler: scheduler,
        now: fixedNow,
      );

      expect(outcome.succeeded, isTrue);
      expect(outcome.skippedUnauthenticated, isTrue);
      expect(outcome.briefingNotificationShown, isFalse);
    },
  );

  test(
    'runProactiveBackgroundSync returns succeeded false on transient server error for WorkManager backoff',
    () async {
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'access-1',
        initialRefreshToken: 'refresh-1',
      );
      final api = JarvisApiClient(
        storage: storage,
        httpClient: MockClient((request) async {
          return http.Response('Service Unavailable', 503);
        }),
      );
      addTearDown(api.close);
      final scheduler = _RecordingReminderScheduler();

      final outcome = await runProactiveBackgroundSync(
        storage: storage,
        apiClient: api,
        notificationScheduler: scheduler,
        now: fixedNow,
      );

      expect(outcome.succeeded, isFalse);
      expect(outcome.briefingNotificationShown, isFalse);
    },
  );

  test(
    'AuthController schedules periodic background sync on bootstrap/login and cancels on logout/expiry',
    () async {
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'access-1',
        initialRefreshToken: 'refresh-1',
      );
      final bgScheduler = InMemoryBackgroundSyncScheduler();
      final notifScheduler = InMemoryReminderNotificationScheduler();
      final api = JarvisApiClient(
        storage: storage,
        httpClient: MockClient((request) async {
          if (request.url.path == '/api/v1/auth/me') {
            return http.Response(
              jsonEncode({
                'id': 'u-1',
                'email': 'owner@example.com',
                'username': 'owner',
                'full_name': 'Owner',
              }),
              200,
            );
          }
          if (request.url.path == '/api/v1/auth/logout') {
            return http.Response('', 204);
          }
          return http.Response('{}', 200);
        }),
      );
      final auth = AuthController(
        apiClient: api,
        storage: storage,
        notificationScheduler: notifScheduler,
        backgroundSyncScheduler: bgScheduler,
      );
      addTearDown(() {
        auth.dispose();
        api.close();
      });

      await auth.bootstrap();
      expect(auth.phase, AuthPhase.authenticated);
      expect(bgScheduler.scheduleCalls, 1);
      expect(bgScheduler.isScheduled, isTrue);

      await auth.logout();
      expect(auth.phase, AuthPhase.unauthenticated);
      expect(bgScheduler.cancelCalls, greaterThanOrEqualTo(1));
      expect(bgScheduler.isScheduled, isFalse);

      auth.handleSessionExpired();
      expect(bgScheduler.cancelCalls, greaterThanOrEqualTo(2));
    },
  );

  test(
    'LocalReminderNotificationService.showBriefingNotification respects Android permission status',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      var enabled = true;
      final shownCalls = <Map<Object?, Object?>>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_notifChannel, (call) async {
            switch (call.method) {
              case 'initialize':
                return true;
              case 'areNotificationsEnabled':
                return enabled;
              case 'show':
                shownCalls.add((call.arguments as Map<Object?, Object?>));
                return null;
            }
            return null;
          });
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(_notifChannel, null);
      });

      final service = LocalReminderNotificationService();
      final ok = await service.showBriefingNotification(
        title: 'JARVIS Daily Briefing',
        body: 'Ringkasan pagi siap.',
        payload: 'briefing:2026-12-22',
      );
      expect(ok, isTrue);
      expect(shownCalls, hasLength(1));
      expect(shownCalls.single['title'], 'JARVIS Daily Briefing');

      enabled = false;
      final denied = await service.showBriefingNotification(
        title: 'JARVIS Daily Briefing',
        body: 'Tidak boleh muncul.',
        payload: 'briefing:2026-12-22',
      );
      expect(denied, isFalse);
      expect(shownCalls, hasLength(1));
    },
  );

  test(
    'runProactiveBackgroundSync notifies again on next calendar day and retries after permission granted',
    () async {
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'access-1',
        initialRefreshToken: 'refresh-1',
      );
      var currentDate = '2026-12-22';
      final api = JarvisApiClient(
        storage: storage,
        httpClient: MockClient((request) async {
          if (request.url.path == '/api/v1/reminders') {
            return http.Response(jsonEncode(buildRemindersJson()), 200);
          }
          if (request.url.path == '/api/v1/briefings/today') {
            return http.Response(
              jsonEncode(buildBriefingJson(date: currentDate)),
              200,
            );
          }
          return http.Response('{}', 404);
        }),
      );
      addTearDown(api.close);

      // Permission denied must NOT mark lastBriefingNotifiedDate.
      final deniedScheduler = _DeniedBriefingScheduler();
      final blocked = await runProactiveBackgroundSync(
        storage: storage,
        apiClient: api,
        notificationScheduler: deniedScheduler,
        now: fixedNow,
      );
      expect(blocked.succeeded, isTrue);
      expect(blocked.briefingNotificationShown, isFalse);
      expect(blocked.briefingSkipReason, 'permission_denied');
      expect(await storage.readLastBriefingNotifiedDate(), isNull);

      // Once permission is granted, same-day briefing fires and next day fires again.
      final grantedScheduler = _RecordingReminderScheduler();
      final day1 = await runProactiveBackgroundSync(
        storage: storage,
        apiClient: api,
        notificationScheduler: grantedScheduler,
        now: fixedNow,
      );
      expect(day1.briefingNotificationShown, isTrue);
      expect(await storage.readLastBriefingNotifiedDate(), '2026-12-22');

      currentDate = '2026-12-23';
      final day2 = await runProactiveBackgroundSync(
        storage: storage,
        apiClient: api,
        notificationScheduler: grantedScheduler,
        now: fixedNow.add(const Duration(days: 1)),
      );
      expect(day2.briefingNotificationShown, isTrue);
      expect(await storage.readLastBriefingNotifiedDate(), '2026-12-23');
      expect(grantedScheduler.shownBriefings, hasLength(2));
    },
  );
}

class _DeniedBriefingScheduler extends _RecordingReminderScheduler {
  @override
  Future<bool> showBriefingNotification({
    required String title,
    required String body,
    String? payload,
  }) async {
    return false;
  }
}
