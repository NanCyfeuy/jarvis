import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/models/card_item.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/notifications/routine_alerts.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/cards/card_labels.dart';
import 'package:jarvis_mobile/features/cards/cards_controller.dart';
import 'package:jarvis_mobile/features/cards/decks_screen.dart';
import 'package:jarvis_mobile/features/cards/suggested_cards_screen.dart';
import 'package:jarvis_mobile/shared/widgets/action_cards.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;

import 'support/fake_server.dart';

final _now = DateTime.now();

Map<String, dynamic> _deck(
  String id,
  String name, {
  String? course,
  int cards = 3,
  int due = 0,
}) => {'id': id, 'name': name, 'course': course, 'cards': cards, 'due': due};

Map<String, dynamic> _overview(
  List<Map<String, dynamic>> decks, {
  String? remind,
  List<int>? days,
}) {
  final due = decks.fold(0, (sum, deck) => sum + (deck['due'] as int));
  return {
    'today': isoDay(_now),
    'timezone': 'UTC',
    'remind_time': remind,
    'due': due,
    'days': [
      for (var i = 0; i < 7; i++)
        {
          'day': isoDay(DateTime(_now.year, _now.month, _now.day + i)),
          'due': days?[i] ?? due,
        },
    ],
    'items': decks,
  };
}

Map<String, dynamic> _card(
  String id,
  String question, {
  String answer = 'An answer',
  int reviews = 0,
  DateTime? due,
}) => {
  'id': id,
  'deck_id': 'd',
  'note_id': null,
  'question': question,
  'answer': answer,
  'due_at': (due ?? _now).toUtc().toIso8601String(),
  'reviews': reviews,
};

Map<String, dynamic> _review(
  int due, {
  Map<String, dynamic>? card,
  String? note,
  String askedAt = '2026-12-30T10:00:00Z',
}) => {
  'asked_at': askedAt,
  'due': due,
  'items': [
    if (card != null)
      {
        ...card,
        'note': note,
        'answers': [
          {'rating': 'again', 'minutes': 1, 'days': null},
          {'rating': 'hard', 'minutes': 6, 'days': null},
          {'rating': 'good', 'minutes': null, 'days': 1},
          {'rating': 'easy', 'minutes': null, 'days': 498},
        ],
      },
  ],
};

