import 'package:flutter/foundation.dart';

import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';
import 'calendar_labels.dart';

/// The most events one request asks for, which is the server's limit.
const calendarEventLimit = 250;

/// Whether the calendar shows a month or the seven days from today.
enum CalendarSpan { month, week }

/// The events of one week or month and the overlaps between them. The two requests are
/// answered and repeated on their own.
class CalendarWeekController extends ChangeNotifier {
  CalendarWeekController({
    required JarvisApiClient apiClient,
    DateTime Function()? now,
    CalendarSpan span = CalendarSpan.week,
    DateTime? day,
    this.phoneEvents,
  }) : _span = span,
       _apiClient = apiClient,
       _now = now ?? DateTime.now {
    _today = _readToday();
    _selectedDay = day ?? _today;
    if (_span == CalendarSpan.month) {
      _shift =
          (_selectedDay.year - _today.year) * DateTime.monthsPerYear +
          _selectedDay.month -
          _today.month;
    }
    _weekStart = _firstDay();
  }

  final JarvisApiClient _apiClient;
  final DateTime Function() _now;

  /// The other events of the calendar of this phone, when it is the connected
  /// one. They replace what the server was told last.
  final Future<List<CalendarEventItem>?> Function(
    DateTime from,
    DateTime to,
    Set<String> own,
  )?
  phoneEvents;

  late DateTime _today;
  late DateTime _weekStart;
  late DateTime _selectedDay;
  CalendarSpan _span;
  late CalendarSpan _loadedSpan = _span;
  // Weeks or months between today and what is shown.
  int _shift = 0;
  // Only the answer to the newest request of each kind is applied.
  int _eventsTicket = 0;
  int _conflictsTicket = 0;
  bool _disposed = false;

  CalendarEventsSnapshot? _events;
  List<CalendarConflictItem> _conflicts = const <CalendarConflictItem>[];
  String? _eventsError;
  String? _conflictsError;
  bool _isLoadingEvents = false;
  bool _isLoadingConflicts = false;

  DateTime get today => _today;
  CalendarSpan get span => _span;

  /// The first of the shown days.
  DateTime get weekStart => _weekStart;
  bool get isCurrentWeek => _shift == 0;

  /// The day of the month whose schedule is shown.
  DateTime get selectedDay => _selectedDay;
  CalendarEventsSnapshot? get events => _events;
  List<CalendarConflictItem> get conflicts => _conflicts;
  String? get eventsError => _eventsError;
  String? get conflictsError => _conflictsError;
  bool get isLoadingEvents => _isLoadingEvents;
  bool get isLoadingConflicts => _isLoadingConflicts;

  DateTime _readToday() {
    final now = _now().toLocal();
    return DateTime(now.year, now.month, now.day);
  }

  DateTime _firstDay() => _span == CalendarSpan.month
      ? DateTime(_today.year, _today.month + _shift)
      : DateTime(_today.year, _today.month, _today.day + 7 * _shift);

  /// The day after the last shown one.
  DateTime get _end => _span == CalendarSpan.month
      ? DateTime(_weekStart.year, _weekStart.month + 1)
      : DateTime(
          _weekStart.year,
          _weekStart.month,
          _weekStart.day + weekDays(_weekStart).length,
        );

  void selectDay(DateTime day) {
    _selectedDay = day;
    _notify();
  }

