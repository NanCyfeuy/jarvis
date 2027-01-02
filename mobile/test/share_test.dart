import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/device/share_intake.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/finance/add_entry_sheet.dart';
import 'package:jarvis_mobile/features/finance/finance_controller.dart';
import 'package:jarvis_mobile/features/notes/notes_controller.dart';
import 'package:jarvis_mobile/features/share/share_sheet.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';

import 'notes_test.dart' show NoteServer;

/// A PNG of one pixel.
final _picture = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

/// Money of one wallet, with one expense of 50000 on 2 January.
class _Money {
  final List<Map<String, dynamic>> recorded = [];

  JarvisApiClient client() => JarvisApiClient(
    storage: MemoryTokenStorage(
      initialServerUrl: 'http://localhost:8000',
      initialAccessToken: 'a',
      initialRefreshToken: 'r',
    ),
    httpClient: MockClient((request) async {
      http.Response json(Object body, [int status = 200]) =>
          http.Response(jsonEncode(body), status);
      final path = request.url.path;
      if (request.method == 'POST' && path.endsWith('/transactions')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        recorded.add(body);
        return json({...body, 'id': 't${recorded.length}'}, 201);
      }
      if (path.endsWith('/wallets')) {
        return json({
          'items': [
            {'id': 'w', 'name': 'Example bank', 'is_default': true},
          ],
        });
      }
      if (path.endsWith('/categories')) {
        return json({
          'items': [
            {'key': 'food', 'name': 'Food', 'kind': 'expense'},
          ],
        });
      }
      if (path.endsWith('/transactions')) {
        return json({
          'items': [
            {'amount': 50000, 'occurred_at': '2027-01-02T08:00:00'},
          ],
        });
      }
      return json({'items': [], 'total': 0});
    }),
  );
}

void _narrow(WidgetTester tester) {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = 2;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

Finder _key(String key) => find.byKey(Key(key));

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.pumpAndSettle();
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() => wantedShare.value = null);

  test('what Android hands over is read', () {
    final content = SharedContent.fromMap({
      'text': ' https://example.com/a ',
      'title': 'A page',
    });
    expect(content.text, 'https://example.com/a');
    expect(wordsOf(content), 'A page\nhttps://example.com/a');
    expect(taskOf(content), (title: 'A page', note: content.text));
    expect(taskOf(const SharedContent(text: 'Buy tape')), (
      title: 'Buy tape',
      note: null,
    ));
    final refused = SharedContent.fromMap({'problem': 'size'});
    expect(refused.isEmpty, isTrue);
  });

  test('money is read from an analysis, and only money', () {
    final top = MoneyDraft.fromAnalysis({
      'money': {
        'direction': 'transfer',
        'amount': 50000,
        'party': 'Example wallet',
        'occurred_at': '2027-01-02T09:30:00',
      },
    })!;
    expect(
      (top.type, top.amount, top.party, top.occurredAt),
      ('transfer', 50000.0, 'Example wallet', DateTime(2027, 1, 2, 9, 30)),
    );
    final receipt = MoneyDraft.fromAnalysis({
      'money': null,
      'extracted_items': [
        {
          'action_type': 'record_transaction',
          'payload': {'tx_type': 'expense', 'amount': 12000},
        },
      ],
    })!;
    expect((receipt.type, receipt.amount), ('expense', 12000.0));
    expect(MoneyDraft.fromAnalysis({'extracted_items': []}), isNull);
  });

  testWidgets('money from a picture asks for wallet and category, and warns '
      'of a double', (tester) async {
    _narrow(tester);
    final money = _Money();
    final finance = FinanceController(apiClient: money.client());
    addTearDown(finance.dispose);
    await finance.load();
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        home: Scaffold(
          body: AddEntrySheet(
            controller: finance,
            draft: MoneyDraft(
              type: 'expense',
              amount: 50000,
              party: 'Example shop',
              occurredAt: DateTime(2027, 1, 2, 10),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, 'entry_save');
    expect(find.text('Choose a wallet.'), findsOneWidget);
    await _tap(tester, 'entry_wallet_w');
    await _tap(tester, 'entry_save');
    expect(find.text('Choose a category.'), findsOneWidget);
    await _tap(tester, 'entry_category_food');
    expect(find.textContaining('An entry with this amount'), findsOneWidget);
    expect(money.recorded, isEmpty);
    await _tap(tester, 'entry_save');
    expect(money.recorded.single['amount'], 50000);
    expect(money.recorded.single['description'], 'Example shop');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the sheet offers what fits, and fits a narrow screen', (
    tester,
  ) async {
    _narrow(tester);
    final client = NoteServer().client();
    final notes = NotesController(apiClient: client);
    addTearDown(notes.dispose);
    Future<void> show(SharedContent content) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          home: Scaffold(
            body: ShareSheet(
              key: UniqueKey(),
              content: content,
              apiClient: client,
              notes: notes,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await show(const SharedContent(text: 'https://example.com', title: 'Page'));
    expect(_key('share_task'), findsOneWidget);
    expect(_key('share_money'), findsNothing);
    await show(SharedContent(images: [_picture], isCut: true));
    expect(_key('share_money'), findsOneWidget);
    expect(_key('share_task'), findsNothing);
    await show(const SharedContent(problem: 'type'));
    expect(_key('share_problem'), findsOneWidget);
    expect(_key('share_ask'), findsNothing);
  });

  testWidgets('what is shared waits for the app, then fills the task form', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    wantedShare.value = const SharedContent(text: 'Buy tape\nand glue');
    final client = NoteServer().client();
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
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
    expect(wantedShare.value, isNull);
    await _tap(tester, 'share_task');
    String of(String key) => tester
        .widget<EditableText>(
          find.descendant(
            of: _key(key),
            matching: find.byType(EditableText),
          ),
        )
        .controller
        .text;
    expect(of('task_title'), 'Buy tape');
    expect(of('task_note'), 'Buy tape\nand glue');
  });

  test('Android offers the app for text and pictures, in no second task', () {
    const main = 'android/app/src/main';
    final manifest = File('$main/AndroidManifest.xml').readAsStringSync();
    final activity = RegExp(
      r'<activity\s[^>]*"\.ShareActivity".*?</activity>',
      dotAll: true,
    ).firstMatch(manifest)![0]!;
    expect(activity, contains('android.intent.action.SEND_MULTIPLE'));
    expect(activity, contains('text/plain'));
    expect(activity, contains('image/*'));
    final kotlin = File(
      '$main/kotlin/io/github/nancyfeuy/jarvis/Share.kt',
    ).readAsStringSync();
    // A file path could name a private file of this app.
    expect(kotlin, contains('it.scheme == "content"'));
  });
}
