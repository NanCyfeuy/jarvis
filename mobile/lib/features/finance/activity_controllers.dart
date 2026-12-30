import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/models/finance_models.dart';
import '../../core/network/api_models.dart';
import 'finance_controller.dart';

const _pageSize = 500;

/// A transaction or a transfer in a list.
class ActivityEntry {
  ActivityEntry.transaction(FinanceTransactionItem item)
    : transaction = item,
      transfer = null,
      time = item.occurredAt.toLocal();

  ActivityEntry.transfer(TransferItem item)
    : transaction = null,
      transfer = item,
      time = item.occurredAt.toLocal();

  final FinanceTransactionItem? transaction;
  final TransferItem? transfer;

  /// Local time of the entry.
  final DateTime time;
}

String monthParam(DateTime month) =>
    '${month.year}-${month.month.toString().padLeft(2, '0')}';

String dateParam(DateTime day) =>
    '${monthParam(day)}-${day.day.toString().padLeft(2, '0')}';

String _describe(Object error) =>
    error is ApiException ? error.message : error.toString();

Map<String, dynamic> _asObject(dynamic decoded) {
  if (decoded is! Map<String, dynamic>) {
    throw FormatException(
      tr(
        'Unexpected response from the server',
        'Jawaban server tidak bisa dibaca',
      ),
    );
  }
  return decoded;
}

/// Reloads after every successful write made through [FinanceController].
abstract class _ActivityController extends ChangeNotifier {
  _ActivityController(this.finance) : _seenRevision = finance.revision {
    finance.addListener(_onFinanceChanged);
  }

  final FinanceController finance;
  int _seenRevision;
  bool _disposed = false;

  Future<void> reload();

  void _onFinanceChanged() {
    if (finance.revision != _seenRevision) {
      _seenRevision = finance.revision;
      reload();
    }
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    finance.removeListener(_onFinanceChanged);
    super.dispose();
  }

  /// Rows of a paged endpoint and the server's total. With [allPages] every
  /// page is requested, otherwise only the first one.
  Future<(List<Map<String, dynamic>>, int)> _fetch(
    String path,
    Map<String, String> query, {
    required bool allPages,
    required bool Function() isCurrent,
  }) async {
    final rows = <String, Map<String, dynamic>>{};
    var offset = 0;
    var total = 0;
    while (true) {
      final decoded = _asObject(
        await finance.read(path, {
          ...query,
          'limit': '$_pageSize',
          'offset': '$offset',
        }),
      );
      final items = decoded['items'];
      final page = items is List ? items.whereType<Map>().toList() : <Map>[];
      for (final item in page) {
        final row = item.map((k, v) => MapEntry(k.toString(), v));
        rows['${row['id']}'] = row;
      }
      total = (decoded['total'] as num?)?.toInt() ?? rows.length;
      offset += _pageSize;
      if (!allPages || page.isEmpty || offset >= total || !isCurrent()) {
        return (rows.values.toList(), total);
      }
    }
  }
}

/// The transaction list: one month, or a search over all months.
class TransactionsController extends _ActivityController {
  TransactionsController(super.finance) {
    final now = DateTime.now();
    _month = DateTime(now.year, now.month);
    reload();
  }

  late DateTime _month;
  String _type = 'all';
  String? _walletId;
  String? _category;
  String _search = '';

  List<ActivityEntry> _entries = const <ActivityEntry>[];
  String? _loadedQuery;
  int _matches = 0;
  int _shownTransactions = 0;
  bool _isLoading = false;
  String? _errorMessage;
  int _generation = 0;

  DateTime get month => _month;

  /// `all`, `expense`, `income`, or `transfer`.
  String get type => _type;
  String? get walletId => _walletId;
  String? get category => _category;
  String get search => _search;
  bool get isSearching => _search.isNotEmpty;
  int get activeFilters =>
      (_walletId == null ? 0 : 1) + (_category == null ? 0 : 1);
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  /// Whether [entries] answers the current month, filters, and search.
  bool get hasEntries => _loadedQuery == _query;
  List<ActivityEntry> get entries =>
      hasEntries ? _entries : const <ActivityEntry>[];

