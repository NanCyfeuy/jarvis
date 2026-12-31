import '../l10n.dart';

double _asDouble(dynamic value) {
  if (value is num) {
    return value.toDouble();
  }
  return double.tryParse(value?.toString() ?? '') ?? 0;
}

int _asInt(dynamic value) {
  if (value is num) {
    return value.toInt();
  }
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

DateTime _asDateTime(dynamic value) {
  return DateTime.tryParse(value?.toString() ?? '') ??
      DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
}

class WalletItem {
  const WalletItem({
    required this.id,
    required this.name,
    required this.walletType,
    required this.icon,
    required this.color,
    required this.currency,
    required this.initialBalance,
    required this.balance,
    this.targetAmount,
    this.targetDate,
    required this.sortOrder,
    required this.isDefault,
    required this.isArchived,
  });

  factory WalletItem.fromJson(Map<String, dynamic> json) {
    return WalletItem(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      walletType: (json['wallet_type'] ?? 'other').toString(),
      icon: (json['icon'] ?? 'wallet').toString(),
      color: (json['color'] ?? '').toString(),
      currency: (json['currency'] ?? 'IDR').toString(),
      initialBalance: _asDouble(json['initial_balance']),
      balance: _asDouble(json['balance']),
      targetAmount: json['target_amount'] == null
          ? null
          : _asDouble(json['target_amount']),
      targetDate: DateTime.tryParse('${json['target_date']}'),
      sortOrder: _asInt(json['sort_order']),
      isDefault: json['is_default'] == true,
      isArchived: json['is_archived'] == true,
    );
  }

  final String id;
  final String name;
  final String walletType;
  final String icon;
  final String color;
  final String currency;
  final double initialBalance;
  final double balance;

  /// The balance that the wallet should reach, and the day for it.
  final double? targetAmount;
  final DateTime? targetDate;
  final int sortOrder;
  final bool isDefault;
  final bool isArchived;
}

class WalletTotal {
  const WalletTotal({required this.currency, required this.balance});

  factory WalletTotal.fromJson(Map<String, dynamic> json) {
    return WalletTotal(
      currency: (json['currency'] ?? 'IDR').toString(),
      balance: _asDouble(json['balance']),
    );
  }

  final String currency;
  final double balance;
}

/// Built-in categories have a name of the server, which is in English.
String _categoryName(String key, String name) {
  final (en, id) = switch (key) {
    'food' => ('Food', 'Makan'),
    'transport' => ('Transport', 'Transportasi'),
    'bills' => ('Bills', 'Tagihan'),
    'shopping' => ('Shopping', 'Belanja'),
    'health' => ('Health', 'Kesehatan'),
    'entertainment' => ('Entertainment', 'Hiburan'),
    'salary' => ('Salary', 'Gaji'),
    'other' => ('Other', 'Lainnya'),
    _ => (name, name),
  };
  return name == en ? tr(en, id) : name;
}

/// The name of a category of which only the key is known.
String categoryKeyName(String key) => key.isEmpty
    ? key
    : _categoryName(key, '${key[0].toUpperCase()}${key.substring(1)}');

class FinanceCategoryItem {
  const FinanceCategoryItem({
    this.id,
    required this.key,
    required String name,
    required this.kind,
    required this.icon,
    required this.color,
    required this.isBuiltin,
  }) : _name = name;

  factory FinanceCategoryItem.fromJson(Map<String, dynamic> json) {
    final key = (json['key'] ?? 'other').toString();
    final rawId = json['id']?.toString();
    return FinanceCategoryItem(
      id: rawId == null || rawId.isEmpty ? null : rawId,
      key: key,
      name: (json['name'] ?? key).toString(),
      kind: (json['kind'] ?? 'expense').toString(),
      icon: (json['icon'] ?? 'category').toString(),
      color: (json['color'] ?? '').toString(),
      isBuiltin: json['is_builtin'] == true,
    );
  }

  final String? id;
  final String key;
  final String _name;
  final String kind;
  final String icon;
  final String color;
  final bool isBuiltin;

  String get name => _categoryName(key, _name);

  bool appliesTo(String txType) => kind == txType || kind == 'both';
}

class TransferItem {
  const TransferItem({
    required this.id,
    required this.fromWalletId,
    required this.toWalletId,
    required this.amount,
    required this.currency,
    required this.occurredAt,
    required this.notes,
  });

  factory TransferItem.fromJson(Map<String, dynamic> json) {
    return TransferItem(
      id: (json['id'] ?? '').toString(),
      fromWalletId: (json['from_wallet_id'] ?? '').toString(),
      toWalletId: (json['to_wallet_id'] ?? '').toString(),
      amount: _asDouble(json['amount']),
      currency: (json['currency'] ?? 'IDR').toString(),
      occurredAt: _asDateTime(json['occurred_at']),
      notes: json['notes']?.toString(),
    );
  }

  final String id;
  final String fromWalletId;
  final String toWalletId;
  final double amount;
  final String currency;
  final DateTime occurredAt;
  final String? notes;
}

class CalendarDayTotals {
  const CalendarDayTotals({required this.income, required this.expense});

  final double income;
  final double expense;
}

class CalendarMonth {
  const CalendarMonth({
    required this.month,
    required this.currency,
    required this.totalIncome,
    required this.totalExpense,
    required this.net,
    required this.days,
  });

  factory CalendarMonth.fromJson(Map<String, dynamic> json) {
    final days = json['days'];
    return CalendarMonth(
      month: (json['month'] ?? '').toString(),
      currency: (json['currency'] ?? 'IDR').toString(),
      totalIncome: _asDouble(json['total_income']),
      totalExpense: _asDouble(json['total_expense']),
      net: _asDouble(json['net']),
      days: {
        if (days is List)
          for (final day in days.whereType<Map>())
            '${day['date']}': CalendarDayTotals(
              income: _asDouble(day['income']),
              expense: _asDouble(day['expense']),
            ),
      },
    );
  }

  /// `YYYY-MM`.
  final String month;
  final String currency;
  final double totalIncome;
  final double totalExpense;
  final double net;

  /// Days with transactions, by `YYYY-MM-DD`.
  final Map<String, CalendarDayTotals> days;
}

List<T> _asList<T>(dynamic raw, T Function(Map json) fromJson) => [
  if (raw is List)
    for (final item in raw.whereType<Map>()) fromJson(item),
];

class StatsCategory {
  const StatsCategory({
    required this.key,
    required String name,
    required this.icon,
    required this.color,
    required this.total,
    required this.count,
    required this.sharePercent,
  }) : _name = name;

  factory StatsCategory.fromJson(Map json) {
    final key = (json['category'] ?? 'other').toString();
    return StatsCategory(
      key: key,
      name: (json['name'] ?? key).toString(),
      icon: (json['icon'] ?? 'category').toString(),
      color: (json['color'] ?? '').toString(),
      total: _asDouble(json['total']),
      count: _asInt(json['count']),
      sharePercent: _asDouble(json['share_percent']),
    );
  }

  final String key;
  final String _name;
  String get name => _categoryName(key, _name);
  final String icon;
  final String color;
  final double total;
  final int count;
  final double sharePercent;
}

class StatsBucket {
  const StatsBucket({
    required this.bucket,
    required this.income,
    required this.expense,
  });

  factory StatsBucket.fromJson(Map json) => StatsBucket(
    bucket: (json['bucket'] ?? '').toString(),
    income: _asDouble(json['income']),
    expense: _asDouble(json['expense']),
  );

  /// `YYYY-MM-DD` for a day, `YYYY-MM` for a month.
  final String bucket;
  final double income;
  final double expense;
}

class StatsWallet {
  const StatsWallet({
    required this.walletId,
    required this.name,
    required this.icon,
    required this.color,
    required this.income,
    required this.expense,
  });

  factory StatsWallet.fromJson(Map json) => StatsWallet(
    walletId: (json['wallet_id'] ?? '').toString(),
    name: (json['name'] ?? '').toString(),
    icon: (json['icon'] ?? 'wallet').toString(),
    color: (json['color'] ?? '').toString(),
    income: _asDouble(json['income']),
    expense: _asDouble(json['expense']),
  );

  final String walletId;
  final String name;
  final String icon;
  final String color;
  final double income;
  final double expense;
}

/// Reply of `GET /stats`.
class FinanceStats {
  const FinanceStats({
    required this.currency,
    required this.totalIncome,
    required this.totalExpense,
    required this.net,
    required this.transactionCount,
    required this.averageDailyExpense,
    required this.previousExpense,
    required this.expenseByCategory,
    required this.incomeByCategory,
    required this.trend,
    required this.byWallet,
  });

  factory FinanceStats.fromJson(Map<String, dynamic> json) {
    final previous = json['previous'];
    return FinanceStats(
      currency: (json['currency'] ?? 'IDR').toString(),
      totalIncome: _asDouble(json['total_income']),
      totalExpense: _asDouble(json['total_expense']),
      net: _asDouble(json['net']),
      transactionCount: _asInt(json['transaction_count']),
      averageDailyExpense: _asDouble(json['average_daily_expense']),
      previousExpense: _asDouble(
        previous is Map ? previous['total_expense'] : null,
      ),
      expenseByCategory: _asList(
        json['expense_by_category'],
        StatsCategory.fromJson,
      ),
      incomeByCategory: _asList(
        json['income_by_category'],
        StatsCategory.fromJson,
      ),
      trend: _asList(json['trend'], StatsBucket.fromJson),
      byWallet: _asList(json['by_wallet'], StatsWallet.fromJson),
    );
  }

  final String currency;
  final double totalIncome;
  final double totalExpense;
  final double net;
  final int transactionCount;
  final double averageDailyExpense;
  final double previousExpense;
  final List<StatsCategory> expenseByCategory;
  final List<StatsCategory> incomeByCategory;
  final List<StatsBucket> trend;
  final List<StatsWallet> byWallet;
}

class RecurringRuleItem {
  const RecurringRuleItem({
    required this.id,
    required this.txType,
    required this.amount,
    required this.currency,
    required this.walletId,
    required this.category,
    required this.description,
    required this.notes,
    required this.frequency,
    required this.interval,
    required this.startDate,
    required this.endDate,
    required this.nextDueDate,
    required this.lastRunDate,
    required this.isActive,
  });

  factory RecurringRuleItem.fromJson(Map<String, dynamic> json) {
    String? nullableDate(dynamic value) {
      final raw = value?.toString().trim();
      return raw == null || raw.isEmpty ? null : raw;
    }

    return RecurringRuleItem(
      id: (json['id'] ?? '').toString(),
      txType: (json['tx_type'] ?? 'expense').toString(),
      amount: _asDouble(json['amount']),
      currency: (json['currency'] ?? 'IDR').toString(),
      walletId: (json['wallet_id'] ?? '').toString(),
      category: (json['category'] ?? 'other').toString(),
      description: (json['description'] ?? '').toString(),
      notes: json['notes']?.toString(),
      frequency: (json['frequency'] ?? 'monthly').toString(),
      interval: _asInt(json['interval']) > 0 ? _asInt(json['interval']) : 1,
      startDate: (json['start_date'] ?? '').toString(),
      endDate: nullableDate(json['end_date']),
      nextDueDate: nullableDate(json['next_due_date']),
      lastRunDate: nullableDate(json['last_run_date']),
      isActive: json['is_active'] == true,
    );
  }

  final String id;
  final String txType;
  final double amount;
  final String currency;
  final String walletId;
  final String category;
  final String description;
  final String? notes;
  final String frequency;
  final int interval;
  final String startDate;
  final String? endDate;
  final String? nextDueDate;
  final String? lastRunDate;
  final bool isActive;

  bool get isEnded => !isActive && nextDueDate == null;
  bool get isPaused => !isActive && nextDueDate != null;
}
