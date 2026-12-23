import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:workmanager/workmanager.dart';

import '../models/domain_models.dart';
import '../network/api_models.dart';
import '../network/jarvis_api_client.dart';
import '../notifications/reminder_notification_service.dart';
import '../storage/token_storage.dart';
import 'android_host_check_stub.dart'
    if (dart.library.io) 'android_host_check_io.dart';

const String kJarvisProactiveSyncUniqueName = 'jarvis_proactive_sync_periodic';
const String kJarvisProactiveSyncTaskName = 'jarvisProactiveSync';

class ProactiveSyncOutcome {
  const ProactiveSyncOutcome({
    required this.succeeded,
    required this.skippedUnauthenticated,
    required this.syncedRemindersCount,
    required this.briefingNotificationShown,
    this.briefingSkipReason,
  });

  final bool succeeded;
  final bool skippedUnauthenticated;
  final int syncedRemindersCount;
  final bool briefingNotificationShown;
  final String? briefingSkipReason;
}

List<ReminderItem> _parseReminders(dynamic decoded) {
  final rawList = decoded is Map
      ? decoded['items']
      : (decoded is List ? decoded : null);
  if (rawList is! List) {
    return const <ReminderItem>[];
  }
  return rawList
      .whereType<Map>()
      .map(
        (item) => ReminderItem.fromJson(
          item is Map<String, dynamic>
              ? item
              : item.map((key, value) => MapEntry(key.toString(), value)),
        ),
      )
      .toList(growable: false);
}

Future<ProactiveSyncOutcome> runProactiveBackgroundSync({
  required TokenStorage storage,
  required JarvisApiClient apiClient,
  required ReminderNotificationScheduler notificationScheduler,
  DateTime? now,
}) async {
  final serverUrl = await storage.readServerUrl();
  final accessToken = await storage.readAccessToken();
  final refreshToken = await storage.readRefreshToken();
  final hasUrl = serverUrl != null && serverUrl.trim().isNotEmpty;
  final hasSessionToken =
      (accessToken != null && accessToken.isNotEmpty) ||
      (refreshToken != null && refreshToken.isNotEmpty);

  if (!hasUrl || !hasSessionToken) {
    return const ProactiveSyncOutcome(
      succeeded: true,
      skippedUnauthenticated: true,
      syncedRemindersCount: 0,
      briefingNotificationShown: false,
    );
  }

  try {
    final remindersDecoded = await apiClient.getJson('/api/v1/reminders');
    final reminders = _parseReminders(remindersDecoded);
    await notificationScheduler.syncReminders(
      reminders,
      now: now,
      allowPermissionPrompt: false,
    );
    final syncedRemindersCount = notificationScheduler.syncedCount;

    final briefingDecoded = await apiClient.getJson('/api/v1/briefings/today');
    if (briefingDecoded is! Map) {
      return ProactiveSyncOutcome(
        succeeded: true,
        skippedUnauthenticated: false,
        syncedRemindersCount: syncedRemindersCount,
        briefingNotificationShown: false,
        briefingSkipReason: 'empty_summary',
      );
    }

    final briefingMap = briefingDecoded is Map<String, dynamic>
        ? briefingDecoded
        : briefingDecoded.map((key, value) => MapEntry(key.toString(), value));
    final briefing = DailyBriefingItem.fromJson(briefingMap);

    if (briefing.quietHoursActive) {
      return ProactiveSyncOutcome(
        succeeded: true,
        skippedUnauthenticated: false,
        syncedRemindersCount: syncedRemindersCount,
        briefingNotificationShown: false,
        briefingSkipReason: 'quiet_hours',
      );
    }

    if (briefing.proactivityLevel == 'quiet') {
      return ProactiveSyncOutcome(
        succeeded: true,
        skippedUnauthenticated: false,
        syncedRemindersCount: syncedRemindersCount,
        briefingNotificationShown: false,
        briefingSkipReason: 'proactivity_quiet',
      );
    }

    final summary = briefing.summaryText.trim();
    if (summary.isEmpty) {
      return ProactiveSyncOutcome(
        succeeded: true,
        skippedUnauthenticated: false,
        syncedRemindersCount: syncedRemindersCount,
        briefingNotificationShown: false,
        briefingSkipReason: 'empty_summary',
      );
    }

    final lastNotifiedDate = await storage.readLastBriefingNotifiedDate();
    if (lastNotifiedDate != null &&
        briefing.briefingDate.isNotEmpty &&
        lastNotifiedDate == briefing.briefingDate) {
      return ProactiveSyncOutcome(
        succeeded: true,
        skippedUnauthenticated: false,
        syncedRemindersCount: syncedRemindersCount,
        briefingNotificationShown: false,
        briefingSkipReason: 'already_notified_today',
      );
    }

    final shown = await notificationScheduler.showBriefingNotification(
      title: 'JARVIS Daily Briefing',
      body: summary,
      payload: 'briefing:${briefing.briefingDate}',
    );
    if (shown) {
      if (briefing.briefingDate.isNotEmpty) {
        await storage.writeLastBriefingNotifiedDate(briefing.briefingDate);
      }
      return ProactiveSyncOutcome(
        succeeded: true,
        skippedUnauthenticated: false,
        syncedRemindersCount: syncedRemindersCount,
        briefingNotificationShown: true,
      );
    }

    return ProactiveSyncOutcome(
      succeeded: true,
      skippedUnauthenticated: false,
      syncedRemindersCount: syncedRemindersCount,
      briefingNotificationShown: false,
      briefingSkipReason: 'permission_denied',
    );
  } on ApiException catch (e) {
    final isAuthError =
        e.statusCode == 401 ||
        e.statusCode == 403 ||
        e.code == 'SESSION_EXPIRED' ||
        e.code == 'UNAUTHORIZED';
    if (isAuthError) {
      return const ProactiveSyncOutcome(
        succeeded: true,
        skippedUnauthenticated: true,
        syncedRemindersCount: 0,
        briefingNotificationShown: false,
      );
    }
    return const ProactiveSyncOutcome(
      succeeded: false,
      skippedUnauthenticated: false,
      syncedRemindersCount: 0,
      briefingNotificationShown: false,
    );
  } catch (_) {
    return const ProactiveSyncOutcome(
      succeeded: false,
      skippedUnauthenticated: false,
      syncedRemindersCount: 0,
      briefingNotificationShown: false,
    );
  }
}

