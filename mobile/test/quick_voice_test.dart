import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/background/proactive_sync_service.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/voice/voice_service.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/quick_voice/quick_voice_card.dart';
import 'package:jarvis_mobile/main.dart';

const _channel = MethodChannel('jarvis/quick_voice');

class _FakeVoice implements VoiceInteractionService {
  bool available = true;
  bool isListening = false;
  final List<String?> locales = [];
  late void Function(String words, bool isFinal) say;
  late void Function(String message) fail;

  @override
  Future<bool> initializeSpeech() async => available;

  @override
  Future<void> startListening({
    required void Function(String recognizedWords, bool finalResult) onResult,
    void Function(String message)? onError,
    void Function(bool listening)? onStatusChanged,
    String? localeId,
  }) async {
    isListening = true;
    locales.add(localeId);
    say = onResult;
    fail = onError!;
  }

  @override
  Future<void> stopListening() async => isListening = false;

  @override
  Future<void> cancelListening() async => isListening = false;

  @override
  Future<void> speak(
    String text, {
    String? languageCode,
    VoidCallback? onComplete,
  }) async => onComplete?.call();

  @override
  Future<void> stopSpeaking() async {}

  @override
  Future<void> dispose() async {}
}

class _Server {
  bool started = true;
  bool hasModel = true;

  /// Messages of a conversation from before, sent after a moment.
  bool hasEarlierConversation = false;
  final List<String> asked = [];
  final List<Map<String, dynamic>> tasks = [];

  Future<http.StreamedResponse> handle(
    http.BaseRequest request,
    http.ByteStream body,
  ) async {
    http.StreamedResponse reply(
      String text, {
      int status = 200,
      String type = 'application/json',
    }) => http.StreamedResponse(
      Stream.value(utf8.encode(text)),
      status,
      headers: {'content-type': type},
      request: request,
    );
    http.StreamedResponse json(Object value, [int status = 200]) =>
        reply(jsonEncode(value), status: status);

    if (!started) {
      throw http.ClientException('off');
    }
    final path = request.url.path;
    final text = await body.bytesToString();
    if (path.endsWith('/messages') && request.method == 'POST') {
      asked.add((jsonDecode(text) as Map)['content'] as String);
      if (!hasModel) {
        return json({
          'error': {
            'code': 'LLM_NOT_CONFIGURED',
            'message': 'No model is set up.',
          },
        }, 400);
      }
      return reply(
        'event: token\ndata: {"delta":"I will remind you."}\n\n'
        'event: action_proposal\ndata: {"proposal_id":"p1",'
        '"action_type":"create_reminder","risk_level":"3",'
        '"summary":"Pay rent","payload":{"title":"Pay rent"}}\n\n'
        'event: done\ndata: {}\n\n',
        type: 'text/event-stream',
      );
    }
    if (path == '/api/v1/tasks' && request.method == 'POST') {
      final task = <String, dynamic>{
        'id': 't${tasks.length}',
        'status': 'todo',
        'created_at': '2026-12-26T08:00:00Z',
        'updated_at': '2026-12-26T08:00:00Z',
        ...(jsonDecode(text) as Map).cast<String, dynamic>(),
      };
      tasks.add(task);
      return json(task, 201);
    }
    if (hasEarlierConversation && path.startsWith('/api/v1/conversations')) {
      final conversation = <String, dynamic>{
        'id': 'c0',
        'title': 'Earlier',
        'created_at': '2026-12-25T08:00:00Z',
        'updated_at': '2026-12-25T08:00:00Z',
      };
      await Future<void>.delayed(const Duration(seconds: 2));
      if (path == '/api/v1/conversations') {
        return json({
          'items': [conversation],
          'total': 1,
        });
      }
      return json({
        ...conversation,
        'messages': [
          {
            'id': 'm0',
            'conversation_id': 'c0',
            'role': 'assistant',
            'content': 'An earlier reply.',
            'created_at': '2026-12-25T08:00:00Z',
          },
        ],
      });
    }
    if (path == '/api/v1/conversations' && request.method == 'POST') {
      return json({
        'id': 'c1',
        'title': 'New',
        'created_at': '2026-12-26T08:00:00Z',
        'updated_at': '2026-12-26T08:00:00Z',
      }, 201);
    }
    if (path == '/api/v1/auth/me') {
      return json({'id': 'u1', 'username': 'owner', 'display_name': 'Owner'});
    }
    if (path == '/api/v1/preferences') {
      return json({'language': 'en', 'timezone': 'UTC'});
    }
    return json({'items': <Object>[], 'total': 0});
  }
}

