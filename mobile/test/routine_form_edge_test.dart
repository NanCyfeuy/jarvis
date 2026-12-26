import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/home/home_controller.dart';
import 'package:jarvis_mobile/features/home/overview_screen.dart';

Map<String, dynamic> _step(String type, [Map<String, dynamic>? config]) => {
  'step_type': type,
  'config': config ?? <String, dynamic>{},
};

Map<String, dynamic> _routine([List<Map<String, dynamic>>? steps]) => {
  'id': 'r-1',
  'name': 'Kickoff',
  'trigger_type': 'manual',
  'schedule_time': null,
  'schedule_days': null,
  'steps': steps ?? [_step('summarize_tasks')],
  'is_enabled': true,
  'is_preset': false,
  'created_at': '2026-12-01T00:00:00Z',
  'updated_at': '2026-12-01T00:00:00Z',
};

class _Server {
  _Server([List<Map<String, dynamic>>? steps]) : routines = [_routine(steps)];

  List<Map<String, dynamic>> routines;
  final List<Map<String, dynamic>> patches = [];
  int posts = 0;
  (int, String)? saveError;
  Completer<void>? listGate;
  Completer<void>? runsGate;

  http.Response _json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  http.Response _failure() => _json({
    'error': {'code': 'FAILED', 'message': saveError!.$2, 'details': {}},
  }, saveError!.$1);

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path.replaceFirst('/api/v1', '');
    if (path == '/dashboard/summary') {
      return _json({
        'today_tasks': <Object>[],
        'overdue_count': 0,
        'upcoming_reminders': <Object>[],
        'pending_approvals_count': 0,
        'active_memories_count': 0,
      });
    }
    if (path == '/routines/r-1/runs') {
      await runsGate?.future;
      return _json({'items': <Object>[], 'total': 0});
    }
    if (request.method == 'PATCH') {
      patches.add(jsonDecode(request.body) as Map<String, dynamic>);
      if (saveError != null) {
        if (saveError!.$1 == 404) {
          routines = [];
        }
        return _failure();
      }
      routines = [
        {...routines.single, ...patches.last},
      ];
      return _json(routines.single);
    }
    if (path == '/routines' && request.method == 'POST') {
      posts++;
      return saveError == null ? _json(_routine(), 201) : _failure();
    }
    if (path == '/routines') {
      // The list as it was when the request arrived.
      final snapshot = [...routines];
      await listGate?.future;
      return _json({'items': snapshot, 'total': snapshot.length});
    }
    return _json({'items': <Object>[], 'total': 0});
  }
}

