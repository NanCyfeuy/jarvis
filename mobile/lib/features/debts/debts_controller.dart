import 'package:flutter/foundation.dart';

import '../../core/models/debt_models.dart';
import '../../core/network/server_page.dart';

class DebtsController extends ServerPage<Debts> {
  DebtsController({
    required super.apiClient,
    super.clock,
    this.onMoneyMoved,
    this.onRemindersChanged,
  });

  static const _path = '/api/v1/debts';

  /// After a change that may have written a transaction.
  final VoidCallback? onMoneyMoved;

  /// After a change that may have ended the reminder of a debt.
  final VoidCallback? onRemindersChanged;

  Debts? get debts => data;

  @override
  Future<Debts> fetch() async => Debts.fromJson(
    await apiClient.getJson(_path) as Map<String, dynamic>,
  );

  @override
  DateTime dayOfUser(Debts data) => data.today;

  @override
  void onChanged() {
    onMoneyMoved?.call();
    onRemindersChanged?.call();
  }

  DebtItem? debtById(String id) =>
      data?.items.where((debt) => debt.id == id).firstOrNull;

  BillItem? billById(String id) =>
      data?.bills.where((bill) => bill.id == id).firstOrNull;

  /// Names that were used before, the latest first.
  List<String> get people {
    final seen = <String>{};
    return [
      for (final debt in [
        ...?data?.items,
      ]..sort((a, b) => b.occurredOn.compareTo(a.occurredOn)))
        if (seen.add(debt.person.toLowerCase())) debt.person,
    ];
  }

  /// Stores a new debt, or the changes of the one with [id].
  Future<DebtItem?> save(Map<String, dynamic> fields, {String? id}) async {
    DebtItem? saved;
    await write(() async {
      final decoded = id == null
          ? await apiClient.postJson(_path, body: fields)
          : await apiClient.patchJson('$_path/$id', body: fields);
      saved = DebtItem.fromJson(decoded as Map<String, dynamic>);
    });
    return saved;
  }

  Future<bool> splitBill(Map<String, dynamic> fields) =>
      write(() => apiClient.postJson('$_path/bills', body: fields));

  Future<bool> pay(String debtId, Map<String, dynamic> fields) => write(
    () => apiClient.postJson('$_path/$debtId/payments', body: fields),
  );

  Future<bool> removePayment(String debtId, String paymentId) =>
      write(() => apiClient.delete('$_path/$debtId/payments/$paymentId'));

  /// [withTransactions] says what happens with the transactions of its money.
  Future<bool> remove(String debtId, {required bool withTransactions}) =>
      write(
        () => apiClient.delete(
          '$_path/$debtId',
          queryParameters: {'delete_transactions': '$withTransactions'},
        ),
      );

  Future<bool> removeBill(String billId, {required bool withTransactions}) =>
      write(
        () => apiClient.delete(
          '$_path/bills/$billId',
          queryParameters: {'delete_transactions': '$withTransactions'},
        ),
      );
}