  /// Number of matching transactions when only some of them are listed.
  int? get truncatedTotal =>
      hasEntries && _matches > _shownTransactions ? _matches : null;
  int get shownTransactions => _shownTransactions;

  bool get includesTransfers =>
      (_type == 'all' || _type == 'transfer') &&
      _category == null &&
      !isSearching;

  String get _query =>
      [monthParam(_month), _type, _walletId, _category, _search].join('\n');

  void shiftMonth(int months) {
    _month = DateTime(_month.year, _month.month + months);
    reload();
  }

  void setType(String type) {
    if (type != _type) {
      _type = type;
      reload();
    }
  }

  void setFilters({String? walletId, String? category}) {
    if (walletId != _walletId || category != _category) {
      _walletId = walletId;
      _category = category;
      reload();
    }
  }

  void setSearch(String text) {
    final search = text.trim();
    if (search != _search) {
      _search = search;
      reload();
    }
  }

  @override
  Future<void> reload() async {
    final generation = ++_generation;
    bool isCurrent() => generation == _generation && !_disposed;
    final query = _query;
    _isLoading = true;
    _errorMessage = null;
    _safeNotify();

    try {
      final entries = <ActivityEntry>[];
      var matches = 0;
      var shown = 0;
      final period = <String, String>{
        if (!isSearching) 'month': monthParam(_month),
        'wallet_id': ?_walletId,
      };
      if (_type != 'transfer') {
        final (rows, total) = await _fetch(
          '/transactions',
          {
            ...period,
            if (_type != 'all') 'tx_type': _type,
            'category': ?_category,
            if (isSearching) 'q': _search,
          },
          allPages: !isSearching,
          isCurrent: isCurrent,
        );
        matches = total;
        shown = rows.length;
        entries.addAll(
          rows.map(
            (row) =>
                ActivityEntry.transaction(FinanceTransactionItem.fromJson(row)),
          ),
        );
      }
      if (includesTransfers && isCurrent()) {
        final (rows, _) = await _fetch(
          '/transfers',
          period,
          allPages: true,
          isCurrent: isCurrent,
        );
        entries.addAll(
          rows.map((row) => ActivityEntry.transfer(TransferItem.fromJson(row))),
        );
      }
      if (!isCurrent()) {
        return;
      }
      entries.sort((a, b) => b.time.compareTo(a.time));
      _entries = entries;
      _matches = matches;
      _shownTransactions = shown;
      _loadedQuery = query;
    } catch (e) {
      if (!isCurrent()) {
        return;
      }
      _errorMessage = _describe(e);
    }
    _isLoading = false;
    _safeNotify();
  }
}

/// What was spent up to each day of a month, and in the month before it.
class SpendingPace {
  SpendingPace._({
    required this.month,
    required this.currency,
    required this.days,
    required this.isOver,
    required List<double> daysBefore,
  }) : totals = _sums(days),
       before = _sums(daysBefore);

  factory SpendingPace.of(
    DateTime month,
    CalendarMonth now,
    CalendarMonth before,
  ) {
    List<double> spent(CalendarMonth data, DateTime month) => [
      for (var day = 1; day <= _length(month); day++)
        data.days[dateParam(DateTime(month.year, month.month, day))]?.expense ??
            0,
    ];

    final today = DateTime.now();
    final days = spent(now, month);
    final isOver = month.isBefore(DateTime(today.year, today.month));
    final isCurrent = month.year == today.year && month.month == today.month;
    // A month that still runs ends today, or on a later day with an expense.
    final shown = isOver
        ? days.length
        : max(isCurrent ? today.day : 1, days.lastIndexWhere((d) => d > 0) + 1);
    return SpendingPace._(
      month: month,
      currency: now.currency,
      days: days.sublist(0, shown),
      isOver: isOver,
      daysBefore: before.currency == now.currency
          ? spent(before, DateTime(month.year, month.month - 1))
          : const [],
    );
  }

  static int _length(DateTime month) =>
      DateTime(month.year, month.month + 1, 0).day;

  static List<double> _sums(List<double> days) {
    var sum = 0.0;
    return [for (final day in days) sum += day];
  }

  final DateTime month;
  final String currency;

  /// Spent on each day that is shown, and up to it.
  final List<double> days;
  final List<double> totals;

