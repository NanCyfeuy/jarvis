import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/core/utils/currency_formatter.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/search/search_screen.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';
import 'package:jarvis_mobile/shared/widgets/app_ui.dart';

import 'support/fake_server.dart';

Map<String, dynamic> _noteJson(String id, String title, {String? preview}) => {
  'id': id,
  'title': title,
  'name': title,
  'body': preview ?? '',
  'course': 'Statistics',
  'is_pinned': false,
  'preview': preview ?? '',
  'ticks_done': 0,
  'ticks_total': 0,
  'photo_ids': <String>[],
  'created_at': '2026-12-28T04:00:00Z',
  'updated_at': '2026-12-28T04:00:00Z',
};

Map<String, dynamic> _cardJson(String id, String question, String answer) => {
  'id': id,
  'deck_id': 'k',
  'deck': 'Statistics',
  'question': question,
  'answer': answer,
  'preview': answer,
  'due_at': '2026-12-28T04:00:00Z',
  'reviews': 0,
};

Map<String, dynamic> _paymentJson(String id, String description) => {
  'id': id,
  'tx_type': 'expense',
  'amount': 45000,
  'currency': 'IDR',
  'category': 'food',
  'description': description,
  'occurred_at': '2026-11-12T05:00:00Z',
  'notes': null,
  'wallet_name': 'Dompet',
};

Map<String, dynamic> _group(List<Object> items, [int? total]) => {
  'items': items,
  'total': total ?? items.length,
};

/// The bold parts of [span].
List<String> _bold(InlineSpan span) => [
  for (final child in (span as TextSpan).children ?? <InlineSpan>[])
    if ((child as TextSpan).style?.fontWeight == FontWeight.w700) child.text!,
];

