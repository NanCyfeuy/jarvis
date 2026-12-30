import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/finance/activity_controllers.dart';
import 'package:jarvis_mobile/features/finance/budgets_screen.dart';
import 'package:jarvis_mobile/features/finance/categories_screen.dart';
import 'package:jarvis_mobile/features/finance/export_csv_screen.dart';
import 'package:jarvis_mobile/features/finance/finance_controller.dart';
import 'package:jarvis_mobile/features/finance/finance_shell.dart';
import 'package:jarvis_mobile/features/finance/recurring_screen.dart';
import 'package:jarvis_mobile/features/home/home_controller.dart';
import 'package:jarvis_mobile/features/home/overview_screen.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';
import 'package:share_plus/share_plus.dart';

import 'support/open_overview.dart';

class _ManageFakeServer {
  _ManageFakeServer() {
    wallets.addAll([
      {
        'id': 'w-main',
        'name': 'Main Wallet',
        'wallet_type': 'cash',
        'icon': 'wallet',
        'color': '#2563EB',
        'currency': 'IDR',
        'initial_balance': 1000000.0,
        'balance': 1000000.0,
        'sort_order': 0,
        'is_default': true,
        'is_archived': false,
        'created_at': '2026-12-01T00:00:00Z',
        'updated_at': '2026-12-01T00:00:00Z',
      },
      {
        'id': 'w-bca',
        'name': 'BCA Savings',
        'wallet_type': 'bank',
        'icon': 'bank',
        'color': '#0D9488',
        'currency': 'IDR',
        'initial_balance': 5000000.0,
        'balance': 5000000.0,
        'sort_order': 1,
        'is_default': false,
        'is_archived': false,
        'created_at': '2026-12-01T00:00:00Z',
        'updated_at': '2026-12-01T00:00:00Z',
      },
    ]);
    categories.addAll([
      _cat(null, 'food', 'Food', 'expense', 'restaurant', '#F97316', true),
      _cat(null, 'transport', 'Transport', 'expense', 'transport', '#2563EB', true),
      _cat(null, 'bills', 'Bills', 'expense', 'bills', '#EA580C', true),
      _cat(null, 'salary', 'Salary', 'income', 'salary', '#16A34A', true),
      _cat(null, 'other', 'Other', 'both', 'category', '#64748B', true),
      _cat('cat-coffee', 'coffee', 'Coffee', 'expense', 'coffee', '#7C3AED', false),
    ]);
    budgets.addAll([
      {
        'id': 'b-overall',
        'category': 'overall',
        'monthly_limit': 2000000.0,
        'currency': 'IDR',
        'spent': 1200000.0,
        'remaining': 800000.0,
        'percent_used': 60.0,
        'is_over_budget': false,
      },
      {
        'id': 'b-food',
        'category': 'food',
        'monthly_limit': 500000.0,
        'currency': 'IDR',
        'spent': 620000.0,
        'remaining': -120000.0,
        'percent_used': 124.0,
        'is_over_budget': true,
      },
    ]);
    recurring.addAll([
      {
        'id': 'rec-1',
        'tx_type': 'expense',
        'amount': 350000.0,
        'currency': 'IDR',
        'wallet_id': 'w-main',
        'category': 'bills',
        'description': 'Fiber Internet',
        'notes': 'Auto pay',
        'frequency': 'weekly',
        'interval': 2,
        'start_date': '2026-12-01',
        'end_date': '2027-06-01',
        'next_due_date': '2026-12-29',
        'last_run_date': '2026-12-15',
        'is_active': true,
        'created_at': '2026-12-01T00:00:00Z',
        'updated_at': '2026-12-01T00:00:00Z',
      },
      {
        'id': 'rec-2',
        'tx_type': 'expense',
        'amount': 120000.0,
        'currency': 'IDR',
        'wallet_id': 'w-bca',
        'category': 'bills',
        'description': 'Gym Membership',
        'notes': null,
        'frequency': 'monthly',
        'interval': 1,
        'start_date': '2026-10-01',
        'end_date': null,
        'next_due_date': '2027-01-01',
        'last_run_date': '2026-12-01',
        'is_active': false,
        'created_at': '2026-10-01T00:00:00Z',
        'updated_at': '2026-12-01T00:00:00Z',
      },
      {
        'id': 'rec-3',
        'tx_type': 'expense',
        'amount': 80000.0,
        'currency': 'IDR',
        'wallet_id': 'w-main',
        'category': 'other',
        'description': 'Old Promo Plan',
        'notes': null,
        'frequency': 'monthly',
        'interval': 1,
        'start_date': '2026-01-01',
        'end_date': '2026-06-01',
        'next_due_date': null,
        'last_run_date': '2026-06-01',
        'is_active': false,
        'created_at': '2026-01-01T00:00:00Z',
        'updated_at': '2026-06-01T00:00:00Z',
      },
    ]);
  }

