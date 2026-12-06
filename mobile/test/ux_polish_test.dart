import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/tasks/tasks_controller.dart';
import 'package:jarvis_mobile/features/tasks/tasks_screen.dart';
import 'package:jarvis_mobile/shared/widgets/action_cards.dart';

void main() {
  Future<void> setViewport(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  testWidgets(
    'ApprovalActionCard Edit dialog supports structured fields and JSON mode toggle while preserving extra keys',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      Map<String, dynamic>? approvedOverride;

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          darkTheme: JarvisTheme.dark(),
          themeMode: ThemeMode.dark,
          home: Scaffold(
            body: Center(
              child: ApprovalActionCard(
                proposalId: 'prop-edit-1',
                actionType: 'save_memory',
                riskLevel: '3',
                status: 'pending',
                title: 'Save preference memory',
                payload: const <String, dynamic>{
                  'category': 'profile',
                  'content': 'User prefers short morning briefings',
                  'tags': <String>['briefing'],
                },
                onApprove: () async {},
                onEditApprove: (edited) async {
                  approvedOverride = edited;
                },
                onReject: () async {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('action_edit_prop-edit-1')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('action_edit_mode_fields_prop-edit-1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('action_edit_mode_json_prop-edit-1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('action_edit_field_content_prop-edit-1')),
        findsOneWidget,
      );

      await tester.enterText(
        find.byKey(const Key('action_edit_field_content_prop-edit-1')),
        'User prefers concise bullet briefings',
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const Key('action_edit_mode_json_prop-edit-1')),
      );
      await tester.pumpAndSettle();

      final jsonField = tester.widget<TextField>(
        find.byKey(const Key('action_edit_payload_field_prop-edit-1')),
      );
      expect(
        jsonField.controller?.text,
        contains('User prefers concise bullet briefings'),
      );
      expect(jsonField.controller?.text, contains('"briefing"'));

      await tester.tap(
        find.byKey(const Key('action_edit_mode_fields_prop-edit-1')),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('action_edit_confirm_prop-edit-1')));
      await tester.pumpAndSettle();

      expect(approvedOverride, isNotNull);
      expect(
        approvedOverride!['content'],
        'User prefers concise bullet briefings',
      );
      expect(approvedOverride!['category'], 'profile');
      expect(approvedOverride!['tags'], <dynamic>['briefing']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Create Task sheet allows picking and submitting a custom due date and time',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      Map<String, dynamic>? capturedTaskBody;

      final storage = MemoryTokenStorage(
        initialServerUrl: 'https://jarvis.home.lan:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      final client = MockClient((request) async {
        if (request.url.path == '/api/v1/tasks' && request.method == 'GET') {
          return http.Response(
            jsonEncode({'items': <dynamic>[], 'total': 0}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/reminders' &&
            request.method == 'GET') {
          return http.Response(
            jsonEncode({'items': <dynamic>[], 'total': 0}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/tasks' && request.method == 'POST') {
          capturedTaskBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'id': 't-due-1',
              'user_id': 'u-1',
              'title': capturedTaskBody!['title'],
              'description': null,
              'status': 'todo',
              'priority': capturedTaskBody!['priority'] ?? 'medium',
              'due_at': capturedTaskBody!['due_at'],
              'project_tag': capturedTaskBody!['project_tag'],
              'parent_task_id': null,
              'created_at': '2026-12-06T08:00:00Z',
              'updated_at': '2026-12-06T08:00:00Z',
            }),
            201,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('Not Found', 404);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final controller = TasksController(
        apiClient: api,
        notificationScheduler: InMemoryReminderNotificationScheduler(),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          darkTheme: JarvisTheme.dark(),
          themeMode: ThemeMode.dark,
          home: Scaffold(body: TasksScreen(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('tasks_new_button')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('create_task_title_field')),
        'Prepare v0.1 release notes',
      );

      await tester.ensureVisible(
        find.byKey(const Key('create_task_pick_due_button')),
      );
      await tester.tap(find.byKey(const Key('create_task_pick_due_button')));
      await tester.pumpAndSettle();

      // Confirm default date in showDatePicker dialog
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      // Confirm default time in showTimePicker dialog
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('create_task_clear_due_button')),
        findsOneWidget,
      );

      await tester.ensureVisible(
        find.byKey(const Key('create_task_submit_button')),
      );
      await tester.tap(find.byKey(const Key('create_task_submit_button')));
      await tester.pumpAndSettle();

      expect(capturedTaskBody, isNotNull);
      expect(capturedTaskBody!['title'], 'Prepare v0.1 release notes');
      expect(capturedTaskBody!['due_at'], isA<String>());
      expect(
        DateTime.tryParse(capturedTaskBody!['due_at'] as String),
        isNotNull,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Create Reminder sheet supports picking a custom date and time',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      Map<String, dynamic>? capturedReminderBody;

      final storage = MemoryTokenStorage(
        initialServerUrl: 'https://jarvis.home.lan:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      final client = MockClient((request) async {
        if (request.url.path == '/api/v1/tasks' && request.method == 'GET') {
          return http.Response(
            jsonEncode({'items': <dynamic>[], 'total': 0}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/reminders' &&
            request.method == 'GET') {
          return http.Response(
            jsonEncode({'items': <dynamic>[], 'total': 0}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/api/v1/reminders' &&
            request.method == 'POST') {
          capturedReminderBody =
              jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'id': 'r-custom-1',
              'user_id': 'u-1',
              'task_id': null,
              'title': capturedReminderBody!['title'],
              'remind_at': capturedReminderBody!['remind_at'],
              'status': 'scheduled',
              'recurrence_rule': null,
              'created_at': '2026-12-06T08:00:00Z',
              'updated_at': '2026-12-06T08:00:00Z',
            }),
            201,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('Not Found', 404);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final controller = TasksController(
        apiClient: api,
        notificationScheduler: InMemoryReminderNotificationScheduler(),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          darkTheme: JarvisTheme.dark(),
          themeMode: ThemeMode.dark,
          home: Scaffold(body: TasksScreen(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('tasks_segment_reminders')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('tasks_new_button')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('create_reminder_title_field')),
        'Publish v0.1 tag',
      );

      await tester.ensureVisible(
        find.byKey(const Key('create_reminder_custom_chip')),
      );
      await tester.tap(find.byKey(const Key('create_reminder_custom_chip')));
      await tester.pumpAndSettle();

      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const Key('create_reminder_submit_button')),
      );
      await tester.tap(find.byKey(const Key('create_reminder_submit_button')));
      await tester.pumpAndSettle();

      expect(capturedReminderBody, isNotNull);
      expect(capturedReminderBody!['title'], 'Publish v0.1 tag');
      expect(capturedReminderBody!['remind_at'], isA<String>());
      expect(
        DateTime.tryParse(capturedReminderBody!['remind_at'] as String),
        isNotNull,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