void main() {
  late FakeServer server;
  late List<String> opened;

  setUp(() {
    server = FakeServer();
    opened = [];
    server.bodies['/search'] = {
      'tasks': _group([
        taskJson('t', 'Anova drill', due: DateTime(2026, 12, 31, 23, 59)),
        taskJson('d', 'Quiz', status: 'done', note: 'about\nanova'),
      ]),
      'notes': _group([_noteJson('n', 'Anova', preview: 'F = MSB / MSW')]),
      'decks': _group([
        {'id': 'k', 'name': 'Anova deck', 'course': null, 'cards': 2, 'due': 0},
      ]),
      'cards': _group([
        _cardJson('q', 'What is anova?', 'A test of means'),
        _cardJson('q2', 'Formula of F', 'F of anova'),
      ]),
      'events': _group([
        eventJson(
          'e',
          'Anova talk',
          DateTime(2026, 12, 30),
          start: '14:00',
          end: '15:00',
          place: 'Hall',
        ),
      ]),
      'classes': _group([classJson('c', 'Anova lab', 1, place: 'Room 204')]),
      'grades': _group([
        {
          'id': 'g',
          'course': 'Anova basics',
          'semester': 'Semester 5',
          'letter': 'A-',
        },
        {'id': 'g2', 'course': 'Anova', 'semester': null, 'letter': null},
      ]),
      'transactions': _group([
        for (var i = 0; i < 9; i++) _paymentJson('x$i', 'Anova book $i'),
      ], 60),
      'debts': _group([debtJson('d1', 'Dina', 120000, note: 'Anova book')]),
      'subscriptions': _group([subscriptionJson('s1', 'Anova tool', 55000)]),
      'journal': _group([
        {'day': '2026-12-05', 'mood': 4, 'excerpt': 'Anova went well'},
      ]),
      'health': _group([
        {'kind': 'weight', 'day': '2026-12-06', 'value': 64.2},
      ]),
      'habits': _group([habitJson('h', 'Read anova')]),
    };
  });

  Finder key(String name) => find.byKey(Key(name));

  void setView(WidgetTester tester, Size size, double scale) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  Future<void> open(
    WidgetTester tester, {
    SearchKind? kind,
    JarvisApiClient? client,
    Size size = const Size(390, 2300),
    double scale = 1,
  }) async {
    setView(tester, size, scale);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: SearchScreen(
          apiClient: client ?? server.client(),
          kind: kind,
          onOpenTask: (item) async => opened.add(item.title),
          onOpenNote: (item) async => opened.add(item.title),
          onOpenDeck: (deck) async => opened.add(deck.name),
          onOpenCard: (card, deckId) async =>
              opened.add('${card.question} in $deckId'),
          onOpenEvent: (item) async => opened.add(item.title),
          onOpenClass: (item) async => opened.add(item.course),
          onOpenGrade: (id) async => opened.add('grade $id'),
          onOpenTransaction: (item) async => opened.add(item.description),
          onOpenDebt: (id) async => opened.add('debt $id'),
          onOpenSubscription: (id) async => opened.add('subscription $id'),
          onOpenJournal: (day) async => opened.add('journal ${day.day}'),
          onOpenHealth: () async => opened.add('health'),
          onOpenHabit: (item) async => opened.add(item.name),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(key('search_field'), text);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String name) async {
    await tester.ensureVisible(key(name));
    await tester.pumpAndSettle();
    await tester.tap(key(name));
    await tester.pumpAndSettle();
  }

  testWidgets('groups what it finds, with counts', (tester) async {
    await open(tester);
    expect(find.textContaining('Finds tasks, notes'), findsOneWidget);
    await type(tester, ' anova ');
    expect(server.reads.single.queryParameters, {'q': 'anova', 'limit': '50'});
    for (final label in [
      'All 75',
      'Tasks 2',
      'Notes 1',
      'Decks 1',
      'Flash cards 2',
      'Activities 1',
      'Classes 1',
      'Grades 2',
      'Money 60',
      'Debts 1',
      'Subscriptions 1',
      'Journal 1',
      'Health 1',
      'Habits 1',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('64.2 kg · 6 Dec'), findsOneWidget);
    expect(find.text('Due 31 Dec'), findsOneWidget);
    // What was found shows also when the title does not have it.
    expect(find.textContaining('about anova'), findsOneWidget);
    expect(find.textContaining('MSB'), findsNothing);
    expect(find.text('2 cards'), findsOneWidget);
    expect(find.text('30 Dec 14:00 · Hall'), findsOneWidget);
    expect(find.textContaining('F of anova'), findsOneWidget);
    expect(find.textContaining('A test of means'), findsNothing);
    expect(find.textContaining(RegExp('Mon.* · Room 204')), findsOneWidget);
    expect(find.textContaining(RegExp('45[.,]000')), findsNWidgets(5));

    expect(find.text('Semester 5 · Grade A-'), findsOneWidget);
    expect(find.text('Without a semester · No grade yet'), findsOneWidget);
    expect(find.text('12 Nov · Dompet'), findsNWidgets(5));

    await tap(tester, 'search_more_transactions');
    expect(find.textContaining(RegExp('45[.,]000')), findsNWidgets(9));
    expect(find.textContaining('51 more'), findsOneWidget);
    expect(key('hit_t'), findsNothing);
    await tap(tester, 'search_kind_all');
    expect(key('hit_t'), findsOneWidget);
  });

  testWidgets('amounts follow the eye', (tester) async {
    addTearDown(() => amountsHidden.value = false);
    await open(tester);
    await type(tester, 'anova');
    amountsHidden.value = true;
    await tester.pumpAndSettle();
    expect(find.textContaining(RegExp('45[.,]000')), findsNothing);
    expect(find.textContaining(hiddenAmount), findsNWidgets(7));
    amountsHidden.value = false;
    await tester.pumpAndSettle();
    expect(find.textContaining(RegExp('45[.,]000')), findsNWidgets(5));
  });

  testWidgets('opens each result and looks again after it', (tester) async {
    await open(tester);
    await type(tester, 'anova');
    for (final id in [
      't',
      'n',
      'k',
      'q',
      'c',
      'g',
      'x0',
      'd1',
      's1',
      '2026-12-05',
      'weight',
      'h',
    ]) {
      await tap(tester, 'hit_$id');
    }
    expect(opened, [
      'Anova drill',
      'Anova',
      'Anova deck',
      'What is anova? in k',
      'Anova lab',
      'grade g',
      'Anova book 0',
      'debt d1',
      'subscription s1',
      'journal 5',
      'health',
      'Read anova',
    ]);
    expect(server.reads, hasLength(13));
  });

  testWidgets('finds nothing, fails and starts again', (tester) async {
    await open(tester);
    server.bodies['/search'] = <String, Object>{};
    await type(tester, '100%_');
    expect(server.reads.last.queryParameters['q'], '100%_');
    expect(find.text('Nothing matches “100%_”.'), findsOneWidget);

    server.failures['/search'] = 'No luck';
    await type(tester, 'b');
    expect(find.text('No luck'), findsOneWidget);
    server.failures.clear();
    await tap(tester, 'search_retry');
    expect(find.text('No luck'), findsNothing);

    await tap(tester, 'search_clear');
    expect(find.textContaining('Finds tasks, notes'), findsOneWidget);
    final reads = server.reads.length;
    await type(tester, '   ');
    expect(server.reads, hasLength(reads));
  });

  testWidgets('only the last words count', (tester) async {
    final first = Completer<void>();
    final client = JarvisApiClient(
      storage: MemoryTokenStorage(
        initialServerUrl: 'http://localhost:8000',
        initialAccessToken: 'a',
        initialRefreshToken: 'r',
      ),
      httpClient: MockClient((request) async {
        if (request.url.queryParameters['q'] == 'a') {
          await first.future;
          server.bodies['/search'] = <String, Object>{};
        }
        return server.handle(request);
      }),
    );
    await open(tester, client: client);
    await tester.enterText(key('search_field'), 'a');
    await tester.pump(const Duration(milliseconds: 400));
    await type(tester, 'anova');
    first.complete();
    await tester.pumpAndSettle();
    expect(key('hit_t'), findsOneWidget);
  });

  testWidgets('starts with the notes when it is opened from them', (
    tester,
  ) async {
    await open(tester, kind: SearchKind.notes);
    await type(tester, 'anova');
    expect(key('hit_n'), findsOneWidget);
    expect(key('hit_t'), findsNothing);
    expect(find.text('Tasks 2'), findsOneWidget);
  });

  testWidgets('fits a small screen with very large text', (tester) async {
    server.bodies['/search'] = {
      'transactions': _group([_paymentJson('x', 'A long description ' * 8)]),
      'notes': _group([
        _noteJson('n', 'Statistics ' * 12, preview: 'zebra ' * 40),
      ]),
    };
    await open(tester, size: const Size(320, 640), scale: 2);
    await type(tester, 'zebra');
    expect(tester.takeException(), isNull);
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  test('marks words, whatever their case and characters', () {
    expect(_bold(markWords('Anova and ANOVA', ['anova'])), ['Anova', 'ANOVA']);
    expect(_bold(markWords('a.b (c) 100%_', ['.', '(c)', '%_'])), [
      '.',
      '(c)',
      '%_',
    ]);
    expect(markWords('plain', const []).toPlainText(), 'plain');
    for (var code = 33; code < 127; code++) {
      final sign = String.fromCharCode(code);
      expect(_bold(markWords('é$sign ', [sign])), [sign], reason: sign);
    }
    expect(_bold(markWords('CAFÉ 😀', ['café', '😀'])), ['CAFÉ', '😀']);
  });

  testWidgets('Today leads to the search, and it opens the real pages', (
    tester,
  ) async {
    setView(tester, const Size(390, 1600), 1);
    final client = server.client();
    server.bodies
      ..['/notes/n'] = _noteJson('n', 'Anova')
      ..['/tasks/t'] = taskJson('t', 'Anova drill')
      ..['/classes'] = _group([classJson('c', 'Anova lab', 1)])
      ..['/grades'] = gradesJson(
        grades: [gradeJson('g', 'Anova basics', letter: 'A-')],
      )
      ..['/habits'] = _group([habitJson('h', 'Read anova')]);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: JarvisShell(
          authController: AuthController(
            apiClient: client,
            storage: client.storage,
            notificationScheduler: InMemoryReminderNotificationScheduler(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, 'home_open_features');
    await tap(tester, 'features_search');
    await type(tester, 'anova');
    for (final id in ['t', 'n', 'k', 'q', 'c', 'g', 'x0', 'h']) {
      await tap(tester, 'hit_$id');
      expect(tester.takeException(), isNull, reason: id);
      expect(key('hit_$id').hitTestable(), findsNothing, reason: id);
      expect(find.textContaining('no longer'), findsNothing, reason: id);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(key('hit_$id').hitTestable(), findsOneWidget, reason: id);
    }
    // One that was deleted meanwhile says so.
    await tap(tester, 'hit_g2');
    expect(find.text('This no longer exists.'), findsOneWidget);
    expect(key('hit_g2').hitTestable(), findsOneWidget);
  });
}