  static Map<String, dynamic> _cat(
    String? id,
    String key,
    String name,
    String kind,
    String icon,
    String color,
    bool isBuiltin,
  ) => {
    'id': id,
    'key': key,
    'name': name,
    'kind': kind,
    'icon': icon,
    'color': color,
    'is_builtin': isBuiltin,
  };

  final List<Map<String, dynamic>> wallets = [];
  final List<Map<String, dynamic>> categories = [];
  final List<Map<String, dynamic>> budgets = [];
  final List<Map<String, dynamic>> recurring = [];
  final List<Map<String, dynamic>> transactions = [];
  final List<http.Request> requests = [];

  Set<String> inUseCategoryIds = {};
  bool failTooManyPastDates = false;
  bool failNextRunDue = false;
  bool expireAccessTokenOnce = false;
  bool failCsvExport = false;
  Completer<void>? categoryCreateGate;
  int _seq = 10;

  double summaryExpense = 620000.0;
  int summaryCalls = 0;

  http.Response _json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  http.Response _error(int status, String code, String message) => _json({
    'error': {'code': code, 'message': message, 'details': {}},
  }, status);

  Future<http.Response> handle(http.Request request) async {
    requests.add(request);
    final path = request.url.path;

    if (path == '/api/v1/auth/refresh' && request.method == 'POST') {
      return _json({
        'access_token': 'tok-refreshed',
        'refresh_token': 'ref-refreshed',
      });
    }

    // Home endpoints
    if (path == '/api/v1/dashboard/summary') {
      return _json({
        'today_tasks': [],
        'overdue_count': 0,
        'upcoming_reminders': [],
        'pending_approvals_count': 0,
        'active_memories_count': 0,
      });
    }
    if (path == '/api/v1/actions' ||
        path == '/api/v1/routines' ||
        path == '/api/v1/routines/presets' ||
        path == '/api/v1/llm-configs') {
      return _json({'items': [], 'total': 0});
    }

    final fPath = path.replaceFirst('/api/v1/finance', '');

    if (fPath == '/wallets' && request.method == 'GET') {
      final total = wallets.fold<double>(
        0,
        (sum, w) => sum + (w['balance'] as num).toDouble(),
      );
      return _json({
        'items': wallets,
        'total': wallets.length,
        'totals': [
          {'currency': 'IDR', 'balance': total},
        ],
      });
    }

    if (fPath == '/categories' && request.method == 'GET') {
      return _json({'items': categories, 'total': categories.length});
    }
    if (fPath == '/categories' && request.method == 'POST') {
      if (categoryCreateGate != null) {
        await categoryCreateGate!.future;
      }
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final name = (body['name'] as String).trim();
      final key = name.toLowerCase();
      final created = _cat(
        'cat-${++_seq}',
        key,
        name,
        body['kind'] as String? ?? 'expense',
        body['icon'] as String? ?? 'category',
        body['color'] as String? ?? '#64748B',
        false,
      );
      categories.add(created);
      return _json(created, 201);
    }
    if (fPath.startsWith('/categories/') && request.method == 'PATCH') {
      final id = fPath.substring('/categories/'.length);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final cat = categories.firstWhere((c) => c['id'] == id);
      cat.addAll(body);
      return _json(cat);
    }
    if (fPath.startsWith('/categories/') && request.method == 'DELETE') {
      final id = fPath.substring('/categories/'.length);
      final moveTo = request.url.queryParameters['move_to'];
      if (inUseCategoryIds.contains(id) && (moveTo == null || moveTo.isEmpty)) {
        return _error(
          409,
          'CATEGORY_IN_USE',
          'Category is in use; provide move_to to reassign items',
        );
      }
      categories.removeWhere((c) => c['id'] == id);
      return http.Response('', 204);
    }

    if (fPath == '/summary' && request.method == 'GET') {
      summaryCalls++;
      return _json({
        'period_start': '2026-12-01T00:00:00Z',
        'period_end': '2027-01-01T00:00:00Z',
        'currency': 'IDR',
        'total_income': 5000000.0,
        'total_expense': summaryExpense,
        'net_cashflow': 5000000.0 - summaryExpense,
        'by_category': [],
        'budgets': budgets,
        'goals': [],
      });
    }
    if (fPath == '/budgets' && request.method == 'PUT') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final category = body['category'] as String;
      final limit = (body['monthly_limit'] as num).toDouble();
      final walletId = body['wallet_id'];
      final idx = budgets.indexWhere(
        (b) => b['category'] == category && b['wallet_id'] == walletId,
      );
      final spent = idx >= 0 ? (budgets[idx]['spent'] as num).toDouble() : 0.0;
      final item = {
        'id': idx >= 0 ? budgets[idx]['id'] : 'b-${++_seq}',
        'category': category,
        'wallet_id': walletId,
        'wallet_name': walletId == null ? null : 'BCA',
        'monthly_limit': limit,
        'currency': body['currency'] ?? 'IDR',
        'spent': spent,
        'remaining': limit - spent,
        'percent_used': limit > 0 ? (spent / limit) * 100.0 : 0.0,
        'is_over_budget': spent > limit,
      };
      if (idx >= 0) {
        budgets[idx] = item;
      } else {
        budgets.add(item);
      }
      return _json(item);
    }
    if (fPath.startsWith('/budgets/') && request.method == 'DELETE') {
      final id = fPath.substring('/budgets/'.length);
      budgets.removeWhere((b) => b['id'] == id);
      return http.Response('', 204);
    }

