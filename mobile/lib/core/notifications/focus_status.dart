import 'package:flutter/foundation.dart';

import '../l10n.dart';
import '../models/focus_models.dart';

/// What the silent notification of a focus session or a break tells.
@immutable
class FocusStatus {
  const FocusStatus({
    required this.sessionId,
    required this.title,
    required this.text,
    this.endsAt,
  });

  final String sessionId;
  final String title;
  final String text;

  /// By the clock of this phone. Null while paused, when no clock runs.
  final DateTime? endsAt;
}

/// The status of [session] with [left] to go, which ends at [endsAt] on this
/// phone. Null when it is over.
FocusStatus? planFocusStatus(
  FocusSession session,
  DateTime endsAt,
  Duration left,
  DateTime now,
) {
  final isPaused = session.pausedAt != null;
  if (isPaused ? left <= Duration.zero : !endsAt.isAfter(now)) {
    return null;
  }
  final kind = session.isBreak
      ? tr('Break', 'Istirahat')
      : tr('Focus session', 'Sesi fokus');
  final subject = [session.title, session.course]
      .whereType<String>()
      .where((text) => !session.isBreak && text.isNotEmpty)
      .firstOrNull;
  final seconds = (left.inMilliseconds / 1000).ceil();
  final time =
      '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  return FocusStatus(
    sessionId: session.id,
    title: subject ?? kind,
    text: isPaused
        ? tr('Paused, $time left', 'Dijeda, sisa $time')
        : subject == null
        ? tr('Time left', 'Sisa waktu')
        : kind,
    endsAt: isPaused ? null : endsAt,
  );
}