  Future<void> show(CalendarSpan span) {
    if (span == _span) {
      return Future<void>.value();
    }
    _span = span;
    _shift = 0;
    _selectedDay = _today;
    return load();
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

  Future<void> previousWeek() {
    _shift--;
    return load();
  }

  Future<void> nextWeek() {
    _shift++;
    return load();
  }

  Future<void> currentWeek() {
    _shift = 0;
    return load();
  }

  /// Asks for the events and the overlaps of the shown days.
  Future<void> load() async {
    final before = _today;
    _today = _readToday();
    final start = _firstDay();
    if (_selectedDay == before) {
      _selectedDay = _today;
    }
    if (start != _weekStart || _loadedSpan != _span) {
      _weekStart = start;
      _loadedSpan = _span;
      // A month opens on today, any other month on its first day.
      if (_selectedDay.isBefore(start) || !_selectedDay.isBefore(_end)) {
        _selectedDay = _shift == 0 ? _today : start;
      }
      _events = null;
      _conflicts = const <CalendarConflictItem>[];
      _eventsError = null;
      _conflictsError = null;
    }
    await Future.wait<void>([_loadEvents(), _loadConflicts(), _loadOwn()]);
  }

  /// Shows the activities of JARVIS while the connected calendar is asked.
  Future<void> _loadOwn() async {
    final ticket = _eventsTicket;
    try {
      final decoded = await _apiClient.getJson(
        '/api/v1/calendar/events',
        queryParameters: <String, String>{
          ..._range(),
          'max_results': '$calendarEventLimit',
          'only_own': 'true',
        },
      );
      if (ticket != _eventsTicket ||
          !_isLoadingEvents ||
          decoded is! Map<String, dynamic>) {
        return;
      }
      final own = [
        for (final item in CalendarEventsSnapshot.fromJson(decoded).items)
          if (item.own != null) item,
      ];
      final before = _events;
      if (before == null && own.isEmpty) {
        return;
      }
      _events = (before ?? _unanswered).withOwn(own);
      _notify();
    } catch (_) {
      // The full answer tells what is wrong.
    }
  }

  static const _unanswered = CalendarEventsSnapshot(
    connected: true,
    authType: null,
    items: [],
    total: 0,
    warning: null,
  );

  /// Repeats the request for the events. When the overlap check failed for the
  /// same reason, only one message is shown, so both are repeated.
  Future<void> retryEvents() =>
      _readToday() != _today || _eventsError == _conflictsError
      ? load()
      : _loadEvents();

  Future<void> retryConflicts() =>
      _readToday() != _today ? load() : _loadConflicts();

  Map<String, String> _range() => <String, String>{
    'time_min': _weekStart.toUtc().toIso8601String(),
    'time_max': _end.toUtc().toIso8601String(),
  };

  String _messageOf(Object error) =>
      error is ApiException ? error.message : error.toString();

  Future<void> _loadEvents() async {
    final ticket = ++_eventsTicket;
    _isLoadingEvents = true;
    _notify();
    try {
      final decoded = await _apiClient.getJson(
        '/api/v1/calendar/events',
        queryParameters: <String, String>{
          ..._range(),
          'max_results': '$calendarEventLimit',
        },
      );
      if (ticket != _eventsTicket) {
        return;
      }
      if (decoded is! Map<String, dynamic> ||
          !decoded.containsKey('connected')) {
        throw FormatException(
          tr(
            'Unexpected calendar response.',
            'Jawaban kalender tidak bisa dibaca.',
          ),
        );
      }
      var answer = CalendarEventsSnapshot.fromJson(decoded);
      if (answer.authType == 'device' && phoneEvents != null) {
        final own = [
          for (final item in answer.items)
            if (item.own != null) item,
        ];
        final others = await phoneEvents!(_weekStart, _end, {
          for (final item in own) item.own!.id,
        });
        if (ticket != _eventsTicket) {
          return;
        }
        if (others != null) {
          final all = [...own, ...others]
            ..sort((a, b) => a.start.compareTo(b.start));
          answer = CalendarEventsSnapshot(
            connected: answer.connected,
            authType: answer.authType,
            items: all,
            total: all.length,
            warning: answer.warning,
            warningCode: answer.warningCode,
          );
        }
      }
      _events = answer;
      _eventsError = null;
    } catch (e) {
      debugPrint(
        tr(
          'Calendar events could not be loaded: $e',
          'Acara tidak bisa dimuat: $e',
        ),
      );
      if (ticket != _eventsTicket) {
        return;
      }
      _eventsError = _messageOf(e);
    }
    _isLoadingEvents = false;
    _notify();
  }

  Future<void> _loadConflicts() async {
    final ticket = ++_conflictsTicket;
    _isLoadingConflicts = true;
    _notify();
    try {
      final decoded = await _apiClient.getJson(
        '/api/v1/calendar/conflicts',
        queryParameters: _range(),
      );
      if (ticket != _conflictsTicket) {
        return;
      }
      final items = decoded is Map<String, dynamic>
          ? decoded['conflicts']
          : null;
      if (items is! List) {
        throw FormatException(
          tr(
            'Unexpected overlap response.',
            'Data acara bentrok tidak bisa dibaca.',
          ),
        );
      }
      _conflicts = items
          .whereType<Map>()
          .map(
            (item) => CalendarConflictItem.fromJson(
              item.map((k, v) => MapEntry(k.toString(), v)),
            ),
          )
          .toList();
      _conflictsError = null;
    } catch (e) {
      debugPrint(
        tr(
          'Calendar overlaps could not be checked: $e',
          'Acara bentrok tidak bisa diperiksa: $e',
        ),
      );
      if (ticket != _conflictsTicket) {
        return;
      }
      // Earlier overlaps may no longer match the events.
      _conflicts = const <CalendarConflictItem>[];
      _conflictsError = _messageOf(e);
    }
    _isLoadingConflicts = false;
    _notify();
  }
}
