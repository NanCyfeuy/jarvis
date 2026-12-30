import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/models/card_item.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';
import '../../core/notifications/reminder_notification_service.dart';
import '../../core/notifications/routine_alerts.dart';

String _describe(Object error) =>
    error is ApiException ? error.message : error.toString();

/// The decks of flash cards and the reminder for those that wait. What changes
/// something throws an [ApiException] when it fails, and loads the decks again.
class CardsController extends ChangeNotifier {
  CardsController({
    required JarvisApiClient apiClient,
    required ReminderNotificationScheduler notificationScheduler,
    DateTime Function()? clock,
  }) : _apiClient = apiClient,
       _notificationScheduler = notificationScheduler,
       _clock = clock ?? DateTime.now;

  static const _path = '/api/v1/cards';

  final JarvisApiClient _apiClient;
  final ReminderNotificationScheduler _notificationScheduler;
  final DateTime Function() _clock;

  CardOverview? _overview;
  String? _errorMessage;
  int _latestLoad = 0;
  bool _disposed = false;

  /// Null until the first answer of the server.
  CardOverview? get overview => _overview;
  String? get errorMessage => _errorMessage;
  List<CardDeck> get decks => _overview?.decks ?? const [];

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> load() async {
    final loadNumber = ++_latestLoad;
    try {
      final decoded = await _apiClient.getJson('$_path/decks');
      if (loadNumber == _latestLoad && !_disposed) {
        _errorMessage = null;
        await _use(CardOverview.fromJson(decoded as Map<String, dynamic>));
      }
    } catch (error) {
      if (loadNumber == _latestLoad && !_disposed) {
        _errorMessage = _describe(error);
        notifyListeners();
      }
    }
  }

  Future<void> _use(CardOverview overview) async {
    final hadReminder = _overview?.remindTime != null;
    _overview = overview;
    notifyListeners();
    // Without a reminder now or before, there is nothing to replace.
    if (overview.remindTime != null || hadReminder) {
      await _notificationScheduler.setCardAlerts(
        planCardAlerts(overview, _clock()),
      );
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  Future<T> _write<T>(Future<T> Function() request) async {
    final result = await request();
    unawaited(load());
    return result;
  }

  /// Tells at which time to remind of cards that wait, or null for never.
  Future<void> setReminder(String? time) async {
    ++_latestLoad;
    final decoded = await _apiClient.putJson(
      '$_path/settings',
      body: {'remind_time': time},
    );
    await _use(CardOverview.fromJson(decoded as Map<String, dynamic>));
  }

  Future<CardDeck> saveDeck({
    required String name,
    String? course,
    String? id,
  }) => _write(() async {
    final body = {'name': name, 'course': course};
    final decoded = id == null
        ? await _apiClient.postJson('$_path/decks', body: body)
        : await _apiClient.patchJson('$_path/decks/$id', body: body);
    return CardDeck.fromJson(decoded as Map<String, dynamic>);
  });

  Future<void> removeDeck(String id) =>
      _write(() => _apiClient.delete('$_path/decks/$id'));

  /// The cards of a deck, as they were added.
  Future<List<FlashCard>> fetchCards(String deckId) async =>
      _cardsOf(await _apiClient.getJson('$_path/decks/$deckId'));

  static List<FlashCard> _cardsOf(dynamic decoded) => [
    for (final item in (decoded as Map)['items'] as List)
      FlashCard.fromJson((item as Map).cast<String, dynamic>()),
  ];

  /// Stores all [cards] or none. Gives back all cards of the deck.
  Future<List<FlashCard>> addCards(
    String deckId,
    List<CardText> cards, {
    String? noteId,
  }) => _write(
    () async => _cardsOf(
      await _apiClient.postJson(
        '$_path/decks/$deckId/cards',
        body: {
          'items': [
            for (final card in cards)
              {'question': card.question, 'answer': card.answer},
          ],
          'note_id': ?noteId,
        },
      ),
    ),
  );

  Future<void> saveCard(String id, CardText text) => _write(
    () => _apiClient.patchJson(
      '$_path/$id',
      body: {'question': text.question, 'answer': text.answer},
    ),
  );

  Future<void> removeCard(String id) =>
      _write(() => _apiClient.delete('$_path/$id'));

  /// What to review today, in one deck or in all.
  Future<CardReview> fetchReview(String? deckId) async => CardReview.fromJson(
    await _apiClient.getJson(
          '$_path/review',
          queryParameters: {'deck_id': ?deckId},
        )
        as Map<String, dynamic>,
  );

  /// Stores how well a card was known. An answer that the server already has is
  /// no failure.
  Future<void> answer(
    FlashCard card,
    CardRating rating, {
    required String askedAt,
  }) async {
    try {
      await _apiClient.postJson(
        '$_path/${card.id}/answer',
        body: {
          'rating': rating.name,
          'asked_at': askedAt,
          'reviews': card.reviews,
        },
      );
    } on ApiException catch (error) {
      if (error.code != 'CARD_ALREADY_ANSWERED') {
        rethrow;
      }
    }
  }

  /// Asks the AI model of the user for cards from a note. Nothing is stored.
  Future<List<CardText>> suggest(String noteId) async {
    final decoded = await _apiClient.postJson(
      '$_path/from-note/$noteId',
      timeout: const Duration(seconds: 90),
    );
    return [
      for (final item in (decoded as Map)['items'] as List)
        cardTextFromJson((item as Map).cast<String, dynamic>()),
    ];
  }
}