  /// Spent up to each day of the month before.
  final List<double> before;

  /// Whether the month has ended.
  final bool isOver;

  /// Days of the month.
  int get length => _length(month);
  DateTime get monthBefore => DateTime(month.year, month.month - 1);
  bool get isEmpty => totals.last == 0;
}

/// Totals and budgets of one month, and its newest transactions.
class SummaryController extends _ActivityController {
  SummaryController(super.finance) {
    final now = DateTime.now();
    _month = DateTime(now.year, now.month);
    reload();
  }

  static const _newestCount = 5;

  late DateTime _month;
  DateTime? _loadedMonth;
  FinanceSummaryItem? _data;
  List<ActivityEntry> _newest = const <ActivityEntry>[];
  SpendingPace? _pace;
  bool _isPaceLoading = false;
  bool _isLoading = false;
  String? _errorMessage;
  int _generation = 0;

  DateTime get month => _month;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  /// Null while the figures of [month] are not loaded.
  FinanceSummaryItem? get data => _loadedMonth == _month ? _data : null;
  List<ActivityEntry> get newest => _newest;

  /// Null while it is not loaded, or when it cannot be.
  SpendingPace? get pace => _pace?.month == _month ? _pace : null;
  bool get isPaceLoading => _isPaceLoading;

  void shiftMonth(int months) {
    _month = DateTime(_month.year, _month.month + months);
    reload();
  }

  @override
  Future<void> reload() async {
    final generation = ++_generation;
    await Future.wait([_loadSummary(generation), _loadPace(generation)]);
  }

  /// Separate from the figures, which are shown without it too.
  Future<void> _loadPace(int generation) async {
    final month = _month;
    _isPaceLoading = true;
    Future<CalendarMonth> read(DateTime month) async => CalendarMonth.fromJson(
      _asObject(await finance.read('/calendar', {'month': monthParam(month)})),
    );
    SpendingPace? pace;
    try {
      final (now, before) = await (
        read(month),
        read(DateTime(month.year, month.month - 1)),
      ).wait;
      pace = SpendingPace.of(month, now, before);
    } catch (_) {
      // What was shown before stays.
    }
    if (generation != _generation) {
      return;
    }
    _pace = pace ?? _pace;
    _isPaceLoading = false;
    _safeNotify();
  }

  Future<void> _loadSummary(int generation) async {
    final month = _month;
    _isLoading = true;
    _errorMessage = null;
    _safeNotify();
    try {
      final (summary, page) = await (
        finance.read('/summary', {'month': monthParam(month)}),
        finance.read('/transactions', {
          'month': monthParam(month),
          'limit': '$_newestCount',
        }),
      ).wait;
      if (generation != _generation) {
        return;
      }
      _data = FinanceSummaryItem.fromJson(_asObject(summary));
      final items = _asObject(page)['items'];
      _newest = [
        if (items is List)
          for (final item in items.whereType<Map>().take(_newestCount))
            ActivityEntry.transaction(
              FinanceTransactionItem.fromJson(
                item.map((k, v) => MapEntry(k.toString(), v)),
              ),
            ),
      ];
      _loadedMonth = month;
    } catch (e) {
      if (generation != _generation) {
        return;
      }
      _errorMessage = _describe(
        e is ParallelWaitError ? (e.errors.$1 ?? e.errors.$2).error : e,
      );
    }
    _isLoading = false;
    _safeNotify();
  }
}

/// Daily totals of one month and the transactions of the selected day.
class CalendarController extends _ActivityController {
  CalendarController(super.finance) {
    final now = DateTime.now();
    _month = DateTime(now.year, now.month);
    _loadMonth();
  }

  late DateTime _month;
  DateTime? _selectedDay;

  CalendarMonth? _data;
  bool _isLoadingMonth = false;
  String? _monthError;
  int _monthGeneration = 0;

  List<ActivityEntry> _dayEntries = const <ActivityEntry>[];
  DateTime? _loadedDay;
  bool _isLoadingDay = false;
  String? _dayError;
  int _dayGeneration = 0;

  DateTime get month => _month;
  DateTime? get selectedDay => _selectedDay;

