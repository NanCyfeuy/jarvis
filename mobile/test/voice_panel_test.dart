import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/background/proactive_sync_service.dart';
import 'package:jarvis_mobile/core/device/lock_device.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/core/voice/speech_settings.dart';
import 'package:jarvis_mobile/features/app_lock/app_lock.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/voice_panel/voice_panel_app.dart';

import 'support/fake_assistant.dart';

const _channel = MethodChannel('jarvis/voice_panel');
const _pin = '481902';

class _Phone extends LockDevice {
  @override
  Future<Duration?> timeSinceStart() async => const Duration(hours: 3);

  @override
  Future<void> hidePreview(bool isHidden) async {}

  @override
  Future<bool> hasPhoneLock() async => false;

  @override
  Future<bool> hasFingerprint() async => false;

  @override
  Future<PhoneAnswer> ask(
    String reason, {
    required bool fingerprintOnly,
  }) async => PhoneAnswer.refused;
}

void main() {
  late FakeVoice voice;
  late AssistantServer server;
  late MemoryTokenStorage storage;
  late AuthController auth;

  /// What the panel asked of its window.
  late List<MethodCall> window;
  List<String> asked() => [for (final call in window) call.method];

  setUp(() {
    voice = FakeVoice();
    server = AssistantServer()
      ..hasProposal = false
      ..reply = 'Done.';
    window = [];
    storage = MemoryTokenStorage(
      initialServerMode: ServerMode.remote,
      initialServerUrl: 'http://127.0.0.1:1',
      initialAccessToken: 'a',
      initialRefreshToken: 'r',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          window.add(call);
          return null;
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  AppLock createLock() =>
      AppLock(storage: storage, device: _Phone(), pinRounds: 2);

  Future<void> open(WidgetTester tester, {bool signedIn = true}) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (!signedIn) {
      await storage.clearTokens();
    }
    final lock = createLock();
    await lock.load();
    auth = AuthController(
      apiClient: JarvisApiClient(
        storage: storage,
        httpClient: MockClient.streaming(server.handle),
      ),
      storage: storage,
      notificationScheduler: InMemoryReminderNotificationScheduler(),
      backgroundSyncScheduler: InMemoryBackgroundSyncScheduler(),
      appLock: lock,
      isPanel: true,
    );
    await tester.pumpWidget(
      VoicePanelApp(authController: auth, voiceService: voice),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  /// Lets what is on its way arrive, without the time to close.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> press(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(Key(key)));
    await settle(tester);
  }

  Future<void> say(WidgetTester tester, String words) async {
    voice.say(words, true);
    await settle(tester);
  }

  Future<void> pressVoiceButton(WidgetTester tester) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      _channel.codec.encodeMethodCall(const MethodCall('requested')),
      (_) {},
    );
    await settle(tester);
  }

  String status(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('quick_voice_status'))).data!;

  Future<void> enterPin(WidgetTester tester, String pin) async {
    for (final digit in pin.split('')) {
      await tester.tap(find.byKey(Key('pin_$digit')));
      await tester.pump();
    }
    // The hash is made in another isolate.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await settle(tester);
  }

  testWidgets(
    'it listens while JARVIS still starts, and sends the words then',
    (tester) async {
      server.started = false;
      storage = _SlowStorage();
      await open(tester);
      expect(voice.isListening, isTrue);
      expect(find.byKey(const Key('quick_voice_starting')), findsOneWidget);
      voice.say('buy', false);
      await tester.pump();
      expect(find.text('“buy”'), findsOneWidget);
      await say(tester, 'buy milk');
      expect(server.asked, isEmpty);

      server.started = true;
      (storage as _SlowStorage).isReady.complete();
      await settle(tester);
      expect(server.asked, ['buy milk']);
      expect(find.text('Done.'), findsOneWidget);
    },
  );

  testWidgets('a finished reply closes the panel, and a touch holds it', (
    tester,
  ) async {
    await open(tester);
    await say(tester, 'how am I doing');
    expect(status(tester), 'JARVIS');
    // The app may show the same conversation.
    expect(asked(), ['noteChange']);

    await tester.pump(const Duration(seconds: 3));
    final finger = await tester.startGesture(
      tester.getCenter(find.text('Done.')),
    );
    await tester.pump(const Duration(seconds: 40));
    expect(asked(), isNot(contains('hide')));
    await finger.up();
    await tester.pump(const Duration(seconds: 5));
    expect(asked(), isNot(contains('hide')));
    await tester.pump(const Duration(seconds: 2));
    await settle(tester);
    expect(asked().sublist(1), ['hide', 'finish']);
  });

  testWidgets('it asks aloud before it does something, and hears the answer', (
    tester,
  ) async {
    server.hasProposal = true;
    voice.speaksLong = true;
    await open(tester);
    await say(tester, 'remind me to pay rent');
    expect(
      voice.spoken.single,
      'Done. Add the reminder “Pay rent”. Approve or reject?',
    );
    // It does not listen to itself.
    expect(voice.locales, hasLength(1));

    voice.finishSpeaking!();
    await settle(tester);
    expect(voice.locales, hasLength(2));
    expect(status(tester), 'Approve or reject?');
    await tester.pump(const Duration(seconds: 8));
    expect(asked(), isNot(contains('hide')));

    voice.say('approve', false);
    await settle(tester);
    expect(server.calls, isNot(contains('POST /api/v1/actions/p1/approve')));
    await say(tester, 'Approve.');
    expect(server.calls, contains('POST /api/v1/actions/p1/approve'));
    // It was an answer, not a message.
    expect(server.asked, ['remind me to pay rent']);
    expect(voice.spoken.last, 'Done.');
    voice.finishSpeaking!();
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    expect(asked(), contains('hide'));
  });

  testWidgets('approving what is done already asks for nothing', (tester) async {
    server.executes = true;
    await open(tester);
    await say(tester, 'milk');
    await press(tester, 'quick_voice_again_button');
    await say(tester, 'setuju');
    expect(server.asked, ['milk']);
    expect(voice.spoken.last, contains('Nothing waits for you'));

    // A question may be answered with the same word.
    server.reply = 'Shall I?';
    await press(tester, 'quick_voice_again_button');
    await say(tester, 'bread');
    await press(tester, 'quick_voice_again_button');
    await say(tester, 'yes');
    expect(server.asked, ['milk', 'bread', 'yes']);
  });

  testWidgets('a spoken refusal leaves it', (tester) async {
    server.hasProposal = true;
    await open(tester);
    await say(tester, 'remind me to pay rent');
    await say(tester, 'tidak');
    expect(server.calls, contains('POST /api/v1/actions/p1/reject'));
    expect(voice.spoken.last, 'All right, I leave it.');
  });

  testWidgets('an unclear answer is asked again once, and does nothing', (
    tester,
  ) async {
    server.hasProposal = true;
    await open(tester);
    await say(tester, 'remind me to pay rent');
    await say(tester, 'yes but at three');
    expect(voice.spoken.last, contains('Approve or reject?'));
    expect(voice.locales, hasLength(3));
    await say(tester, 'the weather is nice');
    expect(voice.spoken.last, contains('nothing was done'));
    expect(voice.locales, hasLength(3));
    expect(server.calls.where((call) => call.contains('/actions/p1')), isEmpty);
    expect(find.text('Approve'), findsOneWidget);
  });

  testWidgets('a deletion needs more than yes', (tester) async {
    server
      ..hasProposal = true
      ..proposalType = 'delete_task';
    await open(tester);
    await say(tester, 'delete the task');
    await say(tester, 'yes');
    expect(server.calls.where((call) => call.contains('/actions/p1')), isEmpty);
    expect(voice.spoken.last, contains('Say approve, or reject.'));
    await say(tester, 'yes, delete it');
    expect(server.calls, contains('POST /api/v1/actions/p1/approve'));
  });

  testWidgets('silence ends the listening and keeps the buttons', (
    tester,
  ) async {
    server.hasProposal = true;
    await open(tester);
    await say(tester, 'remind me to pay rent');
    expect(voice.isListening, isTrue);
    await tester.pump(const Duration(seconds: 13));
    expect(voice.isListening, isFalse);
    // Words that arrive later do nothing.
    await say(tester, 'approve');
    expect(server.calls.where((call) => call.contains('/actions/p1')), isEmpty);
    // Said after the button of the microphone, they count again.
    await press(tester, 'quick_voice_again_button');
    await say(tester, 'approve');
    expect(server.calls, contains('POST /api/v1/actions/p1/approve'));
    expect(server.asked, hasLength(1));
  });

  testWidgets('a button ends the question and the microphone', (tester) async {
    server.hasProposal = true;
    await open(tester);
    await say(tester, 'remind me to pay rent');
    expect(voice.isListening, isTrue);
    await tester.tap(find.text('Reject'));
    await settle(tester);
    expect(voice.isListening, isFalse);
    expect(server.calls, contains('POST /api/v1/actions/p1/reject'));
    await say(tester, 'approve');
    expect(server.calls, isNot(contains('POST /api/v1/actions/p1/approve')));
  });

  testWidgets('a tap ends the voice, also on its button', (tester) async {
    server.hasProposal = true;
    voice.speaksLong = true;
    await open(tester);
    await say(tester, 'remind me to pay rent');
    expect(find.byTooltip('Stop'), findsOneWidget);
    await tester.tap(find.byTooltip('Stop'));
    await settle(tester);
    expect(find.byTooltip('Listen'), findsOneWidget);
    expect(voice.spoken, hasLength(1));
    // Who ends it does not want to answer by voice.
    expect(voice.locales, hasLength(1));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byTooltip('Listen'));
    await settle(tester);
    expect(voice.spoken.last, 'Done.');
  });

  testWidgets('closing the panel while it waits for an answer ends that', (
    tester,
  ) async {
    server.hasProposal = true;
    await open(tester);
    await say(tester, 'remind me to pay rent');
    await tester.tapAt(const Offset(200, 40));
    await settle(tester);
    expect(voice.isListening, isFalse);
    await say(tester, 'approve');
    expect(server.calls, isNot(contains('POST /api/v1/actions/p1/approve')));
  });

  testWidgets('it stays silent when that was chosen', (tester) async {
    server.hasProposal = true;
    await storage.writeSpeech(
      const SpeechSettings(replies: SpokenReplies.never).encode(),
    );
    await open(tester);
    await say(tester, 'remind me to pay rent');
    expect(voice.spoken, isEmpty);
    expect(voice.isListening, isFalse);
    expect(voice.locales, hasLength(1));
  });

  testWidgets('it stays while it speaks, and when it asks something', (
    tester,
  ) async {
    voice.speaksLong = true;
    await open(tester);
    await say(tester, 'one');
    expect(voice.spoken, ['Done.']);
    await tester.pump(const Duration(minutes: 1));
    expect(asked(), isNot(contains('hide')));

    voice.speaksLong = false;
    server.reply = 'Which one?';
    await press(tester, 'quick_voice_again_button');
    await say(tester, 'two');
    await tester.pump(const Duration(minutes: 1));
    expect(asked(), isNot(contains('hide')));

    server.reply = 'Good.';
    await press(tester, 'quick_voice_again_button');
    await say(tester, 'three');
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
    expect(asked(), contains('hide'));
  });

  test('a longer reply stays longer, within limits', () {
    Duration delay(int length) => closingDelay(length, wasSpoken: false);
    expect(delay(5), const Duration(seconds: 6));
    expect(delay(200), const Duration(seconds: 16));
    expect(delay(5000), const Duration(seconds: 30));
    expect(closingDelay(5000, wasSpoken: true), const Duration(seconds: 4));
  });

  testWidgets(
    'an approval waits for the user and brings the phone up to date',
    (tester) async {
      server.hasProposal = true;
      await open(tester);
      await say(tester, 'remind me to pay rent');
      await tester.pump(const Duration(minutes: 1));
      expect(asked(), isNot(contains('hide')));

      server.calls.clear();
      window.clear();
      await tester.tap(find.text('Approve'));
      await settle(tester);
      expect(server.calls, contains('POST /api/v1/actions/p1/approve'));
      // Alarms and widgets follow from these also while the app is closed.
      for (final path in ['tasks', 'reminders', 'classes', 'habits', 'focus']) {
        expect(server.calls, contains('GET /api/v1/$path'));
      }
      expect(window.first.method, 'noteChange');
      expect(find.text('Approve'), findsNothing);

      await tester.pump(const Duration(seconds: 12));
      await settle(tester);
      expect(asked().sublist(asked().length - 2), ['hide', 'finish']);
    },
  );

  testWidgets('what was done can be undone there', (tester) async {
    server.executes = true;
    await open(tester);
    await say(tester, 'add milk to my list');
    await press(tester, 'action_undo_p1');
    expect(server.calls, contains('POST /api/v1/actions/p1/undo'));
    expect(find.byKey(const Key('action_undo_p1')), findsNothing);
  });

  testWidgets('a press outside and Back close it and stop the microphone', (
    tester,
  ) async {
    await open(tester);
    await tester.tapAt(const Offset(200, 40));
    expect(voice.isListening, isFalse);
    await settle(tester);
    expect(asked(), ['hide', 'finish']);
    voice.say('too late', true);
    await settle(tester);
    expect(server.asked, isEmpty);

    await pressVoiceButton(tester);
    expect(voice.isListening, isTrue);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(voice.isListening, isFalse);
    expect(asked(), ['hide', 'finish', 'hide', 'finish']);
  });

  testWidgets('a request on its way is finished before the panel ends', (
    tester,
  ) async {
    server.holds = Completer();
    await open(tester);
    await say(tester, 'add milk to my list');
    expect(status(tester), 'Asking JARVIS…');
    await tester.tapAt(const Offset(200, 40));
    await settle(tester);
    expect(asked(), ['hide']);

    server.holds!.complete();
    await settle(tester);
    expect(asked(), ['hide', 'noteChange', 'finish']);
    // Nobody is there to hear it.
    expect(voice.spoken, isEmpty);
  });

  testWidgets('a new press while it ends starts anew', (tester) async {
    server.holds = Completer();
    await open(tester);
    await say(tester, 'first');
    await tester.tapAt(const Offset(200, 40));
    await settle(tester);

    await pressVoiceButton(tester);
    expect(voice.isListening, isTrue);
    server.holds!.complete();
    await settle(tester);
    expect(asked(), isNot(contains('finish')));
    await say(tester, 'second');
    expect(server.asked, ['first', 'second']);
  });

  group('with the app lock', () {
    setUp(() async {
      final lock = createLock();
      await lock.load();
      await lock.usePin(_pin);
    });

    testWidgets('nothing is heard or shown before the PIN', (tester) async {
      await open(tester);
      expect(voice.locales, isEmpty);
      expect(find.byKey(const Key('quick_voice_status')), findsNothing);
      expect(find.byKey(const Key('pin_1')), findsOneWidget);
      expect(tester.takeException(), isNull);

      await enterPin(tester, '000000');
      expect(voice.locales, isEmpty);
      await enterPin(tester, _pin);
      expect(voice.isListening, isTrue);

      // Put away and asked for again, it is as closed as at first.
      await tester.tapAt(const Offset(200, 40));
      await settle(tester);
      await pressVoiceButton(tester);
      expect(voice.isListening, isFalse);
      expect(find.byKey(const Key('pin_1')), findsOneWidget);
    });

    testWidgets('JARVIS opens without a conversation, and with its own lock', (
      tester,
    ) async {
      await open(tester);
      await tester.tap(find.textContaining('Forgot'));
      await settle(tester);
      final call = window.firstWhere((call) => call.method == 'openApp');
      expect(call.arguments, isNull);
      expect(voice.locales, isEmpty);
    });

    testWidgets('wrong tries in the panel count in the app', (tester) async {
      final app = createLock();
      await app.load();
      await open(tester);
      for (var i = 0; i < 5; i++) {
        await enterPin(tester, '000000');
      }
      final wait = await app.waitLeft();
      expect(wait, greaterThan(Duration.zero));
      expect(wait, await auth.appLock.waitLeft());
    });
  });

  testWidgets('the conversation goes on in JARVIS', (tester) async {
    await open(tester);
    await say(tester, 'how am I doing');
    expect(find.text('Open in JARVIS'), findsOneWidget);
    await press(tester, 'quick_voice_open_chat_button');
    expect(asked(), containsAllInOrder(['openApp', 'hide', 'finish']));
    expect(
      window.firstWhere((call) => call.method == 'openApp').arguments,
      'c1',
    );
  });

  testWidgets('every problem says what to do', (tester) async {
    voice.available = false;
    await open(tester);
    expect(find.textContaining('Allow the microphone'), findsOneWidget);
    await press(tester, 'quick_voice_settings_button');
    expect(asked().first, 'openSettings');

    voice.available = true;
    await pressVoiceButton(tester);
    voice.fail('error_speech_timeout');
    await tester.pump();
    expect(find.text('I did not hear anything.'), findsOneWidget);
    expect(find.byKey(const Key('quick_voice_settings_button')), findsNothing);

    server.hasModel = false;
    await press(tester, 'quick_voice_again_button');
    await say(tester, 'beli susu');
    expect(
      find.textContaining('Open JARVIS, then Settings and AI model'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('quick_voice_open_chat_button')), findsOne);
    await press(tester, 'quick_voice_save_task_button');
    expect(server.tasks.single['title'], 'beli susu');
    await tester.pump(const Duration(seconds: 7));
    await settle(tester);
    expect(asked().last, 'finish');
  });

  testWidgets('a phone without internet is told so', (tester) async {
    server.streamError =
        '{"code":"LLM_PROVIDER_ERROR","message":"x","reason":"network"}';
    await open(tester);
    await say(tester, 'halo');
    // Leaving a stream before its end takes a real moment.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await settle(tester);
    expect(status(tester), 'Not done');
    expect(find.textContaining('Check the internet connection'), findsOne);
  });

  testWidgets('without a sign-in it leads to JARVIS', (tester) async {
    await open(tester, signedIn: false);
    await settle(tester);
    expect(voice.isListening, isFalse);
    expect(find.textContaining('Open JARVIS to sign in'), findsOneWidget);
    await press(tester, 'quick_voice_open_app_button');
    expect(asked().first, 'openApp');
  });

  testWidgets('with a screen reader it closes only by hand', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await open(tester);
    await say(tester, 'how am I doing');
    await tester.pump(const Duration(minutes: 2));
    expect(asked(), isNot(contains('hide')));
    expect(find.bySemanticsLabel('Close'), findsWidgets);
  });

  for (final (name, size, text, display) in const [
    ('small phone', Size(320, 568), 2.0, DisplaySize.extraLarge),
    ('landscape', Size(740, 340), 1.0, DisplaySize.large),
    ('landscape with large text', Size(740, 340), 2.0, DisplaySize.extraLarge),
    ('small display size', Size(412, 915), 1.0, DisplaySize.medium),
  ]) {
    testWidgets('it fits: $name', (tester) async {
      server
        ..hasProposal = true
        ..reply = 'A longer reply with several words. ' * 12;
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester);
      auth.setDisplaySize(display);
      tester.view.physicalSize = size;
      await settle(tester);
      expect(tester.takeException(), isNull);
      await say(tester, 'remind me to pay rent');
      expect(tester.takeException(), isNull);
      final panel = tester.getRect(find.byKey(const Key('voice_panel')));
      expect(panel.top, greaterThanOrEqualTo(16));
      await tester.ensureVisible(find.text('Approve'));
      await tester.ensureVisible(find.text('Open in JARVIS'));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the panel reads which language is spoken', (tester) async {
    addTearDown(() => speechSettings.value = const SpeechSettings());
    await storage.writeSpeech('{"language":"en"}');
    await open(tester);
    expect(voice.locales, ['en_US']);
  });
}

/// A server that takes its time to start.
class _SlowStorage extends MemoryTokenStorage {
  _SlowStorage()
    : super(
        initialServerMode: ServerMode.remote,
        initialServerUrl: 'http://127.0.0.1:1',
        initialAccessToken: 'a',
        initialRefreshToken: 'r',
      );
  final isReady = Completer<void>();

  @override
  Future<ServerMode?> readServerMode() async {
    await isReady.future;
    return super.readServerMode();
  }
}
