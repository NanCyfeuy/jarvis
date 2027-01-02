import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/device/phone_calendar.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/calendar/phone_calendar_sync.dart';
import 'package:jarvis_mobile/features/calendar/phone_event.dart';
import 'package:jarvis_mobile/features/profile/connections_page.dart';

const _id = '11111111-2222-3333-4444-555555555555';
final _start = DateTime(2027, 1, 8, 14).millisecondsSinceEpoch;

Map<String, dynamic> _row(
  int row, {
  String calendar = '7',
  String? copyOf,
  String title = 'UJI',
  bool deleted = false,
  String? rrule,
}) => {
  'row': row,
  'calendar_id': calendar,
  'sync_id': null,
  'copy_of': copyOf,
  'title': title,
  'note': null,
  'place': null,
  'start_ms': _start,
  'end_ms': rrule == null ? _start + 3600000 : null,
  'duration': rrule == null ? null : 'P3600S',
  'all_day': false,
  'time_zone': 'Asia/Jakarta',
  'rrule': rrule,
  'deleted': deleted,
  'writable': true,
};

class _Phone extends PhoneCalendar {
  final rows = <int, Map<String, dynamic>>{};
  final writes = <String>[];
  var hasCalendar = true;
  var isBroken = false;
  var isSyncing = true;
  var canAsk = true;
  var syncs = 0;
  int? total;

  void _answer() {
    if (isBroken) {
      throw PlatformException(code: 'FAILED');
    }
  }

  @override
  bool get isSupported => true;

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<String> installationId() async => 'installation-one';

  @override
  Future<List<PhoneAccount>> calendars() async {
    _answer();
    return [
      if (hasCalendar)
        const PhoneAccount(id: '7', name: 'Personal', accountName: 'someone'),
    ];
  }

  @override
  Future<List<PhoneRow>> events(Iterable<int> wanted) async {
    _answer();
    return [
      for (final row in wanted)
        if (rows[row] case final data?) PhoneRow(data),
    ];
  }

  @override
  Future<List<PhoneRow>> find(Iterable<String> ids) async {
    _answer();
    return [
      for (final data in rows.values)
        if (ids.contains(data['copy_of'])) PhoneRow(data),
    ];
  }

  @override
  Future<int> count(String calendarId) async => total ?? rows.length;

  @override
  Future<List<PhoneRow>> instances(DateTime from, DateTime to) async => [];

  @override
  Future<int> put(
    Map<String, Object?> fields, {
    required String calendarId,
    int? row,
    String? copyOf,
  }) async {
    final target = row ?? 900;
    writes.add('put $row ${fields.keys.join(",")}');
    rows[target] = {
      ...rows[target] ?? _row(target, copyOf: copyOf),
      ...fields,
    };
    return target;
  }

  @override
  Future<void> delete(int row) async => writes.add('delete $row');

  @override
  Future<void> putOne(
    int row,
    int beginMs,
    Map<String, Object?> fields,
  ) async => writes.add('putOne $row ${fields.keys.join(",")}');

  @override
  Future<void> deleteOne(int row, int beginMs) async =>
      writes.add('deleteOne $row');

  /// What the next calls of [hush] answer.
  final loud = <int>[];

  @override
  Future<int> hush() async => loud.isEmpty ? 0 : loud.removeAt(0);

  @override
  Future<bool> syncNow(String calendarId) async {
    syncs++;
    return canAsk;
  }

  @override
  Future<bool> canSync() async => canAsk;

  @override
  Future<bool> askAccount() async => canAsk = true;

  @override
  Future<bool> syncsAccounts() async => isSyncing;

  @override
  Future<void> watch(void Function()? onChanged) async {}
}