  /// Totals of [month], or `null` while they have not been loaded.
  CalendarMonth? get data => _data?.month == monthParam(_month) ? _data : null;
  bool get isLoadingMonth => _isLoadingMonth;
  String? get monthError => _monthError;

  bool get hasDayEntries => _loadedDay != null && _loadedDay == _selectedDay;
  List<ActivityEntry> get dayEntries =>
      hasDayEntries ? _dayEntries : const <ActivityEntry>[];
  bool get isLoadingDay => _isLoadingDay;
  String? get dayError => _dayError;

  void shiftMonth(int months) {
    _month = DateTime(_month.year, _month.month + months);
    _selectedDay = null;
    _dayGeneration++;
    _isLoadingDay = false;
    _dayError = null;
    _loadMonth();
  }

  void selectDay(DateTime day) {
    _selectedDay = day;
    _loadDay();
  }

  @override
  Future<void> reload() async {
    await Future.wait([_loadMonth(), _loadDay()]);
  }

  Future<void> _loadMonth() async {
    final generation = ++_monthGeneration;
    _isLoadingMonth = true;
    _monthError = null;
    _safeNotify();

    try {
      final decoded = await finance.read('/calendar', {
        'month': monthParam(_month),
      });
      if (generation != _monthGeneration) {
        return;
      }
      _data = CalendarMonth.fromJson(_asObject(decoded));
    } catch (e) {
      if (generation != _monthGeneration) {
        return;
      }
      _monthError = _describe(e);
    }
    _isLoadingMonth = false;
    _safeNotify();
  }

  Future<void> _loadDay() async {
    final day = _selectedDay;
    if (day == null) {
      return;
    }
    final generation = ++_dayGeneration;
    bool isCurrent() => generation == _dayGeneration && !_disposed;
    _isLoadingDay = true;
    _dayError = null;
    _safeNotify();

    try {
      final end = DateTime(day.year, day.month, day.day, 23, 59, 59, 999, 999);
      final (rows, _) = await _fetch(
        '/transactions',
        {
          'start_date': day.toUtc().toIso8601String(),
          'end_date': end.toUtc().toIso8601String(),
        },
        allPages: true,
        isCurrent: isCurrent,
      );
      if (!isCurrent()) {
        return;
      }
      _dayEntries = [
        for (final row in rows)
          ActivityEntry.transaction(FinanceTransactionItem.fromJson(row)),
      ]..sort((a, b) => b.time.compareTo(a.time));
      _loadedDay = day;
    } catch (e) {
      if (!isCurrent()) {
        return;
      }
      _dayError = _describe(e);
    }
    _isLoadingDay = false;
    _safeNotify();
  }
}

enum StatsPeriod { month, year, custom }

/// Statistics of one period, wallet, and currency.
class StatisticsController extends _ActivityController {
  StatisticsController(super.finance) {
    final now = DateTime.now();
    _month = DateTime(now.year, now.month);
    _year = now.year;
    finance.addListener(_dropRemovedChoices);
    reload();
  }

  StatsPeriod _period = StatsPeriod.month;
  late DateTime _month;
  late int _year;
  DateTime? _customStart;
  DateTime? _customEnd;
  String? _walletId;
  String? _currency;

  FinanceStats? _data;
  String? _loadedQuery;
  bool _isLoading = false;
  String? _errorMessage;
  int _generation = 0;

  StatsPeriod get period => _period;
  DateTime get month => _month;
  int get year => _year;
  String? get walletId => _walletId;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  /// First day of the period.
  DateTime get start => switch (_period) {
    StatsPeriod.month => _month,
    StatsPeriod.year => DateTime(_year),
    StatsPeriod.custom => _customStart!,
  };

  /// Last day of the period.
  DateTime get end => switch (_period) {
    StatsPeriod.month => DateTime(_month.year, _month.month + 1, 0),
    StatsPeriod.year => DateTime(_year, 12, 31),
    StatsPeriod.custom => _customEnd!,
  };

  /// Figures of the current query, or `null` while they are not loaded.
  FinanceStats? get data => _loadedQuery == _query.toString() ? _data : null;

  String? get currency => data?.currency ?? _currency;