void main() {
  late FakeServer server;
  late InMemoryReminderNotificationScheduler phone;
  late CardsController cards;
  late List<String> opened;

  setUpAll(tz_data.initializeTimeZones);
  setUp(() {
    server = FakeServer();
    phone = InMemoryReminderNotificationScheduler();
    cards = CardsController(
      apiClient: server.client(),
      notificationScheduler: phone,
    );
    opened = [];
    addTearDown(cards.dispose);
  });
  tearDown(() => appLanguage.value = AppLanguage.en);

  Finder key(String name) => find.byKey(Key(name));

  Future<void> tap(WidgetTester tester, String name) async {
    await tester.tap(key(name));
    await tester.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester tester,
    Widget page, {
    Size size = const Size(390, 844),
    double scale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        theme: JarvisTheme.dark(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute<void>(builder: (_) => page)),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Widget decks() =>
      DecksScreen(controller: cards, courses: () => ['Biology', 'Ethics']);

  Widget suggested() => SuggestedCardsScreen(
    controller: cards,
    noteId: 'n',
    noteName: 'Regression',
    course: 'Statistics',
    onOpenAiSettings: () => opened.add('ai'),
  );

  group('reminder', () {
    final now = DateTime.utc(2026, 12, 30, 12);
    CardOverview overview(String? time, List<int> due) => CardOverview(
      decks: const [],
      due: due.first,
      timezone: 'Asia/Makassar',
      remindTime: time,
      days: [
        for (final (index, count) in due.indexed)
          (day: DateTime(2026, 12, 30 + index), due: count),
      ],
    );

    test('rings on the days on which cards wait, with their number', () {
      // 20:00 in Makassar, so the time of today has gone.
      final alerts = planCardAlerts(overview('19:30', [4, 5, 0, 9]), now);
      expect(
        [for (final alert in alerts) (alert.name, alert.firstTime.toUtc())],
        [
          ('5 cards to review', DateTime.utc(2026, 12, 31, 11, 30)),
          ('9 cards to review', DateTime.utc(2027, 1, 2, 11, 30)),
        ],
      );
      expect(alerts.every((alert) => !alert.repeats), isTrue);
      expect(
        planCardAlerts(overview('20:30', [1]), now).single.name,
        '1 card to review',
      );
    });

    test('is not planned without a time', () {
      expect(planCardAlerts(overview(null, [4, 5]), now), isEmpty);
      expect(planCardAlerts(overview('25:00', [4, 5]), now), isEmpty);
    });

    test('follows the server, and leaves the phone alone when off', () async {
      server.bodies['/cards/decks'] = _overview([_deck('d', 'Bio', due: 2)]);
      await cards.load();
      expect(phone.cardAlerts, isEmpty);
      server.bodies['PUT /cards/settings'] = _overview([
        _deck('d', 'Bio', due: 2),
      ], remind: '23:59');
      await cards.setReminder('23:59');
      expect(server.changes.last.body, {'remind_time': '23:59'});
      expect(phone.cardAlerts, isNotEmpty);
      expect(phone.cardAlerts.last.name, '2 cards to review');
      server.bodies['/cards/decks'] = _overview([_deck('d', 'Bio')]);
      await cards.load();
      expect(phone.cardAlerts, isEmpty);
    });

    test('opens the page when it is touched', () {
      addTearDown(() => cardsAreWanted.value = false);
      onNotificationOpened(
        const NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotification,
          payload: 'cards:due\n@1',
        ),
      );
      expect(cardsAreWanted.value, isTrue);
    });
  });

  test('an interval is written in whole days or minutes', () {
    expect(formatInterval(const Duration(minutes: 6)), '6 min');
    expect(formatInterval(const Duration(days: 1)), '1 day');
    appLanguage.value = AppLanguage.id;
    expect(formatInterval(const Duration(days: 498)), '498 hari');
    expect(formatInterval(const Duration(minutes: 1)), '1 menit');
  });

  testWidgets('decks say what waits, and one can be added', (tester) async {
    server.bodies['/cards/decks'] = _overview([
      _deck('d', 'Cells', course: 'Biology', cards: 20, due: 12),
      _deck('e', 'Words'),
    ]);
    await open(tester, decks());
    expect(find.text('12 cards today'), findsOneWidget);
    expect(find.text('Biology · 20 cards'), findsOneWidget);
    expect(find.text('12 today'), findsOneWidget);

    server.bodies['POST /cards/decks'] = _deck('n', 'Ethics', cards: 0);
    await tap(tester, 'decks_add');
    await tap(tester, 'deck_save');
    expect(key('deck_problem'), findsOneWidget);
    await tap(tester, 'deck_course');
    await tap(tester, 'course_Ethics');
    await tap(tester, 'deck_save');
    // A deck of a course goes by its name.
    expect(server.changes.last.body, {'name': 'Ethics', 'course': 'Ethics'});
    expect(find.textContaining('This deck has no cards yet'), findsOneWidget);
  });

  testWidgets('says so when there is nothing, and when it fails', (
    tester,
  ) async {
    server.failures['/cards/decks'] = 'Server is busy';
    await open(tester, decks());
    expect(find.text('Server is busy'), findsOneWidget);
    server.failures.clear();
    server.bodies['/cards/decks'] = _overview([]);
    await tap(tester, 'decks_retry');
    expect(find.text('No cards yet'), findsOneWidget);
    expect(key('cards_remind_switch'), findsNothing);
  });

  testWidgets('cards are written one after the other', (tester) async {
    server
      ..bodies['/cards/decks'] = _overview([_deck('d', 'Bio')])
      ..bodies['/cards/decks/d'] = {
        'deck': _deck('d', 'Bio'),
        'items': [
          _card('1', '50% of a_b?'),
          _card(
            '2',
            'Old',
            reviews: 3,
            due: DateTime(_now.year, _now.month, _now.day + 1),
          ),
        ],
      };
    await open(tester, decks());
    await tap(tester, 'deck_d');
    expect(find.text('New'), findsOneWidget);
    expect(find.text('Tomorrow'), findsOneWidget);
    expect(find.text('Review 1 card'), findsOneWidget);

    await tap(tester, 'cards_add');
    await tap(tester, 'card_save');
    expect(key('card_problem'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, ' Q ');
    await tester.enterText(key('card_answer'), 'A');
    server.failures['POST /cards/decks/d/cards'] = 'Server is busy';
    await tap(tester, 'card_save');
    // What was written stays when it could not be stored.
    expect(find.text('Server is busy'), findsOneWidget);
    expect(find.text(' Q '), findsOneWidget);
    server.failures.clear();
    server.bodies['POST /cards/decks/d/cards'] = {'items': <Object>[]};
    await tap(tester, 'card_save');
    expect(server.changes.last.body, {
      'items': [
        {'question': 'Q', 'answer': 'A'},
      ],
    });
    expect(key('card_added'), findsOneWidget);
    expect(find.text(' Q '), findsNothing);
    // The next question can be typed at once.
    final question = tester.widget<EditableText>(
      find.byType(EditableText).first,
    );
    expect(question.focusNode.hasFocus, isTrue);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tap(tester, 'card_1');
    await tap(tester, 'card_delete');
    await tap(tester, 'confirm_delete_button');
    expect(server.changes.last.call, 'DELETE /cards/1');
    expect(find.text('Review 1 card'), findsOneWidget);
  });

  testWidgets('a review stores the interval that was shown', (tester) async {
    server
      ..bodies['/cards/decks'] = _overview([_deck('d', 'Bio', due: 2)])
      ..bodies['/cards/review'] = _review(
        2,
        card: _card('1', 'What is a cell?', answer: 'The smallest unit'),
        note: 'Biology 1',
      );
    await open(tester, decks());
    await tap(tester, 'decks_review');
    expect(find.text('0 of 2'), findsOneWidget);
    expect(find.text('What is a cell?'), findsOneWidget);
    expect(find.text('The smallest unit'), findsNothing);
    expect(key('review_good'), findsNothing);
    await tap(tester, 'review_show');
    expect(find.text('The smallest unit'), findsOneWidget);
    expect(find.text('From the note “Biology 1”'), findsOneWidget);
    for (final interval in ['1 minute', '6 min', '1 day', '498 days']) {
      expect(find.text(interval), findsOneWidget);
    }

    // Forgotten: it waits still, so nothing is done yet.
    server.bodies['/cards/review'] = _review(
      2,
      card: _card('2', 'Next one', reviews: 4),
      askedAt: '2026-12-30T10:05:00Z',
    );
    await tap(tester, 'review_again');
    expect(server.changes.last.call, 'POST /cards/1/answer');
    expect(server.changes.last.body, {
      'rating': 'again',
      'asked_at': '2026-12-30T10:00:00Z',
      'reviews': 0,
    });
    expect(find.text('0 of 2'), findsOneWidget);
    expect(find.text('Next one'), findsOneWidget);

    await tap(tester, 'review_show');
    server.failures['POST /cards/2/answer'] = 'Server is busy';
    await tap(tester, 'review_easy');
    expect(find.text('Server is busy'), findsOneWidget);
    expect(key('review_answer'), findsOneWidget);

    server.failures.clear();
    server.bodies['/cards/review'] = _review(0);
    await tap(tester, 'review_easy');
    expect(server.changes.last.body, {
      'rating': 'easy',
      'asked_at': '2026-12-30T10:05:00Z',
      'reviews': 4,
    });
    expect(key('review_end'), findsOneWidget);
    expect(find.textContaining('2 cards reviewed'), findsOneWidget);
    server.bodies['/cards/decks'] = _overview([_deck('d', 'Bio')]);
    await tap(tester, 'review_close');
    expect(find.text('Nothing to review'), findsOneWidget);
  });

  testWidgets('cards of the AI are corrected before they are stored', (
    tester,
  ) async {
    server
      ..bodies['/cards/decks'] = _overview([_deck('d', 'Bio')])
      ..bodies['POST /cards/from-note/n'] = {
        'items': [
          for (var i = 0; i < 3; i++) {'question': 'Q$i', 'answer': 'A$i'},
        ],
      };
    await open(tester, suggested(), size: const Size(390, 1400));
    expect(find.text('Statistics (new)'), findsOneWidget);
    expect(find.text('Save 3 cards'), findsOneWidget);
    expect(server.changes.map((change) => change.call), [
      'POST /cards/from-note/n',
    ]);
    await tap(tester, 'suggested_remove_1');
    expect(find.text('Q1'), findsNothing);
    await tester.enterText(key('suggested_answer_1'), '');
    await tap(tester, 'suggested_save');
    expect(key('suggested_problem'), findsOneWidget);
    await tester.enterText(key('suggested_answer_1'), 'Better');

    server
      ..bodies['POST /cards/decks'] = _deck('s', 'Statistics', cards: 0)
      ..failures['POST /cards/decks/s/cards'] = 'Server is busy';
    await tap(tester, 'suggested_save');
    expect(find.text('Server is busy'), findsOneWidget);
    server.failures.clear();
    server.bodies['POST /cards/decks/s/cards'] = {'items': <Object>[]};
    await tap(tester, 'suggested_save');
    // The second attempt uses the deck that the first one made.
    expect(
      [for (final change in server.changes.skip(1)) change.call],
      [
        'POST /cards/decks',
        'POST /cards/decks/s/cards',
        'POST /cards/decks/s/cards',
      ],
    );
    expect(server.changes.last.body, {
      'items': [
        {'question': 'Q0', 'answer': 'A0'},
        {'question': 'Q2', 'answer': 'Better'},
      ],
      'note_id': 'n',
    });
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('cards of the AI can go to another deck, or fail', (
    tester,
  ) async {
    server
      ..bodies['/cards/decks'] = _overview([
        _deck('d', 'Bio'),
        _deck('s', 'Exam', course: 'statistics'),
      ])
      ..failures['POST /cards/from-note/n'] = 'No connection';
    await open(tester, suggested());
    expect(find.text('No connection'), findsOneWidget);
    server.failures.clear();
    server.bodies['POST /cards/from-note/n'] = {
      'items': [
        {'question': 'Q', 'answer': 'A'},
      ],
    };
    await tap(tester, 'suggested_retry');
    // The deck of the course of the note.
    expect(find.text('Exam'), findsOneWidget);
    await tap(tester, 'suggested_deck');
    await tap(tester, 'pick_deck_d');
    expect(find.text('Bio'), findsOneWidget);
    await tap(tester, 'suggested_deck');
    await tester.enterText(key('pick_deck_new'), 'Fresh');
    await tap(tester, 'pick_deck_use');
    expect(find.text('Fresh (new)'), findsOneWidget);
    await tap(tester, 'suggested_remove_0');
    expect(find.text('No card is left.'), findsOneWidget);
  });

  testWidgets('the assistant shows every card before it adds them', (
    tester,
  ) async {
    final proposal = ActionProposalItem.fromJson({
      'id': 'p',
      'action_type': 'add_cards',
      'status': 'pending',
      'payload': {
        'deck': 'Bio',
        'cards': [
          for (var i = 0; i < 8; i++) {'question': 'Q$i', 'answer': 'A$i'},
        ],
      },
    });
    expect(proposal.displayTitle, '8 cards for “Bio”');
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: ApprovalActionCard(
              proposalId: 'p',
              actionType: proposal.actionType,
              title: proposal.displayTitle,
              payload: proposal.payload,
              status: 'pending',
              onApprove: () async {},
              onEditApprove: (_) async {},
              onReject: () async {},
            ),
          ),
        ),
      ),
    );
    final text = tester.widget<Text>(find.textContaining('Q0'));
    expect(text.data, contains('Q7\n→ A7'));
    expect(text.maxLines, isNull);
  });

  for (final language in AppLanguage.values) {
    testWidgets('fits a small phone with large text in ${language.name}', (
      tester,
    ) async {
      appLanguage.value = language;
      server
        ..bodies['/cards/decks'] = _overview([
          _deck('d', 'Statistics and probability', course: 'Mathematics'),
          _deck('e', 'W' * 100, cards: 2000, due: 1999),
        ], remind: '19:30')
        ..bodies['/cards/decks/d'] = {
          'items': [_card('1', 'Q' * 300, answer: 'A' * 4000)],
        }
        ..bodies['/cards/review'] = _review(
          1999,
          card: _card('1', 'question ' * 100, answer: 'answer ' * 400),
          note: 'n' * 200,
        )
        ..bodies['POST /cards/from-note/n'] = {
          'items': [
            {'question': 'Q' * 200, 'answer': 'A' * 400},
          ],
        };
      const size = Size(320, 640);
      await open(tester, decks(), size: size, scale: 2);
      expect(tester.takeException(), isNull);
      await tap(tester, 'decks_review');
      expect(tester.takeException(), isNull);
      await tap(tester, 'review_show');
      expect(tester.takeException(), isNull);
      expect(key('review_easy').hitTestable(), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        key('deck_d'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(key('deck_d'));
      await tester.pumpAndSettle();
      await tap(tester, 'deck_d');
      expect(tester.takeException(), isNull);
      await tap(tester, 'cards_add');
      expect(tester.takeException(), isNull);
      await open(tester, suggested(), size: size, scale: 2);
      expect(tester.takeException(), isNull);
    });
  }
}
