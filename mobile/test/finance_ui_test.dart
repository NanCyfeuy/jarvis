import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/core/vision/vision_image_picker.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/home/home_controller.dart';
import 'package:jarvis_mobile/features/home/home_screen.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';
import 'package:jarvis_mobile/shared/widgets/action_cards.dart';

void main() {
  Future<void> setViewport(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  Map<String, dynamic> baseHomeResponses(String path) {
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
    return <String, dynamic>{};
  }

  Map<String, dynamic> sampleFinanceSummary({
    double totalIncome = 5000000,
    double totalExpense = 150000,
    double foodLimit = 120000,
    double foodSpent = 150000,
  }) {
    final pct = foodLimit > 0 ? (foodSpent / foodLimit) * 100.0 : 0.0;
    return {
      'period_start': '2026-12-01T00:00:00Z',
      'period_end': '2027-01-01T00:00:00Z',
      'currency': 'IDR',
      'total_income': totalIncome,
      'total_expense': totalExpense,
      'net_cashflow': totalIncome - totalExpense,
      'by_category': [
        {
          'category': 'food',
          'total': foodSpent,
          'count': 3,
          'share_percent': 100.0,
        },
      ],
      'budgets': [
        {
          'id': 'b-1',
          'category': 'food',
          'monthly_limit': foodLimit,
          'currency': 'IDR',
          'spent': foodSpent,
          'remaining': foodLimit - foodSpent,
          'percent_used': pct,
          'is_over_budget': foodSpent > foodLimit,
        },
      ],
      'goals': [
        {
          'id': 'g-1',
          'user_id': 'u-1',
          'name': 'Emergency Fund',
          'target_amount': 10000000.0,
          'current_amount': 2500000.0,
          'currency': 'IDR',
          'target_date': null,
          'status': 'active',
          'progress_percent': 25.0,
          'created_at': '2026-12-01T00:00:00Z',
          'updated_at': '2026-12-22T00:00:00Z',
        },
      ],
    };
  }

  testWidgets(
    'HomeScreen renders Finance Snapshot card with spending, over-budget badge, and goal progress at 390x844 dark',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );

      final client = MockClient((request) async {
        final path = request.url.path;
        if (path == '/api/v1/finance/summary') {
          return http.Response(jsonEncode(sampleFinanceSummary()), 200);
        }
        if (baseHomeResponses(path).isNotEmpty) {
          return http.Response(jsonEncode(baseHomeResponses(path)), 200);
        }
        return http.Response('{}', 404);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final home = HomeController(apiClient: api);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(body: HomeScreen(controller: home)),
        ),
      );
      await tester.pumpAndSettle();

      final card = find.byKey(const Key('home_finance_card'));
      await tester.scrollUntilVisible(
        card,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(card, findsOneWidget);
      expect(find.textContaining('Finance'), findsWidgets);
      expect(find.textContaining('Over budget'), findsWidgets);
      expect(find.textContaining('Emergency Fund'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'HomeScreen Quick Record sheet validates amount locally and submits new transaction via POST /api/v1/finance/transactions',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      double totalExpense = 150000;
      Map<String, dynamic>? capturedTxBody;
      var mutated = 0;

      final client = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'GET' && path == '/api/v1/finance/summary') {
          return http.Response(
            jsonEncode(
              sampleFinanceSummary(
                totalExpense: totalExpense,
                foodSpent: totalExpense,
              ),
            ),
            200,
          );
        }
        if (request.method == 'POST' && path == '/api/v1/finance/transactions') {
          capturedTxBody = jsonDecode(request.body) as Map<String, dynamic>;
          totalExpense += (capturedTxBody!['amount'] as num).toDouble();
          return http.Response(
            jsonEncode({
              'id': 'tx-new-1',
              'user_id': 'u-1',
              'tx_type': capturedTxBody!['tx_type'],
              'amount': capturedTxBody!['amount'],
              'currency': 'IDR',
              'category': 'food',
              'description': capturedTxBody!['description'],
              'occurred_at': '2026-12-23T02:00:00Z',
              'notes': null,
              'created_at': '2026-12-23T02:00:00Z',
              'updated_at': '2026-12-23T02:00:00Z',
            }),
            201,
          );
        }
        if (baseHomeResponses(path).isNotEmpty) {
          return http.Response(jsonEncode(baseHomeResponses(path)), 200);
        }
        return http.Response('{}', 404);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final home = HomeController(
        apiClient: api,
        onWorkspaceMutated: () => mutated += 1,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(body: HomeScreen(controller: home)),
        ),
      );
      await tester.pumpAndSettle();

      final addBtn = find.byKey(const Key('home_finance_add_btn'));
      await tester.scrollUntilVisible(
        addBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(addBtn);
      await tester.pumpAndSettle();

      // Invalid amount rejected locally without POST
      await tester.enterText(
        find.byKey(const Key('finance_amount_input')),
        '0',
      );
      await tester.enterText(
        find.byKey(const Key('finance_description_input')),
        'Kopi pagi',
      );
      await tester.tap(find.byKey(const Key('finance_submit_btn')));
      await tester.pumpAndSettle();
      expect(capturedTxBody, isNull);

      // Valid submission succeeds
      await tester.enterText(
        find.byKey(const Key('finance_amount_input')),
        '35000',
      );
      await tester.tap(find.byKey(const Key('finance_submit_btn')));
      await tester.pumpAndSettle();

      expect(capturedTxBody, isNotNull);
      expect(capturedTxBody!['tx_type'], 'expense');
      expect(capturedTxBody!['amount'], 35000.0);
      expect(capturedTxBody!['description'], 'Kopi pagi');
      expect(home.financeSummary?.totalExpense, 185000.0);
      expect(mutated, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'HomeScreen Budget dialog upserts monthly budget via PUT /api/v1/finance/budgets at 360x800 light',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(360, 800));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      double foodLimit = 120000;
      Map<String, dynamic>? capturedBudgetBody;

      final client = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'GET' && path == '/api/v1/finance/summary') {
          return http.Response(
            jsonEncode(sampleFinanceSummary(foodLimit: foodLimit)),
            200,
          );
        }
        if (request.method == 'PUT' && path == '/api/v1/finance/budgets') {
          capturedBudgetBody = jsonDecode(request.body) as Map<String, dynamic>;
          foodLimit = (capturedBudgetBody!['monthly_limit'] as num).toDouble();
          return http.Response(
            jsonEncode({
              'id': 'b-1',
              'user_id': 'u-1',
              'category': capturedBudgetBody!['category'],
              'monthly_limit': foodLimit,
              'currency': 'IDR',
              'created_at': '2026-12-01T00:00:00Z',
              'updated_at': '2026-12-23T02:00:00Z',
            }),
            200,
          );
        }
        if (baseHomeResponses(path).isNotEmpty) {
          return http.Response(jsonEncode(baseHomeResponses(path)), 200);
        }
        return http.Response('{}', 404);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final home = HomeController(apiClient: api);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          home: Scaffold(body: HomeScreen(controller: home)),
        ),
      );
      await tester.pumpAndSettle();

      final budgetBtn = find.byKey(const Key('home_finance_budget_btn'));
      await tester.scrollUntilVisible(
        budgetBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(budgetBtn);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('finance_budget_category_input')),
        'food',
      );
      await tester.enterText(
        find.byKey(const Key('finance_budget_limit_input')),
        '300000',
      );
      await tester.tap(find.byKey(const Key('finance_budget_submit_btn')));
      await tester.pumpAndSettle();

      expect(capturedBudgetBody, isNotNull);
      expect(capturedBudgetBody!['category'], 'food');
      expect(capturedBudgetBody!['monthly_limit'], 300000.0);
      expect(home.financeSummary?.budgets.first.isOverBudget, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'HomeScreen stays resilient with errorMessage null when /api/v1/finance/summary returns 503',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );

      final client = MockClient((request) async {
        final path = request.url.path;
        if (path == '/api/v1/finance/summary') {
          return http.Response('Service Unavailable', 503);
        }
        if (baseHomeResponses(path).isNotEmpty) {
          return http.Response(jsonEncode(baseHomeResponses(path)), 200);
        }
        return http.Response('{}', 404);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final home = HomeController(apiClient: api);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(body: HomeScreen(controller: home)),
        ),
      );
      await tester.pumpAndSettle();

      expect(home.errorMessage, isNull);
      expect(find.byKey(const Key('home_finance_card')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ApprovalActionCard previews Finance proposals and edits numeric monthly_limit in Fields mode',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      Map<String, dynamic>? editedPayload;

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: ApprovalActionCard(
                proposalId: 'prop-fin-1',
                actionType: 'set_budget',
                title: 'Set Monthly Budget',
                riskLevel: 'medium',
                payload: const {
                  'category': 'food',
                  'monthly_limit': 250000.0,
                  'currency': 'IDR',
                },
                status: 'pending',
                onApprove: () async {},
                onEditApprove: (override) async {
                  editedPayload = override;
                },
                onReject: () async {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('food'), findsWidgets);
      expect(find.textContaining('250'), findsWidgets);

      await tester.tap(find.byKey(const Key('action_edit_prop-fin-1')));
      await tester.pumpAndSettle();

      final limitField = find.byKey(
        const Key('action_edit_field_monthly_limit_prop-fin-1'),
      );
      expect(limitField, findsOneWidget);

      await tester.enterText(limitField, '400000');
      await tester.tap(find.byKey(const Key('action_edit_confirm_prop-fin-1')));
      await tester.pumpAndSettle();

      expect(editedPayload, isNotNull);
      expect(editedPayload!['category'], 'food');
      expect(editedPayload!['monthly_limit'], 400000.0);
      expect(editedPayload!['currency'], 'IDR');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ExecutedActionStrip renders human-friendly labels for Finance actions with Undo support',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      var undoCalled = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  ExecutedActionStrip(
                    proposalId: 'exec-tx-1',
                    actionType: 'record_transaction',
                    summary: 'Recorded expense IDR 32,000 (food)',
                    canUndo: true,
                    status: 'executed',
                    onUndo: () async {
                      undoCalled += 1;
                    },
                  ),
                  const SizedBox(height: 12),
                  ExecutedActionStrip(
                    proposalId: 'exec-b-1',
                    actionType: 'set_budget',
                    summary: 'Updated food budget to IDR 300,000',
                    canUndo: true,
                    status: 'executed',
                    onUndo: () async {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Transaction Recorded'), findsOneWidget);
      expect(find.textContaining('Budget Updated'), findsOneWidget);

      await tester.tap(find.byKey(const Key('action_undo_exec-tx-1')));
      await tester.pumpAndSettle();
      expect(undoCalled, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Hold-out: ApprovalActionCard rejects NaN, Infinity, and negative monthly_limit in Fields mode',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      Map<String, dynamic>? editedPayload;

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: ApprovalActionCard(
                proposalId: 'prop-fin-nan',
                actionType: 'set_budget',
                title: 'Set Monthly Budget',
                riskLevel: 'medium',
                payload: const {
                  'category': 'food',
                  'monthly_limit': 100000.0,
                  'currency': 'IDR',
                },
                status: 'pending',
                onApprove: () async {},
                onEditApprove: (override) async {
                  editedPayload = override;
                },
                onReject: () async {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('action_edit_prop-fin-nan')));
      await tester.pumpAndSettle();

      final limitField = find.byKey(
        const Key('action_edit_field_monthly_limit_prop-fin-nan'),
      );
      for (final invalid in const <String>['NaN', 'Infinity', '-50']) {
        await tester.enterText(limitField, invalid);
        await tester.tap(
          find.byKey(const Key('action_edit_confirm_prop-fin-nan')),
        );
        await tester.pumpAndSettle();
        expect(editedPayload, isNull);
      }

      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Hold-out: Quick Record sheet switches to Income and rejects NaN and blank description without POST',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      Map<String, dynamic>? capturedTxBody;

      final client = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'GET' && path == '/api/v1/finance/summary') {
          return http.Response(jsonEncode(sampleFinanceSummary()), 200);
        }
        if (request.method == 'POST' && path == '/api/v1/finance/transactions') {
          capturedTxBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(jsonEncode({'id': 'tx-inc-1'}), 201);
        }
        if (baseHomeResponses(path).isNotEmpty) {
          return http.Response(jsonEncode(baseHomeResponses(path)), 200);
        }
        return http.Response('{}', 404);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final home = HomeController(apiClient: api);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(body: HomeScreen(controller: home)),
        ),
      );
      await tester.pumpAndSettle();

      final addBtn = find.byKey(const Key('home_finance_add_btn'));
      await tester.scrollUntilVisible(
        addBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(addBtn);
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(ChoiceChip, 'Income'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('finance_amount_input')),
        'NaN',
      );
      await tester.enterText(
        find.byKey(const Key('finance_description_input')),
        '   ',
      );
      await tester.tap(find.byKey(const Key('finance_submit_btn')));
      await tester.pumpAndSettle();
      expect(capturedTxBody, isNull);

      await tester.enterText(
        find.byKey(const Key('finance_amount_input')),
        '2500000',
      );
      await tester.enterText(
        find.byKey(const Key('finance_description_input')),
        'Freelance project',
      );
      await tester.tap(find.byKey(const Key('finance_submit_btn')));
      await tester.pumpAndSettle();

      expect(capturedTxBody, isNotNull);
      expect(capturedTxBody!['tx_type'], 'income');
      expect(capturedTxBody!['amount'], 2500000.0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Hold-out: Budget dialog rejects empty category and Infinity limit without PUT',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(360, 800));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      var putCalled = false;

      final client = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'GET' && path == '/api/v1/finance/summary') {
          return http.Response(jsonEncode(sampleFinanceSummary()), 200);
        }
        if (request.method == 'PUT' && path == '/api/v1/finance/budgets') {
          putCalled = true;
          return http.Response('{}', 200);
        }
        if (baseHomeResponses(path).isNotEmpty) {
          return http.Response(jsonEncode(baseHomeResponses(path)), 200);
        }
        return http.Response('{}', 404);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final home = HomeController(apiClient: api);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          home: Scaffold(body: HomeScreen(controller: home)),
        ),
      );
      await tester.pumpAndSettle();

      final budgetBtn = find.byKey(const Key('home_finance_budget_btn'));
      await tester.scrollUntilVisible(
        budgetBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(budgetBtn);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('finance_budget_category_input')),
        '   ',
      );
      await tester.enterText(
        find.byKey(const Key('finance_budget_limit_input')),
        'Infinity',
      );
      await tester.tap(find.byKey(const Key('finance_budget_submit_btn')));
      await tester.pumpAndSettle();

      expect(putCalled, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'HomeScreen Finance card exposes Scan Receipt button and forwards Camera/Gallery choice at 360x800 light',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(360, 800));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      final chosenSources = <VisionImageSource>[];

      final client = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'GET' && path == '/api/v1/finance/summary') {
          return http.Response(jsonEncode(sampleFinanceSummary()), 200);
        }
        if (baseHomeResponses(path).isNotEmpty) {
          return http.Response(jsonEncode(baseHomeResponses(path)), 200);
        }
        return http.Response('{}', 404);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final home = HomeController(apiClient: api);
      addTearDown(home.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          home: Scaffold(
            body: HomeScreen(
              controller: home,
              onScanReceipt: chosenSources.add,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final scanBtn = find.byKey(const Key('home_finance_scan_btn'));
      await tester.scrollUntilVisible(
        scanBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(scanBtn, findsOneWidget);

      await tester.tap(scanBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home_scan_receipt_sheet')), findsOneWidget);
      await tester.tap(find.byKey(const Key('home_scan_receipt_camera_btn')));
      await tester.pumpAndSettle();

      await tester.tap(scanBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('home_scan_receipt_gallery_btn')));
      await tester.pumpAndSettle();

      expect(chosenSources, <VisionImageSource>[
        VisionImageSource.camera,
        VisionImageSource.gallery,
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'JarvisShell Scan Receipt from Home switches to Chat and analyzes receipt in receipt mode',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      Map<String, dynamic>? sentVisionBody;

      final client = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'GET' && path == '/api/v1/finance/summary') {
          return http.Response(jsonEncode(sampleFinanceSummary()), 200);
        }
        if (request.method == 'GET' && path == '/api/v1/conversations') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 'conv-rec-1',
                  'title': 'Receipts',
                  'created_at': '2026-12-23T04:00:00Z',
                  'updated_at': '2026-12-23T04:00:00Z',
                },
              ],
            }),
            200,
          );
        }
        if (request.method == 'GET' &&
            path == '/api/v1/conversations/conv-rec-1') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'id': 'conv-rec-1',
              'title': 'Receipts',
              'created_at': '2026-12-23T04:00:00Z',
              'updated_at': '2026-12-23T04:00:00Z',
              'messages': <Map<String, dynamic>>[],
            }),
            200,
          );
        }
        if (request.method == 'POST' && path == '/api/v1/conversations') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'id': 'conv-rec-1',
              'title': 'Receipts',
              'created_at': '2026-12-23T04:00:00Z',
              'updated_at': '2026-12-23T04:00:00Z',
            }),
            201,
          );
        }
        if (request.method == 'POST' && path == '/api/v1/vision/analyze') {
          sentVisionBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'mode': 'receipt',
              'detected_kind': 'receipt',
              'summary': 'Scanned coffee receipt 30,000 IDR.',
              'extracted_text': 'Coffee 30000',
              'proposals': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 'prop-rec-1',
                  'user_id': 'u1',
                  'conversation_id': 'conv-rec-1',
                  'action_type': 'record_transaction',
                  'risk_level': 'low',
                  'payload': <String, dynamic>{
                    'tx_type': 'expense',
                    'amount': 30000,
                    'currency': 'IDR',
                    'category': 'food',
                    'description': 'Coffee',
                  },
                  'status': 'pending',
                  'result': null,
                  'can_undo': false,
                  'created_at': '2026-12-23T04:05:00Z',
                  'updated_at': '2026-12-23T04:05:00Z',
                },
              ],
              'provider': 'gemini',
              'model_name': 'gemini-3.5-flash-lite',
            }),
            200,
          );
        }
        if (baseHomeResponses(path).isNotEmpty) {
          return http.Response(jsonEncode(baseHomeResponses(path)), 200);
        }
        return http.Response(jsonEncode(<String, dynamic>{'items': []}), 200);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final auth = AuthController(apiClient: api, storage: storage);
      addTearDown(auth.dispose);

      final fakePicker = _TestReceiptPicker(
        PickedVisionImage(
          bytes: Uint8List.fromList(<int>[
            0xFF,
            0xD8,
            0xFF,
            0xE0,
            0x00,
            0x10,
            0x4A,
            0x46,
            0x49,
            0x46,
            0x00,
            0x01,
            0xFF,
            0xD9,
          ]),
          mimeType: 'image/jpeg',
          fileName: 'receipt.jpg',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: JarvisShell(authController: auth, visionPicker: fakePicker),
        ),
      );
      await tester.pumpAndSettle();

      final scanBtn = find.byKey(const Key('home_finance_scan_btn'));
      await tester.scrollUntilVisible(
        scanBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(scanBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('home_scan_receipt_camera_btn')));
      await tester.pumpAndSettle();

      expect(sentVisionBody, isNotNull);
      expect(sentVisionBody!['mode'], 'receipt');
      expect(sentVisionBody!['mime_type'], 'image/jpeg');
      expect(
        find.textContaining('Scanned coffee receipt 30,000 IDR.'),
        findsOneWidget,
      );
      expect(find.text('Approve'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Hold-out: dismissing Scan Receipt sheet calls nothing and null callback hides button',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      var callbackCalls = 0;

      final client = MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'GET' && path == '/api/v1/finance/summary') {
          return http.Response(jsonEncode(sampleFinanceSummary()), 200);
        }
        if (baseHomeResponses(path).isNotEmpty) {
          return http.Response(jsonEncode(baseHomeResponses(path)), 200);
        }
        return http.Response('{}', 404);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final home = HomeController(apiClient: api);
      addTearDown(home.dispose);

      // With callback: dismiss sheet via back button -> 0 calls.
      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(
            body: HomeScreen(
              controller: home,
              onScanReceipt: (_) => callbackCalls++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final scanBtn = find.byKey(const Key('home_finance_scan_btn'));
      await tester.scrollUntilVisible(
        scanBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(scanBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home_scan_receipt_sheet')), findsOneWidget);

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home_scan_receipt_sheet')), findsNothing);
      expect(callbackCalls, 0);

      // Without callback: Scan Receipt button stays hidden.
      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(body: HomeScreen(controller: home)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home_finance_scan_btn')), findsNothing);
    },
  );
}

class _TestReceiptPicker implements VisionImagePicker {
  _TestReceiptPicker(this._image);

  final PickedVisionImage _image;

  @override
  Future<PickedVisionImage?> pickImage(VisionImageSource source) async =>
      _image;
}