Map<String, dynamic> _known(int row, {String calendar = '7'}) => {
  'row': row,
  'calendar_id': calendar,
  'sync_id': null,
  'title': 'UJI',
  'start_ms': _start,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Phone phone;
  setUp(() => phone = _Phone());

  JarvisApiClient api(MockClient client) => JarvisApiClient(
    storage: MemoryTokenStorage(
      initialServerUrl: 'http://localhost',
      initialAccessToken: 'token',
    ),
    httpClient: client,
  );

  Future<Map<String, dynamic>> sync({
    List<Map<String, dynamic>> events = const [],
    List<Map<String, dynamic>> deleted = const [],
    List<Map<String, dynamic>> copies = const [],
    Duration? again,
    void Function()? between,
  }) async {
    var report = <String, dynamic>{'copies': <Object>[]};
    final client = MockClient((request) async {
      if (request.method == 'POST') {
        report = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response('{"changed":0,"deleted":0}', 200);
      }
      return http.Response(
        jsonEncode({
          'active': true,
          'calendar_id': '7',
          'account_name': 'someone',
          'events': events,
          'deleted': deleted,
          'copies': copies,
        }),
        200,
      );
    });
    var now = DateTime(2030);
    final subject = PhoneCalendarSync(
      apiClient: api(client),
      phone: phone,
      now: () => now,
    );
    await subject.run();
    if (again != null) {
      between?.call();
      now = now.add(again);
      await subject.run();
    }
    subject.dispose();
    return report;
  }

  Map<String, dynamic> waiting(Map<String, dynamic>? copy) => {
    'id': _id,
    'version': 'v1',
    'title': 'UJI',
    'start_ms': _start,
    'end_ms': _start + 3600000,
    'all_day': false,
    'time_zone': 'Asia/Jakarta',
    'copy': copy,
  };

  test('a new event is written once, and found again by its mark', () async {
    var report = await sync(events: [waiting(null)]);
    expect(phone.writes.single, startsWith('put null '));
    expect(report['written'][0]['row']['row'], 900);

    // The report got lost: the next run changes that row.
    phone.writes.clear();
    await sync(events: [waiting(null)]);
    expect(phone.writes.single, startsWith('put 900 '));
  });

  test('a row that is not a copy is never written over or deleted', () async {
    // The number of the copy now belongs to another event.
    phone.rows[5] = _row(5, title: 'Dentist');
    await sync(deleted: [
      {'id': _id, 'copy': _known(5)},
    ]);
    expect(phone.writes, isEmpty);
    await sync(events: [waiting(_known(5))]);
    expect(phone.writes.single, startsWith('put null '));

    // A copy in the former calendar stays as it is.
    phone.writes.clear();
    phone.rows
      ..clear()
      ..[6] = _row(6, calendar: '3', copyOf: _id);
    await sync(deleted: [
      {'id': _id, 'copy': _known(6, calendar: '3')},
    ]);
    expect(phone.writes, isEmpty);

    phone.rows[6] = _row(6, copyOf: _id);
    await sync(deleted: [
      {'id': _id, 'copy': _known(6)},
    ]);
    expect(phone.writes, ['delete 6']);
  });

  test('only an answer that shows it counts as deleted', () async {
    final copies = [
      {'id': _id, 'copy': _known(5)},
    ];
    phone.total = 3;
    phone.isBroken = true;
    expect((await sync(copies: copies))['copies'], isEmpty);
    phone
      ..isBroken = false
      ..hasCalendar = false;
    expect((await sync(copies: copies))['copies'], isEmpty);
    phone
      ..hasCalendar = true
      ..total = 0;
    expect((await sync(copies: copies))['copies'], isEmpty);

    phone.total = 3;
    // Missing once is not enough: the calendar may be being filled.
    const later = Duration(minutes: 3);
    expect((await sync(copies: copies))['copies'], isEmpty);
    expect(
      (await sync(copies: copies, again: const Duration(seconds: 5)))['copies'],
      isEmpty,
    );
    expect((await sync(copies: copies, again: later))['copies'], [
      {'id': _id, 'gone': true},
    ]);
    final back = await sync(
      copies: copies,
      again: later,
      between: () => phone.rows[5] = _row(5, copyOf: _id),
    );
    expect(back['copies'][0]['gone'], isNull);
    phone.rows.clear();
    // Everything gone at once looks like a store that is being filled again.
    final many = [
      for (final row in [5, 6, 7]) {'id': '$row', 'copy': _known(row)},
    ];
    expect((await sync(copies: many, again: later))['copies'], isEmpty);

    phone.rows[5] = _row(5, copyOf: _id, deleted: true);
    expect((await sync(copies: copies))['copies'], [
      {'id': _id, 'gone': true},
    ]);
  });

  test('Android is asked to sync after a change, and now and then', () async {
    phone.rows[5] = _row(5, copyOf: _id);
    final copies = [
      {'id': _id, 'copy': _known(5)},
    ];
    await sync(copies: copies, again: const Duration(seconds: 20));
    expect(phone.syncs, 1);
    await sync(copies: copies, again: const Duration(minutes: 2));
    expect(phone.syncs, 3);
    await sync(events: [waiting(_known(5))], again: const Duration(seconds: 5));
    expect(phone.syncs, 5);
    // Reminders of the account that were removed have to reach it.
    phone.loud.addAll([0, 1]);
    await sync(copies: copies, again: const Duration(seconds: 5));
    expect(phone.syncs, 7);
  });

  testWidgets('the account is allowed from the notice', (tester) async {
    phone.canAsk = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        home: Scaffold(body: PhoneSyncNotice(phone: phone)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('phone_sync_account')));
    await tester.pumpAndSettle();
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('a phone that does not sync is pointed out', (tester) async {
    phone.isSyncing = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        home: Scaffold(body: PhoneSyncNotice(phone: phone)),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('phone_sync_settings')), findsOneWidget);
    // Turned on in the settings, and back again.
    phone.isSyncing = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('phone_sync_settings')), findsNothing);
  });

  group('editing an event of the phone', () {
    PhoneEventsController form(Map<String, dynamic> data) {
      phone.rows[data['row'] as int] = data;
      final row = PhoneRow(data);
      final instance = PhoneRow({
        ...data,
        'begin_ms': _start,
        'end_ms': _start + 3600000,
      });
      return PhoneEventsController(
        apiClient: api(MockClient((_) async => http.Response('{}', 200))),
        phone: phone,
        row: row,
        instance: instance,
        item: phoneItem(row, instance)!,
      );
    }

    Map<String, dynamic> fields({String title = 'UJI', String? repeat}) => {
      'title': title,
      'day': '2027-01-08',
      'end_day': '2027-01-08',
      'start_time': '14:00',
      'end_time': '15:00',
      'place': '',
      'note': '',
      'repeat': repeat,
      'repeat_every': 1,
      'repeat_until': null,
    };

    test('writes only what was changed', () async {
      final controller = form(_row(5));
      await controller.save(fields());
      expect(phone.writes, isEmpty);
      await controller.save(fields(title: 'UJI 2'));
      expect(phone.writes, ['put 5 title']);
    });

    test('asks a series for one time or all of them', () async {
      final controller = form(_row(5, rrule: 'FREQ=WEEKLY;BYDAY=FR'));
      expect(controller.isSeries, isTrue);
      controller.onlyThis = true;
      await controller.save(fields(title: 'UJI 2', repeat: 'weekly'));
      await controller.remove('');
      expect(phone.writes, ['putOne 5 title', 'deleteOne 5']);
    });

    test('refuses when the event changed meanwhile', () async {
      final controller = form(_row(5));
      phone.rows[5] = _row(5, title: 'Dentist');
      expect(await controller.remove(''), isFalse);
      expect(phone.writes, isEmpty);
    });

    test('a repetition that the form cannot hold is not offered', () {
      final friday = DateTime(2027, 1, 8);
      expect(readRepeat('FREQ=WEEKLY;BYDAY=FR;WKST=SU', friday)?.unit, 'weekly');
      expect(readRepeat('FREQ=YEARLY', friday)?.every, 12);
      expect(readRepeat('FREQ=WEEKLY;BYDAY=MO,FR', friday), isNull);
      expect(readRepeat('FREQ=DAILY;COUNT=3', friday), isNull);
    });
  });
}
