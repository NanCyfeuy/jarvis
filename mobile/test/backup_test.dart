import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/background/proactive_sync_service.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/on_device/on_device_server.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/auth/auth_gate_screen.dart';
import 'package:jarvis_mobile/features/backup/backup_card.dart';
import 'package:jarvis_mobile/features/backup/backup_sheets.dart';

class _FakeServer implements OnDeviceServer {
  int restarts = 0;

  @override
  bool get isSupported => true;

  @override
  Future<OnDeviceAddress> start() async =>
      const OnDeviceAddress(url: 'http://127.0.0.1:4000', appKey: 'k1');

  @override
  Future<void> restartApp() async => restarts++;
}

void main() {
  const password = 'sandi rahasia ✓';
  final file = Uint8List.fromList([1, 2, 200, 255]);
  late _FakeServer server;
  late MemoryTokenStorage storage;
  late http.Request? restored;

  http.Response json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  AuthController build() {
    final auth = AuthController(
      apiClient: JarvisApiClient(
        storage: storage,
        httpClient: MockClient((request) async {
          expect(request.headers['X-Jarvis-App-Key'], 'k1');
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
                  'username': 'Ayu',
                  'role': 'owner',
                  'is_active': true,
                  'created_at': '2026-12-05T00:00:00Z',
                },
              });
            case '/api/v1/backup':
              expect(jsonDecode(request.body), {'password': password});
              return http.Response.bytes(
                file,
                200,
                headers: {
                  'content-disposition':
                      'attachment; filename="j.jarvisbackup"',
                },
              );
            case '/api/v1/backup/restore':
              restored = request;
              final sent = utf8.decode(
                base64Decode(request.headers['X-Backup-Password']!),
              );
              return sent == password
                  ? json({'status': 'restart_required'})
                  : json({
                      'error': {
                        'code': 'BACKUP_NOT_OPENED',
                        'message': 'The password is wrong.',
                      },
                    }, 400);
          }
          return http.Response('{}', 404);
        }),
      ),
      storage: storage,
      notificationScheduler: InMemoryReminderNotificationScheduler(),
      backgroundSyncScheduler: InMemoryBackgroundSyncScheduler(),
      defaultServerUrl: '',
      onDeviceServer: server,
    );
    addTearDown(auth.dispose);
    return auth;
  }

  Future<void> show(WidgetTester tester, Widget child) =>
      tester.pumpWidget(MaterialApp(theme: JarvisTheme.light(), home: child));

  Finder key(String name) => find.byKey(Key(name));

  setUp(() {
    server = _FakeServer();
    storage = MemoryTokenStorage(initialServerMode: ServerMode.onDevice);
    restored = null;
  });

  testWidgets('a saved or shared backup moves the next one a month ahead', (
    tester,
  ) async {
    await storage.writeBackupDue(DateTime(2020));
    final auth = build();
    await auth.bootstrap();
    expect(auth.isBackupOverdue, isTrue);
    var done = false;
    final saved = <(Uint8List, String)>[];
    final shared = <Uint8List>[];
    await show(
      tester,
      Scaffold(
        body: BackupSheet(
          authController: auth,
          saveToPhone: (bytes, name) async {
            saved.add((bytes, name));
            return done;
          },
          share: (bytes, name) async {
            shared.add(bytes);
            return done;
          },
        ),
      ),
    );

    await tester.enterText(key('backup_password_field'), 'short');
    await tester.tap(key('backup_save'));
    await tester.pump();
    expect(key('backup_error'), findsOneWidget);
    await tester.enterText(key('backup_password_field'), password);
    await tester.enterText(key('backup_confirm_field'), 'another one');
    await tester.tap(key('backup_save'));
    await tester.pump();
    expect(find.text('The passwords do not match.'), findsOneWidget);
    expect(saved, isEmpty);

    await tester.enterText(key('backup_confirm_field'), password);
    await tester.tap(key('backup_save'));
    await tester.pumpAndSettle();
    expect(saved.single.$1, file);
    final today = DateTime.now().toIso8601String().substring(0, 10);
    expect(saved.single.$2, 'jarvis-$today.jarvisbackup');
    expect(auth.isBackupOverdue, isTrue, reason: 'nothing left the app');

    done = true;
    await tester.tap(key('backup_share'));
    await tester.pumpAndSettle();
    expect(shared.single, file);
    expect(saved, hasLength(1));
    expect(auth.isBackupOverdue, isFalse);
    final due = (await storage.readBackupDue())!;
    expect(due.difference(DateTime.now()).inDays, inInclusiveRange(29, 30));
  });

  testWidgets('the notice shows only when a backup is due', (tester) async {
    final auth = build();
    await auth.bootstrap();
    await show(tester, Scaffold(body: BackupNotice(authController: auth)));
    expect(key('backup_notice'), findsNothing);

    await auth.planNextBackup(after: const Duration(days: -1));
    await tester.pump();
    expect(key('backup_notice'), findsOneWidget);
    await tester.tap(key('backup_notice_later'));
    await tester.pump();
    expect(key('backup_notice'), findsNothing);
  });

  testWidgets('a new phone starts again with the restored data', (
    tester,
  ) async {
    storage = MemoryTokenStorage();
    final auth = build();
    await auth.bootstrap();
    await show(tester, AuthGateScreen(controller: auth));
    expect(key('on_device_restore_button'), findsOneWidget);

    await show(
      tester,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => startRestore(
              context,
              auth,
              pick: () async => XFile.fromData(file),
            ),
            child: const Text('pick'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('pick'));
    await tester.pumpAndSettle();
    await tester.enterText(key('restore_password_field'), 'wrong');
    await tester.tap(key('restore_save'));
    await tester.pumpAndSettle();
    expect(find.text('The password is wrong.'), findsOneWidget);
    expect(server.restarts, 0);
    expect(await storage.readServerMode(), isNull);

    await tester.enterText(key('restore_password_field'), password);
    await tester.tap(key('restore_save'));
    await tester.pumpAndSettle();
    expect(restored!.bodyBytes, file);
    expect(server.restarts, 1);
    expect(await storage.readServerMode(), ServerMode.onDevice);
  });
}
