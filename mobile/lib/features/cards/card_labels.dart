import '../../core/l10n.dart';
import '../../core/models/card_item.dart';
import '../../core/theme.dart';

String formatInterval(Duration interval) {
  final days = interval.inDays;
  final minutes = interval.inMinutes;
  return days > 0
      ? tr(days == 1 ? '1 day' : '$days days', '$days hari')
      : tr(minutes == 1 ? '1 minute' : '$minutes min', '$minutes menit');
}

String ratingName(CardRating rating) => switch (rating) {
  CardRating.again => tr('Forgot', 'Lupa'),
  CardRating.hard => tr('Hard', 'Sulit'),
  CardRating.good => tr('Good', 'Ingat'),
  CardRating.easy => tr('Easy', 'Mudah'),
};

JarvisHue ratingHue(CardRating rating) => switch (rating) {
  CardRating.again => JarvisHue.red,
  CardRating.hard => JarvisHue.orange,
  CardRating.good => JarvisHue.blue,
  CardRating.easy => JarvisHue.green,
};

String countCards(int count) =>
    tr(count == 1 ? '1 card' : '$count cards', '$count kartu');

/// When a card is asked again.
String cardDueLabel(FlashCard card, DateTime now) => card.reviews == 0
    ? tr('New', 'Baru')
    : daysBetween(now, card.dueAt) <= 0
    ? tr('Today', 'Hari ini')
    : formatDay(card.dueAt, now: now);
