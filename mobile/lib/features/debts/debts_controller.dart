import 'package:flutter/foundation.dart';

import '../../core/l10n.dart';
import '../../core/models/debt_models.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';

class DebtsController extends ChangeNotifier {
  DebtsController({
    required JarvisApiClient apiClient,
    this.onMoneyMoved,
    this.onRemindersChanged,
    DateTime Function()? clock,
  }) : _apiClient = apiClient,
       _clock = clock ?? DateTime.now;

  static const _path = '/api/v1/debts';

  final JarvisApiClient _apiClient;
  final DateTime Function() _clock;

  /// After a change that may have written a transaction.
  final VoidCallback? onMoneyMoved;

  /// After a change that may have ended the reminder of a debt.
  final VoidCallback? onRemindersChanged;

  Debts? _debts;

  /// How many days the zone of the user is ahead of that of the phone.
  int _daysAhead = 0;
  bool _isSaving = false;
  bool _isLoading = false;
  String? _loadError;
  String? _errorMessage;
  int _latestLoad = 0;
  bool _disposed = false;

  /// The day of the user, also when midnight passed since the last load.
  DateTime get today {
    final now = _clock();
    return DateTime(now.year, now.month, now.day + _daysAhead);
  }

  /// Null until the server answered once.
  Debts? get debts => _debts;
  bool get isSaving => _isSaving;
  bool get isLoading => _isLoading;

  /// Why the list is not up to date.
  String? get loadError => _loadError;

  /// Why the last change was not stored.
  String? get errorMessage => _errorMessage;

  DebtItem? debtById(String id) =>
      _debts?.items.where((debt) => debt.id == id).firstOrNull;

  BillItem? billById(String id) =>
      _debts?.bills.where((bill) => bill.id == id).firstOrNull;

  /// Names that were used before, the latest first.
  List<String> get people {
    final seen = <String>{};
    return [
      for (final debt in [
        ...?_debts?.items,
      ]..sort((a, b) => b.occurredOn.compareTo(a.occurredOn)))
        if (seen.add(debt.person.toLowerCase())) debt.person,
    ];
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> load() async {
    final loadNumber = ++_latestLoad;
    _isLoading = true;
    try {
      final decoded = await _apiClient.getJson(_path);
      final debts = Debts.fromJson(decoded as Map<String, dynamic>);
      if (loadNumber == _latestLoad) {
        _debts = debts;
        _daysAhead = daysBetween(_clock(), debts.today);
        _loadError = null;
      }
    } catch (error) {
      if (loadNumber == _latestLoad) {
        _loadError = _describe(error);
      }
    }
    if (loadNumber == _latestLoad) {
      _isLoading = false;
    }
    _notify();
  }

  static String _describe(Object error) =>
      error is ApiException ? error.message : error.toString();

  /// Stores a new debt, or the changes of the one with [id].
  Future<DebtItem?> save(Map<String, dynamic> fields, {String? id}) async {
    DebtItem? saved;
    await _write(() async {
      final decoded = id == null
          ? await _apiClient.postJson(_path, body: fields)
          : await _apiClient.patchJson('$_path/$id', body: fields);
      saved = DebtItem.fromJson(decoded as Map<String, dynamic>);
    });
    return saved;
  }

  Future<bool> splitBill(Map<String, dynamic> fields) =>
      _write(() => _apiClient.postJson('$_path/bills', body: fields));

  Future<bool> pay(String debtId, Map<String, dynamic> fields) => _write(
    () => _apiClient.postJson('$_path/$debtId/payments', body: fields),
  );

  Future<bool> removePayment(String debtId, String paymentId) =>
      _write(() => _apiClient.delete('$_path/$debtId/payments/$paymentId'));

  /// [withTransactions] says what happens with the transactions of its money.
  Future<bool> remove(String debtId, {required bool withTransactions}) =>
      _write(
        () => _apiClient.delete(
          '$_path/$debtId',
          queryParameters: {'delete_transactions': '$withTransactions'},
        ),
      );

  Future<bool> removeBill(String billId, {required bool withTransactions}) =>
      _write(
        () => _apiClient.delete(
          '$_path/bills/$billId',
          queryParameters: {'delete_transactions': '$withTransactions'},
        ),
      );

  /// False with [errorMessage] when that failed.
  Future<bool> _write(Future<void> Function() request) async {
    if (_isSaving) {
      return false;
    }
    _isSaving = true;
    _errorMessage = null;
    _notify();
    try {
      await request();
      await load();
      onMoneyMoved?.call();
      onRemindersChanged?.call();
      return true;
    } catch (error) {
      _errorMessage = _describe(error);
      return false;
    } finally {
      _isSaving = false;
      _notify();
    }
  }
}
