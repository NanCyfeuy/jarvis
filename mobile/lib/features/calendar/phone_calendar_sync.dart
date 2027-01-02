import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/device/phone_calendar.dart';
import '../../core/models/domain_models.dart';
import '../../core/network/jarvis_api_client.dart';

/// How far ahead the other events are told to the server.
const _ahead = Duration(days: 31);

/// A copy that is missing without a trace is looked for again after this time,
/// as Android may be filling the calendar at the moment.
const _secondLook = Duration(minutes: 2);

/// How often Android is asked for what changed online, while the app is used.
const _pull = Duration(seconds: 50);

/// One time of an event that is only in the calendar of the phone.
class PhoneEventItem extends CalendarEventItem {
  PhoneEventItem(this.instance)
    : super(
        id: 'device:${instance.row}:${instance.beginMs}',
        summary: instance.title.isEmpty ? '(No title)' : instance.title,
        description: instance.note,
        location: instance.place,
        start: _moment(instance.beginMs, instance.isAllDay),
        end: _moment(instance.finishMs, instance.isAllDay),
        allDay: instance.isAllDay,
        htmlLink: null,
        source: 'phone',
        startDate: instance.isAllDay ? _day(instance.beginMs) : null,
        endDate: instance.isAllDay ? _day(instance.finishMs) : null,
      );

  final PhoneRow instance;

  /// Android writes a whole day as midnight UTC.
  static DateTime _day(int millis) {
    final utc = DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);
    return DateTime(utc.year, utc.month, utc.day);
  }

  static DateTime _moment(int millis, bool isAllDay) =>
      isAllDay ? _day(millis) : DateTime.fromMillisecondsSinceEpoch(millis);
}

/// Keeps the calendar of this phone and the server in step, while it is the
/// connected calendar. Nothing is written or deleted but copies that JARVIS
/// made itself.
class PhoneCalendarSync extends ChangeNotifier {
  PhoneCalendarSync({
    required JarvisApiClient apiClient,
    this.phone = const PhoneCalendar(),
    Duration pause = const Duration(seconds: 5),
    DateTime Function()? now,
  }) : _apiClient = apiClient,
       _pause = pause,
       _now = now ?? DateTime.now;

  static const _path = '/api/v1/calendar/device';

  final JarvisApiClient _apiClient;
  final PhoneCalendar phone;
  final Duration _pause;
  final DateTime Function() _now;

  Future<void>? _running;
  bool _isWantedAgain = false;
  Timer? _timer;
  DateTime? _lastRun;
  DateTime? _lastPull;
  bool _isWatching = false;
  bool _isDisposed = false;
  bool _isActive = false;
  final _rows = <int>{};

  /// Since when a copy has been missing without a trace.
  final _missing = <String, DateTime>{};
  String? _seen;

  /// Whether the calendar of this phone is the connected one, as far as known.
  bool get isActive => _isActive;

  /// One run at a time. A call during a run brings one more after it. Never
  /// throws, as what is missed goes with the next run.
  Future<void> run() {
    if (_running case final running?) {
      _isWantedAgain = true;
      return running;
    }
    return _running = _loop().whenComplete(() => _running = null);
  }

  /// The calendar store reported a change: at most one run each [_pause].
  void changed() {
    final state = WidgetsBinding.instance.lifecycleState;
    // The return to the app runs it anyway.
    if (_isDisposed ||
        _timer != null ||
        (state != null && state != AppLifecycleState.resumed)) {
      return;
    }
    final last = _lastRun;
    final wait = last == null ? Duration.zero : _pause - _now().difference(last);
    if (wait <= Duration.zero) {
      run().ignore();
      return;
    }
    _timer = Timer(wait, () {
      _timer = null;
      run().ignore();
    });
  }

  @override
  void dispose() {
    _isDisposed = true;
    _timer?.cancel();
    if (_isWatching) {
      phone.watch(null).ignore();
    }
    super.dispose();
  }

  Future<void> _loop() async {
    do {
      _isWantedAgain = false;
      _lastRun = _now();
      try {
        await _once();
      } catch (error) {
        // Without the text, which can hold what is in the calendar.
        debugPrint('Calendar of the phone not synced: ${error.runtimeType}');
      }
    } while (_isWantedAgain && !_isDisposed);
  }

