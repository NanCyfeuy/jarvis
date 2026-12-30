double _amount(Object? value) => value is num ? value.toDouble() : 0;

DateTime _day(Object? value) => DateTime.tryParse('$value') ?? DateTime(2000);

List<T> _list<T>(Object? json, T Function(Map<String, dynamic>) read) => [
  if (json is List)
    for (final item in json.whereType<Map>()) read(item.cast()),
];

/// A part of a debt that was given back.
class DebtPayment {
  DebtPayment.fromJson(Map<String, dynamic> json)
    : id = '${json['id']}',
      amount = _amount(json['amount']),
      paidOn = _day(json['paid_on']),
      hasTransaction = json['transaction_id'] != null;

  final String id;
  final double amount;
  final DateTime paidOn;

  /// Whether the money moved in a wallet.
  final bool hasTransaction;
}

class DebtItem {
  DebtItem.fromJson(Map<String, dynamic> json)
    : id = '${json['id']}',
      person = '${json['person']}',
      isLent = json['direction'] != 'borrowed',
      amount = _amount(json['amount']),
      paid = _amount(json['paid']),
      remaining = _amount(json['remaining']),
      currency = '${json['currency'] ?? 'IDR'}',
      note = '${json['note'] ?? ''}',
      occurredOn = _day(json['occurred_on']),
      promisedOn = json['promised_on'] == null
          ? null
          : _day(json['promised_on']),
      billId = json['bill_id']?.toString(),
      hasTransaction = json['transaction_id'] != null,
      payments = _list(json['payments'], DebtPayment.fromJson);

  final String id;
  final String person;

  /// Whether the user gets the money back. Otherwise the user owes it.
  final bool isLent;
  final double amount;
  final double paid;
  final double remaining;
  final String currency;
  final String note;
  final DateTime occurredOn;

  /// The day on which it is to be given back.
  final DateTime? promisedOn;

  /// The split bill that it is a part of.
  final String? billId;
  final bool hasTransaction;
  final List<DebtPayment> payments;

  bool get isSettled => remaining <= 0;
}

class BillItem {
  BillItem.fromJson(Map<String, dynamic> json)
    : id = '${json['id']}',
      title = '${json['title']}',
      total = _amount(json['total']),
      ownAmount = _amount(json['own_amount']),
      currency = '${json['currency'] ?? 'IDR'}',
      occurredOn = _day(json['occurred_on']),
      hasTransaction = json['transaction_id'] != null;

  final String id;
  final String title;
  final double total;

  /// The part of the user, who paid the bill.
  final double ownAmount;
  final String currency;
  final DateTime occurredOn;
  final bool hasTransaction;
}

/// What is still open in one currency.
class DebtTotal {
  DebtTotal.fromJson(Map<String, dynamic> json)
    : currency = '${json['currency']}',
      lent = _amount(json['lent']),
      borrowed = _amount(json['borrowed']);

  final String currency;
  final double lent;
  final double borrowed;
}

class Debts {
  Debts.fromJson(Map<String, dynamic> json)
    : today = _day(json['today']),
      items = _list(json['items'], DebtItem.fromJson),
      bills = _list(json['bills'], BillItem.fromJson),
      totals = _list(json['totals'], DebtTotal.fromJson);

  /// The day in the time zone of the user.
  final DateTime today;
  final List<DebtItem> items;

  /// The latest first.
  final List<BillItem> bills;
  final List<DebtTotal> totals;

  List<DebtItem> sharesOf(String billId) => [
    for (final debt in items)
      if (debt.billId == billId) debt,
  ];
}