abstract class BackgroundSyncScheduler {
  Future<void> initialize();

  Future<void> schedulePeriodicSync();

  Future<void> cancelAll();
}

class WorkmanagerBackgroundSyncScheduler implements BackgroundSyncScheduler {
  bool get _isAndroid =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      isAndroidHost;

  @override
  Future<void> initialize() async {
    if (!_isAndroid) {
      return;
    }
    try {
      await Workmanager().initialize(jarvisBackgroundCallbackDispatcher);
    } on MissingPluginException {
      // Ignore in headless or test environments without native plugin bindings.
    } catch (_) {
      // Ignore native WorkManager initialization errors.
    }
  }

  @override
  Future<void> schedulePeriodicSync() async {
    if (!_isAndroid) {
      return;
    }
    try {
      await Workmanager().registerPeriodicTask(
        kJarvisProactiveSyncUniqueName,
        kJarvisProactiveSyncTaskName,
        frequency: const Duration(minutes: 30),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
        constraints: Constraints(networkType: NetworkType.connected),
      );
    } on MissingPluginException {
      // Ignore in headless or test environments without native plugin bindings.
    } catch (_) {
      // Ignore native WorkManager registration errors.
    }
  }

  @override
  Future<void> cancelAll() async {
    if (!_isAndroid) {
      return;
    }
    try {
      await Workmanager().cancelAll();
    } on MissingPluginException {
      // Ignore in headless or test environments without native plugin bindings.
    } catch (_) {
      // Ignore native WorkManager cancellation errors.
    }
  }
}

class InMemoryBackgroundSyncScheduler implements BackgroundSyncScheduler {
  bool _isInitialized = false;
  bool _isScheduled = false;
  int _scheduleCalls = 0;
  int _cancelCalls = 0;

  bool get isInitialized => _isInitialized;
  bool get isScheduled => _isScheduled;
  int get scheduleCalls => _scheduleCalls;
  int get cancelCalls => _cancelCalls;

  @override
  Future<void> initialize() async {
    _isInitialized = true;
  }

  @override
  Future<void> schedulePeriodicSync() async {
    _scheduleCalls++;
    _isScheduled = true;
  }

  @override
  Future<void> cancelAll() async {
    _cancelCalls++;
    _isScheduled = false;
  }
}

@pragma('vm:entry-point')
void jarvisBackgroundCallbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        AndroidFlutterLocalNotificationsPlugin.registerWith();
      } catch (_) {
        // Ignore if already registered by the Android background engine.
      }
    }
    final storage = SecureTokenStorage();
    final apiClient = JarvisApiClient(storage: storage);
    final scheduler = LocalReminderNotificationService();
    try {
      final outcome = await runProactiveBackgroundSync(
        storage: storage,
        apiClient: apiClient,
        notificationScheduler: scheduler,
      );
      return outcome.succeeded;
    } catch (_) {
      return false;
    } finally {
      apiClient.close();
    }
  });
}
