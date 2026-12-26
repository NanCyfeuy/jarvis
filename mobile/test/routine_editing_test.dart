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

const _stamp = '2026-12-01T00:00:00Z';

Map<String, dynamic> _step(String type, [Map<String, dynamic>? config]) => {
  'step_type': type,
  'config': config ?? <String, dynamic>{},
};

Map<String, dynamic> _routine({
  String name = 'Morning Kickoff',
  String trigger = 'schedule',
  String? time = '08:00',
  List<int>? days = const [0, 1, 2, 3, 4],
  List<Map<String, dynamic>>? steps,
}) => {
  'id': 'r-1',
  'name': name,
  'slug': null,
  'description': 'Kept as it is',
  'trigger_type': trigger,
  'schedule_time': time,
  'schedule_days': days,
  'steps':
      steps ??
      [
        _step('finance_check', {'days': 7}),
        _step('summarize_tasks', {'limit': 20}),
      ],
  'is_enabled': true,
  'is_preset': false,
  'last_run_at': null,
  'created_at': _stamp,
  'updated_at': _stamp,
};

Map<String, dynamic> _run(
  String id, {
  String status = 'completed',
  String trigger = 'schedule',
  int proposals = 0,
  String summary = 'summarize_tasks: 2 open tasks reviewed',
}) => {
  'id': id,
  'routine_id': 'r-1',
  'status': status,
  'summary_text': summary,
  'step_results': [
    {
      'step_type': 'summarize_tasks',
      'status': status == 'completed' ? 'completed' : 'failed',
      'summary': summary.split(': ').last,
      'data': <String, dynamic>{},
    },
  ],
  'proposals_created': proposals,
  'proposals': <Object>[],
  'triggered_by': trigger,
  'created_at': _stamp,
};

class _Server {
  _Server(this.routine);

  Map<String, dynamic> routine;
  final List<Map<String, dynamic>> patches = [];
  final List<Map<String, dynamic>> posts = [];
  List<Map<String, dynamic>> runs = [];
  int runTotal = 0;
  (int, String)? patchError;
  String? runsError;
  Completer<void>? patchGate;

  http.Response _json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  http.Response _error(int status, String message) => _json({
    'error': {'code': 'FAILED', 'message': message, 'details': {}},
  }, status);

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
      return runsError == null
          ? _json({'items': runs, 'total': runTotal})
          : _error(503, runsError!);
    }
    if (path == '/routines/r-1' && request.method == 'PATCH') {
      patches.add(jsonDecode(request.body) as Map<String, dynamic>);
      await patchGate?.future;
      final failure = patchError;
      if (failure != null) {
        return _error(failure.$1, failure.$2);
      }
      routine = {...routine, ...patches.last};
      return _json(routine);
    }
    if (path == '/routines' && request.method == 'POST') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      posts.add(body);
      return _json({...routine, ...body, 'id': 'r-2'}, 201);
    }
    if (path == '/routines') {
      return _json({
        'items': [routine],
        'total': 1,
      });
    }
    if (path == '/actions' ||
        path == '/llm-configs' ||
        path == '/routines/presets') {
      return _json({'items': <Object>[], 'total': 0});
    }
    return _json(<String, dynamic>{});
  }
}

