import 'package:flutter/foundation.dart';

import '../models/domain_models.dart';
import '../network/api_models.dart';
import '../network/jarvis_api_client.dart';
import '../storage/token_storage.dart';
import 'alarm_plan.dart';
import 'notification_target.dart';

const String kReminderDoneActionId = 'reminder_done';
const String kReminderSnoozeActionId = 'reminder_snooze';
const Duration kReminderSnooze = Duration(minutes: 10);

/// Marks an alarm that the user postponed among all alarms of the app.
const String _snoozePrefix = 'snooze:';

/// Marks the alarm of a debt or a subscription, so that it keeps its sound when
/// the user postpones it.
const String _moneyPrefix = 'money:';

/// What a reminder notification carries: enough to ring again without a server.
class ReminderPayload {
  const ReminderPayload({
    required this.reminderId,
    required this.title,
    this.isSnoozed = false,
    this.isMoney = false,
    this.target,
  });

  /// Alarms that an older version of the app set hold only the reminder id, or
  /// that and the title.
  static ReminderPayload? parse(String? text) {
    if (text == null || text.isEmpty) {
      return null;
    }
    final (:payload, time: _, repeat: _) = readAlarmTime(text);
    final isSnoozed = payload.startsWith(_snoozePrefix);
    final marked = isSnoozed
        ? payload.substring(_snoozePrefix.length)
        : payload;
    final isMoney = marked.startsWith(_moneyPrefix);
    final content = isMoney ? marked.substring(_moneyPrefix.length) : marked;
    final split = content.indexOf('\n');
    final ids = (split < 0 ? content : content.substring(0, split)).split(' ');
    return ReminderPayload(
      reminderId: ids.first,
      target: ids.length < 2 ? null : NotificationTarget.decode(ids[1]),
      title: split < 0 ? '' : content.substring(split + 1),
      isSnoozed: isSnoozed,
      isMoney: isMoney,
    );
  }

  final String reminderId;
  final String title;
  final bool isSnoozed;
  final bool isMoney;

  /// The task, note, debt or subscription that it belongs to. Null when there is
  /// none, or when an older version of the app set the alarm.
  final NotificationTarget? target;

  String encode() =>
      '${isSnoozed ? _snoozePrefix : ''}${isMoney ? _moneyPrefix : ''}'
      '$reminderId${target == null ? '' : ' ${target!.encode()}'}\n$title';
}

/// Tells the server which reminders the user finished from a notification.
/// Returns whether any reminder changed. What fails is tried again next time.
Future<bool> applyFinishedReminders(
  TokenStorage storage,
  JarvisApiClient apiClient,
) async {
  final Map<String, DateTime> finished;
  try {
    finished = await storage.readFinishedReminders();
  } catch (error) {
    debugPrint('Unable to read finished reminders: $error');
    return false;
  }
  var changed = false;
  for (final entry in finished.entries) {
    final path = '/api/v1/reminders/${entry.key}';
    try {
      final reminder = ReminderItem.fromJson(
        ((await apiClient.getJson(path)) as Map).cast<String, dynamic>(),
      );
      // Finished or moved to a later time in the app since then.
      if (reminder.status == 'scheduled' &&
          !reminder.remindAt.toUtc().isAfter(entry.value.toUtc())) {
        await apiClient.patchJson(
          path,
          body: const <String, dynamic>{'status': 'completed'},
        );
        changed = true;
      }
      await storage.removeFinishedReminder(entry.key);
    } on ApiException catch (error) {
      if (error.statusCode == 404) {
        await storage.removeFinishedReminder(entry.key);
      }
    } catch (error) {
      debugPrint('Unable to finish a reminder: $error');
    }
  }
  return changed;
}