  Future<void> _once() async {
    if (_isDisposed || !phone.isSupported || !await phone.hasPermission()) {
      _isActive = false;
      return;
    }
    final changes = await _apiClient.getJson(
      '$_path/changes',
      queryParameters: {'installation_id': await phone.installationId()},
    );
    if (_isDisposed ||
        changes is! Map<String, dynamic> ||
        changes['active'] != true) {
      _isActive = false;
      return;
    }
    _isActive = true;
    if (!_isWatching) {
      _isWatching = true;
      await phone.watch(changed);
    }
    final calendarId = '${changes['calendar_id']}';
    final account = '${changes['account_name'] ?? ''}';
    final events = _maps(changes['events']);
    final deleted = _maps(changes['deleted']);
    final copies = _maps(changes['copies']);
    _rows
      ..clear()
      ..addAll([
        for (final item in [...events, ...copies])
          if (item['copy'] case {
            'row': final int row,
            'calendar_id': final String id,
          } when id == calendarId)
            row,
      ]);

    final written = <Map<String, Object?>>[];
    final gone = <String>[];
    final states = <Map<String, Object?>>[];
    // A calendar that was removed or hidden tells nothing about its events.
    if (await _isThere(calendarId, account)) {
      await _delete(calendarId, deleted, gone);
      await _write(calendarId, events, written);
      await _check(calendarId, account, copies, states);
      final hushed = await _hush();
      final last = _lastPull;
      if (gone.isNotEmpty ||
          hushed > 0 ||
          written.any((item) => item['error'] == null) ||
          last == null ||
          _now().difference(last) >= _pull) {
        _lastPull = _now();
        await phone.syncNow(calendarId);
      }
    }

    List<Map<String, dynamic>>? instances;
    try {
      final today = DateUtils.dateOnly(_now());
      final ids = {for (final item in [...events, ...copies]) item['id']};
      instances = [
        for (final item in await phone.instances(today, today.add(_ahead)))
          if (!ids.contains(item.copyOf) && !_rows.contains(item.row))
            item.data,
      ];
    } on PlatformException {
      // The server keeps what it was told before.
    }
    if (_isDisposed) {
      return;
    }
    final result = await _apiClient.postJson(
      '$_path/report',
      body: {
        'installation_id': await phone.installationId(),
        'calendar_id': calendarId,
        'written': written,
        'deleted': gone,
        'copies': states,
        'instances': instances,
      },
    );
    final seen = jsonEncode(instances);
    final isDifferent =
        seen != _seen ||
        written.isNotEmpty ||
        gone.isNotEmpty ||
        (result is Map &&
            ((result['changed'] ?? 0) != 0 || (result['deleted'] ?? 0) != 0));
    _seen = seen;
    if (isDifferent && !_isDisposed) {
      notifyListeners();
    }
  }

  Future<int> _hush() async {
    try {
      return await phone.hush();
    } on PlatformException {
      return 0; // The next run tries again.
    }
  }

  static List<Map<String, dynamic>> _maps(Object? list) => [
    for (final item in list is List ? list : const [])
      (item as Map).cast<String, dynamic>(),
  ];

  Future<bool> _isThere(String calendarId, String account) async =>
      (await phone.calendars()).any(
        (item) => item.id == calendarId && item.accountName == account,
      );

  /// The rows that could be the copies of [items], by row and by mark.
  Future<({Map<int, PhoneRow> known, List<PhoneRow> marked})> _look(
    List<Map<String, dynamic>> items,
  ) async {
    final rows = [
      for (final item in items)
        if (item['copy'] case {'row': final int row}) row,
    ];
    return (
      known: {
        for (final row in rows.isEmpty ? <PhoneRow>[] : await phone.events(rows))
          row.row: row,
      },
      marked: items.isEmpty
          ? <PhoneRow>[]
          : await phone.find([for (final item in items) '${item['id']}']),
    );
  }

  /// Whether [row] is the copy of the event [id] in the connected calendar: by
  /// its mark, or as the row that JARVIS wrote and that still says the same.
  static bool _isCopy(
    PhoneRow row,
    String id,
    Object? copy,
    String calendarId,
  ) {
    if (row.calendarId != calendarId) {
      return false;
    }
    if (row.copyOf != null) {
      return row.copyOf == id;
    }
    if (copy is! Map ||
        copy['row'] != row.row ||
        copy['calendar_id'] != calendarId) {
      return false;
    }
    final syncId = copy['sync_id'] as String?;
    return syncId != null && syncId.isNotEmpty
        ? row.syncId == syncId
        : row.title == copy['title'] && row.startMs == copy['start_ms'];
  }