Future<HomeController> _open(
  WidgetTester tester,
  _Server server, {
  Size size = const Size(390, 844),
  double textScale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

  final storage = MemoryTokenStorage();
  await storage.writeServerUrl('http://localhost:8000');
  await storage.saveTokens(accessToken: 'a', refreshToken: 'r');
  final controller = HomeController(
    apiClient: JarvisApiClient(
      storage: storage,
      httpClient: MockClient(server.handle),
    ),
  );
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: JarvisTheme.dark(),
      home: Scaffold(body: OverviewScreen(controller: controller)),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

Future<void> _tap(WidgetTester tester, String key) async {
  final target = find.byKey(Key(key));
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String key, String text) async {
  final target = find.byKey(Key(key));
  await tester.ensureVisible(target);
  await tester.enterText(target, text);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('saving a deleted routine says so and reloads the list', (
    tester,
  ) async {
    final server = _Server()..saveError = (404, 'Routine not found');
    final controller = await _open(tester, server);
    await _tap(tester, 'home_routine_edit_r-1');
    await _type(tester, 'edit_routine_name_field', 'Other');
    await _tap(tester, 'edit_routine_submit_btn');

    expect(find.text('This routine no longer exists.'), findsOneWidget);
    expect(find.text('Edit Routine'), findsOneWidget);
    expect(controller.routines, isEmpty);
    expect(controller.errorMessage, isNull);
    final save = tester.widget<FilledButton>(
      find.byKey(const Key('edit_routine_submit_btn')),
    );
    expect(save.onPressed, isNull);
  });

  testWidgets('a step of an unknown type survives an edit', (tester) async {
    final server = _Server([
      _step('future_step', {'a': 1}),
      _step('summarize_tasks'),
    ]);
    await _open(tester, server);
    await _tap(tester, 'home_routine_edit_r-1');
    await _tap(tester, 'edit_routine_step_summarize_tasks');
    await _tap(tester, 'edit_routine_step_finance_check');
    await _tap(tester, 'edit_routine_submit_btn');

    expect(server.patches.single['steps'], [
      _step('future_step', {'a': 1}),
      _step('finance_check'),
    ]);
  });

  testWidgets('two proposals keep their own titles', (tester) async {
    final steps = [
      _step('propose_task', {'title': 'First'}),
      _step('propose_task', {'title': 'Second'}),
    ];
    final server = _Server(steps);
    await _open(tester, server);
    await _tap(tester, 'home_routine_edit_r-1');
    expect(
      find.byKey(const Key('edit_routine_task_title_field')),
      findsNothing,
    );
    await _type(tester, 'edit_routine_name_field', 'Twice');
    await _tap(tester, 'edit_routine_step_finance_check');
    await _tap(tester, 'edit_routine_submit_btn');

    expect(server.patches.single, {
      'name': 'Twice',
      'steps': [...steps, _step('finance_check')],
    });
  });

  testWidgets('clearing a title removes it from the settings', (tester) async {
    final server = _Server([
      _step('propose_reminder', {'title': 'Stretch', 'in_hours': 2}),
    ]);
    await _open(tester, server);
    await _tap(tester, 'home_routine_edit_r-1');
    await _type(tester, 'edit_routine_reminder_title_field', '  ');
    await _tap(tester, 'edit_routine_submit_btn');

    expect(server.patches.single['steps'], [
      _step('propose_reminder', {'in_hours': 2}),
    ]);
  });

  testWidgets('a reload that was already running keeps the edit', (
    tester,
  ) async {
    final server = _Server();
    final controller = await _open(tester, server);
    await _tap(tester, 'home_routine_edit_r-1');
    server.listGate = Completer<void>();
    final reload = controller.load();
    await tester.pump();
    await _type(tester, 'edit_routine_name_field', 'Renamed');
    await _tap(tester, 'edit_routine_submit_btn');
    server.listGate!.complete();
    await reload;
    await tester.pumpAndSettle();

    expect(controller.routines.single.name, 'Renamed');
    expect(find.text('Renamed'), findsOneWidget);
  });

  testWidgets('closing the history while it loads changes nothing', (
    tester,
  ) async {
    final server = _Server()..runsGate = Completer<void>();
    await _open(tester, server);
    await _tap(tester, 'home_routine_edit_r-1');
    final button = find.byKey(const Key('edit_routine_history_btn'));
    await tester.tap(button);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tapAt(const Offset(10, 10));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    server.runsGate!.complete();
    await tester.pumpAndSettle();

    expect(find.text('No runs yet.'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a refused create keeps the input and leaves Home clean', (
    tester,
  ) async {
    final server = _Server()..saveError = (422, 'Too many routines');
    final controller = await _open(tester, server);
    await _tap(tester, 'home_routines_new_btn');
    await _type(tester, 'create_routine_name_field', 'Gym');
    await _tap(tester, 'create_routine_submit_btn');

    expect(find.text('Too many routines'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Gym'), findsOneWidget);
    expect(controller.errorMessage, isNull);
  });

  testWidgets('every error of a new schedule fits large text', (tester) async {
    final server = _Server();
    await _open(tester, server, size: const Size(320, 640), textScale: 2);
    await _tap(tester, 'home_routines_new_btn');
    await _tap(tester, 'create_routine_step_summarize_tasks');
    await _tap(tester, 'create_routine_trigger_schedule');
    await _type(tester, 'create_routine_schedule_time_field', '25:99');
    for (var day = 0; day < 7; day++) {
      await _tap(tester, 'create_routine_day_$day');
    }
    await _tap(tester, 'create_routine_submit_btn');

    for (final message in const [
      'Routine name is required.',
      'Select at least one step.',
      'Enter time as HH:MM (00:00–23:59).',
      'Select at least one day.',
    ]) {
      expect(find.text(message), findsOneWidget);
    }
    expect(server.posts, 0);
    expect(tester.takeException(), isNull);
  });

  for (final (size, scale, keyboard) in const [
    (Size(320, 640), 2.0, 280.0),
    (Size(640, 320), 1.0, 180.0),
    (Size(640, 320), 2.0, 180.0),
  ]) {
    testWidgets('a long refusal fits above the keyboard at $size x$scale', (
      tester,
    ) async {
      final server = _Server()
        ..saveError = (422, 'A message that needs several lines. ' * 6);
      await _open(tester, server, size: size, textScale: scale);
      await _tap(tester, 'home_routine_edit_r-1');
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      await tester.pumpAndSettle();
      await _type(tester, 'edit_routine_name_field', 'Other');
      await _tap(tester, 'edit_routine_submit_btn');

      expect(tester.takeException(), isNull);
      expect(find.textContaining('A message that needs'), findsOneWidget);
      expect(
        tester.getRect(find.byKey(const Key('edit_routine_submit_btn'))).bottom,
        lessThanOrEqualTo(size.height - keyboard),
      );
    });
  }

  testWidgets('a name stops at the length the server accepts', (tester) async {
    final server = _Server();
    await _open(tester, server);
    await _tap(tester, 'home_routine_edit_r-1');
    await _type(tester, 'edit_routine_name_field', 'x' * 130);
    await _tap(tester, 'edit_routine_submit_btn');

    expect(server.patches.single, {'name': 'x' * 120});
  });
}