    if (fPath == '/recurring' && request.method == 'GET') {
      return _json({'items': recurring, 'total': recurring.length});
    }
    if (fPath == '/recurring' && request.method == 'POST') {
      if (failTooManyPastDates) {
        return _error(
          400,
          'TOO_MANY_PAST_DATES',
          'More than 1000 past transactions would be created',
        );
      }
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final created = {
        'id': 'rec-${++_seq}',
        'tx_type': body['tx_type'],
        'amount': (body['amount'] as num).toDouble(),
        'currency': 'IDR',
        'wallet_id': body['wallet_id'],
        'category': body['category'] ?? 'other',
        'description': body['description'],
        'notes': body['notes'],
        'frequency': body['frequency'],
        'interval': body['interval'] ?? 1,
        'start_date': body['start_date'],
        'end_date': body['end_date'],
        'next_due_date': body['start_date'],
        'last_run_date': null,
        'is_active': true,
        'created_at': '2026-12-25T00:00:00Z',
        'updated_at': '2026-12-25T00:00:00Z',
      };
      recurring.add(created);
      return _json(created, 201);
    }
    if (fPath == '/recurring/run-due' && request.method == 'POST') {
      if (failNextRunDue) {
        failNextRunDue = false;
        return _error(500, 'RUN_DUE_FAILED', 'Scheduler temporarily busy');
      }
      final latest = recurring.last;
      final amount = (latest['amount'] as num).toDouble();
      final tx = {
        'id': 'tx-rec-${++_seq}',
        'user_id': 'u-1',
        'wallet_id': latest['wallet_id'],
        'tx_type': latest['tx_type'],
        'amount': amount,
        'currency': 'IDR',
        'category': latest['category'],
        'description': latest['description'],
        'occurred_at': DateTime.now().toUtc().toIso8601String(),
        'notes': latest['notes'],
        'recurring_id': latest['id'],
        'created_at': DateTime.now().toUtc().toIso8601String(),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };
      transactions.add(tx);
      final w = wallets.firstWhere((e) => e['id'] == latest['wallet_id']);
      w['balance'] = (w['balance'] as num).toDouble() - amount;
      return _json({'created': 1, 'transactions': [tx]});
    }
    if (fPath.startsWith('/recurring/') && request.method == 'PATCH') {
      final id = fPath.substring('/recurring/'.length);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final rule = recurring.firstWhere((r) => r['id'] == id);
      rule.addAll(body);
      return _json(rule);
    }
    if (fPath.startsWith('/recurring/') && request.method == 'DELETE') {
      final id = fPath.substring('/recurring/'.length);
      recurring.removeWhere((r) => r['id'] == id);
      return http.Response('', 204);
    }

    if (fPath == '/export.csv' && request.method == 'GET') {
      if (expireAccessTokenOnce &&
          request.headers['Authorization'] == 'Bearer tok-1') {
        expireAccessTokenOnce = false;
        return _error(401, 'TOKEN_EXPIRED', 'Access token expired');
      }
      if (failCsvExport) {
        return _error(500, 'EXPORT_ERROR', 'Export failed on server');
      }
      final bomAndCsv = Uint8List.fromList([
        0xEF,
        0xBB,
        0xBF,
        ...utf8.encode(
          'date,time,type,amount,currency,category,wallet,to_wallet,description,notes\r\n'
          '2026-12-25,09:00,expense,35000.00,IDR,food,Main Wallet,,Coffee,\r\n',
        ),
      ]);
      return http.Response.bytes(
        bomAndCsv,
        200,
        headers: {
          'content-type': 'text/csv; charset=utf-8',
          'content-disposition':
              'attachment; filename="finance-2026-12-01-2026-12-31.csv"',
        },
      );
    }

    if (fPath == '/transactions' && request.method == 'GET') {
      return _json({'items': transactions, 'total': transactions.length});
    }
    if (fPath == '/transfers' && request.method == 'GET') {
      return _json({'items': [], 'total': 0});
    }
    if (fPath == '/calendar' && request.method == 'GET') {
      return _json({
        'month': request.url.queryParameters['month'] ?? '2026-12',
        'currency': 'IDR',
        'wallet_id': null,
        'total_income': 0.0,
        'total_expense': 0.0,
        'net': 0.0,
        'days': [],
      });
    }
    if (fPath == '/stats' && request.method == 'GET') {
      return _json({
        'start_date': '2026-12-01',
        'end_date': '2026-12-31',
        'currency': 'IDR',
        'wallet_id': null,
        'bucket': 'day',
        'total_income': 0.0,
        'total_expense': 0.0,
        'net': 0.0,
        'transaction_count': 0,
        'average_daily_expense': 0.0,
        'previous': {
          'start_date': '2026-11-01',
          'end_date': '2026-11-30',
          'total_income': 0.0,
          'total_expense': 0.0,
          'net': 0.0,
        },
        'expense_by_category': [],
        'income_by_category': [],
        'trend': [],
        'by_wallet': [],
      });
    }
    return _json({});
  }
}