  /// The copies of one event that are there, the known row first.
  static List<PhoneRow> _copiesOf(
    Map<String, dynamic> item,
    ({Map<int, PhoneRow> known, List<PhoneRow> marked}) found,
    String calendarId,
  ) {
    final copy = item['copy'];
    final rows = <int, PhoneRow>{
      for (final row in [
        if (copy is Map) ?found.known[copy['row']],
        ...found.marked,
      ])
        row.row: row,
    };
    return [
      for (final row in rows.values)
        // A time that was changed on its own can carry the mark of its series.
        if (!row.isException && _isCopy(row, '${item['id']}', copy, calendarId))
          row,
    ];
  }

  Future<void> _delete(
    String calendarId,
    List<Map<String, dynamic>> items,
    List<String> done,
  ) async {
    final found = await _look(items);
    for (final item in items) {
      try {
        for (final row in _copiesOf(item, found, calendarId)) {
          if (!row.isDeleted) {
            await phone.delete(row.row);
          }
        }
        done.add('${item['id']}');
      } on PlatformException {
        // Stays waiting.
      }
    }
  }

  Future<void> _write(
    String calendarId,
    List<Map<String, dynamic>> items,
    List<Map<String, Object?>> written,
  ) async {
    final found = await _look(items);
    for (final item in items) {
      final id = '${item['id']}';
      final existing = _copiesOf(
        item,
        found,
        calendarId,
      ).where((row) => !row.isDeleted).firstOrNull;
      final report = <String, Object?>{'id': id, 'version': item['version']};
      try {
        final row = await phone.put(
          {
            for (final name in const [
              'title',
              'note',
              'place',
              'start_ms',
              'end_ms',
              'duration',
              'all_day',
              'time_zone',
              'rrule',
            ])
              name: item[name],
          },
          calendarId: calendarId,
          row: existing?.row,
          copyOf: id,
        );
        _rows.add(row);
        report['row'] = (await phone.events([row])).firstOrNull?.data;
      } on PlatformException catch (error) {
        if (error.code == 'NO_PERMISSION') {
          rethrow;
        }
        report['error'] = 'The calendar of the phone did not take it';
      }
      written.add(report);
    }
  }

  /// What became of the copies that were in order. A copy counts as deleted
  /// only if its calendar is there and answered, and holds other events.
  Future<void> _check(
    String calendarId,
    String account,
    List<Map<String, dynamic>> items,
    List<Map<String, Object?>> states,
  ) async {
    if (items.isEmpty) {
      _missing.clear();
      return;
    }
    final found = await _look(items);
    final absent = <Map<String, Object?>>[];
    var present = 0;
    for (final item in items) {
      final id = '${item['id']}';
      final rows = _copiesOf(item, found, calendarId);
      final live = rows.where((row) => !row.isDeleted).firstOrNull;
      if (live != null) {
        present++;
        states.add({'id': id, 'row': live.data});
      } else if (rows.isNotEmpty) {
        states.add({'id': id, 'gone': true});
      } else if (item['copy'] case {'row': final int row}
          when !found.known.containsKey(row) &&
              !found.marked.any(
                (row) => row.copyOf == id && !row.isException && !row.isDeleted,
              )) {
        absent.add({'id': id, 'gone': true});
      }
    }
    // Most copies gone without a trace looks like a store that is being filled
    // again, not like the work of a person.
    final isWiped = absent.length >= 3 && absent.length > present;
    if (isWiped || absent.isEmpty || await phone.count(calendarId) == 0) {
      _missing.clear();
    } else {
      final now = _now();
      _missing.removeWhere((id, _) => absent.every((item) => item['id'] != id));
      for (final item in absent) {
        final since = _missing.putIfAbsent('${item['id']}', () => now);
        if (now.difference(since) >= _secondLook) {
          states.add(item);
        }
      }
    }
    if (!await _isThere(calendarId, account)) {
      _missing.clear();
      states.removeWhere((state) => state['gone'] == true);
    }
  }

  /// The other events of the phone between two moments, or null if the server's
  /// list has to do. [own] are the events of JARVIS that are listed anyway.
  Future<List<CalendarEventItem>?> itemsBetween(
    DateTime from,
    DateTime to,
    Set<String> own,
  ) async {
    await _running;
    if (!_isActive) {
      return null;
    }
    try {
      return [
        for (final item in await phone.instances(from, to))
          if (!own.contains(item.copyOf) && !_rows.contains(item.row))
            PhoneEventItem(item),
      ];
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
