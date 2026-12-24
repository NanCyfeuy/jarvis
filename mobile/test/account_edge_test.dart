import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/profile/profile_controller.dart';
import 'package:jarvis_mobile/features/profile/profile_screen.dart';

const _stamp = '2026-12-01T08:00:00Z';

class _Server {
  _Server({this.auditCount = 0});

  final int auditCount;
  final Map<String, dynamic> user = {
    'id': 'u-1',
    'email': 'owner@example.com',
    'username': 'owner',
    'role': 'owner',
    'is_active': true,
    'created_at': _stamp,
  };
  int writes = 0;
  Completer<void>? writeGate;
  Completer<void>? pageGate;

  http.Response _json(Object body) => http.Response(
    jsonEncode(body),
    200,
    headers: {'content-type': 'application/json'},
  );

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path.replaceFirst('/api/v1', '');
    if (path == '/auth/me' && request.method == 'GET') {
      return _json(user);
    }
    if (path == '/auth/me') {
      writes++;
      await writeGate?.future;
      final body = jsonDecode(request.body) as Map<String, dynamic>
        ..remove('current_password');
      user.addAll(body);
      return _json(user);
    }
    if (path == '/auth/password') {
      writes++;
      await writeGate?.future;
      return _json({'access_token': 'tok-2', 'refresh_token': 'ref-2'});
    }
    if (path == '/audit-logs') {
      final offset = int.parse(request.url.queryParameters['offset']!);
      if (offset > 0) {
        await pageGate?.future;
      }
      return _json({
        'items': [
          for (var i = offset; i < auditCount && i < offset + 50; i++)
            {
              'id': 'log-$i',
              'actor': 'user',
              'action_type': 'action_$i',
              'target_type': 'task',
              'status': 'success',
              'created_at': _stamp,
            },
        ],
        'total': auditCount,
      });
    }
    if (path == '/preferences') {
      return _json({'timezone': 'UTC', 'language': 'en'});
    }
    return _json({'items': <Object>[], 'total': 0});
  }
}

MemoryTokenStorage _storage() => MemoryTokenStorage(
  initialServerUrl: 'http://192.168.1.5:8000',
  initialAccessToken: 'tok-1',
  initialRefreshToken: 'ref-1',
);

void main() {
  Future<void> open(WidgetTester tester, _Server server) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final storage = _storage();
    final api = JarvisApiClient(
      storage: storage,
      httpClient: MockClient(server.handle),
    );
    final auth = AuthController(apiClient: api, storage: storage);
    addTearDown(auth.dispose);
    await auth.bootstrap();
    final profile = ProfileController(apiClient: api);
    addTearDown(profile.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: Scaffold(
          body: ProfileScreen(controller: profile, authController: auth),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  Future<void> startRename(WidgetTester tester) async {
    await tapKey(tester, 'profile_account_edit');
    await tester.enterText(
      find.byKey(const Key('account_username_field')),
      'captain',
    );
    await tester.enterText(
      find.byKey(const Key('account_password_field')),
      'first-password-1',
    );
    await tester.ensureVisible(find.byKey(const Key('account_save')));
    await tester.pumpAndSettle();
  }

  test('an audit page that arrives after a refresh is dropped', () async {
    final server = _Server(auditCount: 80)..pageGate = Completer<void>();
    final controller = ProfileController(
      apiClient: JarvisApiClient(
        storage: _storage(),
        httpClient: MockClient(server.handle),
      ),
    );
    addTearDown(controller.dispose);
    await controller.loadAuditLogs();

    final stale = controller.loadMoreAuditLogs();
    expect(controller.isLoadingMoreAuditLogs, isTrue);
    await controller.loadAuditLogs();
    server.pageGate!.complete();
    await stale;

    expect(controller.auditLogs, hasLength(50));
    expect(controller.isLoadingMoreAuditLogs, isFalse);
    expect(controller.hasMoreAuditLogs, isTrue);
  });

  for (final settleFirst in [true, false]) {
    testWidgets('closing the account sheet during a request is safe '
        '(${settleFirst ? 'closed' : 'still closing'})', (tester) async {
      final server = _Server()..writeGate = Completer<void>();
      await open(tester, server);
      await startRename(tester);
      await tester.tap(find.byKey(const Key('account_save')));
      await tester.pump();

      Navigator.of(tester.element(find.byKey(const Key('account_save')))).pop();
      if (settleFirst) {
        await tester.pumpAndSettle();
      } else {
        await tester.pump(const Duration(milliseconds: 20));
      }
      server.writeGate!.complete();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(ProfileScreen), findsOneWidget);
      expect(find.byKey(const Key('account_save')), findsNothing);
      expect(find.text('captain'), findsOneWidget);
    });
  }

  testWidgets('double-tapping save account sends one request', (tester) async {
    final server = _Server()..writeGate = Completer<void>();
    await open(tester, server);
    await startRename(tester);
    await tester.tap(find.byKey(const Key('account_save')));
    await tester.tap(find.byKey(const Key('account_save')));
    await tester.pump();
    server.writeGate!.complete();
    await tester.pumpAndSettle();
    expect(server.writes, 1);
  });

  testWidgets('double-tapping change password sends one request', (
    tester,
  ) async {
    final server = _Server()..writeGate = Completer<void>();
    await open(tester, server);
    await tapKey(tester, 'profile_password_change');
    for (final (key, value) in [
      ('password_current_field', 'first-password-1'),
      ('password_new_field', 'second-password-2'),
      ('password_confirm_field', 'second-password-2'),
    ]) {
      await tester.enterText(find.byKey(Key(key)), value);
    }
    await tester.ensureVisible(find.byKey(const Key('password_save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('password_save')));
    await tester.tap(find.byKey(const Key('password_save')));
    await tester.pump();
    server.writeGate!.complete();
    await tester.pumpAndSettle();
    expect(server.writes, 1);
  });
}