  Map<String, String> get _query => {
    if (_period == StatsPeriod.month)
      'month': monthParam(_month)
    else ...{
      'start_date': dateParam(start),
      'end_date': dateParam(end),
    },
    'wallet_id': ?_walletId,
    'currency': ?_currency,
  };

  void showMonth() => _setPeriod(StatsPeriod.month);

  void showYear() => _setPeriod(StatsPeriod.year);

  void _setPeriod(StatsPeriod period) {
    if (period != _period) {
      _period = period;
      reload();
    }
  }

  void showRange(DateTime start, DateTime end) {
    _period = StatsPeriod.custom;
    _customStart = start;
    _customEnd = end;
    reload();
  }

  /// Moves a month or a year; a custom range does not move.
  void shift(int steps) {
    switch (_period) {
      case StatsPeriod.month:
        _month = DateTime(_month.year, _month.month + steps);
      case StatsPeriod.year:
        _year += steps;
      case StatsPeriod.custom:
        return;
    }
    reload();
  }

  void setWallet(String? id) {
    if (id != _walletId) {
      _walletId = id;
      // A wallet has its own currency.
      _currency = null;
      reload();
    }
  }

  void setCurrency(String currency) {
    if (_walletId == null && currency != this.currency) {
      _currency = currency;
      reload();
    }
  }

  /// Forgets a wallet or currency that no wallet has any more.
  void _dropRemovedChoices() {
    if (!finance.hasLoaded || finance.isLoading) {
      return;
    }
    final wallets = finance.wallets;
    final walletGone =
        _walletId != null && !wallets.any((w) => w.id == _walletId);
    final currencyGone =
        _currency != null && !wallets.any((w) => w.currency == _currency);
    if (walletGone || currencyGone) {
      if (walletGone) {
        _walletId = null;
      }
      if (currencyGone) {
        _currency = null;
      }
      reload();
    }
  }

  @override
  void dispose() {
    finance.removeListener(_dropRemovedChoices);
    super.dispose();
  }

  @override
  Future<void> reload() async {
    final generation = ++_generation;
    final query = _query;
    _isLoading = true;
    _errorMessage = null;
    _safeNotify();

    try {
      final data = FinanceStats.fromJson(
        _asObject(await finance.read('/stats', query)),
      );
      if (generation != _generation) {
        return;
      }
      _data = data;
      _loadedQuery = query.toString();
    } catch (e) {
      if (generation != _generation) {
        return;
      }
      _errorMessage = _describe(e);
    }
    _isLoading = false;
    _safeNotify();
  }
}

/// All transactions of one category in a period.
class CategoryEntriesController extends _ActivityController {
  CategoryEntriesController(
    super.finance, {
    required this.category,
    required this.txType,
    required this.start,
    required this.end,
    required this.currency,
    required this.walletId,
  }) {
    reload();
  }

  final String category;
  final String txType;

  /// First and last day of the period.
  final DateTime start;
  final DateTime end;
  final String currency;
  final String? walletId;

  List<ActivityEntry>? _entries;
  bool _isLoading = false;
  String? _errorMessage;
  int _generation = 0;

  /// `null` until the first reply.
  List<ActivityEntry>? get entries => _entries;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  @override
  Future<void> reload() async {
    final generation = ++_generation;
    bool isCurrent() => generation == _generation && !_disposed;
    _isLoading = true;
    _errorMessage = null;
    _safeNotify();

    try {
      final last = DateTime(end.year, end.month, end.day, 23, 59, 59, 999, 999);
      final (rows, _) = await _fetch(
        '/transactions',
        {
          'category': category,
          'tx_type': txType,
          'wallet_id': ?walletId,
          'start_date': start.toUtc().toIso8601String(),
          'end_date': last.toUtc().toIso8601String(),
        },
        allPages: true,
        isCurrent: isCurrent,
      );
      if (!isCurrent()) {
        return;
      }
      _entries = [
        for (final row in rows)
          // The endpoint has no currency filter.
          if (row['currency'] == currency)
            ActivityEntry.transaction(FinanceTransactionItem.fromJson(row)),
      ]..sort((a, b) => b.time.compareTo(a.time));
    } catch (e) {
      if (!isCurrent()) {
        return;
      }
      _errorMessage = _describe(e);
    }
    _isLoading = false;
    _safeNotify();
  }
}
