import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/home/home_controller.dart';
import 'package:jarvis_mobile/features/home/home_screen.dart';

void main() {
  Future<void> setViewport(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  Map<String, dynamic> baseHomeResponses(String path, {String? briefingText}) {
    if (path == '/api/v1/dashboard/summary') {
      return {
        'today_tasks': <dynamic>[],
        'overdue_count': 0,
        'upcoming_reminders': <dynamic>[],
        'pending_approvals_count': 0,
        'active_memories_count': 1,
      };
    }
    if (path == '/api/v1/actions') {
      return {'items': <dynamic>[], 'total': 0};
    }
    if (path == '/api/v1/llm-configs') {
      return {
        'items': [
          {
            'slot': 'smart',
            'provider': 'gemini',
            'model_name': 'gemini-3.5-flash-lite',
            'base_url': null,
            'masked_api_key': '****1234',
            'has_api_key': true,
            'source': 'env',
            'is_active': true,
          },
        ],
      };
    }
    if (path == '/api/v1/briefings/today') {
      return {
        'id': 'b-today',
        'user_id': 'u-1',
        'briefing_date': '2026-12-24',
        'summary_text': briefingText ?? 'All systems ready.',
        'highlights': <dynamic>[],
        'metrics': <String, dynamic>{},
        'created_at': '2026-12-24T01:00:00Z',
        'updated_at': '2026-12-24T01:00:00Z',
      };
    }
    return <String, dynamic>{};
  }

  Map<String, dynamic> sampleFinanceSummary({
    double totalIncome = 5000000,
    double totalExpense = 150000,
  }) {
    return {
      'period_start': '2026-12-01T00:00:00Z',
      'period_end': '2027-01-01T00:00:00Z',
      'currency': 'IDR',
      'total_income': totalIncome,
      'total_expense': totalExpense,
      'net_cashflow': totalIncome - totalExpense,
      'by_category': <dynamic>[],
      'budgets': <dynamic>[],
      'goals': <dynamic>[],
    };
  }

  Map<String, dynamic> sampleTransaction({
    required String id,
    required String description,
    String txType = 'expense',
    double amount = 35000,
    String category = 'food',
    String occurredAt = '2026-12-20T05:30:00Z',
  }) {
    return {
      'id': id,
      'user_id': 'u-1',
      'tx_type': txType,
      'amount': amount,
      'currency': 'IDR',
      'category': category,
      'description': description,
      'occurred_at': occurredAt,
      'notes': null,
      'created_at': occurredAt,
      'updated_at': occurredAt,
    };
  }

  group('HomeController.updateTransaction', () {
    test(
      'HomeController.updateTransaction sends PATCH with normalized payload, guards concurrency, refreshes summary and briefing, and notifies workspace mutation',
      () async {
        final storage = MemoryTokenStorage(
          initialServerUrl: 'http://192.168.1.5:8000',
          initialAccessToken: 'tok-1',
          initialRefreshToken: 'ref-1',
        );

        final patchBodies = <Map<String, dynamic>>[];
        var patchCalls = 0;
        var summaryCalls = 0;
        var briefingCalls = 0;
        var workspaceMutatedCalls = 0;
        final patchGate = Completer<void>();

        final client = MockClient((request) async {
          final path = request.url.path;
          if (request.method == 'PATCH' &&
              path == '/api/v1/finance/transactions/tx-1') {
            patchCalls++;
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            patchBodies.add(body);
            await patchGate.future;
            return http.Response(
              jsonEncode(
                sampleTransaction(
                  id: 'tx-1',
                  description: 'Kopi Pagi',
                  amount: (body['amount'] as num).toDouble(),
                  category: body['category'] as String,
                ),
              ),
              200,
            );
          }
          if (path == '/api/v1/finance/summary') {
            summaryCalls++;
            return http.Response(
              jsonEncode(sampleFinanceSummary(totalExpense: 170000)),
              200,
            );
          }
          if (path == '/api/v1/briefings/today') {
            briefingCalls++;
            return http.Response(
              jsonEncode(
                baseHomeResponses(path, briefingText: 'Updated briefing.'),
              ),
              200,
            );
          }
          return http.Response('{}', 200);
        });

        final api = JarvisApiClient(storage: storage, httpClient: client);
        final controller = HomeController(
          apiClient: api,
          onWorkspaceMutated: () => workspaceMutatedCalls++,
        );
        addTearDown(controller.dispose);

        // Invalid/empty payload short-circuits without hitting network.
        expect(
          await controller.updateTransaction(
            'tx-1',
            amount: 0,
            category: '   ',
          ),
          isNull,
        );
        expect(
          await controller.updateTransaction('tx-1', amount: double.nan),
          isNull,
        );
        expect(patchCalls, 0);

        // Concurrency guard blocks duplicate call while first PATCH is in flight.
        final firstUpdate = controller.updateTransaction(
          'tx-1',
          amount: 45000,
          category: '  Dining  ',
        );
        final duplicateUpdate = await controller.updateTransaction(
          'tx-1',
          amount: 50000,
          category: 'other',
        );
        expect(duplicateUpdate, isNull);

        patchGate.complete();
        final updated = await firstUpdate;
        expect(updated, isNotNull);
        expect(updated!.id, 'tx-1');
        expect(updated.amount, 45000);
        expect(updated.category, 'dining');
        expect(patchCalls, 1);
        expect(patchBodies.single, {'amount': 45000.0, 'category': 'dining'});
        expect(summaryCalls, 1);
        expect(briefingCalls, 1);
        expect(workspaceMutatedCalls, 1);
        expect(controller.financeSummary?.totalExpense, 170000);
        expect(controller.briefing?.summaryText, 'Updated briefing.');
      },
    );

    test(
      'HomeController.updateTransaction records errorMessage and returns null on HTTP 422 and 500',
      () async {
        final storage = MemoryTokenStorage(
          initialServerUrl: 'http://192.168.1.5:8000',
          initialAccessToken: 'tok-1',
          initialRefreshToken: 'ref-1',
        );

        var nextStatus = 422;
        var nextMessage = 'Validation failed for transaction';
        var patchCalls = 0;

        final client = MockClient((request) async {
          if (request.method == 'PATCH' &&
              request.url.path == '/api/v1/finance/transactions/tx-err') {
            patchCalls++;
            return http.Response(
              jsonEncode({
                'detail': {'message': nextMessage},
              }),
              nextStatus,
            );
          }
          return http.Response('{}', 200);
        });

        final api = JarvisApiClient(storage: storage, httpClient: client);
        final controller = HomeController(apiClient: api);
        addTearDown(controller.dispose);

        final res422 = await controller.updateTransaction(
          'tx-err',
          amount: 10000,
          category: 'food',
        );
        expect(res422, isNull);
        expect(controller.errorMessage, contains('Validation failed'));

        nextStatus = 500;
        nextMessage = 'Internal server error';
        final res500 = await controller.updateTransaction(
          'tx-err',
          amount: 20000,
          category: 'transport',
        );
        expect(res500, isNull);
        expect(controller.errorMessage, contains('Internal server error'));
        expect(patchCalls, 2);
      },
    );
  });

  group('FinanceHistorySheet inline edit', () {
    testWidgets(
      'FinanceHistorySheet inline edit happy path at 360x800 updates row, sends PATCH, refreshes Home summary, and has zero overflow',
      (WidgetTester tester) async {
        await setViewport(tester, const Size(360, 800));
        final storage = MemoryTokenStorage(
          initialServerUrl: 'http://192.168.1.5:8000',
          initialAccessToken: 'tok-1',
          initialRefreshToken: 'ref-1',
        );

        final patchBodies = <Map<String, dynamic>>[];
        var currentExpenseTotal = 150000.0;
        var currentItems = <Map<String, dynamic>>[
          sampleTransaction(
            id: 'tx-1',
            description: 'Nasi Goreng Spesial',
            txType: 'expense',
            amount: 35000,
            category: 'food',
          ),
          sampleTransaction(
            id: 'tx-long',
            description:
                'Super Long Transaction Description For Narrow Screen Overflow Verification',
            txType: 'expense',
            amount: 999999999,
            category: 'equipment',
          ),
        ];

        final client = MockClient((request) async {
          final path = request.url.path;
          if (request.method == 'GET' && path == '/api/v1/finance/transactions') {
            return http.Response(
              jsonEncode({'items': currentItems, 'total': currentItems.length}),
              200,
            );
          }
          if (request.method == 'PATCH' &&
              path == '/api/v1/finance/transactions/tx-1') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            patchBodies.add(body);
            final updated = sampleTransaction(
              id: 'tx-1',
              description: 'Nasi Goreng Spesial',
              txType: 'expense',
              amount: (body['amount'] as num).toDouble(),
              category: body['category'] as String,
            );
            currentItems = [updated, currentItems[1]];
            currentExpenseTotal = 157500.0;
            return http.Response(jsonEncode(updated), 200);
          }
          if (path == '/api/v1/finance/summary') {
            return http.Response(
              jsonEncode(
                sampleFinanceSummary(totalExpense: currentExpenseTotal),
              ),
              200,
            );
          }
          if (baseHomeResponses(path).isNotEmpty) {
            return http.Response(jsonEncode(baseHomeResponses(path)), 200);
          }
          return http.Response('{}', 200);
        });

        final api = JarvisApiClient(storage: storage, httpClient: client);
        final controller = HomeController(apiClient: api);
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: JarvisTheme.dark(),
            home: Scaffold(body: HomeScreen(controller: controller)),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const Key('home_finance_history_btn')),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.byKey(const Key('home_finance_history_btn')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('finance_tx_edit_tx-1')), findsOneWidget);
        expect(find.byKey(const Key('finance_tx_delete_tx-1')), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(find.byKey(const Key('finance_tx_edit_tx-1')));
        await tester.pumpAndSettle();

        final amountField = find.byKey(
          const Key('finance_tx_edit_amount_tx-1'),
        );
        final categoryField = find.byKey(
          const Key('finance_tx_edit_category_tx-1'),
        );
        expect(amountField, findsOneWidget);
        expect(categoryField, findsOneWidget);
        expect(tester.widget<TextField>(amountField).controller?.text, '35000');
        expect(
          tester.widget<TextField>(categoryField).controller?.text,
          'food',
        );

        await tester.enterText(amountField, '42500');
        await tester.enterText(categoryField, '  Cafe  ');
        await tester.tap(find.byKey(const Key('finance_tx_edit_save_tx-1')));
        await tester.pumpAndSettle();

        expect(patchBodies, hasLength(1));
        expect(patchBodies.single, {'amount': 42500.0, 'category': 'cafe'});
        expect(find.byKey(const Key('finance_tx_editor_tx-1')), findsNothing);
        expect(find.text('-IDR 42,500'), findsOneWidget);
        expect(find.textContaining('cafe ·'), findsOneWidget);
        expect(controller.financeSummary?.totalExpense, 157500.0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'FinanceHistorySheet inline edit validates invalid amount and blank category locally and cancels cleanly without PATCH',
      (WidgetTester tester) async {
        await setViewport(tester, const Size(360, 800));
        final storage = MemoryTokenStorage(
          initialServerUrl: 'http://192.168.1.5:8000',
          initialAccessToken: 'tok-1',
          initialRefreshToken: 'ref-1',
        );

        var patchCalls = 0;
        final items = <Map<String, dynamic>>[
          sampleTransaction(
            id: 'tx-1',
            description: 'Kopi Susu',
            txType: 'expense',
            amount: 35000,
            category: 'food',
          ),
        ];

        final client = MockClient((request) async {
          final path = request.url.path;
          if (request.method == 'GET' && path == '/api/v1/finance/transactions') {
            return http.Response(
              jsonEncode({'items': items, 'total': items.length}),
              200,
            );
          }
          if (request.method == 'PATCH') {
            patchCalls++;
            return http.Response('{}', 200);
          }
          if (path == '/api/v1/finance/summary') {
            return http.Response(jsonEncode(sampleFinanceSummary()), 200);
          }
          if (baseHomeResponses(path).isNotEmpty) {
            return http.Response(jsonEncode(baseHomeResponses(path)), 200);
          }
          return http.Response('{}', 200);
        });

        final api = JarvisApiClient(storage: storage, httpClient: client);
        final controller = HomeController(apiClient: api);
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: JarvisTheme.dark(),
            home: Scaffold(body: HomeScreen(controller: controller)),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const Key('home_finance_history_btn')),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.byKey(const Key('home_finance_history_btn')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('finance_tx_edit_tx-1')));
        await tester.pumpAndSettle();

        final amountField = find.byKey(
          const Key('finance_tx_edit_amount_tx-1'),
        );
        final categoryField = find.byKey(
          const Key('finance_tx_edit_category_tx-1'),
        );
        final saveBtn = find.byKey(const Key('finance_tx_edit_save_tx-1'));

        for (final invalidAmount in <String>['0', '-5', 'NaN']) {
          await tester.enterText(amountField, invalidAmount);
          await tester.enterText(categoryField, 'food');
          await tester.tap(saveBtn);
          await tester.pumpAndSettle();
          expect(find.text('Enter a positive amount'), findsOneWidget);
          expect(patchCalls, 0);
        }

        await tester.enterText(amountField, '50000');
        await tester.enterText(categoryField, '   ');
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();
        expect(find.text('Category is required'), findsOneWidget);
        expect(patchCalls, 0);

        await tester.tap(find.byKey(const Key('finance_tx_edit_cancel_tx-1')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('finance_tx_editor_tx-1')), findsNothing);
        expect(find.text('-IDR 35,000'), findsOneWidget);
        expect(find.textContaining('food ·'), findsOneWidget);
        expect(patchCalls, 0);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'FinanceHistorySheet keeps editor open with error on PATCH failure and clears edit state on filter or month change at 390x844',
      (WidgetTester tester) async {
        await setViewport(tester, const Size(390, 844));
        final storage = MemoryTokenStorage(
          initialServerUrl: 'http://192.168.1.5:8000',
          initialAccessToken: 'tok-1',
          initialRefreshToken: 'ref-1',
        );

        final items = <Map<String, dynamic>>[
          sampleTransaction(
            id: 'tx-1',
            description: 'Grab Ride',
            txType: 'expense',
            amount: 25000,
            category: 'transport',
          ),
        ];

        final client = MockClient((request) async {
          final path = request.url.path;
          if (request.method == 'GET' && path == '/api/v1/finance/transactions') {
            return http.Response(
              jsonEncode({'items': items, 'total': items.length}),
              200,
            );
          }
          if (request.method == 'PATCH' &&
              path == '/api/v1/finance/transactions/tx-1') {
            return http.Response(
              jsonEncode({
                'detail': {'message': 'Backend rejected update'},
              }),
              500,
            );
          }
          if (path == '/api/v1/finance/summary') {
            return http.Response(jsonEncode(sampleFinanceSummary()), 200);
          }
          if (baseHomeResponses(path).isNotEmpty) {
            return http.Response(jsonEncode(baseHomeResponses(path)), 200);
          }
          return http.Response('{}', 200);
        });

        final api = JarvisApiClient(storage: storage, httpClient: client);
        final controller = HomeController(apiClient: api);
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: JarvisTheme.dark(),
            home: Scaffold(body: HomeScreen(controller: controller)),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const Key('home_finance_history_btn')),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.byKey(const Key('home_finance_history_btn')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('finance_tx_edit_tx-1')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('finance_tx_edit_amount_tx-1')),
          '30000',
        );
        await tester.tap(find.byKey(const Key('finance_tx_edit_save_tx-1')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('finance_tx_editor_tx-1')), findsOneWidget);
        final actionErrorFinder = find.byKey(
          const Key('finance_history_action_error'),
        );
        expect(actionErrorFinder, findsOneWidget);
        expect(
          tester.widget<Text>(actionErrorFinder).data,
          contains('Backend rejected update'),
        );

        // Shifting month closes the inline editor cleanly.
        await tester.tap(find.byKey(const Key('finance_history_next_month')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('finance_tx_editor_tx-1')), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Hold-out: switching rows, decimal/comma amounts, deleting active edited row, and rejecting mixed invalid args',
      (WidgetTester tester) async {
        await setViewport(tester, const Size(360, 800));
        final storage = MemoryTokenStorage(
          initialServerUrl: 'http://192.168.1.5:8000',
          initialAccessToken: 'tok-1',
          initialRefreshToken: 'ref-1',
        );

        final patchBodies = <Map<String, dynamic>>[];
        var items = <Map<String, dynamic>>[
          sampleTransaction(
            id: 'tx-a',
            description: 'Coffee USD',
            txType: 'expense',
            amount: 12.50,
            category: 'food',
          )..['currency'] = 'USD',
          sampleTransaction(
            id: 'tx-b',
            description: 'Bus Ticket',
            txType: 'expense',
            amount: 20000,
            category: 'transport',
          ),
        ];

        final client = MockClient((request) async {
          final path = request.url.path;
          if (request.method == 'GET' && path == '/api/v1/finance/transactions') {
            return http.Response(
              jsonEncode({'items': items, 'total': items.length}),
              200,
            );
          }
          if (request.method == 'PATCH' &&
              path == '/api/v1/finance/transactions/tx-a') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            patchBodies.add(body);
            final updated = sampleTransaction(
              id: 'tx-a',
              description: 'Coffee USD',
              txType: 'expense',
              amount: (body['amount'] as num).toDouble(),
              category: body['category'] as String,
            )..['currency'] = 'USD';
            items = items
                .map((e) => e['id'] == 'tx-a' ? updated : e)
                .toList();
            return http.Response(jsonEncode(updated), 200);
          }
          if (request.method == 'DELETE' &&
              path == '/api/v1/finance/transactions/tx-b') {
            items = items.where((e) => e['id'] != 'tx-b').toList();
            return http.Response('', 204);
          }
          if (path == '/api/v1/finance/summary') {
            return http.Response(jsonEncode(sampleFinanceSummary()), 200);
          }
          if (baseHomeResponses(path).isNotEmpty) {
            return http.Response(jsonEncode(baseHomeResponses(path)), 200);
          }
          return http.Response('{}', 200);
        });

        final api = JarvisApiClient(storage: storage, httpClient: client);
        final controller = HomeController(apiClient: api);
        addTearDown(controller.dispose);

        // Mixed invalid amount + valid category must not fire a partial PATCH.
        expect(
          await controller.updateTransaction(
            'tx-a',
            amount: -5,
            category: 'food',
          ),
          isNull,
        );
        expect(patchBodies, isEmpty);

        await tester.pumpWidget(
          MaterialApp(
            theme: JarvisTheme.dark(),
            home: Scaffold(body: HomeScreen(controller: controller)),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const Key('home_finance_history_btn')),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.byKey(const Key('home_finance_history_btn')));
        await tester.pumpAndSettle();

        // Open edit on tx-a (decimal 12.50), then switch directly to tx-b.
        await tester.tap(find.byKey(const Key('finance_tx_edit_tx-a')));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TextField>(
                find.byKey(const Key('finance_tx_edit_amount_tx-a')),
              )
              .controller
              ?.text,
          '12.50',
        );

        await tester.tap(find.byKey(const Key('finance_tx_edit_tx-b')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('finance_tx_editor_tx-a')), findsNothing);
        expect(find.byKey(const Key('finance_tx_editor_tx-b')), findsOneWidget);

        // Delete tx-b while its inline editor is open -> closes editor cleanly.
        await tester.tap(find.byKey(const Key('finance_tx_delete_tx-b')));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('finance_tx_editor_tx-b')), findsNothing);
        expect(find.text('Bus Ticket'), findsNothing);

        // Edit tx-a with comma-formatted decimal input -> sends parsed double.
        await tester.tap(find.byKey(const Key('finance_tx_edit_tx-a')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('finance_tx_edit_amount_tx-a')),
          '1,250.75',
        );
        await tester.tap(find.byKey(const Key('finance_tx_edit_save_tx-a')));
        await tester.pumpAndSettle();
        expect(patchBodies.single, {'amount': 1250.75, 'category': 'food'});
        expect(find.text('-USD 1,250.75'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
