import 'package:flutter/foundation.dart';

import '../../core/l10n.dart';
import '../../core/models/subscription_models.dart';
import '../../core/network/server_page.dart';

class SubscriptionsController extends ServerPage<Subscriptions> {
  SubscriptionsController({
    required super.apiClient,
    super.clock,
    this.onMoneyMoved,
    this.onRemindersChanged,
  });

  static const _path = '/api/v1/subscriptions';

  /// After a change that may have written a transaction.
  final VoidCallback? onMoneyMoved;

  /// After a change that may have moved a reminder.
  final VoidCallback? onRemindersChanged;

  @override
  Future<Subscriptions> fetch() async => Subscriptions.fromJson(
    await apiClient.getJson(_path) as Map<String, dynamic>,
  );

  @override
  DateTime dayOfUser(Subscriptions data) => data.today;

  @override
  void onChanged() {
    onMoneyMoved?.call();
    onRemindersChanged?.call();
  }

  SubscriptionItem? byId(String id) =>
      data?.items.where((item) => item.id == id).firstOrNull;

  /// Stores a new subscription, or the changes of the one with [id].
  Future<bool> save(Map<String, dynamic> fields, {String? id}) => write(
    () => id == null
        ? apiClient.postJson(_path, body: fields)
        : apiClient.patchJson('$_path/$id', body: fields),
  );

  /// Lets the user mark a recurring expense as paid from now on.
  Future<bool> adopt(String recurringId) => write(
    () => apiClient.postJson(
      '$_path/adopt',
      body: {'recurring_id': recurringId, 'remind_days': 1},
    ),
  );

  /// Records the payment of the date [dueOn], or only skips it.
  Future<bool> settle(String id, DateTime dueOn, {required bool isPaid}) =>
      write(
        () => apiClient.postJson(
          '$_path/$id/${isPaid ? 'paid' : 'skipped'}',
          body: {'due_on': dateOnly(dueOn)},
        ),
      );

  /// Takes back what [settle] did last.
  Future<bool> reopen(String id, DateTime dueOn) =>
      write(() => apiClient.delete('$_path/$id/periods/${dateOnly(dueOn)}'));

  Future<bool> markUsed(String id) =>
      write(() => apiClient.postJson('$_path/$id/used'));

  /// [withTransactions] says what happens to the payments in the wallets.
  Future<bool> remove(String id, {bool? withTransactions}) => write(
    () => apiClient.delete(
      '$_path/$id',
      queryParameters: withTransactions == null
          ? null
          : {'delete_transactions': '$withTransactions'},
    ),
  );
}
