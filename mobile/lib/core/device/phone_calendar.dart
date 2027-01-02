import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel('jarvis/phone_calendar');

/// A calendar of the phone that can be written to.
class PhoneAccount {
  const PhoneAccount({
    required this.id,
    required this.name,
    required this.accountName,
    this.accountType = '',
    this.isPrimary = false,
    this.color,
  });

  factory PhoneAccount.fromMap(Map<String, dynamic> map) => PhoneAccount(
    id: '${map['calendar_id']}',
    name: '${map['name'] ?? ''}',
    accountName: '${map['account_name'] ?? ''}',
    accountType: '${map['account_type'] ?? ''}',
    isPrimary: map['primary'] == true,
    color: map['color'] as int?,
  );

  final String id;
  final String name;
  final String accountName;
  final String accountType;
  final bool isPrimary;
  final int? color;

  bool get isGoogle => accountType == 'com.google';
}

/// A row of the events of the phone, or one time of it.
class PhoneRow {
  const PhoneRow(this.data);

  /// As Android and the server name the values.
  final Map<String, dynamic> data;

  int get row => data['row'] as int;
  String get calendarId => '${data['calendar_id']}';
  String? get syncId => data['sync_id'] as String?;

  /// The ID of the event of JARVIS that the row is marked as a copy of.
  String? get copyOf => data['copy_of'] as String?;
  String get title => '${data['title'] ?? ''}';
  String? get note => data['note'] as String?;
  String? get place => data['place'] as String?;
  int? get startMs => data['start_ms'] as int?;
  int? get endMs => data['end_ms'] as int?;
  String? get duration => data['duration'] as String?;
  bool get isAllDay => data['all_day'] == true;
  String? get timeZone => data['time_zone'] as String?;
  String? get rrule => data['rrule'] as String?;
  bool get isDeleted => data['deleted'] == true;

  /// A time of a series that was changed on its own.
  bool get isException => data['exception'] == true;
  bool get isWritable => data['writable'] == true;
  bool get hasGuests => data['guests'] == true;

  /// Only of a time of an event.
  int get beginMs => data['begin_ms'] as int;
  int get finishMs => data['end_ms'] as int;
}

/// The calendar store of Android. Everything but [isSupported] throws a
/// [PlatformException] when it fails, never answering with nothing instead.
class PhoneCalendar {
  const PhoneCalendar();

  bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<bool> hasPermission() async =>
      await _channel.invokeMethod<bool>('permission') ?? false;

  Future<bool> askPermission() async =>
      await _channel.invokeMethod<bool>('askPermission') ?? false;

  /// The settings of the app, where a refused permission can be given.
  Future<void> openSettings() => _channel.invokeMethod<void>('openSettings');

  Future<String> installationId() async =>
      (await _channel.invokeMethod<String>('installationId'))!;

  Future<List<PhoneAccount>> calendars() async => [
    for (final map in await _list('calendars')) PhoneAccount.fromMap(map),
  ];

  /// Each time of the events of all visible calendars.
  Future<List<PhoneRow>> instances(DateTime from, DateTime to) async => [
    for (final map in await _list('instances', {
      'from': from.millisecondsSinceEpoch,
      'to': to.millisecondsSinceEpoch,
    }))
      PhoneRow(map),
  ];

  /// Those of [rows] that are there.
  Future<List<PhoneRow>> events(Iterable<int> rows) async => [
    for (final map in await _list('events', {'rows': rows.toList()}))
      PhoneRow(map),
  ];

  /// The rows that are marked as a copy of one of these events of JARVIS.
  Future<List<PhoneRow>> find(Iterable<String> ids) async => [
    for (final map in await _list('find', {'ids': ids.toList()}))
      PhoneRow(map),
  ];

  /// How many rows a calendar holds.
  Future<int> count(String calendarId) async => (await _channel
      .invokeMethod<int>('count', {'calendar_id': calendarId}))!;

  /// Writes [fields] to [row], or to a new row of [calendarId]. [copyOf] marks
  /// it as the copy of an event of JARVIS. Returns the row.
  Future<int> put(
    Map<String, Object?> fields, {
    required String calendarId,
    int? row,
    String? copyOf,
  }) async => (await _channel.invokeMethod<int>('put', {
    'fields': fields,
    'calendar_id': calendarId,
    'row': row,
    'copy_of': copyOf,
  }))!;

  /// Removes the reminders that an account gave to new copies, once for each
  /// copy. Returns how many had some.
  Future<int> hush() async => await _channel.invokeMethod<int>('hush') ?? 0;

  Future<void> delete(int row) =>
      _channel.invokeMethod<void>('delete', {'row': row});

  /// Changes the one time of a series that begins at [beginMs].
  Future<void> putOne(int row, int beginMs, Map<String, Object?> fields) =>
      _channel.invokeMethod<void>('putOne', {
        'row': row,
        'begin_ms': beginMs,
        'fields': fields,
      });

  Future<void> deleteOne(int row, int beginMs) => _channel.invokeMethod<void>(
    'deleteOne',
    {'row': row, 'begin_ms': beginMs},
  );

  /// Whether the phone syncs its accounts on its own. Without that the
  /// calendar of a Google account stands still. True when it is not known.
  Future<bool> syncsAccounts() => _bool('syncsAccounts');

  /// Asks Android to sync this calendar with its account. False when the user
  /// has to allow the account first, see [askAccount].
  Future<bool> syncNow(String calendarId) =>
      _bool('syncNow', {'calendar_id': calendarId});

  /// Whether [syncNow] works for the calendar it was last asked for.
  Future<bool> canSync() => _bool('canSync');

  /// Lets the user allow the account of that calendar.
  Future<bool> askAccount() => _bool('askAccount', null, false);

  Future<bool> _bool(
    String method, [
    Map<String, Object>? arguments,
    bool otherwise = true,
  ]) async {
    try {
      return await _channel.invokeMethod<bool>(method, arguments) ?? otherwise;
    } on PlatformException {
      return otherwise;
    } on MissingPluginException {
      return otherwise;
    }
  }

  /// The settings of the phone where that is turned on.
  Future<void> openSyncSettings() =>
      _channel.invokeMethod<void>('openSyncSettings');

  /// Shows an event in the calendar app. False without one.
  Future<bool> open(int row, int beginMs, int endMs) async =>
      await _channel.invokeMethod<bool>('open', {
        'row': row,
        'begin_ms': beginMs,
        'end_ms': endMs,
      }) ??
      false;

  /// Calls [onChanged] when the calendar store reports a change.
  Future<void> watch(VoidCallback? onChanged) async {
    _channel.setMethodCallHandler(
      onChanged == null
          ? null
          : (call) async {
              if (call.method == 'changed') {
                onChanged();
              }
            },
    );
    if (onChanged != null) {
      await _channel.invokeMethod<void>('watch');
    }
  }

  Future<List<Map<String, dynamic>>> _list(
    String method, [
    Map<String, Object>? arguments,
  ]) async {
    final found = await _channel.invokeListMethod<Map<Object?, Object?>>(
      method,
      arguments,
    );
    if (found == null) {
      throw PlatformException(code: 'FAILED');
    }
    return [for (final map in found) map.cast<String, dynamic>()];
  }
}
