import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/finance/finance_ui.dart' show QuietBar;
import 'package:jarvis_mobile/features/tasks/task_row.dart';
import 'package:jarvis_mobile/features/tasks/tasks_controller.dart';
import 'package:jarvis_mobile/shared/widgets/app_ui.dart';

import 'support/task_server.dart';

void main() {
  late TaskServer server;
  late TasksController controller;

  Future<void> open(
    WidgetTester tester, {
    int done = 2,
    bool disableAnimations = false,
  }) async {
    server = TaskServer()..addTask('t-1', {'title': 'Report'});
    for (var i = 0; i < 5; i++) {
      server.addTask('s-$i', {
        'parent_task_id': 't-1',
        'status': i < done ? 'done' : 'todo',
      });
    }
    controller = TasksController(
      apiClient: JarvisApiClient(
        storage: MemoryTokenStorage(
          initialServerUrl: 'https://jarvis.home.lan:8000',
          initialAccessToken: 'tok-1',
          initialRefreshToken: 'ref-1',
        ),
        httpClient: MockClient(server.handle),
      ),
      notificationScheduler: InMemoryReminderNotificationScheduler(),
    );
    addTearDown(controller.dispose);
    await controller.load();
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(disableAnimations: disableAnimations),
          child: child!,
        ),
        home: Scaffold(
          body: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => TaskRow(
              controller: controller,
              task: controller.taskById('t-1')!,
            ),
          ),
        ),
      ),
    );
  }

  CircleMarkPainter ring(WidgetTester tester) => tester
      .widgetList<CustomPaint>(find.byType(CustomPaint))
      .map((paint) => paint.painter)
      .whereType<CircleMarkPainter>()
      .single;

  Future<void> tick(WidgetTester tester, String stepId) async {
    await tester.runAsync(
      () => controller.updateTask(stepId, {'status': 'done'}),
    );
    await tester.pump();
  }

  for (final done in [0, 2, 5]) {
    testWidgets('the ring shows $done of 5 steps without moving', (
      tester,
    ) async {
      await open(tester, done: done);

      expect(ring(tester).share, done / 5);
      expect(ring(tester).pulse, closeTo(0, 0.001));
      expect(tester.hasRunningAnimations, isFalse);
    });
  }

  testWidgets('the ring grows after a tick and stops at its new part', (
    tester,
  ) async {
    await open(tester);

    await tick(tester, 's-2');
    await tester.pump(const Duration(milliseconds: 100));
    expect(ring(tester).share, greaterThan(0.4));
    expect(ring(tester).share, lessThan(0.6));

    await tester.pump(const Duration(milliseconds: 200));
    expect(ring(tester).share, 0.6);
    await tester.pumpAndSettle();
  });

  testWidgets('a full ring pulses once', (tester) async {
    await open(tester, done: 4);

    await tick(tester, 's-4');
    await tester.pump(const Duration(milliseconds: 60));
    expect(ring(tester).pulse, greaterThan(0.2));

    await tester.pumpAndSettle();
    expect(ring(tester).pulse, closeTo(0, 0.001));
  });

  testWidgets('the ring shows the end at once without animations', (
    tester,
  ) async {
    await open(tester, disableAnimations: true);

    await tick(tester, 's-2');

    expect(ring(tester).share, 0.6);
  });

  testWidgets('the ring stays when saving fails', (tester) async {
    await open(tester);
    server.failWrites = true;

    await tick(tester, 's-2');
    await tester.pumpAndSettle();

    expect(ring(tester).share, 0.4);
  });

  testWidgets('a touch on the ring changes the status, and it has a label', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await open(tester, done: 5);

    expect(
      find.bySemanticsLabel(RegExp('5 of 5 steps done')),
      findsOneWidget,
    );
    // Every step ticked does not finish the task.
    expect(ring(tester).done, 0);

    await tester.tap(find.byKey(const Key('task_status_t-1')));
    await tester.pumpAndSettle();

    expect(server.writesOf('PATCH', '/api/v1/tasks/t-1'), [
      {'status': 'in_progress'},
    ]);
    expect(ring(tester).half, 1);
    semantics.dispose();
  });

  testWidgets('a bar moves to its new value', (tester) async {
    Future<void> show(double part) => tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        home: Scaffold(body: QuietBar(part: part)),
      ),
    );
    double value() => tester
        .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
        .value!;

    await show(0.2);
    expect(value(), 0.2);

    await show(0.8);
    await tester.pump(const Duration(milliseconds: 100));
    expect(value(), greaterThan(0.2));
    expect(value(), lessThan(0.8));

    await tester.pumpAndSettle();
    expect(value(), 0.8);
  });
}