void main() {
  Future<void> setViewport(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  JarvisApiClient makeApi(_ManageFakeServer server) {
    final storage = MemoryTokenStorage(
      initialServerUrl: 'http://192.168.1.5:8000',
      initialAccessToken: 'tok-1',
      initialRefreshToken: 'ref-1',
    );
    return JarvisApiClient(
      storage: storage,
      httpClient: MockClient(server.handle),
    );
  }

  testWidgets(
    'Finance overflow menu opens Categories, Budgets, Recurring, and Export CSV from every Finance view',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final server = _ManageFakeServer();
      final controller = FinanceController(apiClient: makeApi(server));
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: FinanceShell(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      const views = [
        ('finance_nav_transactions', 'finance_menu_categories', 'Categories'),
        ('finance_nav_summary', 'finance_menu_budgets', 'Budgets'),
        ('finance_nav_statistics', 'finance_menu_recurring', 'Recurring'),
        ('finance_nav_wallets', 'finance_menu_export', 'Export CSV'),
      ];

      for (final (navKey, menuKey, title) in views) {
        await tester.ensureVisible(find.byKey(Key(navKey)));
        await tester.tap(find.byKey(Key(navKey)));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('finance_menu')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key(menuKey)));
        await tester.pumpAndSettle();
        expect(find.widgetWithText(AppBar, title), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Categories screen marks built-in read-only, creates, edits, deletes, and handles CATEGORY_IN_USE with move_to',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final server = _ManageFakeServer()..inUseCategoryIds = {'cat-coffee'};
      final controller = FinanceController(apiClient: makeApi(server));
      addTearDown(controller.dispose);
      await controller.load();

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: CategoriesScreen(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      // Built-in categories are marked read-only and have no edit/delete menu.
      expect(find.text('Built-in'), findsWidgets);
      expect(find.byKey(const Key('category_menu_food')), findsNothing);
      expect(find.byKey(const Key('category_menu_coffee')), findsOneWidget);

      // Create a custom category.
      await tester.tap(find.byKey(const Key('categories_add_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('category_form_name')), 'Pets');
      await tester.tap(find.byKey(const Key('category_form_kind_both')));
      await tester.tap(find.byKey(const Key('category_form_icon_pets')));
      await tester.tap(find.byKey(const Key('category_form_color_1')));
      await tester.ensureVisible(find.byKey(const Key('category_form_save')));
      await tester.tap(find.byKey(const Key('category_form_save')));
      await tester.pumpAndSettle();

      expect(find.text('Pets'), findsOneWidget);
      final postReq = server.requests.lastWhere(
        (r) => r.method == 'POST' && r.url.path.endsWith('/categories'),
      );
      final postBody = jsonDecode(postReq.body) as Map<String, dynamic>;
      expect(postBody['name'], 'Pets');
      expect(postBody['kind'], 'both');
      expect(postBody['icon'], 'pets');
      expect(postBody['color'], '#0D9488');

      // Edit custom category.
      await tester.tap(find.byKey(const Key('category_menu_pets')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('category_edit_pets')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('category_form_name')),
        'Pet Care',
      );
      await tester.tap(find.byKey(const Key('category_form_kind_expense')));
      await tester.ensureVisible(find.byKey(const Key('category_form_save')));
      await tester.tap(find.byKey(const Key('category_form_save')));
      await tester.pumpAndSettle();
      expect(find.text('Pet Care'), findsOneWidget);

      // Delete CATEGORY_IN_USE category (Coffee) -> opens target chooser, does not show "move_to".
      await tester.tap(find.byKey(const Key('category_menu_coffee')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('category_delete_coffee')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('category_delete_confirm')));
      await tester.pumpAndSettle();

      expect(find.text('Category in use'), findsOneWidget);
      expect(find.textContaining('move_to'), findsNothing);
      await tester.tap(find.byKey(const Key('category_move_target_food')));
      await tester.tap(find.byKey(const Key('category_move_confirm')));
      await tester.pumpAndSettle();

      final moveDelete = server.requests.lastWhere(
        (r) => r.method == 'DELETE' && r.url.path.endsWith('/categories/cat-coffee'),
      );
      expect(moveDelete.url.queryParameters['move_to'], 'food');
      expect(find.byKey(const Key('category_row_coffee')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'New categories appear in AddEntrySheet and TransactionsView filter without restart',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final server = _ManageFakeServer();
      final controller = FinanceController(apiClient: makeApi(server));
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: FinanceShell(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('finance_menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('finance_menu_categories')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('categories_add_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('category_form_name')),
        'Hobbies',
      );
      await tester.ensureVisible(find.byKey(const Key('category_form_save')));
      await tester.tap(find.byKey(const Key('category_form_save')));
      await tester.pumpAndSettle();

      await tester.pageBack();
      await tester.pumpAndSettle();

      // Open AddEntrySheet and verify new category is present.
      await tester.tap(find.byKey(const Key('finance_nav_add')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('entry_category_hobbies')), findsOneWidget);
      Navigator.of(tester.element(find.text('Add transaction'))).pop();
      await tester.pumpAndSettle();

      // Open TransactionsView FilterSheet and verify new category is present.
      await tester.tap(find.byKey(const Key('tx_filter_btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('tx_filter_category_hobbies')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Budgets screen displays overall and over-budget state with text and icon, and creates, edits, validates, and deletes budgets',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final server = _ManageFakeServer();
      final controller = FinanceController(apiClient: makeApi(server));
      addTearDown(controller.dispose);
      await controller.load();

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          home: BudgetsScreen(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Overall'), findsOneWidget);
      expect(find.text('Food'), findsOneWidget);
      expect(find.text('124%'), findsOneWidget);
      expect(find.textContaining('Over budget'), findsOneWidget);
      expect(find.byIcon(LucideIcons.triangleAlert), findsOneWidget);

      // Create budget: category picked from list (no free-text category field), rejects invalid limit.
      await tester.tap(find.byKey(const Key('budgets_add_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('budget_form_category_transport')));
      await tester.enterText(find.byKey(const Key('budget_form_limit')), 'Infinity');
      await tester.tap(find.byKey(const Key('budget_form_save')));
      await tester.pumpAndSettle();
      expect(
        server.requests.where((r) => r.method == 'PUT' && r.url.path.endsWith('/budgets')),
        isEmpty,
      );

      await tester.enterText(find.byKey(const Key('budget_form_limit')), '300000');
      await tester.tap(find.byKey(const Key('budget_form_save')));
      await tester.pumpAndSettle();

      final putReq = server.requests.lastWhere(
        (r) => r.method == 'PUT' && r.url.path.endsWith('/budgets'),
      );
      final putBody = jsonDecode(putReq.body) as Map<String, dynamic>;
      expect(putBody['category'], 'transport');
      expect(putBody['monthly_limit'], 300000.0);
      expect(putBody['currency'], 'IDR');
      expect(find.text('Transport'), findsOneWidget);

      // The same category for one wallet stands next to the one for all.
      Future<void> tap(String key) async {
        await tester.ensureVisible(find.byKey(Key(key)));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key(key)));
        await tester.pumpAndSettle();
      }

      await tap('budgets_add_btn');
      await tap('budget_form_category_food');
      await tap('budget_form_wallet_w-bca');
      await tester.enterText(find.byKey(const Key('budget_form_limit')), '90000');
      await tap('budget_form_save');
      expect(find.byKey(const Key('budget_row_food')), findsOneWidget);
      expect(find.text('Food · BCA'), findsOneWidget);

      // Another wallet for a budget moves it instead of making a second one.
      final moved = server.budgets.last['id'];
      await tap('budget_menu_$moved');
      await tap('budget_edit_$moved');
      await tap('budget_form_category_bills');
      await tap('budget_form_save');
      expect(find.text('Food · BCA'), findsNothing);
      expect(find.text('Bills · BCA'), findsOneWidget);

      // Delete budget with confirmation.
      await tester.ensureVisible(find.byKey(const Key('budget_menu_b-food')));
      await tester.tap(find.byKey(const Key('budget_menu_b-food')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('budget_delete_b-food')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('budget_delete_confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('budget_row_food')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Recurring screen formats frequency in words, shows paused and ended states, clears end_date to null, pauses/resumes, and deletes',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final server = _ManageFakeServer();
      final controller = FinanceController(apiClient: makeApi(server));
      addTearDown(controller.dispose);
      await controller.load();

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: RecurringScreen(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Every 2 weeks'), findsOneWidget);
      expect(
        find.text('Next: ${formatDay(DateTime(2026, 12, 29))}'),
        findsOneWidget,
      );
      expect(find.text('Paused'), findsOneWidget);
      expect(find.text('Ended'), findsOneWidget);

      // Edit rec-1 and remove its end date -> PATCH sends end_date: null.
      await tester.tap(find.byKey(const Key('recurring_menu_rec-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('recurring_edit_rec-1')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const Key('recurring_form_clear_end_date')),
      );
      await tester.tap(find.byKey(const Key('recurring_form_clear_end_date')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('recurring_form_save')));
      await tester.tap(find.byKey(const Key('recurring_form_save')));
      await tester.pumpAndSettle();

      final patchReq = server.requests.lastWhere(
        (r) => r.method == 'PATCH' && r.url.path.endsWith('/recurring/rec-1'),
      );
      final patchBody = jsonDecode(patchReq.body) as Map<String, dynamic>;
      expect(patchBody.containsKey('end_date'), isTrue);
      expect(patchBody['end_date'], isNull);

      // Pause active rule rec-1.
      await tester.tap(find.byKey(const Key('recurring_menu_rec-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('recurring_pause_rec-1')));
      await tester.pumpAndSettle();
      expect(
        server.recurring.firstWhere((r) => r['id'] == 'rec-1')['is_active'],
        isFalse,
      );

      // Resume paused rule rec-2.
      await tester.tap(find.byKey(const Key('recurring_menu_rec-2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('recurring_resume_rec-2')));
      await tester.pumpAndSettle();
      expect(
        server.recurring.firstWhere((r) => r['id'] == 'rec-2')['is_active'],
        isTrue,
      );

      // Delete rule rec-3 -> confirmation mentions created transactions remain.
      await tester.tap(find.byKey(const Key('recurring_menu_rec-3')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('recurring_delete_rec-3')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Transactions already created will remain'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('recurring_delete_confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('recurring_row_rec-3')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Recurring form shows understandable message naming start date on TOO_MANY_PAST_DATES and keeps form contents',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final server = _ManageFakeServer()..failTooManyPastDates = true;
      final controller = FinanceController(apiClient: makeApi(server));
      addTearDown(controller.dispose);
      await controller.load();

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: RecurringScreen(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('recurring_add_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('recurring_form_amount')),
        '50000',
      );
      await tester.enterText(
        find.byKey(const Key('recurring_form_description')),
        'Daily Parking',
      );
      await tester.ensureVisible(find.byKey(const Key('recurring_form_save')));
      await tester.tap(find.byKey(const Key('recurring_form_save')));
      await tester.pumpAndSettle();

      expect(find.textContaining('start date'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('recurring_form_amount')))
            .controller
            ?.text,
        '50,000',
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const Key('recurring_form_description')),
            )
            .controller
            ?.text,
        'Daily Parking',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Saving a due recurring rule calls POST /recurring/run-due, updates wallet balance, and does not re-send POST /recurring if run-due fails',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final server = _ManageFakeServer()..failNextRunDue = true;
      final controller = FinanceController(apiClient: makeApi(server));
      addTearDown(controller.dispose);
      await controller.load();

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: RecurringScreen(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('recurring_add_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('recurring_form_amount')),
        '100000',
      );
      await tester.enterText(
        find.byKey(const Key('recurring_form_description')),
        'Cloud Backup',
      );
      await tester.ensureVisible(find.byKey(const Key('recurring_form_save')));
      await tester.tap(find.byKey(const Key('recurring_form_save')));
      await tester.pumpAndSettle();

      // Rule saved, but run-due failed -> sheet remains open with retry button.
      final postRuleCalls = server.requests
          .where((r) => r.method == 'POST' && r.url.path.endsWith('/recurring'))
          .toList();
      expect(postRuleCalls, hasLength(1));
      final sentBody = jsonDecode(postRuleCalls.single.body) as Map<String, dynamic>;
      expect(sentBody['start_date'], dateParam(DateTime.now()));
      expect(find.text('Retry due transactions'), findsOneWidget);

      // Tapping retry calls ONLY POST /recurring/run-due and updates wallet balance.
      await tester.ensureVisible(find.byKey(const Key('recurring_form_save')));
      await tester.tap(find.byKey(const Key('recurring_form_save')));
      await tester.pumpAndSettle();

      expect(
        server.requests
            .where((r) => r.method == 'POST' && r.url.path.endsWith('/recurring')),
        hasLength(1),
      );
      expect(
        server.requests.where(
          (r) => r.method == 'POST' && r.url.path.endsWith('/recurring/run-due'),
        ),
        hasLength(2),
      );
      expect(controller.wallets.first.balance, 900000.0);
      expect(server.transactions, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'TransactionsView marks recurring transactions visually and for screen readers',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final server = _ManageFakeServer();
      final now = DateTime.now().toUtc().toIso8601String();
      server.transactions.addAll([
        {
          'id': 'tx-r1',
          'user_id': 'u-1',
          'wallet_id': 'w-main',
          'tx_type': 'expense',
          'amount': 350000.0,
          'currency': 'IDR',
          'category': 'bills',
          'description': 'Fiber Internet',
          'occurred_at': now,
          'notes': null,
          'recurring_id': 'rec-1',
          'created_at': now,
          'updated_at': now,
        },
        {
          'id': 'tx-n1',
          'user_id': 'u-1',
          'wallet_id': 'w-main',
          'tx_type': 'expense',
          'amount': 25000.0,
          'currency': 'IDR',
          'category': 'food',
          'description': 'Lunch',
          'occurred_at': now,
          'notes': null,
          'recurring_id': null,
          'created_at': now,
          'updated_at': now,
        },
      ]);
      final controller = FinanceController(apiClient: makeApi(server));
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: FinanceShell(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('tx_recurring_tx-r1')), findsOneWidget);
      expect(find.byKey(const Key('tx_recurring_tx-n1')), findsNothing);
      expect(find.bySemanticsLabel('Recurring transaction'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Export CSV screen sends filters, refreshes expired token, preserves BOM bytes and filename, and handles errors and dismissed share',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final server = _ManageFakeServer()..expireAccessTokenOnce = true;
      final controller = FinanceController(apiClient: makeApi(server));
      addTearDown(controller.dispose);
      await controller.load();

      Uint8List? sharedBytes;
      String? sharedFilename;
      var nextShareStatus = ShareResultStatus.success;

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: ExportCsvScreen(
            controller: controller,
            shareFile: (bytes, filename) async {
              sharedBytes = bytes;
              sharedFilename = filename;
              return ShareResult('', nextShareStatus);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Choose Everything + wallet w-bca + disable transfers.
      await tester.tap(find.byKey(const Key('export_period_all')));
      await tester.tap(find.byKey(const Key('export_wallet_w-bca')));
      await tester.tap(find.byKey(const Key('export_include_transfers')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('export_csv_btn')));
      await tester.pumpAndSettle();

      // Expired access token was refreshed and retried.
      expect(
        server.requests.where((r) => r.url.path == '/api/v1/auth/refresh'),
        hasLength(1),
      );
      final csvReq = server.requests.lastWhere(
        (r) => r.url.path.endsWith('/export.csv'),
      );
      expect(csvReq.url.queryParameters['wallet_id'], 'w-bca');
      expect(csvReq.url.queryParameters['include_transfers'], 'false');
      expect(csvReq.url.queryParameters.containsKey('start_date'), isFalse);

      // Bytes include UTF-8 BOM unchanged and server filename is preserved.
      expect(sharedBytes, isNotNull);
      expect(sharedBytes!.take(3).toList(), [0xEF, 0xBB, 0xBF]);
      expect(sharedFilename, 'finance-2026-12-01-2026-12-31.csv');

      // Dismissed share sheet handled calmly.
      nextShareStatus = ShareResultStatus.dismissed;
      await tester.tap(find.byKey(const Key('export_csv_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Share cancelled.'), findsOneWidget);

      // Server error keeps selections and shows message.
      server.failCsvExport = true;
      await tester.tap(find.byKey(const Key('export_csv_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Export failed on server'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Home card displays category names, opens Budgets, Add sheet, and Transactions, and refreshes figures on return',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final server = _ManageFakeServer();
      server.budgets.add({
        'id': 'b-unknown',
        'category': 'pet_food',
        'monthly_limit': 100000.0,
        'currency': 'IDR',
        'spent': 50000.0,
        'remaining': 50000.0,
        'percent_used': 50.0,
        'is_over_budget': false,
      });
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      final api = JarvisApiClient(
        storage: storage,
        httpClient: MockClient(server.handle),
      );
      final auth = AuthController(storage: storage, apiClient: api);
      addTearDown(auth.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: JarvisShell(authController: auth),
        ),
      );
      await tester.pumpAndSettle();

      await openOverview(tester);
      await tester.ensureVisible(find.byKey(const Key('home_finance_card')));
      await tester.pumpAndSettle();

      // Category names resolved from /categories, plus Overall and title-cased fallback.
      expect(find.text('Overall'), findsOneWidget);
      expect(find.text('Food'), findsOneWidget);
      expect(find.text('Pet Food'), findsOneWidget);
      expect(find.text('pet_food'), findsNothing);

      // Budget button opens Finance at Budgets screen.
      await tester.tap(find.byKey(const Key('home_finance_budget_btn')));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Budgets'), findsOneWidget);

      // Update summaryExpense on server and navigate back to Home -> Home reloads fresh figures.
      server.summaryExpense = 888000.0;
      await tester.pageBack();
      await tester.pumpAndSettle();
      Future<void> backToOverview() async {
        await tester.tap(find.byKey(const Key('nav_today')));
        await tester.pumpAndSettle();
        await openOverview(tester);
        await tester.ensureVisible(find.byKey(const Key('home_finance_card')));
        await tester.pumpAndSettle();
      }

      await tester.tap(find.byKey(const Key('nav_finance')));
      await tester.pumpAndSettle();
      expect(find.text('IDR 888,000'), findsOneWidget);
      await backToOverview();

      // + Record button opens Finance with AddEntrySheet open.
      await tester.tap(find.byKey(const Key('home_finance_add_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Add transaction'), findsOneWidget);
      Navigator.of(tester.element(find.text('Add transaction'))).pop();
      await tester.pumpAndSettle();
      await backToOverview();

      // History button opens Finance at Transactions view.
      await tester.tap(find.byKey(const Key('home_finance_history_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tx_search')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Write actions block double taps and closing sheet mid-request does not throw',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final gate = Completer<void>();
      final server = _ManageFakeServer()..categoryCreateGate = gate;
      final controller = FinanceController(apiClient: makeApi(server));
      addTearDown(controller.dispose);
      await controller.load();

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: CategoriesScreen(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('categories_add_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('category_form_name')),
        'Books',
      );
      await tester.ensureVisible(find.byKey(const Key('category_form_save')));
      await tester.tap(find.byKey(const Key('category_form_save')));
      await tester.pump();

      // Button shows progress and blocks a second tap.
      expect(find.text('Saving…'), findsOneWidget);
      await tester.tap(find.byKey(const Key('category_form_save')));
      await tester.pump();
      expect(
        server.requests.where(
          (r) => r.method == 'POST' && r.url.path.endsWith('/categories'),
        ),
        hasLength(1),
      );

      // Close sheet while request is still in flight -> completing does not throw.
      Navigator.of(tester.element(find.byKey(const Key('category_form_save')))).pop();
      await tester.pumpAndSettle();
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Books'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'All four new screens and Home card render without overflow at 360x800 with text scale 1.3 and long names in both themes',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(360, 800));
      final server = _ManageFakeServer();
      server.wallets.first['name'] =
          'Primary Daily Spending Household Checking Wallet';
      server.categories.add({
        'id': 'cat-long',
        'key': 'long_category_name',
        'name': 'Very Long Custom Category Name For Overflow Checking',
        'kind': 'expense',
        'icon': 'shopping',
        'color': '#DB2777',
        'is_builtin': false,
      });
      server.budgets.add({
        'id': 'b-long',
        'category': 'long_category_name',
        'monthly_limit': 1000000.0,
        'currency': 'IDR',
        'spent': 1450000.0,
        'remaining': -450000.0,
        'percent_used': 145.0,
        'is_over_budget': true,
      });
      server.recurring.first['description'] =
          'Very Long Recurring Subscription Description For Narrow Screen Verification';

      final api = makeApi(server);
      final finance = FinanceController(apiClient: api);
      final home = HomeController(apiClient: api);
      addTearDown(finance.dispose);
      addTearDown(home.dispose);
      await finance.load();
      await home.load();

      for (final theme in [JarvisTheme.dark(), JarvisTheme.light()]) {
        for (final screen in [
          CategoriesScreen(controller: finance),
          BudgetsScreen(controller: finance),
          RecurringScreen(controller: finance),
          ExportCsvScreen(controller: finance),
          Scaffold(body: OverviewScreen(controller: home)),
        ]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: const TextScaler.linear(1.3)),
                child: child!,
              ),
              home: screen,
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      }
    },
  );

  test('the shared file has the name from the server and the same bytes', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final temp = Directory.systemTemp.createTempSync('jarvis_share_test');
    addTearDown(() => temp.deleteSync(recursive: true));
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    const share = MethodChannel('dev.fluttercommunity.plus/share');
    messenger.setMockMethodCallHandler(paths, (_) async => temp.path);
    Map<Object?, Object?>? sent;
    messenger.setMockMethodCallHandler(share, (call) async {
      sent = call.arguments as Map<Object?, Object?>;
      return 'shared';
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(paths, null);
      messenger.setMockMethodCallHandler(share, null);
    });

    final bytes = Uint8List.fromList([0xEF, 0xBB, 0xBF, 0x61]);
    await shareCsvFile(bytes, 'finance-2026-12-01-2026-12-31.csv');

    final path = (sent!['paths']! as List<Object?>).single! as String;
    expect(path, endsWith('/finance-2026-12-01-2026-12-31.csv'));
    expect(File(path).readAsBytesSync(), bytes);
  });

  testWidgets(
    'Budgets opened before the categories are loaded shows their names afterwards',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final server = _ManageFakeServer();
      server.categories.add(
        _ManageFakeServer._cat('c-9', 'pet_food', 'Cat treats', 'expense', 'pets', '#0D9488', false),
      );
      server.budgets.last['category'] = 'pet_food';
      final controller = FinanceController(apiClient: makeApi(server));
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: BudgetsScreen(controller: controller),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Cat treats'), findsNothing);

      await controller.load();
      await tester.pumpAndSettle();
      expect(find.text('Cat treats'), findsOneWidget);
    },
  );

  testWidgets(
    'a budget is not saved before the wallet currency is known',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final server = _ManageFakeServer();
      final controller = FinanceController(apiClient: makeApi(server));
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: BudgetsScreen(controller: controller),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('budgets_add_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('budget_form_limit')), '500');
      await tester.ensureVisible(find.byKey(const Key('budget_form_save')));
      await tester.tap(find.byKey(const Key('budget_form_save')));
      await tester.pumpAndSettle();

      expect(server.requests.where((r) => r.method == 'PUT'), isEmpty);
      expect(find.textContaining('Wallets are not loaded'), findsOneWidget);
    },
  );

  testWidgets('a used category can only move to one of the same kind', (
    WidgetTester tester,
  ) async {
    await setViewport(tester, const Size(390, 844));
    final server = _ManageFakeServer()..inUseCategoryIds = {'cat-coffee'};
    final controller = FinanceController(apiClient: makeApi(server));
    addTearDown(controller.dispose);
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: CategoriesScreen(controller: controller),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('category_menu_coffee')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('category_delete_coffee')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('category_delete_confirm')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('category_move_target_food')), findsOneWidget);
    expect(find.byKey(const Key('category_move_target_other')), findsOneWidget);
    expect(find.byKey(const Key('category_move_target_salary')), findsNothing);
  });
}
