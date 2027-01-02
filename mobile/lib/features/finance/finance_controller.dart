import 'package:flutter/foundation.dart';

import '../../core/l10n.dart';
import '../../core/models/finance_models.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';

const _basePath = '/api/v1/finance';

FinanceCategoryItem _builtin(
  String key,
  String name,
  String kind,
  String icon,
) => FinanceCategoryItem(
  key: key,
  name: name,
  kind: kind,
  icon: icon,
  color: '#64748B',
  isBuiltin: true,
);

final List<FinanceCategoryItem> _builtinCategories = [
  _builtin('food', 'Food', 'expense', 'restaurant'),
  _builtin('transport', 'Transport', 'expense', 'transport'),
  _builtin('bills', 'Bills', 'expense', 'bills'),
  _builtin('shopping', 'Shopping', 'expense', 'shopping'),
  _builtin('health', 'Health', 'expense', 'health'),
  _builtin('entertainment', 'Entertainment', 'expense', 'entertainment'),
  _builtin('salary', 'Salary', 'income', 'salary'),
  _builtin('other', 'Other', 'both', 'category'),
];

List<T> _parseList<T>(
  dynamic raw,
  T Function(Map<String, dynamic> json) fromJson,
) {
  if (raw is! List) {
    return <T>[];
  }
  return raw
      .whereType<Map>()
      .map((item) => fromJson(item.map((k, v) => MapEntry(k.toString(), v))))
      .toList();
}

/// Loads and changes wallets, categories, transactions, and transfers.
///
/// Write methods return `null` on success, otherwise the message to show.
class FinanceController extends ChangeNotifier {
  FinanceController({
    required JarvisApiClient apiClient,
    VoidCallback? onWorkspaceMutated,
  }) : _apiClient = apiClient,
       _onWorkspaceMutated = onWorkspaceMutated;

  final JarvisApiClient _apiClient;
  final VoidCallback? _onWorkspaceMutated;

  List<WalletItem> _wallets = const <WalletItem>[];
  List<WalletTotal> _totals = const <WalletTotal>[];
  List<FinanceCategoryItem> _categories = const <FinanceCategoryItem>[];
  bool _isLoading = false;
  bool _hasLoaded = false;
  String? _errorMessage;
  String? _lastErrorCode;
  int _loadGeneration = 0;
  int _revision = 0;
  bool _disposed = false;

  /// All wallets, archived ones included, in server order.
  List<WalletItem> get wallets => List<WalletItem>.unmodifiable(_wallets);
  List<WalletItem> get activeWallets =>
      _wallets.where((wallet) => !wallet.isArchived).toList();
  List<WalletItem> get archivedWallets =>
      _wallets.where((wallet) => wallet.isArchived).toList();
  List<WalletTotal> get totals => List<WalletTotal>.unmodifiable(_totals);
  List<FinanceCategoryItem> get categories =>
      List<FinanceCategoryItem>.unmodifiable(_categories);
  bool get isLoading => _isLoading;
  bool get hasLoaded => _hasLoaded;
  String? get errorMessage => _errorMessage;

  /// Changes when the data may have changed, so that lists know when to reload.
  int get revision => _revision;

  /// API error code of the last failed write.
  String? get lastErrorCode => _lastErrorCode;

