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
import 'package:jarvis_mobile/features/profile/settings_screen.dart';

const _stamp = '2026-12-01T08:00:00Z';

class _AccountServer {
  _AccountServer({int auditCount = 0}) {
    for (var i = 0; i < auditCount; i++) {
      audit.add(_auditRow(i));
    }
  }

  static Map<String, dynamic> _auditRow(int i) => {
    'id': 'log-$i',
    'user_id': 'u-1',
    'actor': 'user',
    'action_type': 'action_$i',
    'target_type': 'task',
    'target_id': null,
    'status': 'success',
    'details': <String, dynamic>{},
    'created_at': _stamp,
  };

  final Map<String, dynamic> user = {
    'id': 'u-1',
    'email': 'owner@example.com',
    'username': 'owner',
    'role': 'owner',
    'is_active': true,
    'created_at': _stamp,
  };
  final List<Map<String, dynamic>> audit = [];
  final List<http.Request> writes = [];
  final List<Uri> auditCalls = [];
  int refreshCalls = 0;
  int signOuts = 0;
  bool failAudit = false;
  bool offline = false;
  Completer<void>? writeGate;
  (int, String, String)? refuse;

  http.Response _json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  http.Response _error(int status, String code, String message) => _json({
    'error': {'code': code, 'message': message, 'details': {}},
  }, status);

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path.replaceFirst('/api/v1', '');
    if (path == '/auth/me' && request.method == 'GET') {
      return _json(user);
    }
    if (path == '/auth/refresh') {
      refreshCalls++;
      return _error(401, 'INVALID_TOKEN', 'Refresh token is invalid');
    }
    if (path == '/auth/me' || path == '/auth/password') {
      writes.add(request);
      await writeGate?.future;
      if (offline) {
        throw http.ClientException('Connection closed');
      }
      final refused = refuse;
      if (refused != null) {
        return _error(refused.$1, refused.$2, refused.$3);
      }
      if (path == '/auth/password') {
        return _json({
          'access_token': 'tok-2',
          'refresh_token': 'ref-2',
          'token_type': 'bearer',
          'user': user,
        });
      }
      final body = jsonDecode(request.body) as Map<String, dynamic>
        ..remove('current_password');
      user.addAll(body);
      return _json(user);
    }
    if (path == '/auth/logout') {
      signOuts++;
      await writeGate?.future;
      return _json(<String, dynamic>{});
    }
    if (path == '/audit-logs') {
      auditCalls.add(request.url);
      if (failAudit) {
        return _error(500, 'FAILED', 'Audit log is unavailable');
      }
      final offset = int.parse(request.url.queryParameters['offset'] ?? '0');
      final limit = int.parse(request.url.queryParameters['limit'] ?? '50');
      return _json({
        'items': audit.skip(offset).take(limit).toList(),
        'total': audit.length,
        'limit': limit,
        'offset': offset,
      });
    }
    if (path == '/preferences') {
      return _json({
        'timezone': 'UTC',
        'language': 'en',
        'autonomy_rules': <String, dynamic>{},
        'quiet_hours': null,
        'proactivity_level': 'balanced',
        'updated_at': _stamp,
      });
    }
    return _json({'items': <Object>[], 'total': 0});
  }

  Map<String, dynamic> get lastBody =>
      jsonDecode(writes.last.body) as Map<String, dynamic>;
}

