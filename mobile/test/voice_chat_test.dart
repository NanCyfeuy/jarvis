import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/core/voice/voice_service.dart';
import 'package:jarvis_mobile/features/chat/chat_controller.dart';
import 'package:jarvis_mobile/features/chat/chat_screen.dart';

class _FakeVoiceService implements VoiceInteractionService {
  _FakeVoiceService({this.speechAvailable = true});

  bool speechAvailable;
  int initCalls = 0;
  int startListeningCalls = 0;
  int stopListeningCalls = 0;
  int cancelListeningCalls = 0;
  int stopSpeakingCalls = 0;
  int disposeCalls = 0;
  final List<String> spokenTexts = <String>[];
  final List<String?> spokenLanguages = <String?>[];
  final List<String> events = <String>[];

  void Function(String recognizedWords, bool finalResult)? _onResult;
  void Function(String message)? _onError;
  void Function(bool listening)? _onStatusChanged;
  VoidCallback? _onSpeakComplete;
  bool _speaking = false;

  void emitTranscript(String words, {bool finalResult = false}) {
    _onResult?.call(words, finalResult);
    if (finalResult) {
      _onStatusChanged?.call(false);
    }
  }

  void emitSpeechError(String message) {
    _onError?.call(message);
    _onStatusChanged?.call(false);
  }

  void finishSpeaking() {
    if (!_speaking) {
      return;
    }
    _speaking = false;
    final cb = _onSpeakComplete;
    _onSpeakComplete = null;
    cb?.call();
  }

  @override
  Future<bool> initializeSpeech() async {
    initCalls++;
    events.add('init');
    return speechAvailable;
  }

  @override
  Future<void> startListening({
    required void Function(String recognizedWords, bool finalResult) onResult,
    void Function(String message)? onError,
    void Function(bool listening)? onStatusChanged,
    String? localeId,
  }) async {
    startListeningCalls++;
    events.add('startListening');
    _onResult = onResult;
    _onError = onError;
    _onStatusChanged = onStatusChanged;
    _onStatusChanged?.call(true);
  }

  @override
  Future<void> stopListening() async {
    stopListeningCalls++;
    events.add('stopListening');
    _onStatusChanged?.call(false);
  }

  @override
  Future<void> cancelListening() async {
    cancelListeningCalls++;
    events.add('cancelListening');
    _onStatusChanged?.call(false);
  }

  @override
  Future<void> speak(
    String text, {
    String? languageCode,
    VoidCallback? onComplete,
  }) async {
    spokenTexts.add(text);
    spokenLanguages.add(languageCode);
    events.add('speak');
    _speaking = true;
    _onSpeakComplete = onComplete;
  }

  @override
  Future<void> stopSpeaking() async {
    stopSpeakingCalls++;
    events.add('stopSpeaking');
    _speaking = false;
    _onSpeakComplete = null;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    events.add('dispose');
    _speaking = false;
  }
}

