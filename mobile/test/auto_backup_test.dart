import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/background/proactive_sync_service.dart';
import 'package:jarvis_mobile/core/device/backup_folders.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/on_device/on_device_server.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/backup/auto_backup.dart';
import 'package:jarvis_mobile/features/backup/backup_card.dart';
import 'package:jarvis_mobile/features/backup/backup_page.dart';

const _password = 'demo password';
const BackupFolder _documents = (uri: 'content://tree/a', name: 'Documents/A');
const BackupFolder _other = (uri: 'content://tree/b', name: 'Documents/B');

class _Folders extends BackupFolders {
  final Map<String, Map<String, Uint8List>> content = {};
  BackupFolder? picked = _documents;
  bool isGone = false;
  bool isFull = false;

  Map<String, Uint8List> _files(String folder) {
    if (isGone) {
      throw const BackupFolderGone();
    }
    return content.putIfAbsent(folder, () => {});
  }

  @override
  Future<BackupFolder?> pick() async => picked;

  @override
  Future<Set<String>> list(String folder) async => _files(folder).keys.toSet();

  @override
  Future<Uint8List> read(String folder, String name) async =>
      _files(folder)[name]!;

  @override
  Future<String> write(String folder, String name, Uint8List bytes) async {
    _files(folder);
    if (isFull) {
      throw PlatformException(code: 'FAILED');
    }
    _files(folder)[name] = bytes;
    return name;
  }

  @override
  Future<void> delete(String folder, String name) async =>
      _files(folder).remove(name);
}

class _Server implements OnDeviceServer {
  @override
  bool get isSupported => true;

  @override
  Future<OnDeviceAddress> start() async =>
      const OnDeviceAddress(url: 'http://127.0.0.1:4000', appKey: 'k1');

  @override
  Future<void> restartApp() async {}
}