void main() {
  Future<(MemoryTokenStorage, AuthController)> open(
    WidgetTester tester,
    _AccountServer server, {
    Size size = const Size(390, 844),
    double textScale = 1,
    String? page = 'settings_account',
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final storage = MemoryTokenStorage(
      initialServerUrl: 'http://192.168.1.5:8000',
      initialAccessToken: 'tok-1',
      initialRefreshToken: 'ref-1',
    );
    late final AuthController auth;
    final api = JarvisApiClient(
      storage: storage,
      httpClient: MockClient(server.handle),
      onSessionExpired: () => auth.handleSessionExpired(),
    );
    auth = AuthController(apiClient: api, storage: storage);
    addTearDown(auth.dispose);
    await auth.bootstrap();
    final profile = ProfileController(apiClient: api);
    addTearDown(profile.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: SettingsScreen(controller: profile, authController: auth),
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (page != null) {
      await tester.ensureVisible(find.byKey(Key(page)));
      await tester.tap(find.byKey(Key(page)));
      await tester.pumpAndSettle();
    }
    return (storage, auth);
  }

  Finder byKey(String key) => find.byKey(Key(key));

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.ensureVisible(byKey(key));
    await tester.pumpAndSettle();
    await tester.tap(byKey(key));
    await tester.pumpAndSettle();
  }

  Future<void> fillPassword(
    WidgetTester tester, {
    String current = 'first-password-1',
    String next = 'second-password-2',
    String? confirm,
  }) async {
    await tester.enterText(byKey('password_current_field'), current);
    await tester.enterText(byKey('password_new_field'), next);
    await tester.enterText(byKey('password_confirm_field'), confirm ?? next);
  }

  testWidgets('changing the password stores the new session', (tester) async {
    final server = _AccountServer();
    final (storage, auth) = await open(tester, server);
    await tapKey(tester, 'profile_password_change');
    await fillPassword(tester);
    await tapKey(tester, 'password_save');

    expect(server.writes.single.method, 'POST');
    expect(server.lastBody, {
      'current_password': 'first-password-1',
      'new_password': 'second-password-2',
    });
    expect(await storage.readAccessToken(), 'tok-2');
    expect(await storage.readRefreshToken(), 'ref-2');
    expect(byKey('password_save'), findsNothing);
    expect(find.textContaining('Password changed'), findsOneWidget);
    expect(auth.phase, AuthPhase.authenticated);
  });

  testWidgets('password problems are shown without a request', (tester) async {
    final server = _AccountServer();
    await open(tester, server);
    await tapKey(tester, 'profile_password_change');

    await fillPassword(tester, current: '');
    await tapKey(tester, 'password_save');
    expect(byKey('password_error'), findsOneWidget);

    await fillPassword(tester, next: 'short');
    await tapKey(tester, 'password_save');
    expect(find.textContaining('at least 8 characters'), findsWidgets);

    await fillPassword(tester, confirm: 'something-else');
    await tapKey(tester, 'password_save');
    expect(find.textContaining('do not match'), findsOneWidget);
    expect(server.writes, isEmpty);
  });

  testWidgets('a wrong current password keeps the user signed in', (
    tester,
  ) async {
    final server = _AccountServer()
      ..refuse = (
        400,
        'INVALID_CURRENT_PASSWORD',
        'Current password is incorrect',
      );
    final (storage, auth) = await open(tester, server);
    await tapKey(tester, 'profile_password_change');
    await fillPassword(tester);
    await tapKey(tester, 'password_save');

    expect(find.text('Current password is incorrect'), findsOneWidget);
    expect(byKey('password_save'), findsOneWidget);
    expect(server.refreshCalls, 0);
    expect(await storage.readRefreshToken(), 'ref-1');
    expect(auth.phase, AuthPhase.authenticated);
  });

  testWidgets('a lost reply says the password may have changed', (
    tester,
  ) async {
    final server = _AccountServer()..offline = true;
    await open(tester, server);
    await tapKey(tester, 'profile_password_change');
    await fillPassword(tester);
    await tapKey(tester, 'password_save');
    expect(find.textContaining('may have changed'), findsOneWidget);
  });

  testWidgets('a reply after sign-out does not restore the session', (
    tester,
  ) async {
    final server = _AccountServer()..writeGate = Completer<void>();
    final (storage, _) = await open(tester, server);
    await tapKey(tester, 'profile_password_change');
    await fillPassword(tester);
    await tester.ensureVisible(byKey('password_save'));
    await tester.tap(byKey('password_save'));
    await tester.pump();
    await storage.clearTokens();
    server.writeGate!.complete();
    await tester.pumpAndSettle();
    expect(await storage.readAccessToken(), isNull);
    expect(await storage.readRefreshToken(), isNull);
  });

  testWidgets('passwords are hidden until the user shows them', (
    tester,
  ) async {
    await open(tester, _AccountServer());
    await tapKey(tester, 'profile_password_change');
    bool hidden(String key) => tester
        .widget<EditableText>(
          find.descendant(of: byKey(key), matching: find.byType(EditableText)),
        )
        .obscureText;
    for (final key in [
      'password_current_field',
      'password_new_field',
      'password_confirm_field',
    ]) {
      expect(hidden(key), isTrue);
    }
    await tapKey(tester, 'password_visibility');
    expect(hidden('password_current_field'), isFalse);
    expect(hidden('password_new_field'), isFalse);
  });

  testWidgets('editing the account sends only what changed', (tester) async {
    final server = _AccountServer();
    await open(tester, server);
    await tapKey(tester, 'profile_account_edit');
    expect(find.widgetWithText(TextField, 'owner'), findsOneWidget);
    await tester.enterText(byKey('account_email_field'), 'new@example.com');
    await tester.enterText(byKey('account_password_field'), 'first-password-1');
    await tapKey(tester, 'account_save');

    expect(server.writes.single.method, 'PATCH');
    expect(server.lastBody, {
      'email': 'new@example.com',
      'current_password': 'first-password-1',
    });
    expect(byKey('account_save'), findsNothing);
    expect(find.textContaining('new@example.com'), findsWidgets);
  });

  testWidgets('an unchanged account closes without a request', (tester) async {
    final server = _AccountServer();
    await open(tester, server);
    await tapKey(tester, 'profile_account_edit');
    await tester.enterText(byKey('account_username_field'), ' owner ');
    await tapKey(tester, 'account_save');
    expect(server.writes, isEmpty);
    expect(byKey('account_save'), findsNothing);
  });

  testWidgets('a taken username stays in the form with the reason', (
    tester,
  ) async {
    final server = _AccountServer()
      ..refuse = (
        409,
        'USER_ALREADY_EXISTS',
        'A user with this email or username already exists',
      );
    await open(tester, server);
    await tapKey(tester, 'profile_account_edit');
    await tester.enterText(byKey('account_username_field'), 'taken');
    await tapKey(tester, 'account_save');
    expect(byKey('account_error'), findsOneWidget);
    expect(server.writes, isEmpty);

    await tester.enterText(byKey('account_password_field'), 'first-password-1');
    await tapKey(tester, 'account_save');
    expect(find.textContaining('already exists'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'taken'), findsOneWidget);
  });

  testWidgets('the audit log loads further pages', (tester) async {
    final server = _AccountServer(auditCount: 120);
    await open(tester, server, page: 'settings_history');
    final list = find.descendant(
      of: byKey('audit_list'),
      matching: find.byType(Scrollable),
    );

    server.audit.insert(0, _AccountServer._auditRow(500));
    await tester.scrollUntilVisible(
      byKey('audit_load_more'),
      600,
      scrollable: list,
    );
    await tapKey(tester, 'audit_load_more');
    expect(server.auditCalls.last.queryParameters['offset'], '50');
    await tester.scrollUntilVisible(
      find.text('Action 49'),
      -300,
      scrollable: list,
    );
    expect(find.text('Action 49'), findsOneWidget);

    server.failAudit = true;
    await tester.scrollUntilVisible(
      byKey('audit_load_more'),
      600,
      scrollable: list,
    );
    await tapKey(tester, 'audit_load_more');
    expect(find.text('Audit log is unavailable'), findsOneWidget);

    server.failAudit = false;
    await tapKey(tester, 'audit_load_more');
    await tester.scrollUntilVisible(
      find.text('Action 119'),
      600,
      scrollable: list,
    );
    expect(byKey('audit_load_more'), findsNothing);
  });

  testWidgets('account forms fit a small screen with large text', (
    tester,
  ) async {
    await open(
      tester,
      _AccountServer(),
      size: const Size(320, 640),
      textScale: 2,
    );
    for (final (button, save) in [
      ('profile_account_edit', 'account_save'),
      ('profile_password_change', 'password_save'),
    ]) {
      await tapKey(tester, button);
      await tester.ensureVisible(byKey(save));
      expect(tester.getSize(byKey(save)).height, greaterThanOrEqualTo(48));
      expect(tester.takeException(), isNull);
      Navigator.of(tester.element(byKey(save))).pop();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('Sign Out says that it is waiting and runs once', (tester) async {
    final server = _AccountServer()..writeGate = Completer<void>();
    final (_, auth) = await open(tester, server);
    final button = find.byKey(const Key('profile_sign_out_button'));
    await tester.scrollUntilVisible(
      button,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(button);
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Signing out...'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(button).onPressed, isNull);
    final second = auth.logout();
    server.writeGate!.complete();
    await second;
    await tester.pumpAndSettle();
    expect(server.signOuts, 1);
    expect(auth.phase, AuthPhase.unauthenticated);
    expect(auth.isSigningOut, isFalse);
  });
}
