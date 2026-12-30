/// A deck of flash cards.
class CardDeck {
  const CardDeck({
    required this.id,
    required this.name,
    required this.cards,
    required this.due,
    this.course,
  });

  factory CardDeck.fromJson(Map<String, dynamic> json) => CardDeck(
    id: '${json['id'] ?? ''}',
    name: '${json['name'] ?? ''}',
    course: json['course'] as String?,
    cards: _count(json['cards']),
    due: _count(json['due']),
  );

  final String id;
  final String name;
  final String? course;

  /// All cards in it, and those to review today.
  final int cards;
  final int due;
}

/// How many cards wait on a day if none is answered before.
typedef DueDay = ({DateTime day, int due});

/// All decks, with what the reminder needs.
class CardOverview {
  const CardOverview({
    required this.decks,
    required this.due,
    required this.days,
    required this.timezone,
    this.remindTime,
  });

  factory CardOverview.fromJson(Map<String, dynamic> json) => CardOverview(
    decks: [for (final item in _maps(json['items'])) CardDeck.fromJson(item)],
    due: _count(json['due']),
    days: [
      for (final item in _maps(json['days']))
        if (DateTime.tryParse('${item['day']}') case final day?)
          (day: day, due: _count(item['due'])),
    ],
    timezone: '${json['timezone'] ?? 'UTC'}',
    remindTime: json['remind_time'] as String?,
  );

  final List<CardDeck> decks;
  final int due;

  /// Today and the days after it.
  final List<DueDay> days;
  final String timezone;

  /// `HH:MM`, or null without a reminder.
  final String? remindTime;
}

/// The two sides of a card that is not stored yet.
typedef CardText = ({String question, String answer});

CardText cardTextFromJson(Map<String, dynamic> json) =>
    (question: '${json['question'] ?? ''}', answer: '${json['answer'] ?? ''}');

class FlashCard {
  const FlashCard({
    required this.id,
    required this.question,
    required this.answer,
    required this.dueAt,
    required this.reviews,
  });

  factory FlashCard.fromJson(Map<String, dynamic> json) => FlashCard(
    id: '${json['id'] ?? ''}',
    question: '${json['question'] ?? ''}',
    answer: '${json['answer'] ?? ''}',
    dueAt:
        DateTime.tryParse('${json['due_at']}')?.toLocal() ??
        DateTime.fromMillisecondsSinceEpoch(0),
    reviews: _count(json['reviews']),
  );

  final String id;
  final String question;
  final String answer;
  final DateTime dueAt;

  /// How often it was answered. Zero for a new card.
  final int reviews;
}

/// How well the user knew a card.
enum CardRating { again, hard, good, easy }

/// The time after which each answer asks a card again.
typedef CardAnswer = ({CardRating rating, Duration interval});

/// The cards to review today.
class CardReview {
  const CardReview({required this.askedAt, required this.due, this.next});

  factory CardReview.fromJson(Map<String, dynamic> json) {
    final next = _maps(json['items']).firstOrNull;
    return CardReview(
      askedAt: '${json['asked_at']}',
      due: _count(json['due']),
      next: next == null ? null : ReviewCard.fromJson(next),
    );
  }

  /// Goes back to the server with the answer, so that the interval on the
  /// button is the one that counts.
  final String askedAt;
  final int due;

  /// Null when none is left.
  final ReviewCard? next;
}

class ReviewCard {
  const ReviewCard({required this.card, required this.answers, this.note});

  factory ReviewCard.fromJson(Map<String, dynamic> json) => ReviewCard(
    card: FlashCard.fromJson(json),
    note: json['note'] as String?,
    answers: [
      for (final item in _maps(json['answers']))
        if (CardRating.values.asNameMap()['${item['rating']}']
            case final rating?)
          (
            rating: rating,
            interval: Duration(
              days: _count(item['days']),
              minutes: _count(item['minutes']),
            ),
          ),
    ],
  );

  final FlashCard card;

  /// The name of the note it was made from.
  final String? note;
  final List<CardAnswer> answers;
}

int _count(Object? value) => value is int ? value : 0;

Iterable<Map<String, dynamic>> _maps(Object? items) => items is List
    ? items.whereType<Map>().map((item) => item.cast<String, dynamic>())
    : const [];
