import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/background/proactive_sync_service.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/core/voice/voice_service.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

const _stamp = '2026-12-01T00:00:00Z';
const _editKey = Key('action_edit_result_p-1');
const _titleField = Key('task_title');

const _task = <String, dynamic>{
  'id': 't-1',
  'title': 'Buy milk',
  'status': 'todo',
  'priority': 'medium',
  'created_at': _stamp,
  'updated_at': _stamp,
};

const _executedAction = <String, dynamic>{
  'id': 'p-1',
  'action_type': 'create_task',
  'risk_level': '4',
  'payload': {'title': 'Buy milk'},
  'status': 'executed',
  'result': {'task_id': 't-1', 'task': _task},
  'can_undo': true,
  'created_at': _stamp,
  'updated_at': _stamp,
};

const _conversation = {'id': 'c-1', 'title': 'Groceries'};

class _Server {
  bool hasConversation = true;
  bool taskExists = true;
  bool failSave = false;
  Completer<void>? readGate;
  Completer<void>? saveGate;

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path.replaceFirst('/api/v1', '');
    http.Response json(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );
    http.Response error(int status, String message) => json({
      'error': {'code': 'FAILED', 'message': message, 'details': {}},
    }, status);
    http.Response list(List<Object> items) =>
        json({'items': items, 'total': items.length});

    if (path == '/dashboard/summary') {
      return json({'today_tasks': <Object>[], 'upcoming_reminders': <Object>[]});
    }
    if (path == '/actions') {
      return list([]);
    }
    if (path == '/tasks/t-1') {
      if (request.method == 'PATCH') {
        await saveGate?.future;
        final changes = jsonDecode(request.body) as Map<String, dynamic>;
        return failSave
            ? error(500, 'Disk is full')
            : json({..._task, ...changes});
      }
      await readGate?.future;
      return taskExists
          ? json({..._task, 'subtasks': <Object>[], 'reminders': <Object>[]})
          : error(404, 'Task not found');
    }
    if (path == '/conversations') {
      return list(hasConversation ? [_conversation] : []);
    }
    if (path == '/conversations/c-1' && request.method == 'GET') {
      return json({
        ..._conversation,
        'messages': [
          {
            'id': 'm-1',
            'role': 'assistant',
            'content': 'Done.',
            'actions': [_executedAction],
          },
        ],
      });
    }
    if (path == '/tasks' || path == '/reminders') {
      return list([]);
    }
    return error(404, 'Not found');
  }
}

class _Voice extends Fake implements VoiceInteractionService {
  void Function(String message)? error;

  @override
  Future<bool> initializeSpeech() async => true;

  @override
  Future<void> startListening({
    required void Function(String recognizedWords, bool finalResult) onResult,
    void Function(String message)? onError,
    void Function(bool listening)? onStatusChanged,
    String? localeId,
  }) async {
    error = onError;
  }

  @override
  Future<void> stopListening() async {}

  @override
  Future<void> cancelListening() async {}

  @override
  Future<void> stopSpeaking() async {}

  @override
  Future<void> dispose() async {}
}

void main() {
  late _Server server;
  late _Voice voice;
  late AuthController auth;

  setUp(() {
    server = _Server();
    voice = _Voice();
  });

  Future<void> open(WidgetTester tester) async {
    final storage = MemoryTokenStorage(
      initialServerUrl: 'http://192.168.1.5:8000',
      initialAccessToken: 'tok-1',
      initialRefreshToken: 'ref-1',
    );
    auth = AuthController(
      apiClient: JarvisApiClient(
        storage: storage,
        httpClient: MockClient(server.handle),
      ),
      storage: storage,
      notificationScheduler: InMemoryReminderNotificationScheduler(),
      backgroundSyncScheduler: InMemoryBackgroundSyncScheduler(),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: JarvisShell(authController: auth, voiceService: voice),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openChat(WidgetTester tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('nav_chat')));
    await tester.pumpAndSettle();
  }

  Future<void> tapKey(WidgetTester tester, Key key) async {
    await tester.ensureVisible(find.byKey(key));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(key));
    await tester.pumpAndSettle();
  }

  testWidgets('signing out while the task is read opens no form', (
    tester,
  ) async {
    await openChat(tester);
    server.readGate = Completer<void>();
    await tester.ensureVisible(find.byKey(_editKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_editKey));
    await tester.pump();
    await auth.logout();
    server.readGate!.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(_titleField), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('a task deleted elsewhere says so', (tester) async {
    server.taskExists = false;
    await openChat(tester);
    await tapKey(tester, _editKey);
    expect(find.text('This no longer exists.'), findsOneWidget);
    expect(find.byKey(_titleField), findsNothing);
  });

  testWidgets('a failed save keeps the old title on the strip', (tester) async {
    server.failSave = true;
    await openChat(tester);
    await tapKey(tester, _editKey);
    await tester.enterText(find.byKey(_titleField), 'Buy oat milk');
    await tapKey(tester, const Key('task_save'));
    expect(find.text('Disk is full'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Added task "Buy milk"'), findsOneWidget);
    expect(find.text('Added task "Buy oat milk"'), findsNothing);
  });

  testWidgets('a save that finishes after the form was closed shows its title', (
    tester,
  ) async {
    server.saveGate = Completer<void>();
    await openChat(tester);
    await tapKey(tester, _editKey);
    await tester.enterText(find.byKey(_titleField), 'Buy oat milk');
    await tester.tap(find.byKey(const Key('task_save')));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(_titleField), findsNothing);
    server.saveGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Added task "Buy oat milk"'), findsOneWidget);
  });

  testWidgets('an executed action fits a small screen with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await openChat(tester);
    await tapKey(tester, _editKey);
    await tester.enterText(find.byKey(_titleField), 'Unbreakable' * 12);
    await tester.pumpAndSettle();
    await tapKey(tester, const Key('task_save'));
    expect(find.text('Added task "${'Unbreakable' * 12}"'), findsOneWidget);
    await tapKey(tester, _editKey);
    expect(find.byKey(_titleField), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('chat fits a phone held sideways', (tester) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    server.hasConversation = false;
    await open(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.byIcon(LucideIcons.messageCircle),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('chat_input_field')), 'Go');
    await tester.pump();
    await tester.tap(find.byKey(const Key('chat_send_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat_error_banner')), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const Key('chat_send_button')).hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('voice banners fit a small screen with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    server.hasConversation = false;
    await open(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.byIcon(LucideIcons.messageCircle),
      ),
    );
    await tester.pumpAndSettle();
    final send = find.byKey(const Key('chat_send_button'));

    Future<void> expectFits() async {
      for (final inset in const [0.0, 260.0]) {
        tester.view.viewInsets = FakeViewPadding(bottom: inset);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(send.hitTestable(), findsOneWidget);
      }
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byKey(const Key('chat_mic_button')));
    await tester.pumpAndSettle();
    // A long draft makes the message field as tall as it can get.
    await tester.enterText(
      find.byKey(const Key('chat_input_field')),
      'Remind me to call the bank tomorrow. ' * 4,
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('chat_voice_listening_banner')),
      findsOneWidget,
    );
    await expectFits();

    voice.error!('The microphone stopped responding. ' * 8);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat_voice_error_banner')), findsOneWidget);
    await expectFits();

    await tester.ensureVisible(find.byTooltip('Dismiss'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Dismiss'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat_voice_error_banner')), findsNothing);
  });
}