Future<void> _open(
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

bool _selected(WidgetTester tester, String key) =>
    tester.widget<FilterChip>(find.byKey(Key(key))).selected;

void main() {
  testWidgets('the row names the days a routine runs on', (tester) async {
    for (final (days, label) in <(List<int>?, String)>[
      ([0, 1, 2, 3, 4], 'Weekdays'),
      ([5, 6], 'Weekends'),
      ([0, 1, 2, 3, 4, 5, 6], 'Every day'),
      (null, 'Every day'),
      (<int>[], 'Every day'),
      ([0, 2, 6], 'Mon, Wed, Sun'),
    ]) {
      await tester.pumpWidget(const SizedBox());
      await _open(tester, _Server(_routine(days: days)));
      expect(find.text('$label 08:00 · 2 steps'), findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox());
    await _open(tester, _Server(_routine(trigger: 'manual')));
    expect(find.text('Manual · 2 steps'), findsOneWidget);
  });

  testWidgets('the form opens with the current values', (tester) async {
    await _open(tester, _Server(_routine()));
    await _tap(tester, 'home_routine_edit_r-1');

    expect(find.text('Edit Routine'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Morning Kickoff'), findsOneWidget);
    expect(find.widgetWithText(TextField, '08:00'), findsOneWidget);
    expect(_selected(tester, 'edit_routine_day_0'), isTrue);
    expect(_selected(tester, 'edit_routine_day_4'), isTrue);
    expect(_selected(tester, 'edit_routine_day_5'), isFalse);
    expect(_selected(tester, 'edit_routine_step_finance_check'), isTrue);
    expect(_selected(tester, 'edit_routine_step_check_calendar'), isFalse);
  });

  testWidgets('only the changed fields are sent', (tester) async {
    final server = _Server(_routine());
    await _open(tester, server);
    await _tap(tester, 'home_routine_edit_r-1');
    await _type(tester, 'edit_routine_name_field', '  Early start ');
    await _tap(tester, 'edit_routine_submit_btn');

    expect(server.patches, [
      {'name': 'Early start'},
    ]);
    expect(find.text('Edit Routine'), findsNothing);
    expect(find.text('Early start'), findsOneWidget);
  });

  testWidgets('saving without a change sends nothing and closes', (
    tester,
  ) async {
    final server = _Server(_routine());
    await _open(tester, server);
    await _tap(tester, 'home_routine_edit_r-1');
    await _tap(tester, 'edit_routine_submit_btn');

    expect(server.patches, isEmpty);
    expect(find.text('Edit Routine'), findsNothing);
  });

  testWidgets('days and time are changed together', (tester) async {
    final server = _Server(_routine());
    await _open(tester, server);
    await _tap(tester, 'home_routine_edit_r-1');
    await _tap(tester, 'edit_routine_day_5');
    await _tap(tester, 'edit_routine_day_0');
    await _type(tester, 'edit_routine_schedule_time_field', '06:30');
    await _tap(tester, 'edit_routine_submit_btn');

    expect(server.patches, [
      {
        'schedule_time': '06:30',
        'schedule_days': [1, 2, 3, 4, 5],
      },
    ]);
    expect(find.text('Tue, Wed, Thu, Fri, Sat 06:30 · 2 steps'), findsOneWidget);
  });

  testWidgets('a schedule needs at least one day', (tester) async {
    final server = _Server(_routine(days: [2]));
    await _open(tester, server);
    await _tap(tester, 'home_routine_edit_r-1');
    await _tap(tester, 'edit_routine_day_2');
    await _tap(tester, 'edit_routine_submit_btn');

    expect(find.text('Select at least one day.'), findsOneWidget);
    expect(server.patches, isEmpty);
  });

  testWidgets('a routine without days shows every day and keeps it', (
    tester,
  ) async {
    final server = _Server(_routine(days: null));
    await _open(tester, server);
    await _tap(tester, 'home_routine_edit_r-1');
    for (var day = 0; day < 7; day++) {
      expect(_selected(tester, 'edit_routine_day_$day'), isTrue);
    }
    await _type(tester, 'edit_routine_name_field', 'Daily');
    await _tap(tester, 'edit_routine_submit_btn');
    expect(server.patches, [
      {'name': 'Daily'},
    ]);
  });

  testWidgets('changing steps keeps the order and settings of the others', (
    tester,
  ) async {
    final server = _Server(
      _routine(
        steps: [
          _step('finance_check', {'days': 7}),
          _step('propose_task', {'title': 'Plan', 'priority': 'high'}),
          _step('summarize_tasks', {'limit': 20}),
        ],
      ),
    );
    await _open(tester, server);
    await _tap(tester, 'home_routine_edit_r-1');
    await _tap(tester, 'edit_routine_step_summarize_tasks');
    await _tap(tester, 'edit_routine_step_check_calendar');
    await _tap(tester, 'edit_routine_submit_btn');

    expect(server.patches, [
      {
        'steps': [
          _step('finance_check', {'days': 7}),
          _step('propose_task', {'title': 'Plan', 'priority': 'high'}),
          _step('check_calendar'),
        ],
      },
    ]);
  });

  testWidgets('the title of a proposed task can be changed', (tester) async {
    final server = _Server(
      _routine(
        steps: [
          _step('propose_task', {'title': 'Plan', 'priority': 'high'}),
        ],
      ),
    );
    await _open(tester, server);
    await _tap(tester, 'home_routine_edit_r-1');
    expect(find.widgetWithText(TextField, 'Plan'), findsOneWidget);
    await _type(tester, 'edit_routine_task_title_field', 'Plan tomorrow');
    await _tap(tester, 'edit_routine_submit_btn');

    expect(server.patches, [
      {
        'steps': [
          _step('propose_task', {'title': 'Plan tomorrow', 'priority': 'high'}),
        ],
      },
    ]);
  });

  testWidgets('switching to manual keeps the stored schedule', (tester) async {
    final server = _Server(_routine());
    await _open(tester, server);
    await _tap(tester, 'home_routine_edit_r-1');
    await _tap(tester, 'edit_routine_trigger_manual');
    expect(find.byKey(const Key('edit_routine_day_0')), findsNothing);
    await _tap(tester, 'edit_routine_submit_btn');

    expect(server.patches, [
      {'trigger_type': 'manual'},
    ]);
    expect(find.text('Manual · 2 steps'), findsOneWidget);
  });

  testWidgets('a refused save keeps the form open with the reason', (
    tester,
  ) async {
    final server = _Server(_routine())..patchError = (422, 'Name is taken');
    await _open(tester, server);
    await _tap(tester, 'home_routine_edit_r-1');
    await _type(tester, 'edit_routine_name_field', 'Other');
    await _tap(tester, 'edit_routine_submit_btn');

    final sheet = find.byType(BottomSheet);
    expect(sheet, findsOneWidget);
    expect(
      find.descendant(of: sheet, matching: find.text('Name is taken')),
      findsOneWidget,
    );
    expect(find.widgetWithText(TextField, 'Other'), findsOneWidget);

    server.patchError = null;
    await _tap(tester, 'edit_routine_submit_btn');
    expect(server.patches.length, 2);
    expect(find.text('Other'), findsOneWidget);
  });

  testWidgets('a second tap while saving sends nothing more', (tester) async {
    final gate = Completer<void>();
    final server = _Server(_routine())..patchGate = gate;
    await _open(tester, server);
    await _tap(tester, 'home_routine_edit_r-1');
    await _type(tester, 'edit_routine_name_field', 'Once');
    final save = find.byKey(const Key('edit_routine_submit_btn'));
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pump();
    await tester.tap(save, warnIfMissed: false);
    await tester.pump();
    gate.complete();
    await tester.pumpAndSettle();
    expect(server.patches.length, 1);
  });

  testWidgets('a new scheduled routine sends its days', (tester) async {
    final server = _Server(_routine());
    await _open(tester, server);
    await _tap(tester, 'home_routines_new_btn');
    await _type(tester, 'create_routine_name_field', 'Gym');
    await _tap(tester, 'create_routine_trigger_schedule');
    for (var day = 0; day < 7; day++) {
      expect(_selected(tester, 'create_routine_day_$day'), isTrue);
    }
    await _tap(tester, 'create_routine_day_5');
    await _tap(tester, 'create_routine_day_6');
    await _tap(tester, 'create_routine_submit_btn');

    expect(server.posts.single['schedule_days'], [0, 1, 2, 3, 4]);
    expect(server.posts.single['schedule_time'], '08:00');
  });

  testWidgets('the history lists runs with status, origin and steps', (
    tester,
  ) async {
    final server = _Server(_routine())
      ..runs = [
        _run('run-2', status: 'partial', trigger: 'manual', proposals: 1),
        _run('run-1'),
      ]
      ..runTotal = 45;
    await _open(tester, server);
    await _tap(tester, 'home_routine_edit_r-1');
    await _tap(tester, 'edit_routine_history_btn');

    expect(find.byKey(const Key('routine_run_run-2')), findsOneWidget);
    expect(find.byKey(const Key('routine_run_run-1')), findsOneWidget);
    expect(find.text('Partial'), findsOneWidget);
    expect(find.text('Completed'), findsOneWidget);
    expect(find.textContaining('Manual'), findsWidgets);
    expect(find.textContaining('Scheduled'), findsWidgets);
    expect(find.textContaining('1 proposal'), findsOneWidget);
    expect(find.text('Showing the latest 2 of 45 runs'), findsOneWidget);

    expect(find.text('2 open tasks reviewed'), findsNothing);
    await _tap(tester, 'routine_run_run-1');
    expect(find.text('2 open tasks reviewed'), findsOneWidget);
  });

  testWidgets('the history says when there is nothing or it failed', (
    tester,
  ) async {
    final server = _Server(_routine())..runsError = 'Database busy';
    await _open(tester, server);
    await _tap(tester, 'home_routine_edit_r-1');
    await _tap(tester, 'edit_routine_history_btn');
    expect(find.text('Database busy'), findsOneWidget);

    server.runsError = null;
    await _tap(tester, 'routine_history_retry_btn');
    expect(find.text('Database busy'), findsNothing);
    expect(find.text('No runs yet.'), findsOneWidget);
  });

  testWidgets('the form and history fit a small screen with large text', (
    tester,
  ) async {
    final server = _Server(
      _routine(name: 'A long routine name that does not fit on one line'),
    )
      ..runs = [_run('run-1', summary: 'summarize_tasks: ${'word ' * 60}')]
      ..runTotal = 1;
    await _open(tester, server, size: const Size(320, 640), textScale: 2);
    expect(tester.takeException(), isNull);
    await _tap(tester, 'home_routine_edit_r-1');
    expect(tester.takeException(), isNull);
    await _tap(tester, 'edit_routine_history_btn');
    await _tap(tester, 'routine_run_run-1');
    expect(tester.takeException(), isNull);
  });
}
