import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/background/proactive_sync_service.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/quick_voice/quick_voice_card.dart';
import 'package:jarvis_mobile/main.dart';
import 'package:jarvis_mobile/core/voice/speech_settings.dart';

import 'support/fake_assistant.dart';

const _channel = MethodChannel('jarvis/quick_voice');

void main() {
  late FakeVoice voice;
  late AssistantServer server;
  late MemoryTokenStorage storage;
  late AuthController auth;
  late List<String> calls;
  var requested = false;
  String? conversation;
  var hasChanges = false;

  setUp(() {
    voice = FakeVoice();
    server = AssistantServer();
    calls = [];
    requested = true;
    conversation = null;
    hasChanges = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          calls.add(call.method);
          if (call.method == 'takeRequest') {
            final was = requested;
            requested = false;
            return was;
          }
          if (call.method == 'takeConversation') {
            final was = conversation;
            conversation = null;
            return was;
          }
          if (call.method == 'takeChanges') {
            final was = hasChanges;
            hasChanges = false;
            return was;
          }
          return call.method == 'leaveApp';
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  Future<void> open(
    WidgetTester tester, {
    bool signedIn = true,
    String? speech,
  }) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    storage = MemoryTokenStorage(
      initialServerMode: ServerMode.remote,
      initialServerUrl: 'http://127.0.0.1:1',
      initialAccessToken: signedIn ? 'a' : null,
      initialRefreshToken: signedIn ? 'r' : null,
    );
    if (speech != null) {
      await storage.writeSpeech(speech);
    }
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

  Future<void> notify(WidgetTester tester) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(const MethodCall('requested')),
      (_) {},
    );
    await tester.pumpAndSettle();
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
    expect(status(tester), 'Approve or reject?');
    final sheet = find.byType(BottomSheet);
    expect(
      find.descendant(of: sheet, matching: find.text('Approve')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    await press(tester, 'quick_voice_done_button');
    expect(sheet, findsNothing);
  });

  testWidgets('listens for the chosen language and switches it', (
    tester,
  ) async {
    addTearDown(() => speechSettings.value = const SpeechSettings());
    await open(tester, speech: '{"language":"en"}');
    expect(voice.locales, ['en_US']);
    expect(find.text('EN'), findsOneWidget);
    await press(tester, 'quick_voice_speech_language');
    expect(voice.locales, ['en_US', 'id_ID']);
    expect(find.text('ID'), findsOneWidget);
    expect(SpeechSettings.parse(await storage.readSpeech()).language,
        SpeechLanguage.id);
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
    await press(tester, 'quick_voice_done_button');
    expect(voice.isListening, isFalse);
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
    expect(status(tester), 'Approve or reject?');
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
      await notify(tester);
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

  testWidgets('cancelling stays in the app, whatever button was pressed', (
    tester,
  ) async {
    requested = false;
    await open(tester);
    await tester.pumpAndSettle();
    await press(tester, 'home_speak');
    expect(find.byType(BottomSheet), findsOneWidget);
    await press(tester, 'quick_voice_cancel_button');
    expect(find.byType(BottomSheet), findsNothing);

    requested = true;
    await notify(tester);
    await press(tester, 'quick_voice_cancel_button');
    expect(find.byType(BottomSheet), findsNothing);
    expect(calls, isNot(contains('leaveApp')));
  });

  testWidgets('a conversation of the panel goes on in the app', (tester) async {
    server.hasEarlierConversation = true;
    requested = false;
    // The panel started the app, so it is there before the pages are.
    conversation = 'c0';
    await open(tester);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    int page() =>
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex;
    expect(page(), 2);
    expect(find.text('An earlier reply.'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);

    // The app was open behind it, on another page.
    await tester.tap(find.text('Today').last);
    await tester.pumpAndSettle();
    expect(page(), 0);
    conversation = 'c0';
    await notify(tester);
    await tester.pump(const Duration(seconds: 6));
    expect(page(), 2);
  });

  testWidgets('what the panel changed is loaded when the app comes back', (
    tester,
  ) async {
    requested = false;
    await open(tester);
    await tester.pumpAndSettle();
    int loads() =>
        server.calls.where((call) => call == 'GET /api/v1/tasks').length;
    void show() {
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
    }

    show();
    await tester.pumpAndSettle();
    final before = loads();
    hasChanges = true;
    show();
    await tester.pumpAndSettle();
    expect(loads(), greaterThan(before));
    expect(hasChanges, isFalse);

    final after = loads();
    show();
    await tester.pumpAndSettle();
    expect(loads(), after);
  });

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
