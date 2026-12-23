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
import 'package:jarvis_mobile/features/home/home_screen.dart';

Future<MemoryTokenStorage> _seededStorage() async {
  final storage = MemoryTokenStorage();
  await storage.writeServerUrl('http://localhost:8000');
  await storage.saveTokens(
    accessToken: 'test-access-token',
    refreshToken: 'test-refresh-token',
  );
  return storage;
}

Map<String, dynamic> _emptyDashboard() => <String, dynamic>{
  'today_tasks': <Map<String, dynamic>>[],
  'overdue_count': 0,
  'upcoming_reminders': <Map<String, dynamic>>[],
  'pending_approvals_count': 0,
  'active_memories_count': 0,
};

List<Map<String, dynamic>> _samplePresets() => <Map<String, dynamic>>[
  <String, dynamic>{
    'slug': 'morning_kickoff',
    'name': 'Morning Kickoff',
    'description': 'Tasks, calendar, unread email, finance.',
    'trigger_type': 'schedule',
    'schedule_time': '08:00',
    'schedule_days': <int>[0, 1, 2, 3, 4],
    'steps': <Map<String, dynamic>>[
      <String, dynamic>{'step_type': 'summarize_tasks', 'config': <String, dynamic>{}},
      <String, dynamic>{'step_type': 'finance_check', 'config': <String, dynamic>{}},
    ],
  },
  <String, dynamic>{
    'slug': 'evening_wrapup',
    'name': 'Evening Wrap-Up',
    'description': 'Review tasks and plan tomorrow.',
    'trigger_type': 'schedule',
    'schedule_time': '20:00',
    'schedule_days': <int>[0, 1, 2, 3, 4, 5, 6],
    'steps': <Map<String, dynamic>>[
      <String, dynamic>{'step_type': 'summarize_tasks', 'config': <String, dynamic>{}},
      <String, dynamic>{
        'step_type': 'propose_task',
        'config': <String, dynamic>{'title': 'Plan tomorrow'},
      },
    ],
  },
];

Map<String, dynamic> _routineJson({
  required String id,
  required String name,
  String? slug,
  bool isEnabled = true,
  bool isPreset = false,
  String triggerType = 'schedule',
  String? scheduleTime = '08:00',
}) => <String, dynamic>{
  'id': id,
  'name': name,
  'slug': slug,
  'description': 'Routine description',
  'trigger_type': triggerType,
  'schedule_time': scheduleTime,
  'schedule_days': triggerType == 'schedule' ? <int>[0, 1, 2, 3, 4] : null,
  'steps': <Map<String, dynamic>>[
    <String, dynamic>{'step_type': 'summarize_tasks', 'config': <String, dynamic>{}},
    <String, dynamic>{'step_type': 'finance_check', 'config': <String, dynamic>{}},
  ],
  'is_enabled': isEnabled,
  'is_preset': isPreset,
  'last_run_at': null,
  'created_at': '2026-12-23T04:00:00Z',
  'updated_at': '2026-12-23T04:00:00Z',
};

Widget _wrapHome(
  HomeScreen screen, {
  ThemeData? theme,
  Size size = const Size(390, 844),
}) {
  return MaterialApp(
    theme: theme ?? JarvisTheme.dark(),
    home: MediaQuery(
      data: MediaQueryData(size: size),
      child: Scaffold(body: screen),
    ),
  );
}