void main() {
  late _FakeVoice voice;
  late _Server server;
  late MemoryTokenStorage storage;
  late AuthController auth;
  late List<String> calls;
  var requested = false;

  setUp(() {
    voice = _FakeVoice();
    server = _Server();
    calls = [];
    requested = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          calls.add(call.method);
          if (call.method == 'takeRequest') {
            final was = requested;
            requested = false;
            return was;
          }
          return call.method == 'leaveApp';
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  Future<void> open(WidgetTester tester, {bool signedIn = true}) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    storage = MemoryTokenStorage(
      initialServerMode: ServerMode.remote,
      initialServerUrl: 'http://127.0.0.1:1',
      initialAccessToken: signedIn ? 'a' : null,
      initialRefreshToken: signedIn ? 'r' : null,
    );
    final client = JarvisApiClient(
      storage: storage,
      httpClient: MockClient.streaming(server.handle),
    );
    auth = AuthController(
      apiClient: client,
      storage: storage,
      notificationScheduler: InMemoryReminderNotificationScheduler(),
      backgroundSyncScheduler: InMemoryBackgroundSyncScheduler(),
    );
    await tester.pumpWidget(
      JarvisApp(authController: auth, voiceService: voice),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> press(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(Key(key)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
  }

  String status(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('quick_voice_status'))).data!;

  testWidgets('a spoken request gets its reply and can be approved', (
    tester,
  ) async {
    await open(tester);
    expect(status(tester), 'Listening…');
    expect(voice.locales, ['id_ID']);

    voice.say('remind me to', false);
    await tester.pump();
    expect(find.text('“remind me to”'), findsOneWidget);
    expect(server.asked, isEmpty);

    voice.say('remind me to pay rent', true);
    await tester.pumpAndSettle();
    expect(server.asked, ['remind me to pay rent']);
    expect(status(tester), 'JARVIS');
    final sheet = find.byType(BottomSheet);
    expect(
      find.descendant(of: sheet, matching: find.text('Approve')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    await press(tester, 'quick_voice_done_button');
    expect(sheet, findsNothing);
    expect(calls.last, 'leaveApp');
  });

  testWidgets('words spoken while the app starts are sent once it runs', (
    tester,
  ) async {
    server.started = false;
    await open(tester);
    voice.say('buy milk', true);
    await tester.pumpAndSettle();
    // The app could not start, and the words are not lost.
    expect(status(tester), 'Not done');
    expect(find.text('“buy milk”'), findsOneWidget);
    expect(find.byKey(const Key('quick_voice_save_task_button')), findsNothing);
    expect(server.asked, isEmpty);

    server.started = true;
    unawaited(auth.bootstrap());
    await press(tester, 'quick_voice_again_button');
    voice.say('buy milk', true);
    await tester.pumpAndSettle();
    expect(server.asked, ['buy milk']);
  });

  testWidgets('an earlier reply is not shown as the answer', (tester) async {
    server.hasEarlierConversation = true;
    await open(tester);
    voice.say('remind me to pay rent', true);
    // The list of conversations is there, its messages are not.
    await tester.pump(const Duration(seconds: 2));
    final sheet = find.byType(BottomSheet);
    Finder inSheet(String text) =>
        find.descendant(of: sheet, matching: find.textContaining(text));
    expect(server.asked, isEmpty);
    expect(inSheet('An earlier reply.'), findsNothing);

    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(server.asked, ['remind me to pay rent']);
    expect(status(tester), 'JARVIS');
    expect(inSheet('An earlier reply.'), findsNothing);
    expect(inSheet('I will remind you.'), findsOneWidget);
    expect(inSheet('Approve'), findsWidgets);
  });

  testWidgets('without a model the words can be saved as a task', (
    tester,
  ) async {
    server.hasModel = false;
    await open(tester);
    voice.say('beli susu', true);
    await tester.pumpAndSettle();
    expect(status(tester), 'Not done');
    expect(find.text('No model is set up.'), findsWidgets);

    await press(tester, 'quick_voice_save_task_button');
    expect(status(tester), 'Saved as a task');
    expect(server.tasks.single['title'], 'beli susu');

    // A title has a limit; the full words go into the description.
    await press(tester, 'quick_voice_again_button');
    final long = 'kata ' * 80;
    voice.say(long, true);
    await tester.pumpAndSettle();
    await press(tester, 'quick_voice_save_task_button');
    expect((server.tasks.last['title'] as String).length, 255);
    expect(server.tasks.last['description'], long.trim());
    expect(tester.takeException(), isNull);
  });

  testWidgets('silence and a refused microphone are explained', (tester) async {
    await open(tester);
    voice.fail('error_speech_timeout');
    await tester.pump();
    expect(find.text('I did not hear anything.'), findsOneWidget);

    voice.available = false;
    await press(tester, 'quick_voice_again_button');
    expect(find.textContaining('Allow the microphone'), findsOneWidget);

    voice.available = true;
    await press(tester, 'quick_voice_again_button');
    expect(status(tester), 'Listening…');
    await press(tester, 'quick_voice_send_button');
    expect(find.text('I did not hear anything.'), findsOneWidget);
    expect(server.asked, isEmpty);
  });

  testWidgets('closing the sheet stops the microphone', (tester) async {
    await open(tester);
    expect(voice.isListening, isTrue);
    await tester.tapAt(const Offset(200, 40));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(voice.isListening, isFalse);
    expect(calls, isNot(contains('leaveApp')));
    voice.say('too late', true);
    await tester.pumpAndSettle();
    expect(server.asked, isEmpty);
  });

  testWidgets('a button pressed while the app is open starts again', (
    tester,
  ) async {
    requested = false;
    await open(tester);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);

    Future<void> pressTile() async {
      requested = true;
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        _channel.name,
        _channel.codec.encodeMethodCall(const MethodCall('requested')),
        (_) {},
      );
      await tester.pumpAndSettle();
    }

    await pressTile();
    expect(find.byType(BottomSheet), findsOneWidget);
    await pressTile();
    expect(find.byType(BottomSheet), findsOneWidget);
    voice.say('halo', true);
    await tester.pumpAndSettle();
    await press(tester, 'quick_voice_open_chat_button');
    expect(find.byType(BottomSheet), findsNothing);
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      2,
    );
  });

  testWidgets(
    'cancelling stays in the app unless the request came from outside',
    (tester) async {
      requested = false;
      await open(tester);
      await tester.pumpAndSettle();
      await press(tester, 'home_speak');
      expect(find.byType(BottomSheet), findsOneWidget);
      await press(tester, 'quick_voice_cancel_button');
      expect(find.byType(BottomSheet), findsNothing);
      expect(calls, isNot(contains('leaveApp')));

      requested = true;
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        _channel.name,
        _channel.codec.encodeMethodCall(const MethodCall('requested')),
        (_) {},
      );
      await tester.pumpAndSettle();
      await press(tester, 'quick_voice_cancel_button');
      expect(calls, contains('leaveApp'));
    },
  );

  testWidgets('nothing listens while signed out', (tester) async {
    await open(tester, signedIn: false);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(voice.isListening, isFalse);
  });

  testWidgets('the card explains the way by hand when a button fails', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: QuickVoiceCard())),
    );
    await press(tester, 'quick_voice_add_home');
    expect(calls.last, 'addToHomeScreen');
    expect(find.textContaining('Hold the JARVIS icon'), findsOneWidget);
  });

  for (final (answer, text) in [
    ('added', 'is in the quick settings now'),
    ('present', 'is already there'),
    ('manual', 'Edit the quick settings'),
    ('declined', null),
  ]) {
    testWidgets('the button for the quick settings says: $answer', (
      tester,
    ) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, (_) async => answer);
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: QuickVoiceCard())),
      );
      await press(tester, 'quick_voice_add_tile');
      expect(
        text == null ? find.byType(SnackBar) : find.textContaining(text),
        text == null ? findsNothing : findsOneWidget,
      );
    });
  }
}
