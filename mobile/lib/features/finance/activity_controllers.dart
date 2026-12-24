import 'package:flutter/foundation.dart';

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
    throw const FormatException('Unexpected response from the server');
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
