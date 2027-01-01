import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/core/vision/vision_image_picker.dart';
import 'package:jarvis_mobile/core/voice/speech_settings.dart';
import 'package:jarvis_mobile/features/chat/chat_controller.dart';
import 'package:jarvis_mobile/features/chat/chat_photos.dart';
import 'package:jarvis_mobile/features/chat/chat_screen.dart';

import 'support/fake_assistant.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

class _Picker extends VisionImagePicker {
  @override
  Future<PickedVisionImage?> pickImage(VisionImageSource source) async =>
      PickedVisionImage(
        bytes: Uint8List.fromList(_png),
        mimeType: 'image/png',
        fileName: 'a.png',
      );

  @override
  Future<List<PickedVisionImage>> pickImages({required int limit}) async => [
    for (var i = 0; i < min(limit, 2); i++)
      (await pickImage(VisionImageSource.gallery))!,
  ];
}

void main() {
  late AssistantServer server;
  late FakeVoice voice;
  late ChatController chat;

  /// The IDs of the messages that were sent, and those that were stopped.
  late List<String> sent;
  late List<String> stopped;
  late List<Map<String, dynamic>> bodies;
  late List<String> titles;

  /// How often the server does not know the message that is stopped.
  late int unknown;
  late bool stopRemoves;

  setUp(() {
    server = AssistantServer()..hasProposal = false;
    voice = FakeVoice();
    sent = [];
    stopped = [];
    bodies = [];
    titles = [];
    unknown = 0;
    stopRemoves = true;
  });
  tearDown(() => speechSettings.value = const SpeechSettings());

  Future<http.StreamedResponse> handle(
    http.BaseRequest request,
    http.ByteStream body,
  ) async {
    final path = request.url.path;
    http.StreamedResponse json(Object value, [int status = 200]) =>
        http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode(value))),
          status,
          headers: {'content-type': 'application/json'},
        );
    if (path.endsWith('/stop')) {
      stopped.add(path.split('/').reversed.elementAt(1));
      return stopped.length <= unknown
          ? json({
              'error': {'code': 'MESSAGE_NOT_FOUND', 'message': 'no'},
            }, 404)
          : json({'removed': stopRemoves});
    }
    final bytes = await body.toBytes();
    if (request.method == 'PATCH') {
      titles.add((jsonDecode(utf8.decode(bytes)) as Map)['title'] as String);
      return json({
        'id': 'c1',
        'title': titles.last,
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
    }
    if (request.url.queryParameters['q'] case final words?) {
      return json({
        'items': [
          if (words == 'thesis') {'id': 'c9', 'title': 'Thesis plan'},
        ],
        'total': 1,
      });
    }
    if (path.contains('/images/')) {
      return http.StreamedResponse(Stream.value(_png), 200);
    }
    if (path.endsWith('/messages')) {
      final data = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      sent.add('${data['message_id']}');
      bodies.add(data);
    }
    return server.handle(request, http.ByteStream.fromBytes(bytes));
  }

  Future<void> open(WidgetTester tester, {double scale = 1}) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    chat = ChatController(
      apiClient: JarvisApiClient(
        storage: MemoryTokenStorage(
          initialServerUrl: 'http://127.0.0.1:1',
          initialAccessToken: 'a',
          initialRefreshToken: 'r',
        ),
        httpClient: MockClient.streaming(handle),
      ),
      voiceService: voice,
      visionPicker: _Picker(),
      preferredLanguageGetter: () => 'en',
    );
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.dark(),
        home: Scaffold(body: ChatScreen(controller: chat)),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(Key(key)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> type(WidgetTester tester, String words) async {
    await tester.enterText(find.byKey(const Key('chat_input_field')), words);
    await tester.pump();
  }

  String field(WidgetTester tester) => tester
      .widget<TextField>(find.byKey(const Key('chat_input_field')))
      .controller!
      .text;

  testWidgets('what is said is sent when the user stops speaking', (
    tester,
  ) async {
    await open(tester);
    await press(tester, 'chat_mic_button');
    final say = voice.say;
    say('buy', false);
    await tester.pump();
    expect(field(tester), 'buy');
    expect(server.asked, isEmpty);
    say('buy milk', true);
    // Some phones tell the end twice.
    say('buy milk', true);
    await tester.pumpAndSettle();
    expect(server.asked, ['buy milk']);
    expect(field(tester), isEmpty);
    expect(voice.spoken, ['I will remind you.']);
  });

  testWidgets('silence and a cancelled recording send nothing', (tester) async {
    await open(tester);
    await press(tester, 'chat_mic_button');
    voice.say('', true);
    await tester.pumpAndSettle();
    await press(tester, 'chat_mic_button');
    voice.say('buy', false);
    await tester.pump();
    await press(tester, 'chat_voice_cancel_button');
    voice.say('buy milk', true);
    await tester.pumpAndSettle();
    expect(server.asked, isEmpty);
    expect(field(tester), isEmpty);
  });

  testWidgets('a message is taken back while its reply is made', (
    tester,
  ) async {
    server.holds = Completer();
    unknown = 1;
    await open(tester);
    await type(tester, 'buy milk');
    await press(tester, 'chat_send_button');
    expect(field(tester), isEmpty);
    expect(find.text('buy milk'), findsOneWidget);

    await press(tester, 'chat_stop_button');
    expect(chat.messages, isEmpty);
    expect(field(tester), 'buy milk');
    // The message was still on its way to the server.
    await tester.pump(const Duration(seconds: 1));
    expect(stopped, [sent.single, sent.single]);
    expect(
      sent.single,
      matches(RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$')),
    );

    // A late answer changes nothing, and another message can be sent.
    final late = server.holds!;
    server.holds = null;
    await type(tester, 'buy bread');
    await press(tester, 'chat_send_button');
    late.complete();
    await tester.pumpAndSettle();
    expect(
      [for (final message in chat.messages) message.words],
      ['buy bread', 'I will remind you.'],
    );
    expect(chat.isReplying, isFalse);
    expect(field(tester), isEmpty);
  });

  testWidgets('what could not be sent stands in the field again', (
    tester,
  ) async {
    server.hasModel = false;
    await open(tester);
    await type(tester, 'buy milk');
    await press(tester, 'chat_send_button');
    await tester.pumpAndSettle();
    expect(field(tester), 'buy milk');
    expect(chat.messages, isEmpty);
  });

  Future<void> attach(WidgetTester tester, String source) async {
    await press(tester, 'chat_camera_button');
    await tester.pumpAndSettle();
    await press(tester, source);
    await tester.pumpAndSettle();
  }

  testWidgets('photos join each other up to five, and can be removed', (
    tester,
  ) async {
    await open(tester, scale: 2);
    await attach(tester, 'vision_gallery_btn');
    expect(chat.attachedPhotos, hasLength(2));
    await attach(tester, 'vision_take_photo_btn');
    await attach(tester, 'vision_gallery_btn');
    expect(chat.attachedPhotos, hasLength(5));
    expect(sent, isEmpty);
    expect(find.byKey(const Key('chat_photo_mic_button')), findsOneWidget);
    expect(tester.takeException(), isNull);
    // There is no room for a sixth.
    await press(tester, 'chat_camera_button');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('vision_capture_sheet')), findsNothing);
    while (chat.attachedPhotos.isNotEmpty) {
      await press(tester, 'chat_remove_photo_0');
    }
    expect(find.byKey(const Key('chat_attached_photos')), findsNothing);
    expect(find.byKey(const Key('chat_mic_button')), findsOneWidget);
  });

  testWidgets('photos go with spoken words, and can be taken back', (
    tester,
  ) async {
    server.holds = Completer();
    await open(tester);
    await attach(tester, 'vision_gallery_btn');
    await press(tester, 'chat_photo_mic_button');
    voice.say('what is this', true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(bodies.single['content'], 'what is this');
    expect(bodies.single['images'], hasLength(2));
    expect(find.text('what is this'), findsOneWidget);
    expect(find.byType(MessagePhotos), findsOneWidget);

    await press(tester, 'chat_stop_button');
    expect(chat.messages, isEmpty);
    expect(chat.attachedPhotos, hasLength(2));
    expect(field(tester), 'what is this');
    server.holds!.complete();
    server.holds = null;
    await tester.pumpAndSettle();
    expect(chat.messages, isEmpty);

    await press(tester, 'chat_send_button');
    await tester.pumpAndSettle();
    expect(chat.attachedPhotos, isEmpty);
    expect(chat.messages, hasLength(2));

    // A tap shows one large.
    await tester.tap(find.bySemanticsLabel('Photo').first);
    await tester.pumpAndSettle();
    expect(find.text('1/2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('photos come back when they could not be sent', (tester) async {
    server.streamError = '{"code":"LLM_ERROR","message":"down"}';
    await open(tester);
    await attach(tester, 'vision_take_photo_btn');
    await press(tester, 'chat_send_button');
    await tester.pumpAndSettle();
    expect(chat.attachedPhotos, hasLength(1));
    expect(chat.messages, isEmpty);
  });

  testWidgets('a reply is copied and made again', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    await open(tester);
    await type(tester, 'buy milk');
    await press(tester, 'chat_send_button');
    await tester.pumpAndSettle();
    final first = chat.messages.last.id;
    await press(tester, 'chat_copy_button_$first');
    expect(copied, ['I will remind you.']);
    expect(find.byTooltip('Copied'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.byTooltip('Copied'), findsNothing);

    server.reply = 'Another one.';
    final question = sent.single;
    await press(tester, 'chat_retry_button_$first');
    await tester.pumpAndSettle();
    expect(bodies.last['replaces'], question);
    expect(bodies.last['content'], 'buy milk');
    expect(
      [for (final item in chat.messages) item.words],
      ['buy milk', 'Another one.'],
    );
    expect(field(tester), isEmpty);

    // Stopped, the reply from before is there again.
    server.holds = Completer();
    await press(tester, 'chat_retry_button_${chat.messages.last.id}');
    await press(tester, 'chat_stop_button');
    expect(chat.messages.last.content, 'Another one.');
    expect(field(tester), isEmpty);
    server.holds!.complete();
    server.holds = null;
    await tester.pumpAndSettle();
    expect(chat.messages, hasLength(2));

    // So it is after a failure.
    server.streamError = '{"code":"LLM_ERROR","message":"down"}';
    await press(tester, 'chat_retry_button_${chat.messages.last.id}');
    await tester.pumpAndSettle();
    expect(chat.messages.last.content, 'Another one.');
  });

  testWidgets('a message is edited and sent again', (tester) async {
    await open(tester, scale: 2);
    await type(tester, 'buy milk');
    await press(tester, 'chat_send_button');
    await tester.pumpAndSettle();
    await tester.longPress(find.text('buy milk'));
    await tester.pumpAndSettle();
    await press(tester, 'chat_edit_message');
    await tester.pumpAndSettle();
    expect(field(tester), 'buy milk');
    expect(tester.takeException(), isNull);
    await press(tester, 'chat_stop_editing');
    expect(field(tester), isEmpty);

    await tester.longPress(find.text('buy milk'));
    await tester.pumpAndSettle();
    await press(tester, 'chat_edit_message');
    await tester.pumpAndSettle();
    await type(tester, 'buy bread');
    await press(tester, 'chat_send_button');
    await tester.pumpAndSettle();
    expect(bodies.last['replaces'], sent.first);
    expect(chat.messages.first.words, 'buy bread');
    expect(chat.messages, hasLength(2));
  });

  testWidgets('what was done stays when its message is edited', (tester) async {
    server.executes = true;
    await open(tester);
    await type(tester, 'buy milk');
    await press(tester, 'chat_send_button');
    await tester.pumpAndSettle();
    expect(chat.canRetry(chat.messages.last), isFalse);
    await chat.sendMessage('buy bread', replaces: chat.messages.first);
    await tester.pumpAndSettle();
    expect(bodies.last.containsKey('replaces'), isFalse);
    expect(chat.messages, hasLength(4));
  });

  testWidgets('conversations are found and renamed', (tester) async {
    await open(tester);
    await type(tester, 'buy milk');
    await press(tester, 'chat_send_button');
    await tester.pumpAndSettle();
    await press(tester, 'chat_drawer_button');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Options').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('conversation_title_field')),
      ' Shopping ',
    );
    await press(tester, 'conversation_title_save');
    await tester.pumpAndSettle();
    expect(titles, ['Shopping']);
    expect(find.text('Today'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('conversation_search')),
      'thesis',
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Thesis plan'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('conversation_search')),
      'zebra',
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.text('Nothing found.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an empty chat offers questions', (tester) async {
    await open(tester, scale: 2);
    await tester.ensureVisible(find.byKey(const Key('chat_suggestion_0')));
    await press(tester, 'chat_suggestion_0');
    await tester.pumpAndSettle();
    expect(server.asked, ['What should I do today?']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a button leads back to the newest message', (tester) async {
    server.reply = 'A long reply.\n\n' * 40;
    await open(tester);
    await type(tester, 'tell me');
    await press(tester, 'chat_send_button');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat_to_newest')), findsNothing);
    await tester.drag(find.byType(ListView).first, const Offset(0, 500));
    await tester.pumpAndSettle();
    await press(tester, 'chat_to_newest');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('chat_to_newest')), findsNothing);
  });

  testWidgets('the keyboard makes a line and the button sends', (tester) async {
    await open(tester);
    final input = tester.widget<TextField>(
      find.byKey(const Key('chat_input_field')),
    );
    expect(input.textInputAction, TextInputAction.newline);
    expect(input.keyboardType, TextInputType.multiline);
    await type(tester, 'one');
    await tester.testTextInput.receiveAction(TextInputAction.newline);
    await tester.pump();
    expect(server.asked, isEmpty);
    await type(tester, 'one\ntwo');
    await press(tester, 'chat_send_button');
    await tester.pumpAndSettle();
    expect(server.asked, ['one\ntwo']);
  });

  testWidgets('Enter of a physical keyboard sends, not with Shift', (
    tester,
  ) async {
    await open(tester);
    await tester.showKeyboard(find.byKey(const Key('chat_input_field')));
    await type(tester, 'hello');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(server.asked, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(server.asked, ['hello']);
  });

  testWidgets('listens for the language that was chosen to speak', (
    tester,
  ) async {
    await open(tester);
    await press(tester, 'chat_mic_button');
    // The app is in English and nothing else was chosen.
    expect(voice.locales, ['en_US']);
    voice.say('by', false);
    await tester.pump();
    await press(tester, 'chat_speech_language');
    await tester.pumpAndSettle();
    expect(voice.locales, ['en_US', 'id_ID']);
    expect(field(tester), isEmpty);
    expect(speechSettings.value.language, SpeechLanguage.id);
    voice.say('beli susu', true);
    await tester.pumpAndSettle();
    expect(server.asked, ['beli susu']);
  });
}
