import 'package:flutter/foundation.dart';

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

  /// Counts successful writes, so that lists know when to reload.
  int get revision => _revision;

  /// API error code of the last failed write.
  String? get lastErrorCode => _lastErrorCode;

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

  Future<void> load() async {
    final generation = ++_loadGeneration;
    _isLoading = true;
    _errorMessage = null;
    _safeNotify();

    String? failure;
    try {
      final decoded = await _apiClient.getJson(
        '$_basePath/wallets',
        queryParameters: const {'include_archived': 'true'},
      );
      if (generation != _loadGeneration) {
        return;
      }
      if (decoded is! Map<String, dynamic>) {
        failure = 'Unexpected response from the server';
      } else {
        _wallets = _parseList(decoded['items'], WalletItem.fromJson);
        _totals = _parseList(decoded['totals'], WalletTotal.fromJson);
        _hasLoaded = true;
      }
    } on ApiException catch (e) {
      failure = e.message;
    } catch (e) {
      failure = e.toString();
    }

    try {
      final decoded = await _apiClient.getJson('$_basePath/categories');
      if (generation != _loadGeneration) {
        return;
      }
      if (decoded is! Map<String, dynamic>) {
        failure ??= 'Unexpected response from the server';
      } else {
        _categories = _parseList(
          decoded['items'],
          FinanceCategoryItem.fromJson,
        );
      }
    } on ApiException catch (e) {
      if (e.statusCode == 404) {
        _categories = _builtinCategories;
      } else {
        failure ??= e.message;
      }
    } catch (e) {
      failure ??= e.toString();
    }

    if (generation != _loadGeneration) {
      return;
    }
    _errorMessage = failure;
    _isLoading = false;
    _safeNotify();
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
}
