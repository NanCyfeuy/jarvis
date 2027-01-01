double _amount(Object? value) => value is num ? value.toDouble() : 0;

DateTime? _day(Object? value) =>
    value == null ? null : DateTime.tryParse('$value');

List<T> _list<T>(Object? json, T Function(Map<String, dynamic>) read) => [
  if (json is List)
    for (final item in json.whereType<Map>()) read(item.cast()),
];

/// An expense that comes back, and that the user marks as paid.
class SubscriptionItem {
  SubscriptionItem.fromJson(Map<String, dynamic> json)
    : id = '${json['id']}',
      name = '${json['name']}',
      amount = _amount(json['amount']),
      currency = '${json['currency'] ?? 'IDR'}',
      walletId = '${json['wallet_id']}',
      category = '${json['category'] ?? 'bills'}',
      frequency = '${json['frequency']}',
      interval = (json['interval'] as num?)?.toInt() ?? 1,
      nextDueOn = _day(json['next_due_on']),
      isActive = json['is_active'] != false,
      remindDays = (json['remind_days'] as num?)?.toInt(),
      lastUsedOn = _day(json['last_used_on']),
      createdOn = _day(json['created_on']) ?? DateTime(2000),
      needsLook = json['needs_look'] == true,
      perMonth = _amount(json['per_month']),
      paymentCount = (json['payment_count'] as num?)?.toInt() ?? 0;

  final String id;
  final String name;
  final double amount;
  final String currency;
  final String walletId;
  final String category;

  /// `daily`, `weekly`, `monthly` or `yearly`, every [interval] of them.
  final String frequency;
  final int interval;
  final DateTime? nextDueOn;

  /// False while it is paused.
  final bool isActive;

  /// Days before [nextDueOn] on which the phone rings. Null for never.
  final int? remindDays;

  /// When the user last said that it is still used.
  final DateTime? lastUsedOn;
  final DateTime createdOn;

  /// Whether to ask if it is still needed.
  final bool needsLook;

  /// Its cost, spread evenly over the months of a year.
  final double perMonth;

  /// Transactions in the wallets that paid for it.
  final int paymentCount;
}

/// A recurring expense that can become a subscription.
class SubscriptionCandidate {
  SubscriptionCandidate.fromJson(Map<String, dynamic> json)
    : id = '${json['id']}',
      name = '${json['name']}',
      amount = _amount(json['amount']),
      currency = '${json['currency'] ?? 'IDR'}',
      frequency = '${json['frequency']}',
      interval = (json['interval'] as num?)?.toInt() ?? 1;

  final String id;
  final String name;
  final double amount;
  final String currency;
  final String frequency;
  final int interval;
}

/// What the subscriptions in one currency cost.
class SubscriptionTotal {
  SubscriptionTotal.fromJson(Map<String, dynamic> json)
    : currency = '${json['currency']}',
      perMonth = _amount(json['per_month']),
      perYear = _amount(json['per_year']);

  final String currency;
  final double perMonth;
  final double perYear;
}

class Subscriptions {
  Subscriptions.fromJson(Map<String, dynamic> json)
    : today = _day(json['today']) ?? DateTime.now(),
      items = _list(json['items'], SubscriptionItem.fromJson),
      totals = _list(json['totals'], SubscriptionTotal.fromJson),
      candidates = _list(json['candidates'], SubscriptionCandidate.fromJson);

  /// The day in the time zone of the user.
  final DateTime today;

  /// The next date first, paused ones last.
  final List<SubscriptionItem> items;
  final List<SubscriptionTotal> totals;
  final List<SubscriptionCandidate> candidates;
}