void main() {
  testWidgets(
    'HomeScreen renders Routines card with 1-tap preset install and refreshes list at 390x844 dark',
    (WidgetTester tester) async {
      final storage = await _seededStorage();
      final installed = <Map<String, dynamic>>[];

      final mockClient = MockClient((http.Request request) async {
        final path = request.url.path;
        if (path == '/api/v1/dashboard/summary') {
          return http.Response(jsonEncode(_emptyDashboard()), 200);
        }
        if (path == '/api/v1/actions') {
          return http.Response(jsonEncode(<String, dynamic>{'items': []}), 200);
        }
        if (path == '/api/v1/llm-configs') {
          return http.Response(jsonEncode(<String, dynamic>{'items': []}), 200);
        }
        if (path == '/api/v1/routines') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'items': installed,
              'total': installed.length,
            }),
            200,
          );
        }
        if (path == '/api/v1/routines/presets') {
          return http.Response(
            jsonEncode(<String, dynamic>{'items': _samplePresets()}),
            200,
          );
        }
        if (request.method == 'POST' &&
            path == '/api/v1/routines/presets/morning_kickoff/install') {
          final row = _routineJson(
            id: 'r-morning-1',
            name: 'Morning Kickoff',
            slug: 'morning_kickoff',
            isPreset: true,
          );
          installed.add(row);
          return http.Response(jsonEncode(row), 200);
        }
        return http.Response(jsonEncode(<String, dynamic>{}), 200);
      });

      final controller = HomeController(
        apiClient: JarvisApiClient(storage: storage, httpClient: mockClient),
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(_wrapHome(HomeScreen(controller: controller)));
      await tester.pumpAndSettle();

      final card = find.byKey(const Key('home_routines_card'));
      await tester.scrollUntilVisible(
        card,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);

      final installBtn = find.byKey(
        const Key('home_routine_install_morning_kickoff'),
      );
      expect(installBtn, findsOneWidget);
      await tester.tap(installBtn);
      await tester.pumpAndSettle();

      expect(find.text('Morning Kickoff'), findsOneWidget);
      expect(
        find.byKey(const Key('home_routine_run_r-morning-1')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'HomeScreen runs an installed routine and displays result summary banner with proposals count',
    (WidgetTester tester) async {
      final storage = await _seededStorage();
      var runCalled = false;
      var mutatedCount = 0;

      final mockClient = MockClient((http.Request request) async {
        final path = request.url.path;
        if (path == '/api/v1/dashboard/summary') {
          return http.Response(jsonEncode(_emptyDashboard()), 200);
        }
        if (path == '/api/v1/actions') {
          return http.Response(jsonEncode(<String, dynamic>{'items': []}), 200);
        }
        if (path == '/api/v1/llm-configs') {
          return http.Response(jsonEncode(<String, dynamic>{'items': []}), 200);
        }
        if (path == '/api/v1/routines') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                _routineJson(
                  id: 'r-eve-1',
                  name: 'Evening Wrap-Up',
                  slug: 'evening_wrapup',
                  isPreset: true,
                  scheduleTime: '20:00',
                ),
              ],
              'total': 1,
            }),
            200,
          );
        }
        if (path == '/api/v1/routines/presets') {
          return http.Response(
            jsonEncode(<String, dynamic>{'items': _samplePresets()}),
            200,
          );
        }
        if (request.method == 'POST' && path == '/api/v1/routines/r-eve-1/run') {
          runCalled = true;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'id': 'run-1',
              'routine_id': 'r-eve-1',
              'status': 'completed',
              'summary_text': '2 open tasks reviewed. Proposed tomorrow priorities.',
              'step_results': <Map<String, dynamic>>[
                <String, dynamic>{
                  'step_type': 'summarize_tasks',
                  'status': 'completed',
                  'summary': '2 open tasks',
                  'data': <String, dynamic>{},
                },
              ],
              'proposals_created': 1,
              'proposals': <Map<String, dynamic>>[],
              'triggered_by': 'manual',
              'created_at': '2026-12-23T06:00:00Z',
            }),
            200,
          );
        }
        return http.Response(jsonEncode(<String, dynamic>{}), 200);
      });

      final controller = HomeController(
        apiClient: JarvisApiClient(storage: storage, httpClient: mockClient),
        onWorkspaceMutated: () => mutatedCount++,
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(_wrapHome(HomeScreen(controller: controller)));
      await tester.pumpAndSettle();

      final runBtn = find.byKey(const Key('home_routine_run_r-eve-1'));
      await tester.scrollUntilVisible(
        runBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(runBtn);
      await tester.pumpAndSettle();

      expect(runCalled, isTrue);
      expect(mutatedCount, greaterThanOrEqualTo(1));
      expect(
        find.byKey(const Key('home_routine_last_run_banner')),
        findsOneWidget,
      );
      expect(
        find.textContaining('2 open tasks reviewed'),
        findsOneWidget,
      );
      expect(find.textContaining('1 proposal'), findsOneWidget);
    },
  );

  testWidgets(
    'HomeScreen toggles routine enabled switch via PATCH and disables Run button when off',
    (WidgetTester tester) async {
      final storage = await _seededStorage();
      var enabled = true;
      Map<String, dynamic>? patchedBody;

      final mockClient = MockClient((http.Request request) async {
        final path = request.url.path;
        if (path == '/api/v1/dashboard/summary') {
          return http.Response(jsonEncode(_emptyDashboard()), 200);
        }
        if (path == '/api/v1/actions' || path == '/api/v1/llm-configs') {
          return http.Response(jsonEncode(<String, dynamic>{'items': []}), 200);
        }
        if (path == '/api/v1/routines') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                _routineJson(
                  id: 'r-tog-1',
                  name: 'Morning Kickoff',
                  slug: 'morning_kickoff',
                  isEnabled: enabled,
                ),
              ],
              'total': 1,
            }),
            200,
          );
        }
        if (path == '/api/v1/routines/presets') {
          return http.Response(jsonEncode(<String, dynamic>{'items': []}), 200);
        }
        if (request.method == 'PATCH' && path == '/api/v1/routines/r-tog-1') {
          patchedBody = jsonDecode(request.body) as Map<String, dynamic>;
          enabled = patchedBody?['is_enabled'] == true;
          return http.Response(
            jsonEncode(
              _routineJson(
                id: 'r-tog-1',
                name: 'Morning Kickoff',
                slug: 'morning_kickoff',
                isEnabled: enabled,
              ),
            ),
            200,
          );
        }
        return http.Response(jsonEncode(<String, dynamic>{}), 200);
      });

      final controller = HomeController(
        apiClient: JarvisApiClient(storage: storage, httpClient: mockClient),
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(_wrapHome(HomeScreen(controller: controller)));
      await tester.pumpAndSettle();

      final toggle = find.byKey(const Key('home_routine_toggle_r-tog-1'));
      await tester.scrollUntilVisible(
        toggle,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();

      expect(patchedBody?['is_enabled'], isFalse);
      final runBtn = tester.widget<ButtonStyleButton>(
        find.byKey(const Key('home_routine_run_r-tog-1')),
      );
      expect(runBtn.onPressed, isNull);
    },
  );

  testWidgets(
    'HomeScreen + New routine sheet validates input and creates custom routine at 360x800 light',
    (WidgetTester tester) async {
      final storage = await _seededStorage();
      Map<String, dynamic>? createdBody;
      final stored = <Map<String, dynamic>>[];

      final mockClient = MockClient((http.Request request) async {
        final path = request.url.path;
        if (path == '/api/v1/dashboard/summary') {
          return http.Response(jsonEncode(_emptyDashboard()), 200);
        }
        if (path == '/api/v1/actions' || path == '/api/v1/llm-configs') {
          return http.Response(jsonEncode(<String, dynamic>{'items': []}), 200);
        }
        if (request.method == 'GET' && path == '/api/v1/routines') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'items': stored,
              'total': stored.length,
            }),
            200,
          );
        }
        if (path == '/api/v1/routines/presets') {
          return http.Response(jsonEncode(<String, dynamic>{'items': []}), 200);
        }
        if (request.method == 'POST' && path == '/api/v1/routines') {
          createdBody = jsonDecode(request.body) as Map<String, dynamic>;
          final row = _routineJson(
            id: 'r-custom-1',
            name: createdBody!['name'].toString(),
            triggerType: createdBody!['trigger_type'].toString(),
            scheduleTime: createdBody!['schedule_time']?.toString(),
          );
          stored.add(row);
          return http.Response(jsonEncode(row), 201);
        }
        return http.Response(jsonEncode(<String, dynamic>{}), 200);
      });

      final controller = HomeController(
        apiClient: JarvisApiClient(storage: storage, httpClient: mockClient),
      );
      addTearDown(controller.dispose);

      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        _wrapHome(
          HomeScreen(controller: controller),
          theme: JarvisTheme.light(),
          size: const Size(360, 800),
        ),
      );
      await tester.pumpAndSettle();

      final newBtn = find.byKey(const Key('home_routines_new_btn'));
      await tester.scrollUntilVisible(
        newBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(newBtn);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('create_routine_name_field')),
        'Friday Pulse',
      );
      await tester.tap(
        find.byKey(const Key('create_routine_step_finance_check')),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('create_routine_submit_btn')));
      await tester.pumpAndSettle();

      expect(createdBody, isNotNull);
      expect(createdBody!['name'], 'Friday Pulse');
      final steps = (createdBody!['steps'] as List)
          .cast<Map<String, dynamic>>()
          .map((e) => e['step_type'])
          .toList();
      expect(steps, contains('summarize_tasks'));
      expect(steps, contains('finance_check'));
      expect(find.text('Friday Pulse'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'HomeScreen degrades gracefully when /api/v1/routines returns 503',
    (WidgetTester tester) async {
      final storage = await _seededStorage();

      final mockClient = MockClient((http.Request request) async {
        final path = request.url.path;
        if (path == '/api/v1/dashboard/summary') {
          return http.Response(jsonEncode(_emptyDashboard()), 200);
        }
        if (path == '/api/v1/actions' || path == '/api/v1/llm-configs') {
          return http.Response(jsonEncode(<String, dynamic>{'items': []}), 200);
        }
        if (path.startsWith('/api/v1/routines')) {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'error': <String, dynamic>{
                'code': 'SERVICE_UNAVAILABLE',
                'message': 'Routines temporarily unavailable',
              },
            }),
            503,
          );
        }
        return http.Response(jsonEncode(<String, dynamic>{}), 200);
      });

      final controller = HomeController(
        apiClient: JarvisApiClient(storage: storage, httpClient: mockClient),
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(_wrapHome(HomeScreen(controller: controller)));
      await tester.pumpAndSettle();

      expect(controller.errorMessage, isNull);
      expect(controller.routines, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Hold-out: _CreateRoutineSheet validates blank name and invalid HH:MM schedule time',
    (WidgetTester tester) async {
      final storage = await _seededStorage();
      var postCount = 0;
      Map<String, dynamic>? createdBody;

      final mockClient = MockClient((http.Request request) async {
        final path = request.url.path;
        if (path == '/api/v1/dashboard/summary') {
          return http.Response(jsonEncode(_emptyDashboard()), 200);
        }
        if (path == '/api/v1/actions' ||
            path == '/api/v1/llm-configs' ||
            path == '/api/v1/routines/presets') {
          return http.Response(jsonEncode(<String, dynamic>{'items': []}), 200);
        }
        if (request.method == 'GET' && path == '/api/v1/routines') {
          return http.Response(
            jsonEncode(<String, dynamic>{'items': [], 'total': 0}),
            200,
          );
        }
        if (request.method == 'POST' && path == '/api/v1/routines') {
          postCount++;
          createdBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode(
              _routineJson(
                id: 'r-sched-1',
                name: createdBody!['name'].toString(),
                triggerType: 'schedule',
                scheduleTime: createdBody!['schedule_time']?.toString(),
              ),
            ),
            201,
          );
        }
        return http.Response(jsonEncode(<String, dynamic>{}), 200);
      });

      final controller = HomeController(
        apiClient: JarvisApiClient(storage: storage, httpClient: mockClient),
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(_wrapHome(HomeScreen(controller: controller)));
      await tester.pumpAndSettle();

      final newBtn = find.byKey(const Key('home_routines_new_btn'));
      await tester.scrollUntilVisible(
        newBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(newBtn);
      await tester.pumpAndSettle();

      // Blank name rejected locally.
      await tester.tap(find.byKey(const Key('create_routine_submit_btn')));
      await tester.pumpAndSettle();
      expect(postCount, 0);

      // Scheduled mode with invalid time "25:99" rejected locally.
      await tester.enterText(
        find.byKey(const Key('create_routine_name_field')),
        'Morning Sync',
      );
      await tester.tap(find.widgetWithText(ChoiceChip, 'Scheduled'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('create_routine_schedule_time_field')),
        '25:99',
      );
      await tester.tap(find.byKey(const Key('create_routine_submit_btn')));
      await tester.pumpAndSettle();
      expect(postCount, 0);

      // Valid HH:MM submits cleanly.
      await tester.enterText(
        find.byKey(const Key('create_routine_schedule_time_field')),
        '09:15',
      );
      await tester.tap(find.byKey(const Key('create_routine_submit_btn')));
      await tester.pumpAndSettle();
      expect(postCount, 1);
      expect(createdBody?['trigger_type'], 'schedule');
      expect(createdBody?['schedule_time'], '09:15');
    },
  );

  test(
    'Hold-out: deleteRoutine removes item and concurrent runRoutine is blocked by synchronous guard',
    () async {
      final storage = await _seededStorage();
      final runCompleter = Completer<http.Response>();
      var runRequests = 0;
      var deleteCalled = false;

      final mockClient = MockClient((http.Request request) async {
        final path = request.url.path;
        if (path == '/api/v1/dashboard/summary') {
          return http.Response(jsonEncode(_emptyDashboard()), 200);
        }
        if (path == '/api/v1/actions' ||
            path == '/api/v1/llm-configs' ||
            path == '/api/v1/routines/presets') {
          return http.Response(jsonEncode(<String, dynamic>{'items': []}), 200);
        }
        if (request.method == 'GET' && path == '/api/v1/routines') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                _routineJson(id: 'r-conc-1', name: 'Concurrent Test'),
              ],
              'total': 1,
            }),
            200,
          );
        }
        if (request.method == 'POST' && path == '/api/v1/routines/r-conc-1/run') {
          runRequests++;
          return runCompleter.future;
        }
        if (request.method == 'DELETE' && path == '/api/v1/routines/r-conc-1') {
          deleteCalled = true;
          return http.Response('', 204);
        }
        return http.Response(jsonEncode(<String, dynamic>{}), 200);
      });

      final controller = HomeController(
        apiClient: JarvisApiClient(storage: storage, httpClient: mockClient),
      );
      addTearDown(controller.dispose);
      await controller.load();
      expect(controller.routines, hasLength(1));

      final firstRun = controller.runRoutine('r-conc-1', dryRun: true);
      final secondRun = await controller.runRoutine('r-conc-1', dryRun: true);
      expect(secondRun, isNull);

      runCompleter.complete(
        http.Response(
          jsonEncode(<String, dynamic>{
            'id': 'dry-run',
            'routine_id': 'r-conc-1',
            'status': 'completed',
            'summary_text': '[Dry run] Preview OK',
            'step_results': <Map<String, dynamic>>[],
            'proposals_created': 0,
            'proposals': <Map<String, dynamic>>[],
            'triggered_by': 'manual',
            'created_at': '2026-12-23T06:00:00Z',
          }),
          200,
        ),
      );
      final resolved = await firstRun;
      expect(runRequests, 1);
      expect(resolved?.summaryText, '[Dry run] Preview OK');

      final deleted = await controller.deleteRoutine('r-conc-1');
      expect(deleted, isTrue);
      expect(deleteCalled, isTrue);
      expect(controller.routines, isEmpty);
    },
  );

  test(
    'Hold-out: dryRun runRoutine sets lastRoutineRun without mutating workspace or reloading dashboard',
    () async {
      final storage = await _seededStorage();
      var dashboardFetches = 0;
      var mutatedCount = 0;

      final mockClient = MockClient((http.Request request) async {
        final path = request.url.path;
        if (path == '/api/v1/dashboard/summary') {
          dashboardFetches++;
          return http.Response(jsonEncode(_emptyDashboard()), 200);
        }
        if (path == '/api/v1/actions' ||
            path == '/api/v1/llm-configs' ||
            path == '/api/v1/routines' ||
            path == '/api/v1/routines/presets') {
          return http.Response(jsonEncode(<String, dynamic>{'items': []}), 200);
        }
        if (request.method == 'POST' && path == '/api/v1/routines/r-dry-1/run') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['dry_run'], isTrue);
          return http.Response(
            jsonEncode(<String, dynamic>{
              'id': 'dry-run',
              'routine_id': 'r-dry-1',
              'status': 'completed',
              'summary_text': 'Dry preview summary',
              'step_results': <Map<String, dynamic>>[],
              'proposals_created': 0,
              'proposals': <Map<String, dynamic>>[],
              'triggered_by': 'manual',
              'created_at': '2026-12-23T06:00:00Z',
            }),
            200,
          );
        }
        return http.Response(jsonEncode(<String, dynamic>{}), 200);
      });

      final controller = HomeController(
        apiClient: JarvisApiClient(storage: storage, httpClient: mockClient),
        onWorkspaceMutated: () => mutatedCount++,
      );
      addTearDown(controller.dispose);
      await controller.load();
      expect(dashboardFetches, 1);

      final result = await controller.runRoutine('r-dry-1', dryRun: true);
      expect(result, isNotNull);
      expect(controller.lastRoutineRun?.summaryText, 'Dry preview summary');
      expect(mutatedCount, 0);
      expect(dashboardFetches, 1);
    },
  );

  testWidgets(
    'HomeScreen delete routine dialog cancels safely and deletes on confirm at 360x800 light',
    (WidgetTester tester) async {
      final storage = await _seededStorage();
      var deleteCalls = 0;
      final stored = <Map<String, dynamic>>[
        _routineJson(
          id: 'r-del-1',
          name: 'Morning Kickoff',
          slug: 'morning_kickoff',
          isPreset: true,
        ),
      ];

      final mockClient = MockClient((http.Request request) async {
        final path = request.url.path;
        if (path == '/api/v1/dashboard/summary') {
          return http.Response(jsonEncode(_emptyDashboard()), 200);
        }
        if (path == '/api/v1/actions' || path == '/api/v1/llm-configs') {
          return http.Response(jsonEncode(<String, dynamic>{'items': []}), 200);
        }
        if (request.method == 'GET' && path == '/api/v1/routines') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'items': stored,
              'total': stored.length,
            }),
            200,
          );
        }
        if (path == '/api/v1/routines/presets') {
          return http.Response(
            jsonEncode(<String, dynamic>{'items': _samplePresets()}),
            200,
          );
        }
        if (request.method == 'DELETE' && path == '/api/v1/routines/r-del-1') {
          deleteCalls++;
          stored.removeWhere((item) => item['id'] == 'r-del-1');
          return http.Response('', 204);
        }
        return http.Response(jsonEncode(<String, dynamic>{}), 200);
      });

      final controller = HomeController(
        apiClient: JarvisApiClient(storage: storage, httpClient: mockClient),
      );
      addTearDown(controller.dispose);

      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        _wrapHome(
          HomeScreen(controller: controller),
          theme: JarvisTheme.light(),
          size: const Size(360, 800),
        ),
      );
      await tester.pumpAndSettle();

      final deleteBtn = find.byKey(const Key('home_routine_delete_r-del-1'));
      await tester.scrollUntilVisible(
        deleteBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(deleteBtn, findsOneWidget);

      // Cancel keeps routine intact.
      await tester.tap(deleteBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('delete_routine_dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('delete_routine_cancel_btn')));
      await tester.pumpAndSettle();
      expect(deleteCalls, 0);
      expect(find.text('Morning Kickoff'), findsOneWidget);

      // Confirm deletes routine and restores preset quick-install button.
      await tester.tap(deleteBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('delete_routine_confirm_btn')));
      await tester.pumpAndSettle();

      expect(deleteCalls, 1);
      expect(find.byKey(const Key('home_routine_delete_r-del-1')), findsNothing);
      expect(
        find.byKey(const Key('home_routine_install_morning_kickoff')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Deleting a routine clears stale lastRoutineRun banner for that routine',
    (WidgetTester tester) async {
      final storage = await _seededStorage();
      final stored = <Map<String, dynamic>>[
        _routineJson(id: 'r-banner-1', name: 'Evening Check'),
      ];

      final mockClient = MockClient((http.Request request) async {
        final path = request.url.path;
        if (path == '/api/v1/dashboard/summary') {
          return http.Response(jsonEncode(_emptyDashboard()), 200);
        }
        if (path == '/api/v1/actions' ||
            path == '/api/v1/llm-configs' ||
            path == '/api/v1/routines/presets') {
          return http.Response(jsonEncode(<String, dynamic>{'items': []}), 200);
        }
        if (request.method == 'GET' && path == '/api/v1/routines') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'items': stored,
              'total': stored.length,
            }),
            200,
          );
        }
        if (request.method == 'POST' && path == '/api/v1/routines/r-banner-1/run') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'id': 'run-b1',
              'routine_id': 'r-banner-1',
              'status': 'completed',
              'summary_text': 'Evening check done.',
              'step_results': <Map<String, dynamic>>[],
              'proposals_created': 0,
              'proposals': <Map<String, dynamic>>[],
              'triggered_by': 'manual',
              'created_at': '2026-12-23T08:00:00Z',
            }),
            200,
          );
        }
        if (request.method == 'DELETE' && path == '/api/v1/routines/r-banner-1') {
          stored.clear();
          return http.Response('', 204);
        }
        return http.Response(jsonEncode(<String, dynamic>{}), 200);
      });

      final controller = HomeController(
        apiClient: JarvisApiClient(storage: storage, httpClient: mockClient),
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(_wrapHome(HomeScreen(controller: controller)));
      await tester.pumpAndSettle();

      final runBtn = find.byKey(const Key('home_routine_run_r-banner-1'));
      await tester.scrollUntilVisible(
        runBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(runBtn);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('home_routine_last_run_banner')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('home_routine_delete_r-banner-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('delete_routine_confirm_btn')));
      await tester.pumpAndSettle();

      expect(controller.lastRoutineRun, isNull);
      expect(
        find.byKey(const Key('home_routine_last_run_banner')),
        findsNothing,
      );
    },
  );

  test(
    'Hold-out: deleting routine B preserves routine A banner and failed DELETE keeps routine intact',
    () async {
      final storage = await _seededStorage();
      final mockClient = MockClient((http.Request request) async {
        final path = request.url.path;
        if (path == '/api/v1/dashboard/summary') {
          return http.Response(jsonEncode(_emptyDashboard()), 200);
        }
        if (path == '/api/v1/actions' ||
            path == '/api/v1/llm-configs' ||
            path == '/api/v1/routines/presets') {
          return http.Response(jsonEncode(<String, dynamic>{'items': []}), 200);
        }
        if (request.method == 'GET' && path == '/api/v1/routines') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                _routineJson(id: 'r-a', name: 'Routine A'),
                _routineJson(id: 'r-b', name: 'Routine B'),
              ],
              'total': 2,
            }),
            200,
          );
        }
        if (request.method == 'POST' && path == '/api/v1/routines/r-a/run') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'id': 'run-a',
              'routine_id': 'r-a',
              'status': 'completed',
              'summary_text': 'Routine A ran.',
              'step_results': <Map<String, dynamic>>[],
              'proposals_created': 0,
              'proposals': <Map<String, dynamic>>[],
              'triggered_by': 'manual',
              'created_at': '2026-12-23T09:00:00Z',
            }),
            200,
          );
        }
        if (request.method == 'DELETE' && path == '/api/v1/routines/r-b') {
          return http.Response('', 204);
        }
        if (request.method == 'DELETE' && path == '/api/v1/routines/r-a') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'error': <String, dynamic>{
                'code': 'INTERNAL_ERROR',
                'message': 'Database busy',
              },
            }),
            500,
          );
        }
        return http.Response(jsonEncode(<String, dynamic>{}), 200);
      });

      final controller = HomeController(
        apiClient: JarvisApiClient(storage: storage, httpClient: mockClient),
      );
      addTearDown(controller.dispose);
      await controller.load();
      await controller.runRoutine('r-a', dryRun: true);
      expect(controller.lastRoutineRun?.routineId, 'r-a');

      // Deleting routine B preserves routine A's run banner.
      expect(await controller.deleteRoutine('r-b'), isTrue);
      expect(controller.routines.map((r) => r.id), <String>['r-a']);
      expect(controller.lastRoutineRun?.routineId, 'r-a');

      // Failed DELETE for routine A keeps routine A and its banner intact.
      expect(await controller.deleteRoutine('r-a'), isFalse);
      expect(controller.routines.map((r) => r.id), <String>['r-a']);
      expect(controller.lastRoutineRun?.routineId, 'r-a');
      expect(controller.errorMessage, 'Database busy');
    },
  );
}
