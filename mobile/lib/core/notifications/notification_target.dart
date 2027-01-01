import 'package:flutter/foundation.dart';

import 'alarm_plan.dart';
import 'reminder_actions.dart';
import 'routine_alerts.dart';

enum TargetKind {
  task,
  note,
  debt,
  subscription,
  event,
  reminder,
  habit,
  workout,
  lesson,
}

/// What a notification is about, which a touch on it opens.
@immutable
class NotificationTarget {
  const NotificationTarget(this.kind, this.id, {this.rangAt});

  final TargetKind kind;
  final String id;

  /// When it rang, as far as the notification tells.
  final DateTime? rangAt;

  static const _prefixes = {
    kHabitAlertPayloadPrefix: TargetKind.habit,
    kWorkoutAlertPayloadPrefix: TargetKind.workout,
    kClassAlertPayloadPrefix: TargetKind.lesson,
  };

  /// Reads the [payload] of a notification that was touched at [now]. Null for
  /// one that has no target or a page of its own, such as a summary.
  static NotificationTarget? of(String? payload, DateTime now) {
    if (payload == null) {
      return null;
    }
    final (payload: content, :time, :repeat) = readAlarmTime(payload);
    for (final MapEntry(key: prefix, value: kind) in _prefixes.entries) {
      if (content.startsWith(prefix)) {
        return NotificationTarget(
          kind,
          content.substring(prefix.length),
          rangAt: time == null ? null : lastAlarmTime(time, repeat, now),
        );
      }
    }
    final reminder = ReminderPayload.parse(payload);
    // Every other kind of notification starts with its name and a colon.
    if (reminder == null ||
        reminder.reminderId.isEmpty ||
        reminder.reminderId.contains(':')) {
      return null;
    }
    final target = reminder.target;
    if (target != null && target.kind == TargetKind.event && time != null) {
      // An activity can repeat, and this tells which time was meant.
      return NotificationTarget(
        target.kind,
        target.id,
        rangAt: lastAlarmTime(time, repeat, now),
      );
    }
    return target ??
        NotificationTarget(TargetKind.reminder, reminder.reminderId);
  }

  /// Reads what [encode] wrote.
  static NotificationTarget? decode(String text) {
    final split = text.indexOf('/');
    final kind = split < 0
        ? null
        : TargetKind.values.asNameMap()[text.substring(0, split)];
    return kind == null
        ? null
        : NotificationTarget(kind, text.substring(split + 1));
  }

  /// Such as `task/<id>`.
  String encode() => '${kind.name}/$id';

  @override
  bool operator ==(Object other) =>
      other is NotificationTarget &&
      other.kind == kind &&
      other.id == id &&
      other.rangAt == rangAt;

  @override
  int get hashCode => Object.hash(kind, id, rangAt);
}