  /// Currency of the default wallet, falling back to the first wallet or IDR.
  String get defaultCurrency {
    for (final wallet in _wallets) {
      if (wallet.isDefault) {
        return wallet.currency;
      }
    }
    if (_wallets.isNotEmpty) {
      return _wallets.first.currency;
    }
    return 'IDR';
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// GET of a Finance endpoint.
  Future<dynamic> read(String path, Map<String, String> query) =>
      _apiClient.getJson('$_basePath$path', queryParameters: query);

  /// Whether the wallet has an entry or a transfer of [amount] on [day]. False
  /// also when that cannot be asked, as it only serves a warning.
  Future<bool> hasEntry(String walletId, double amount, DateTime day) async {
    try {
      for (final path in const ['/transactions', '/transfers']) {
        final decoded = await read(path, {
          'wallet_id': walletId,
          'limit': '500',
        });
        final items = decoded is Map ? decoded['items'] : null;
        for (final item in items is List ? items : const []) {
          if (item is! Map) {
            continue;
          }
          final at = DateTime.tryParse('${item['occurred_at']}')?.toLocal();
          if (item['amount'] == amount &&
              at != null &&
              at.year == day.year &&
              at.month == day.month &&
              at.day == day.day) {
            return true;
          }
        }
      }
    } catch (_) {
      // No warning then.
    }
    return false;
  }

  Future<void> load() async {
    final generation = ++_loadGeneration;
    _isLoading = true;
    _errorMessage = null;
    _safeNotify();

    final (walletFailure, categoryFailure) = await (
      _loadWallets(generation),
      _loadCategories(generation),
    ).wait;
    if (generation != _loadGeneration) {
      return;
    }
    _errorMessage = walletFailure ?? categoryFailure;
    _isLoading = false;
    _safeNotify();
  }

  /// Loads everything again, also what the lists show.
  Future<void> refresh() {
    _revision++;
    return load();
  }

  /// Returns what went wrong, or null.
  Future<String?> _loadWallets(int generation) async {
    try {
      final decoded = await _apiClient.getJson(
        '$_basePath/wallets',
        queryParameters: const {'include_archived': 'true'},
      );
      if (generation != _loadGeneration) {
        return null;
      }
      if (decoded is! Map<String, dynamic>) {
        return tr('Unexpected response from the server', 'Jawaban server tidak bisa dibaca');
      }
      _wallets = _parseList(decoded['items'], WalletItem.fromJson);
      _totals = _parseList(decoded['totals'], WalletTotal.fromJson);
      _hasLoaded = true;
      return null;
    } on ApiException catch (e) {
      return e.message;
    } catch (e) {
      return e.toString();
    }
  }

  /// Returns what went wrong, or null.
  Future<String?> _loadCategories(int generation) async {
    try {
      final decoded = await _apiClient.getJson('$_basePath/categories');
      if (generation != _loadGeneration) {
        return null;
      }
      if (decoded is! Map<String, dynamic>) {
        return tr('Unexpected response from the server', 'Jawaban server tidak bisa dibaca');
      }
      _categories = _parseList(decoded['items'], FinanceCategoryItem.fromJson);
      return null;
    } on ApiException catch (e) {
      if (e.statusCode == 404) {
        if (generation == _loadGeneration) {
          _categories = _builtinCategories;
        }
        return null;
      }
      return e.message;
    } catch (e) {
      return e.toString();
    }
  }

  Future<String?> _write(Future<void> Function() action) async {
    _lastErrorCode = null;
    try {
      await action();
    } on ApiException catch (e) {
      _lastErrorCode = e.code;
      return e.message;
    } catch (e) {
      return e.toString();
    }
    _revision++;
    _onWorkspaceMutated?.call();
    if (!_disposed) {
      await load();
    }
    return null;
  }

  Future<String?> createWallet({
    required String name,
    required String walletType,
    required String icon,
    required String color,
    required String currency,
    required double initialBalance,
    double? targetAmount,
    String? targetDate,
  }) => _write(
    () => _apiClient.postJson(
      '$_basePath/wallets',
      body: {
        'name': name,
        'wallet_type': walletType,
        'icon': icon,
        'color': color,
        'currency': currency,
        'initial_balance': initialBalance,
        'target_amount': ?targetAmount,
        'target_date': ?targetDate,
      },
    ),
  );

  Future<String?> updateWallet(String id, Map<String, dynamic> changes) =>
      _write(
        () => _apiClient.patchJson('$_basePath/wallets/$id', body: changes),
      );

  Future<String?> archiveWallet(String id, {bool archived = true}) =>
      updateWallet(id, {'is_archived': archived});

  Future<String?> setDefaultWallet(String id) =>
      updateWallet(id, {'is_default': true});

  Future<String?> reorderWallets(List<String> walletIds) => _write(
    () => _apiClient.putJson(
      '$_basePath/wallets/order',
      body: {'wallet_ids': walletIds},
    ),
  );

  WalletItem? walletById(String? id) =>
      wallets.where((wallet) => wallet.id == id).firstOrNull;

  Future<String?> deleteWallet(String id) =>
      _write(() => _apiClient.delete('$_basePath/wallets/$id'));

  Future<String?> recordTransaction({
    required String txType,
    required double amount,
    required String walletId,
    required String category,
    required String description,
    required DateTime occurredAt,
  }) => _write(
    () => _apiClient.postJson(
      '$_basePath/transactions',
      body: {
        'tx_type': txType,
        'amount': amount,
        'wallet_id': walletId,
        'category': category,
        'description': description,
        'occurred_at': occurredAt.toUtc().toIso8601String(),
      },
    ),
  );

  Future<String?> updateTransaction(String id, Map<String, dynamic> changes) =>
      _write(
        () =>
            _apiClient.patchJson('$_basePath/transactions/$id', body: changes),
      );

  Future<String?> deleteTransaction(String id) =>
      _write(() => _apiClient.delete('$_basePath/transactions/$id'));

  Future<String?> updateTransfer(String id, Map<String, dynamic> changes) =>
      _write(
        () => _apiClient.patchJson('$_basePath/transfers/$id', body: changes),
      );

  Future<String?> deleteTransfer(String id) =>
      _write(() => _apiClient.delete('$_basePath/transfers/$id'));

  Future<String?> recordTransfer({
    required String fromWalletId,
    required String toWalletId,
    required double amount,
    required DateTime occurredAt,
    String? notes,
  }) => _write(
    () => _apiClient.postJson(
      '$_basePath/transfers',
      body: {
        'from_wallet_id': fromWalletId,
        'to_wallet_id': toWalletId,
        'amount': amount,
        'occurred_at': occurredAt.toUtc().toIso8601String(),
        if (notes != null && notes.isNotEmpty) 'notes': notes,
      },
    ),
  );

  Future<String?> createCategory({
    required String name,
    required String kind,
    required String icon,
    required String color,
  }) => _write(
    () => _apiClient.postJson(
      '$_basePath/categories',
      body: {'name': name, 'kind': kind, 'icon': icon, 'color': color},
    ),
  );

  Future<String?> updateCategory(String id, Map<String, dynamic> changes) =>
      _write(
        () => _apiClient.patchJson('$_basePath/categories/$id', body: changes),
      );

  Future<String?> deleteCategory(String id, {String? moveTo}) => _write(
    () => _apiClient.delete(
      '$_basePath/categories/$id',
      queryParameters: moveTo != null ? {'move_to': moveTo} : null,
    ),
  );

  Future<String?> upsertBudget({
    required String category,
    required double monthlyLimit,
    required String currency,
    String? walletId,
  }) => _write(
    () => _apiClient.putJson(
      '$_basePath/budgets',
      body: {
        'category': category,
        'monthly_limit': monthlyLimit,
        'currency': currency,
        'wallet_id': ?walletId,
      },
    ),
  );

  Future<String?> deleteBudget(String id) =>
      _write(() => _apiClient.delete('$_basePath/budgets/$id'));

  Future<String?> createSavingsGoal(Map<String, dynamic> body) =>
      _write(() => _apiClient.postJson('$_basePath/goals', body: body));

  Future<String?> updateSavingsGoal(String id, Map<String, dynamic> changes) =>
      _write(() => _apiClient.patchJson('$_basePath/goals/$id', body: changes));

  Future<String?> deleteSavingsGoal(String id) =>
      _write(() => _apiClient.delete('$_basePath/goals/$id'));

  Future<String?> createRecurringRule(Map<String, dynamic> body) =>
      _write(() => _apiClient.postJson('$_basePath/recurring', body: body));

  Future<String?> updateRecurringRule(
    String id,
    Map<String, dynamic> changes,
  ) => _write(
    () => _apiClient.patchJson('$_basePath/recurring/$id', body: changes),
  );

  Future<String?> deleteRecurringRule(String id) =>
      _write(() => _apiClient.delete('$_basePath/recurring/$id'));

  Future<String?> runDueRecurring() =>
      _write(() => _apiClient.postJson('$_basePath/recurring/run-due'));

  Future<DownloadedBytes> exportCsv({
    String? startDate,
    String? endDate,
    String? walletId,
    String? txType,
    String? category,
    required bool includeTransfers,
  }) => _apiClient.getBytes(
    '$_basePath/export.csv',
    queryParameters: {
      if (startDate != null && startDate.isNotEmpty) 'start_date': startDate,
      if (endDate != null && endDate.isNotEmpty) 'end_date': endDate,
      if (walletId != null && walletId.isNotEmpty) 'wallet_id': walletId,
      if (txType != null && txType.isNotEmpty) 'tx_type': txType,
      if (category != null && category.isNotEmpty) 'category': category,
      'include_transfers': includeTransfers ? 'true' : 'false',
    },
    accept: 'text/csv, application/json',
  );
}
