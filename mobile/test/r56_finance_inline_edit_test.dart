import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/finance/finance_controller.dart';
import 'package:jarvis_mobile/features/finance/finance_shell.dart';

void main() {
  Future<void> setViewport(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  Map<String, dynamic> sampleWallet() => {
    'id': 'w-main',
    'name': 'Main Wallet',
    'wallet_type': 'cash',
    'icon': 'wallet',
    'color': '#2563EB',
    'currency': 'IDR',
    'initial_balance': 500000.0,
    'balance': 500000.0,
    'sort_order': 0,
    'is_default': true,
    'is_archived': false,
    'created_at': '2026-12-01T00:00:00Z',
    'updated_at': '2026-12-01T00:00:00Z',
  };

  List<Map<String, dynamic>> sampleCategories() => [
    {
      'id': null,
      'key': 'food',
      'name': 'Food',
      'kind': 'expense',
      'icon': 'restaurant',
      'color': '#F97316',
      'is_builtin': true,
    },
    {
      'id': null,
      'key': 'transport',
      'name': 'Transport',
      'kind': 'expense',
      'icon': 'transport',
      'color': '#2563EB',
      'is_builtin': true,
    },
    {
      'id': null,
      'key': 'other',
      'name': 'Other',
      'kind': 'both',
      'icon': 'category',
      'color': '#64748B',
      'is_builtin': true,
    },
  ];

  Map<String, dynamic> sampleTransaction({
    required String id,
    required String description,
    String txType = 'expense',
    double amount = 35000,
    String category = 'food',
    String currency = 'IDR',
  }) {
    final now = DateTime.now().toUtc().toIso8601String();
    return {
      'id': id,
      'user_id': 'u-1',
      'wallet_id': 'w-main',
      'tx_type': txType,
      'amount': amount,
      'currency': currency,
      'category': category,
      'description': description,
      'occurred_at': now,
      'notes': null,
      'recurring_id': null,
      'created_at': now,
      'updated_at': now,
    };
  }

  group('FinanceController.updateTransaction', () {
    test(
      'sends PATCH, reloads wallets and categories, and notifies workspace mutation',
      () async {
        final storage = MemoryTokenStorage(
          initialServerUrl: 'http://192.168.1.5:8000',
          initialAccessToken: 'tok-1',
          initialRefreshToken: 'ref-1',
        );
        final patchBodies = <Map<String, dynamic>>[];
        var workspaceMutated = 0;

        final client = MockClient((request) async {
          final path = request.url.path;
          if (request.method == 'PATCH' &&
              path == '/api/v1/finance/transactions/tx-1') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            patchBodies.add(body);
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
          if (path == '/api/v1/finance/wallets') {
            return http.Response(
              jsonEncode({
                'items': [sampleWallet()],
                'total': 1,
                'totals': [
                  {'currency': 'IDR', 'balance': 500000.0},
                ],
              }),
              200,
            );
          }
          if (path == '/api/v1/finance/categories') {
            return http.Response(
              jsonEncode({'items': sampleCategories(), 'total': 3}),
              200,
            );
          }
          return http.Response('{}', 200);
        });

        final api = JarvisApiClient(storage: storage, httpClient: client);
        final controller = FinanceController(
          apiClient: api,
          onWorkspaceMutated: () => workspaceMutated++,
        );
        addTearDown(controller.dispose);

        final error = await controller.updateTransaction('tx-1', {
          'amount': 45000.0,
          'category': 'transport',
        });
        expect(error, isNull);
        expect(patchBodies.single, {'amount': 45000.0, 'category': 'transport'});
        expect(workspaceMutated, 1);
      },
    );

    test('returns error message on HTTP 422 and 500', () async {
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      var status = 422;
      var msg = 'Validation failed for transaction';

      final client = MockClient((request) async {
        if (request.method == 'PATCH' &&
            request.url.path == '/api/v1/finance/transactions/tx-err') {
          return http.Response(
            jsonEncode({
              'error': {'code': 'INVALID', 'message': msg, 'details': {}},
            }),
            status,
          );
        }
        return http.Response('{}', 200);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final controller = FinanceController(apiClient: api);
      addTearDown(controller.dispose);

      expect(
        await controller.updateTransaction('tx-err', {'amount': 10000}),
        contains('Validation failed'),
      );
      status = 500;
      msg = 'Internal server error';
      expect(
        await controller.updateTransaction('tx-err', {'amount': 20000}),
        contains('Internal server error'),
      );
    });
  });

  group('TransactionsView edit sheet', () {
    testWidgets(
      'edits amount and category, validates invalid input, keeps sheet open on PATCH failure, and deletes transaction at 360x800',
      (WidgetTester tester) async {
        await setViewport(tester, const Size(360, 800));
        final storage = MemoryTokenStorage(
          initialServerUrl: 'http://192.168.1.5:8000',
          initialAccessToken: 'tok-1',
          initialRefreshToken: 'ref-1',
        );

        final patchBodies = <Map<String, dynamic>>[];
        var failNextPatch = false;
        var items = <Map<String, dynamic>>[
          sampleTransaction(
            id: 'tx-1',
            description: 'Nasi Goreng Spesial',
            amount: 35000,
            category: 'food',
          ),
          sampleTransaction(
            id: 'tx-2',
            description: 'Bus Ticket',
            amount: 20000,
            category: 'transport',
          ),
        ];

        final client = MockClient((request) async {
          final path = request.url.path;
          if (path == '/api/v1/finance/wallets') {
            return http.Response(
              jsonEncode({
                'items': [sampleWallet()],
                'total': 1,
                'totals': [
                  {'currency': 'IDR', 'balance': 500000.0},
                ],
              }),
              200,
            );
          }
          if (path == '/api/v1/finance/categories') {
            return http.Response(
              jsonEncode({'items': sampleCategories(), 'total': 3}),
              200,
            );
          }
          if (request.method == 'GET' &&
              path == '/api/v1/finance/transactions') {
            return http.Response(
              jsonEncode({'items': items, 'total': items.length}),
              200,
            );
          }
          if (request.method == 'GET' && path == '/api/v1/finance/transfers') {
            return http.Response(jsonEncode({'items': [], 'total': 0}), 200);
          }
          if (request.method == 'PATCH' &&
              path == '/api/v1/finance/transactions/tx-1') {
            if (failNextPatch) {
              failNextPatch = false;
              return http.Response(
                jsonEncode({
                  'error': {
                    'code': 'SERVER_ERROR',
                    'message': 'Backend rejected update',
                    'details': {},
                  },
                }),
                500,
              );
            }
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            patchBodies.add(body);
            items = [
              {...items[0], ...body},
              items[1],
            ];
            return http.Response(jsonEncode(items[0]), 200);
          }
          if (request.method == 'DELETE' &&
              path == '/api/v1/finance/transactions/tx-2') {
            items = items.where((e) => e['id'] != 'tx-2').toList();
            return http.Response('', 204);
          }
          return http.Response('{}', 200);
        });

        final api = JarvisApiClient(storage: storage, httpClient: client);
        final finance = FinanceController(apiClient: api);
        addTearDown(finance.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: JarvisTheme.dark(),
            home: FinanceShell(controller: finance),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('tx_tx-1')));
        await tester.pumpAndSettle();

        // Invalid amount rejected locally without PATCH.
        await tester.enterText(find.byKey(const Key('entry_amount')), '0');
        await tester.ensureVisible(find.byKey(const Key('entry_save')));
        await tester.tap(find.byKey(const Key('entry_save')));
        await tester.pumpAndSettle();
        expect(patchBodies, isEmpty);

        // Comma-formatted decimal amount + category change, first failing on PATCH.
        failNextPatch = true;
        await tester.enterText(
          find.byKey(const Key('entry_amount')),
          '1,250.75',
        );
        await tester.tap(find.byKey(const Key('entry_category_transport')));
        await tester.ensureVisible(find.byKey(const Key('entry_save')));
        await tester.tap(find.byKey(const Key('entry_save')));
        await tester.pumpAndSettle();
        expect(find.text('Backend rejected update'), findsOneWidget);

        // Retry succeeds and closes sheet.
        await tester.ensureVisible(find.byKey(const Key('entry_save')));
        await tester.tap(find.byKey(const Key('entry_save')));
        await tester.pumpAndSettle();
        expect(patchBodies.single['amount'], 1250.75);
        expect(patchBodies.single['category'], 'transport');
        expect(find.text('-IDR 1,250.75'), findsOneWidget);

        // Delete tx-2 from edit sheet with confirmation.
        await tester.tap(find.byKey(const Key('tx_tx-2')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('entry_delete')));
        await tester.tap(find.byKey(const Key('entry_delete')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('entry_delete_confirm')));
        await tester.pumpAndSettle();
        expect(find.text('Bus Ticket'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