void main() {
  late MemoryTokenStorage storage;
  late _Folders folders;
  late DateTime now;
  late List<String> passwords;
  late bool isServerDown;

  setUp(() {
    storage = MemoryTokenStorage(
      initialServerMode: ServerMode.onDevice,
      initialServerUrl: 'http://127.0.0.1:4000',
      initialAccessToken: 'a',
      initialRefreshToken: 'r',
    );
    folders = _Folders();
    now = DateTime(2026, 12, 1, 8);
    passwords = [];
    isServerDown = false;
    addTearDown(() => appLanguage.value = AppLanguage.en);
  });

  http.Response json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  late final client = MockClient((request) async {
    switch (request.url.path) {
      case '/api/v1/auth/status':
        return json({'needs_setup': false, 'allow_signup': false});
      case '/api/v1/auth/on-device':
        return json({
          'access_token': 'a',
          'refresh_token': 'r',
          'user': {
            'id': 'u1',
            'email': 'owner@jarvis.local',
            'username': 'Sam',
            'role': 'owner',
            'is_active': true,
            'created_at': '2026-12-01T00:00:00Z',
          },
        });
      case '/api/v1/backup':
        if (isServerDown) {
          return json({
            'error': {'code': 'INTERNAL_ERROR', 'message': 'Out of order'},
          }, 500);
        }
        passwords.add((jsonDecode(request.body) as Map)['password'] as String);
        return http.Response.bytes(List.filled(1200, passwords.length), 200);
    }
    return json({'items': <Object>[], 'total': 0});
  });

  JarvisApiClient api() => JarvisApiClient(storage: storage, httpClient: client);

  AutoBackup build() {
    final auto = AutoBackup(
      apiClient: api(),
      storage: storage,
      folders: folders,
      now: () => now,
      startDelay: Duration.zero,
    );
    addTearDown(auto.dispose);
    return auto;
  }

  Iterable<String> names([BackupFolder folder = _documents]) =>
      folders.content[folder.uri]?.keys ?? const [];

  group('plan', () {
    test('a backup is made at once, then whenever one is due', () async {
      final auto = build();
      await auto.open();
      await auto.runIfDue();
      expect(passwords, isEmpty, reason: 'it is off');

      await auto.turnOn(password: _password, folder: _documents);
      expect(names(), ['jarvis-auto-2026-12-01-080000.jarvisbackup']);
      expect(auto.files.single.size, 1200);

      now = DateTime(2026, 12, 7, 23);
      await auto.runIfDue();
      expect(names(), hasLength(1));
      // A week later by the calendar, although not 168 hours.
      now = DateTime(2026, 12, 8, 6);
      await auto.runIfDue();
      expect(names(), hasLength(2));

      now = DateTime(2026, 12, 9, 6);
      await auto.setInterval(BackupInterval.daily);
      expect(names(), hasLength(3));
      expect(passwords, everyElement(_password));
    });

    test('the settings survive a restart of the app', () async {
      await build().turnOn(password: _password, folder: _documents);
      now = DateTime(2026, 12, 20);
      final auto = build();
      await auto.open();
      expect(auto.isOn, isTrue);
      expect(auto.lastAt!.toLocal(), DateTime(2026, 12, 1, 8));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(names(), hasLength(2));
      expect(passwords, [_password, _password]);
    });

    test('five files are kept, and only its own are deleted', () async {
      const foreign = 'jarvis-auto-2020-01-01-080000.jarvisbackup';
      folders.content[_documents.uri] = {
        foreign: Uint8List(1),
        'notes.txt': Uint8List(1),
      };
      final auto = build();
      await auto.turnOn(password: _password, folder: _documents);
      for (var i = 0; i < 6; i++) {
        now = now.add(const Duration(days: 8));
        await build().open();
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(names(), containsAll([foreign, 'notes.txt']));
      expect(names(), hasLength(2 + AutoBackup.keptFiles));
      expect(
        names(),
        isNot(contains('jarvis-auto-2026-12-01-080000.jarvisbackup')),
      );
    });

    test('files in a folder used before are left alone', () async {
      final auto = build();
      await auto.turnOn(password: _password, folder: _documents);
      now = now.add(const Duration(minutes: 1));
      await auto.changeFolder(_other);
      expect(names(), hasLength(1));
      expect(names(_other), hasLength(1));
      expect(auto.files, hasLength(1));
    });

    test('a file that the user deleted is no longer listed', () async {
      final auto = build();
      await auto.turnOn(password: _password, folder: _documents);
      folders.content.clear();
      await auto.refreshFiles();
      expect(auto.files, isEmpty);
    });

    test('a file cut off by the end of the app is removed', () async {
      final auto = build();
      await auto.turnOn(password: _password, folder: _documents);
      final stored =
          jsonDecode((await storage.readAutoBackup())!) as Map<String, dynamic>;
      folders.content[_documents.uri]!['half'] = Uint8List(3);
      await storage.writeAutoBackup(
        jsonEncode({...stored, 'unfinished': 'half'}),
      );
      now = now.add(const Duration(days: 8));
      final next = build();
      await next.open();
      await next.runIfDue();
      expect(names(), isNot(contains('half')));
      expect(names(), hasLength(2));
    });

    test('a failure is kept, told and tried again later', () async {
      final auto = build();
      folders.isGone = true;
      await auto.open();
      await auto.turnOn(password: _password, folder: _documents);
      expect(auto.failure, BackupFailure.folder);
      expect(auto.showsNotice, isTrue);
      auto.hideNotice();
      expect(auto.showsNotice, isFalse);

      folders.isGone = false;
      await auto.runIfDue();
      expect(passwords, hasLength(1), reason: 'it was tried just now');
      now = now.add(const Duration(hours: 2));
      folders.isFull = true;
      await auto.runIfDue();
      expect(auto.failure, BackupFailure.file);

      folders.isFull = false;
      isServerDown = true;
      await auto.retry();
      expect(auto.failure, BackupFailure.server);
      expect(auto.failureText, 'Out of order');
      expect(auto.lastAt, isNull);

      isServerDown = false;
      final next = build();
      await next.open();
      expect(next.failure, BackupFailure.server);
      await next.runIfDue();
      expect(next.failure, isNull);
      expect(names(), hasLength(1));
    });

    test('switching off forgets the password and keeps the files', () async {
      final auto = build();
      await auto.turnOn(password: _password, folder: _documents);
      await auto.turnOff();
      expect(await storage.readAutoBackup(), isNot(contains(_password)));
      expect(names(), hasLength(1));
      now = now.add(const Duration(days: 60));
      await auto.runIfDue();
      expect(names(), hasLength(1));
    });

    test('damaged settings do not stop the app', () async {
      await storage.writeAutoBackup('{"files": 3}');
      final auto = build();
      await auto.open();
      expect(auto.isOn, isFalse);
    });
  });

  group('page', () {
    late AutoBackup auto;
    late AuthController auth;
    late List<String> shared;
    late bool isSent;

    Future<void> open(
      WidgetTester tester, {
      Size size = const Size(390, 1400),
      double textScale = 1,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      now = DateTime.now();
      auto = AutoBackup(
        apiClient: api(),
        storage: storage,
        folders: folders,
        startDelay: Duration.zero,
      );
      auth = AuthController(
        apiClient: api(),
        storage: storage,
        notificationScheduler: InMemoryReminderNotificationScheduler(),
        backgroundSyncScheduler: InMemoryBackgroundSyncScheduler(),
        defaultServerUrl: '',
        onDeviceServer: _Server(),
        autoBackup: auto,
      );
      addTearDown(auth.dispose);
      shared = [];
      isSent = true;
      await auth.bootstrap();
      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: BackupPage(
            authController: auth,
            share: (bytes, name) async {
              shared.add(name);
              return isSent;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Finder key(String name) => find.byKey(Key(name));

    Future<void> tap(WidgetTester tester, String name) async {
      // A field that was just typed in scrolls into view first.
      await tester.pumpAndSettle();
      if (key(name).evaluate().isEmpty) {
        // The page builds only the rows that are near the screen.
        final page = find.byType(Scrollable).first;
        await tester.drag(page, const Offset(0, 5000));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(key(name), 100, scrollable: page);
      }
      await tester.ensureVisible(key(name));
      await tester.pumpAndSettle();
      await tester.tap(key(name));
      await tester.pumpAndSettle();
    }

    Future<void> turnOn(WidgetTester tester) async {
      await tap(tester, 'auto_backup_switch');
      await tester.enterText(key('auto_backup_password_field'), _password);
      await tester.enterText(key('auto_backup_confirm_field'), _password);
      await tap(tester, 'auto_backup_save');
    }

    testWidgets('the switch asks for a password and a folder', (tester) async {
      folders.picked = null;
      await open(tester);
      await tap(tester, 'auto_backup_switch');
      await tester.enterText(key('auto_backup_password_field'), 'short');
      await tap(tester, 'auto_backup_save');
      expect(key('auto_backup_error'), findsOneWidget);
      await tester.enterText(key('auto_backup_password_field'), _password);
      await tester.enterText(key('auto_backup_confirm_field'), _password);
      await tap(tester, 'auto_backup_save');
      expect(find.text('Choose a folder for the files.'), findsOneWidget);
      expect(auto.isOn, isFalse);

      folders.picked = _documents;
      await tap(tester, 'auto_backup_save');
      expect(key('auto_backup_save'), findsNothing);
      expect(names(), hasLength(1));
      expect(find.text('Documents/A'), findsOneWidget);
      expect(find.text('2 KB'), findsOneWidget);
      expect(find.text(_password), findsNothing);
    });

    testWidgets('only a sent copy counts as one outside the phone', (
      tester,
    ) async {
      await open(tester);
      await turnOn(tester);
      expect(find.text('No copy was sent'), findsOneWidget);
      isSent = false;
      await tap(tester, 'backup_send_copy');
      expect(shared, hasLength(1));
      expect(find.text('No copy was sent'), findsOneWidget);
      isSent = true;
      await tap(tester, 'backup_send_copy');
      expect(find.text('A copy was sent'), findsOneWidget);
      expect(names(), hasLength(1), reason: 'a copy is not kept');
    });

    testWidgets('an old file that is sent counts with its own date', (
      tester,
    ) async {
      await build().turnOn(password: _password, folder: _documents);
      now = DateTime.now();
      final stored = jsonDecode((await storage.readAutoBackup())!) as Map;
      final old = DateTime.now().subtract(const Duration(days: 40));
      (stored['files'] as List).single['made_at'] = old
          .toUtc()
          .toIso8601String();
      stored['last_at'] = DateTime.now().toUtc().toIso8601String();
      await storage.writeAutoBackup(jsonEncode(stored));
      await open(tester);
      await tap(tester, 'backup_file_${names().single}');
      await tap(tester, 'choice_send');
      expect(shared, names());
      expect(find.text('The copy is old'), findsOneWidget);
    });

    testWidgets('without automatic backups a copy asks for a password', (
      tester,
    ) async {
      await open(tester);
      await tap(tester, 'backup_send_copy');
      expect(key('backup_share'), findsNothing);
      await tester.enterText(key('backup_password_field'), _password);
      await tester.enterText(key('backup_confirm_field'), _password);
      await tap(tester, 'backup_save');
      expect(shared, hasLength(1));
      expect(auto.copyOf, isNotNull);
      expect(await storage.readAutoBackup(), isNot(contains(_password)));
    });

    testWidgets('a failure shows on the page and as a notice', (tester) async {
      await open(tester);
      folders.isGone = true;
      await turnOn(tester);
      expect(key('auto_backup_failure'), findsOneWidget);
      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          home: Scaffold(body: BackupNotice(authController: auth)),
        ),
      );
      await tester.pumpAndSettle();
      expect(key('auto_backup_notice'), findsOneWidget);
      folders.isGone = false;
      await tap(tester, 'auto_backup_notice_open');
      await tap(tester, 'auto_backup_retry');
      expect(key('auto_backup_failure'), findsNothing);
      expect(names(), hasLength(1));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(key('auto_backup_notice'), findsNothing);
    });

    testWidgets('stopping asks first', (tester) async {
      await open(tester);
      await turnOn(tester);
      await tap(tester, 'auto_backup_switch');
      expect(auto.isOn, isTrue);
      await tap(tester, 'auto_backup_stop');
      expect(auto.isOn, isFalse);
      expect(names(), hasLength(1));
    });

    for (final language in AppLanguage.values) {
      testWidgets('the page fits 320x640 at text scale 2.0 (${language.name})', (
        tester,
      ) async {
        appLanguage.value = language;
        await open(tester, size: const Size(320, 640), textScale: 2);
        expect(tester.takeException(), isNull);
        folders.isGone = true;
        await turnOn(tester);
        expect(tester.takeException(), isNull);
        folders.isGone = false;
        await tap(tester, 'auto_backup_retry');
        await tap(tester, 'backup_send_copy');
        await tap(tester, 'auto_backup_interval');
        expect(tester.takeException(), isNull);
      });
    }
  });
}
