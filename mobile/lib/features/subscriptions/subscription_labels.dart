import '../../core/l10n.dart';
import '../../core/models/subscription_models.dart';

/// `Tomorrow`, `5 Jan`, or `3 days late`.
String dueDay(DateTime day, DateTime today) {
  final days = daysBetween(today, day);
  return switch (days) {
    0 => tr('Today', 'Hari ini'),
    1 => tr('Tomorrow', 'Besok'),
    -1 => tr('Yesterday', 'Kemarin'),
    < 0 => tr('${-days} days ago', '${-days} hari lalu'),
    _ => formatShortDay(day, now: today),
  };
}

/// How long ago, in months once there is one.
String _since(DateTime day, DateTime today) {
  final days = daysBetween(day, today);
  final months = days ~/ 30;
  return months < 1
      ? tr('$days days ago', '$days hari lalu')
      : months == 1
      ? tr('a month ago', 'sebulan lalu')
      : tr('$months months ago', '$months bulan lalu');
}

/// Asks for one that was not marked as used for a while. The app knows of no
/// other use, so it says no more than that.
String askIfNeeded(SubscriptionItem item, DateTime today) {
  final used = item.lastUsedOn;
  return used == null
      ? tr(
          '${item.name} was added ${_since(item.createdOn, today)} and never '
              'marked as used. Do you still need it?',
          '${item.name} dicatat ${_since(item.createdOn, today)} dan belum '
              'pernah ditandai dipakai. Masih perlu?',
        )
      : tr(
          '${item.name} was last marked as used ${_since(used, today)}. Do you '
              'still need it?',
          '${item.name} terakhir ditandai dipakai ${_since(used, today)}. '
              'Masih perlu?',
        );
}

/// The choices of a reminder. -1 is none.
Map<int, String> get remindChoices => {
  -1: tr('Off', 'Mati'),
  0: tr('On the day', 'Hari itu juga'),
  1: tr('1 day before', '1 hari sebelumnya'),
  3: tr('3 days before', '3 hari sebelumnya'),
  7: tr('7 days before', '7 hari sebelumnya'),
};

String remindLabel(int? days) =>
    remindChoices[days ?? -1] ??
    tr('$days days before', '$days hari sebelumnya');