void main() {
  Future<void> setViewport(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  JarvisApiClient buildApiClient({
    required List<String> sentMessages,
    String assistantReply = 'Task **Beli kopi** dibuat untuk `09:00 WIB`.',
    List<Map<String, dynamic>>? initialMessages,
  }) {
    final storage = MemoryTokenStorage(
      initialServerUrl: 'https://jarvis.home.lan:8000',
      initialAccessToken: 'tok-1',
      initialRefreshToken: 'ref-1',
    );
    var messageCounter = 0;
    final mock = MockClient.streaming((request, bodyStream) async {
      final path = request.url.path;
      if (request.method == 'GET' && path == '/api/v1/conversations') {
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({
                'items': [
                  {
                    'id': 'conv-1',
                    'user_id': 'u-1',
                    'title': 'Voice Chat',
                    'last_message_at': '2026-12-21T09:00:00Z',
                    'created_at': '2026-12-21T09:00:00Z',
                    'updated_at': '2026-12-21T09:00:00Z',
                  },
                ],
                'total': 1,
              }),
            ),
          ),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (request.method == 'POST' && path == '/api/v1/conversations') {
        await bodyStream.bytesToString();
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({
                'id': 'conv-2',
                'user_id': 'u-1',
                'title': 'New Voice Chat',
                'last_message_at': '2026-12-21T09:05:00Z',
                'created_at': '2026-12-21T09:05:00Z',
                'updated_at': '2026-12-21T09:05:00Z',
              }),
            ),
          ),
          201,
          headers: {'content-type': 'application/json'},
        );
      }

      if (request.method == 'GET' && path == '/api/v1/conversations/conv-1') {
        return http.StreamedResponse(
          Stream.value(
            utf8.encode(
              jsonEncode({
                'id': 'conv-1',
                'user_id': 'u-1',
                'title': 'Voice Chat',
                'last_message_at': '2026-12-21T09:00:00Z',
                'created_at': '2026-12-21T09:00:00Z',
                'updated_at': '2026-12-21T09:00:00Z',
                'messages': initialMessages ?? <Map<String, dynamic>>[],
                'total_messages': (initialMessages ?? const []).length,
              }),
            ),
          ),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (request.method == 'POST' &&
          path == '/api/v1/conversations/conv-1/messages') {
        final rawBody = await bodyStream.bytesToString();
        final decoded = jsonDecode(rawBody) as Map<String, dynamic>;
        sentMessages.add((decoded['content'] ?? '').toString());
        messageCounter++;
        final aId = 'a-msg-$messageCounter';
        final uId = 'u-msg-$messageCounter';
        final ssePayload =
            'event: message_start\n'
            'data: {"conversation_id":"conv-1","user_message_id":"$uId","assistant_message_id":"$aId"}\n\n'
            'event: token\n'
            'data: ${jsonEncode({'delta': assistantReply})}\n\n'
            'event: done\n'
            'data: {"message_id":"$aId","usage":{"model":"gemini-3.5-flash-lite"}}\n\n';
        return http.StreamedResponse(
          Stream.value(utf8.encode(ssePayload)),
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      }

      return http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode({'detail': 'Not found'}))),
        404,
      );
    });

    return JarvisApiClient(storage: storage, httpClient: mock);
  }

  test('sanitizeTextForSpeech strips markdown symbols and normalizes whitespace', () {
    const raw =
        '### Daftar Tugas\n- **Beli kopi** jam `09:00`\n* Cek [dokumentasi](https://example.com) _segera_';
    final cleaned = sanitizeTextForSpeech(raw);
    expect(cleaned, isNot(contains('**')));
    expect(cleaned, isNot(contains('`')));
    expect(cleaned, isNot(contains('###')));
    expect(cleaned, isNot(contains('https://example.com')));
    expect(cleaned, contains('Beli kopi'));
    expect(cleaned, contains('09:00'));
    expect(cleaned, contains('dokumentasi'));
    expect(cleaned, contains('segera'));
  });

  testWidgets(
    'ChatScreen mic button streams live STT transcript into input and sends on tap',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final sent = <String>[];
      final voice = _FakeVoiceService(speechAvailable: true);
      final api = buildApiClient(sentMessages: sent);
      final controller = ChatController(apiClient: api, voiceService: voice);
      addTearDown(() {
        controller.dispose();
        api.close();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(body: ChatScreen(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('chat_mic_button')));
      await tester.pumpAndSettle();

      expect(voice.initCalls, 1);
      expect(voice.startListeningCalls, 1);
      expect(find.byKey(const Key('chat_voice_listening_banner')), findsOneWidget);

      voice.emitTranscript('Ingatkan saya beli kopi');
      await tester.pump();

      final field = tester.widget<TextField>(
        find.byKey(const Key('chat_input_field')),
      );
      expect(field.controller?.text, 'Ingatkan saya beli kopi');

      await tester.tap(find.byKey(const Key('chat_send_button')));
      await tester.pumpAndSettle();

      expect(voice.stopListeningCalls, greaterThanOrEqualTo(1));
      expect(sent, ['Ingatkan saya beli kopi']);
      expect(find.byKey(const Key('chat_voice_listening_banner')), findsNothing);
    },
  );

  testWidgets(
    'ChatScreen cancel voice button cancels STT and clears partial transcript',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final sent = <String>[];
      final voice = _FakeVoiceService(speechAvailable: true);
      final api = buildApiClient(sentMessages: sent);
      final controller = ChatController(apiClient: api, voiceService: voice);
      addTearDown(() {
        controller.dispose();
        api.close();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(body: ChatScreen(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('chat_mic_button')));
      await tester.pumpAndSettle();
      voice.emitTranscript('Salah dengar');
      await tester.pump();

      await tester.tap(find.byKey(const Key('chat_voice_cancel_button')));
      await tester.pumpAndSettle();

      expect(voice.cancelListeningCalls, 1);
      expect(find.byKey(const Key('chat_voice_listening_banner')), findsNothing);
      final field = tester.widget<TextField>(
        find.byKey(const Key('chat_input_field')),
      );
      expect(field.controller?.text, isEmpty);
      expect(sent, isEmpty);
    },
  );

  testWidgets(
    'ChatScreen surfaces clear error banner when mic is unavailable or denied',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final sent = <String>[];
      final voice = _FakeVoiceService(speechAvailable: false);
      final api = buildApiClient(sentMessages: sent);
      final controller = ChatController(apiClient: api, voiceService: voice);
      addTearDown(() {
        controller.dispose();
        api.close();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          home: Scaffold(body: ChatScreen(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('chat_mic_button')));
      await tester.pumpAndSettle();

      expect(voice.initCalls, 1);
      expect(voice.startListeningCalls, 0);
      expect(controller.isListening, isFalse);
      expect(find.byKey(const Key('chat_voice_error_banner')), findsOneWidget);
    },
  );

  testWidgets(
    'ChatScreen Listen button speaks assistant reply with sanitized text and toggles stop',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final sent = <String>[];
      final voice = _FakeVoiceService(speechAvailable: true);
      final api = buildApiClient(
        sentMessages: sent,
        initialMessages: [
          {
            'id': 'm-asst-1',
            'conversation_id': 'conv-1',
            'role': 'assistant',
            'content': 'Task **Beli kopi** dibuat untuk `09:00 WIB`.',
            'created_at': '2026-12-21T09:00:00Z',
          },
        ],
      );
      final controller = ChatController(apiClient: api, voiceService: voice);
      addTearDown(() {
        controller.dispose();
        api.close();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(body: ChatScreen(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();

      final speakBtn = find.byKey(const Key('chat_speak_button_m-asst-1'));
      expect(speakBtn, findsOneWidget);

      await tester.tap(speakBtn);
      await tester.pumpAndSettle();

      expect(voice.spokenTexts, hasLength(1));
      expect(voice.spokenTexts.single, isNot(contains('**')));
      expect(voice.spokenTexts.single, isNot(contains('`')));
      expect(voice.spokenTexts.single, contains('Beli kopi'));
      expect(controller.speakingMessageId, 'm-asst-1');

      await tester.tap(speakBtn);
      await tester.pumpAndSettle();

      expect(voice.stopSpeakingCalls, greaterThanOrEqualTo(1));
      expect(controller.speakingMessageId, isNull);
    },
  );

  testWidgets(
    'ChatScreen Auto-read toggle automatically speaks new assistant reply and stops on toggle off',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final sent = <String>[];
      final voice = _FakeVoiceService(speechAvailable: true);
      final api = buildApiClient(
        sentMessages: sent,
        assistantReply: 'Pengingat **Telepon Budi** siap.',
      );
      final controller = ChatController(apiClient: api, voiceService: voice);
      addTearDown(() {
        controller.dispose();
        api.close();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(body: ChatScreen(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();

      expect(controller.autoReadReplies, isFalse);
      await tester.tap(find.byKey(const Key('chat_auto_read_button')));
      await tester.pumpAndSettle();
      expect(controller.autoReadReplies, isTrue);

      await tester.enterText(
        find.byKey(const Key('chat_input_field')),
        'Ingatkan telepon Budi',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('chat_send_button')));
      await tester.pumpAndSettle();

      expect(voice.spokenTexts, hasLength(1));
      expect(voice.spokenTexts.single, contains('Telepon Budi'));
      expect(voice.spokenTexts.single, isNot(contains('**')));
      expect(controller.speakingMessageId, 'a-msg-1');

      await tester.tap(find.byKey(const Key('chat_auto_read_button')));
      await tester.pumpAndSettle();

      expect(controller.autoReadReplies, isFalse);
      expect(voice.stopSpeakingCalls, greaterThanOrEqualTo(1));
      expect(controller.speakingMessageId, isNull);
    },
  );

  testWidgets(
    'Starting STT stops active TTS and creating new conversation stops voice playback',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(390, 844));
      final sent = <String>[];
      final voice = _FakeVoiceService(speechAvailable: true);
      final api = buildApiClient(
        sentMessages: sent,
        initialMessages: [
          {
            'id': 'm-asst-2',
            'conversation_id': 'conv-1',
            'role': 'assistant',
            'content': 'Halo, ini balasan suara.',
            'created_at': '2026-12-21T09:00:00Z',
          },
        ],
      );
      final controller = ChatController(apiClient: api, voiceService: voice);
      addTearDown(() {
        controller.dispose();
        api.close();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: Scaffold(body: ChatScreen(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('chat_speak_button_m-asst-2')));
      await tester.pumpAndSettle();
      expect(controller.speakingMessageId, 'm-asst-2');

      await tester.tap(find.byKey(const Key('chat_mic_button')));
      await tester.pumpAndSettle();

      expect(controller.speakingMessageId, isNull);
      expect(controller.isListening, isTrue);
      final stopIdx = voice.events.lastIndexOf('stopSpeaking');
      final startIdx = voice.events.lastIndexOf('startListening');
      expect(stopIdx, greaterThanOrEqualTo(0));
      expect(stopIdx, lessThan(startIdx));

      await tester.tap(find.byKey(const Key('chat_new_button')));
      await tester.pumpAndSettle();

      expect(controller.isListening, isFalse);
      expect(controller.speakingMessageId, isNull);
    },
  );

  testWidgets(
    'Late STT finalResult after cancel or send does not repopulate input on 360x800',
    (WidgetTester tester) async {
      await setViewport(tester, const Size(360, 800));
      final sent = <String>[];
      final voice = _FakeVoiceService(speechAvailable: true);
      final api = buildApiClient(sentMessages: sent);
      final controller = ChatController(apiClient: api, voiceService: voice);
      addTearDown(() {
        controller.dispose();
        api.close();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          home: Scaffold(body: ChatScreen(controller: controller)),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('chat_mic_button')));
      await tester.pumpAndSettle();
      voice.emitTranscript('Pesan dibatalkan');
      await tester.pump();

      await tester.tap(find.byKey(const Key('chat_voice_cancel_button')));
      await tester.pumpAndSettle();

      // Simulate delayed Android SpeechRecognizer callback arriving after cancel.
      voice.emitTranscript('Pesan terlambat', finalResult: true);
      await tester.pump();

      final field = tester.widget<TextField>(
        find.byKey(const Key('chat_input_field')),
      );
      expect(field.controller?.text, isEmpty);
      expect(controller.isListening, isFalse);
    },
  );
}
