import 'package:flutter/foundation.dart';

import '../../core/l10n.dart';
import '../../core/models/domain_models.dart';
import '../../core/network/api_models.dart';
import '../../core/network/jarvis_api_client.dart';
import 'calendar_labels.dart';

/// The most events one request asks for, which is the server's limit.
const calendarEventLimit = 250;

/// The events of one week and the overlaps between them. The two requests are
/// answered and repeated on their own.
class CalendarWeekController extends ChangeNotifier {
  CalendarWeekController({
    required JarvisApiClient apiClient,
    DateTime Function()? now,
  }) : _apiClient = apiClient,
       _now = now ?? DateTime.now {
    _today = _readToday();
    _weekStart = _today;
  }

  final JarvisApiClient _apiClient;
  final DateTime Function() _now;

  late DateTime _today;
  late DateTime _weekStart;
  // Days between today and the first day of the shown week.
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
  DateTime get weekStart => _weekStart;
  bool get isCurrentWeek => _shift == 0;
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
    _shift -= 7;
    return load();
  }

  Future<void> nextWeek() {
    _shift += 7;
    return load();
  }

  Future<void> currentWeek() {
    _shift = 0;
    return load();
  }

  /// Asks for the events and the overlaps of the week.
  Future<void> load() async {
    _today = _readToday();
    final start = DateTime(_today.year, _today.month, _today.day + _shift);
    if (start != _weekStart) {
      _weekStart = start;
      _events = null;
      _conflicts = const <CalendarConflictItem>[];
      _eventsError = null;
      _conflictsError = null;
    }
    await Future.wait<void>([_loadEvents(), _loadConflicts()]);
  }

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
    'time_max': DateTime(
      _weekStart.year,
      _weekStart.month,
      _weekStart.day + weekDays(_weekStart).length,
    ).toUtc().toIso8601String(),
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
        throw FormatException(tr('Unexpected calendar response.', 'Jawaban kalender tidak bisa dibaca.'));
      }
      _events = CalendarEventsSnapshot.fromJson(decoded);
      _eventsError = null;
    } catch (e) {
      debugPrint(tr('Calendar events could not be loaded: $e', 'Acara tidak bisa dimuat: $e'));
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
        throw FormatException(tr('Unexpected overlap response.', 'Data acara bentrok tidak bisa dibaca.'));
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
      debugPrint(tr('Calendar overlaps could not be checked: $e', 'Acara bentrok tidak bisa diperiksa: $e'));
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
