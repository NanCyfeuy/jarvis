import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/core/vision/vision_image_picker.dart';
import 'package:jarvis_mobile/features/chat/chat_controller.dart';
import 'package:jarvis_mobile/features/chat/chat_screen.dart';

final Uint8List _sampleJpegBytes = Uint8List.fromList(<int>[
  0xFF,
  0xD8,
  0xFF,
  0xE0,
  0x00,
  0x10,
  0x4A,
  0x46,
  0x49,
  0x46,
  0x00,
  0x01,
  0xFF,
  0xD9,
]);

final Uint8List _samplePngBytes = Uint8List.fromList(<int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
]);

final Uint8List _sampleWebpBytes = Uint8List.fromList(<int>[
  0x52,
  0x49,
  0x46,
  0x46,
  0x1A,
  0x00,
  0x00,
  0x00,
  0x57,
  0x45,
  0x42,
  0x50,
]);

class _FakeVisionImagePicker implements VisionImagePicker {
  _FakeVisionImagePicker({this.nextImage});

  PickedVisionImage? nextImage;
  Object? error;
  final List<VisionImageSource> calls = <VisionImageSource>[];

  @override
  Future<PickedVisionImage?> pickImage(VisionImageSource source) async {
    calls.add(source);
    if (error != null) {
      throw error!;
    }
    return nextImage;
  }
}

Future<MemoryTokenStorage> _seededStorage() async {
  final storage = MemoryTokenStorage();
  await storage.writeServerUrl('http://localhost:8000');
  await storage.saveTokens(
    accessToken: 'test-access-token',
    refreshToken: 'test-refresh-token',
  );
  return storage;
}

Widget _wrapChat(ChatScreen screen, {Size size = const Size(390, 844)}) {
  return MaterialApp(
    theme: JarvisTheme.dark(),
    home: MediaQuery(
      data: MediaQueryData(size: size),
      child: screen,
    ),
  );
}

void main() {
  test('inferVisionMimeType detects JPEG, PNG, WEBP and rejects unknown bytes', () {
    expect(inferVisionMimeType(_sampleJpegBytes), 'image/jpeg');
    expect(inferVisionMimeType(_samplePngBytes), 'image/png');
    expect(inferVisionMimeType(_sampleWebpBytes), 'image/webp');
    expect(
      inferVisionMimeType(Uint8List.fromList(utf8.encode('<svg></svg>'))),
      isNull,
    );
    expect(inferVisionMimeType(Uint8List(0)), isNull);
  });

  testWidgets(
    'Chat camera receipt capture posts to /api/v1/vision/analyze and renders inline ApprovalActionCard',
    (WidgetTester tester) async {
      final storage = await _seededStorage();
      final capturedRequests = <Map<String, dynamic>>[];
      var approvedProposalId = '';

      final mockClient = MockClient((http.Request request) async {
        final path = request.url.path;
        if (request.method == 'GET' && path == '/api/v1/conversations') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 'conv-vis-1',
                  'title': 'Daily Chat',
                  'created_at': '2026-12-23T04:00:00Z',
                  'updated_at': '2026-12-23T04:00:00Z',
                },
              ],
            }),
            200,
          );
        }
        if (request.method == 'GET' && path == '/api/v1/conversations/conv-vis-1') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'id': 'conv-vis-1',
              'title': 'Daily Chat',
              'created_at': '2026-12-23T04:00:00Z',
              'updated_at': '2026-12-23T04:00:00Z',
              'messages': <Map<String, dynamic>>[],
            }),
            200,
          );
        }
        if (request.method == 'POST' && path == '/api/v1/vision/analyze') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          capturedRequests.add(body);
          return http.Response(
            jsonEncode(<String, dynamic>{
              'mode': body['mode'],
              'detected_kind': 'receipt',
              'summary': 'Coffee receipt from Kopi Kenangan totaling 25,000 IDR.',
              'extracted_text': 'Kopi Kenangan 25000',
              'extracted_items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'action_type': 'record_transaction',
                  'payload': <String, dynamic>{
                    'tx_type': 'expense',
                    'amount': 25000,
                    'currency': 'IDR',
                    'category': 'food',
                    'description': 'Kopi Kenangan',
                  },
                },
              ],
              'proposals': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 'prop-vis-1',
                  'user_id': 'u1',
                  'conversation_id': 'conv-vis-1',
                  'action_type': 'record_transaction',
                  'risk_level': 'low',
                  'payload': <String, dynamic>{
                    'tx_type': 'expense',
                    'amount': 25000,
                    'currency': 'IDR',
                    'category': 'food',
                    'description': 'Kopi Kenangan',
                  },
                  'status': 'pending',
                  'result': null,
                  'can_undo': false,
                  'created_at': '2026-12-23T04:05:00Z',
                  'updated_at': '2026-12-23T04:05:00Z',
                },
              ],
              'provider': 'gemini',
              'model_name': 'gemini-3.5-flash-lite',
            }),
            200,
          );
        }
        if (request.method == 'POST' &&
            path == '/api/v1/actions/prop-vis-1/approve') {
          approvedProposalId = 'prop-vis-1';
          return http.Response(
            jsonEncode(<String, dynamic>{
              'id': 'prop-vis-1',
              'status': 'executed',
              'can_undo': true,
            }),
            200,
          );
        }
        return http.Response(jsonEncode(<String, dynamic>{}), 200);
      });

      var workspaceMutatedCount = 0;
      final picker = _FakeVisionImagePicker(
        nextImage: PickedVisionImage(
          bytes: _sampleJpegBytes,
          mimeType: 'image/jpeg',
          fileName: 'receipt.jpg',
        ),
      );
      final api = JarvisApiClient(storage: storage, httpClient: mockClient);
      final controller = ChatController(
        apiClient: api,
        visionPicker: picker,
        onWorkspaceMutated: () => workspaceMutatedCount++,
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(_wrapChat(ChatScreen(controller: controller)));
      await tester.pumpAndSettle();

      // Open visual capture bottom sheet, choose Receipt mode, enter hint, tap Take Photo.
      await tester.tap(find.byKey(const Key('chat_camera_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('vision_capture_sheet')), findsOneWidget);

      await tester.tap(find.byKey(const Key('vision_mode_receipt')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('vision_prompt_field')),
        'Catat kopi pagi',
      );
      await tester.tap(find.byKey(const Key('vision_take_photo_btn')));
      await tester.pumpAndSettle();

      expect(picker.calls, <VisionImageSource>[VisionImageSource.camera]);
      expect(capturedRequests, hasLength(1));
      expect(capturedRequests.first['mode'], 'receipt');
      expect(capturedRequests.first['mime_type'], 'image/jpeg');
      expect(capturedRequests.first['prompt'], 'Catat kopi pagi');
      expect(capturedRequests.first['conversation_id'], 'conv-vis-1');
      expect(capturedRequests.first['create_proposals'], true);
      expect(
        capturedRequests.first['image_base64'],
        base64Encode(_sampleJpegBytes),
      );

      expect(
        find.textContaining('Coffee receipt from Kopi Kenangan'),
        findsOneWidget,
      );
      expect(find.text('Approve'), findsOneWidget);
      expect(workspaceMutatedCount, greaterThanOrEqualTo(1));

      // Approve the inline visual finance proposal directly in Chat.
      await tester.tap(find.text('Approve'));
      await tester.pumpAndSettle();
      expect(approvedProposalId, 'prop-vis-1');
    },
  );

  testWidgets(
    'Cancelled picker leaves chat clean with zero network calls or error banners',
    (WidgetTester tester) async {
      final storage = await _seededStorage();
      var visionCalled = false;
      final mockClient = MockClient((http.Request request) async {
        if (request.url.path == '/api/v1/conversations') {
          return http.Response(jsonEncode(<String, dynamic>{'items': []}), 200);
        }
        if (request.url.path == '/api/v1/vision/analyze') {
          visionCalled = true;
        }
        return http.Response(jsonEncode(<String, dynamic>{}), 200);
      });

      final picker = _FakeVisionImagePicker(nextImage: null);
      final controller = ChatController(
        apiClient: JarvisApiClient(storage: storage, httpClient: mockClient),
        visionPicker: picker,
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(_wrapChat(ChatScreen(controller: controller)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('chat_camera_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vision_gallery_btn')));
      await tester.pumpAndSettle();

      expect(picker.calls, <VisionImageSource>[VisionImageSource.gallery]);
      expect(visionCalled, isFalse);
      expect(controller.errorMessage, isNull);
      expect(controller.messages, isEmpty);
    },
  );

  testWidgets(
    'Client-side pre-validation blocks unsupported format and >5 MB images before upload',
    (WidgetTester tester) async {
      final storage = await _seededStorage();
      var visionCalled = false;
      final mockClient = MockClient((http.Request request) async {
        if (request.url.path == '/api/v1/conversations') {
          return http.Response(jsonEncode(<String, dynamic>{'items': []}), 200);
        }
        if (request.url.path == '/api/v1/vision/analyze') {
          visionCalled = true;
        }
        return http.Response(jsonEncode(<String, dynamic>{}), 200);
      });

      final picker = _FakeVisionImagePicker(
        nextImage: PickedVisionImage(
          bytes: Uint8List.fromList(utf8.encode('not-an-image')),
          mimeType: 'application/octet-stream',
          fileName: 'notes.txt',
        ),
      );
      final controller = ChatController(
        apiClient: JarvisApiClient(storage: storage, httpClient: mockClient),
        visionPicker: picker,
      );
      addTearDown(controller.dispose);

      final badFormatOk = await controller.analyzePickedImage(
        source: VisionImageSource.gallery,
      );
      expect(badFormatOk, isFalse);
      expect(controller.errorCode, 'UNSUPPORTED_IMAGE_FORMAT');
      expect(visionCalled, isFalse);

      // Oversized JPEG (> 5 MiB) rejected locally.
      final oversized = Uint8List(kMaxVisionImageBytes + 16);
      oversized[0] = 0xFF;
      oversized[1] = 0xD8;
      oversized[2] = 0xFF;
      picker.nextImage = PickedVisionImage(
        bytes: oversized,
        mimeType: 'image/jpeg',
        fileName: 'huge.jpg',
      );
      final oversizedOk = await controller.analyzePickedImage(
        source: VisionImageSource.camera,
      );
      expect(oversizedOk, isFalse);
      expect(controller.errorCode, 'IMAGE_TOO_LARGE');
      expect(visionCalled, isFalse);
    },
  );

  testWidgets(
    'Backend 503 LLM_NOT_CONFIGURED shows error banner and removes temporary analyzing bubble',
    (WidgetTester tester) async {
      final storage = await _seededStorage();
      final mockClient = MockClient((http.Request request) async {
        if (request.method == 'GET' && request.url.path == '/api/v1/conversations') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 'conv-err-1',
                  'title': 'Daily Chat',
                  'created_at': '2026-12-23T04:00:00Z',
                  'updated_at': '2026-12-23T04:00:00Z',
                },
              ],
            }),
            200,
          );
        }
        if (request.method == 'GET' &&
            request.url.path == '/api/v1/conversations/conv-err-1') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'id': 'conv-err-1',
              'title': 'Daily Chat',
              'created_at': '2026-12-23T04:00:00Z',
              'updated_at': '2026-12-23T04:00:00Z',
              'messages': <Map<String, dynamic>>[],
            }),
            200,
          );
        }
        if (request.method == 'POST' && request.url.path == '/api/v1/vision/analyze') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'error': <String, dynamic>{
                'code': 'LLM_NOT_CONFIGURED',
                'message': 'Configure an AI model slot before analyzing images.',
              },
            }),
            503,
          );
        }
        return http.Response(jsonEncode(<String, dynamic>{}), 200);
      });

      final picker = _FakeVisionImagePicker(
        nextImage: PickedVisionImage(
          bytes: _samplePngBytes,
          mimeType: 'image/png',
          fileName: 'note.png',
        ),
      );
      final controller = ChatController(
        apiClient: JarvisApiClient(storage: storage, httpClient: mockClient),
        visionPicker: picker,
      );
      addTearDown(controller.dispose);

      var aiSettingsOpened = false;
      await tester.pumpWidget(
        _wrapChat(
          ChatScreen(
            controller: controller,
            onOpenAiSettings: () => aiSettingsOpened = true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('chat_camera_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('vision_gallery_btn')));
      await tester.pumpAndSettle();

      expect(controller.errorCode, 'LLM_NOT_CONFIGURED');
      expect(controller.isAnalyzingImage, isFalse);
      expect(controller.messages, isEmpty);
      expect(find.textContaining('Configure an AI model slot'), findsOneWidget);
      final openAiBtn = find.byKey(const Key('chat_open_ai_settings_button'));
      expect(openAiBtn, findsOneWidget);
      await tester.tap(openAiBtn);
      await tester.pumpAndSettle();
      expect(aiSettingsOpened, isTrue);
    },
  );

  testWidgets(
    'Chat composer with camera and mic buttons has zero overflow at 360x800',
    (WidgetTester tester) async {
      final storage = await _seededStorage();
      final mockClient = MockClient((http.Request request) async {
        if (request.url.path == '/api/v1/conversations') {
          return http.Response(jsonEncode(<String, dynamic>{'items': []}), 200);
        }
        return http.Response(jsonEncode(<String, dynamic>{}), 200);
      });

      final controller = ChatController(
        apiClient: JarvisApiClient(storage: storage, httpClient: mockClient),
        visionPicker: _FakeVisionImagePicker(),
      );
      addTearDown(controller.dispose);

      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        _wrapChat(
          ChatScreen(controller: controller),
          size: const Size(360, 800),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('chat_camera_button')), findsOneWidget);
      expect(find.byKey(const Key('chat_mic_button')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('chat_input_field')),
        'What is on this receipt?',
      );
      await tester.pump();
      expect(find.byKey(const Key('chat_send_button')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'Hold-out: picker exception and empty bytes surface clean errors without network calls',
    () async {
      final storage = await _seededStorage();
      var visionCalled = false;
      final mockClient = MockClient((http.Request request) async {
        if (request.url.path == '/api/v1/vision/analyze') {
          visionCalled = true;
        }
        return http.Response(jsonEncode(<String, dynamic>{}), 200);
      });

      final picker = _FakeVisionImagePicker();
      picker.error = const VisionPickerException('Camera permission denied.');
      final controller = ChatController(
        apiClient: JarvisApiClient(storage: storage, httpClient: mockClient),
        visionPicker: picker,
      );
      addTearDown(controller.dispose);

      final errOk = await controller.analyzePickedImage(
        source: VisionImageSource.camera,
      );
      expect(errOk, isFalse);
      expect(controller.errorCode, 'IMAGE_PICK_ERROR');
      expect(controller.errorMessage, 'Camera permission denied.');
      expect(visionCalled, isFalse);

      picker.error = null;
      picker.nextImage = PickedVisionImage(
        bytes: Uint8List(0),
        mimeType: 'image/jpeg',
        fileName: 'empty.jpg',
      );
      final emptyOk = await controller.analyzePickedImage(
        source: VisionImageSource.gallery,
      );
      expect(emptyOk, isFalse);
      expect(controller.errorCode, 'EMPTY_IMAGE');
      expect(visionCalled, isFalse);
    },
  );

  test(
    'Hold-out: auto-creates conversation when none active and sends WEBP image',
    () async {
      final storage = await _seededStorage();
      var createdConv = false;
      Map<String, dynamic>? sentVisionBody;

      final mockClient = MockClient((http.Request request) async {
        if (request.method == 'POST' && request.url.path == '/api/v1/conversations') {
          createdConv = true;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'id': 'conv-auto-1',
              'title': 'New Chat',
              'created_at': '2026-12-23T05:00:00Z',
              'updated_at': '2026-12-23T05:00:00Z',
            }),
            201,
          );
        }
        if (request.method == 'POST' && request.url.path == '/api/v1/vision/analyze') {
          sentVisionBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode(<String, dynamic>{
              'mode': 'note',
              'detected_kind': 'note',
              'summary': 'Whiteboard note captured.',
              'extracted_text': 'Finish Q4 report',
              'proposals': <Map<String, dynamic>>[],
              'provider': 'gemini',
              'model_name': 'gemini-3.5-flash-lite',
            }),
            200,
          );
        }
        return http.Response(jsonEncode(<String, dynamic>{}), 200);
      });

      final picker = _FakeVisionImagePicker(
        nextImage: PickedVisionImage(
          bytes: _sampleWebpBytes,
          mimeType: 'image/webp',
          fileName: 'board.webp',
        ),
      );
      final controller = ChatController(
        apiClient: JarvisApiClient(storage: storage, httpClient: mockClient),
        visionPicker: picker,
      );
      addTearDown(controller.dispose);

      final ok = await controller.analyzePickedImage(
        source: VisionImageSource.gallery,
        mode: 'note',
      );
      expect(ok, isTrue);
      expect(createdConv, isTrue);
      expect(sentVisionBody?['conversation_id'], 'conv-auto-1');
      expect(sentVisionBody?['mime_type'], 'image/webp');
      expect(controller.messages.last.content, 'Whiteboard note captured.');
    },
  );

  test(
    'Hold-out: ignores duplicate analyzePickedImage call while picker is still open',
    () async {
      final storage = await _seededStorage();
      final completer = Completer<PickedVisionImage?>();
      var pickCount = 0;

      final controller = ChatController(
        apiClient: JarvisApiClient(
          storage: storage,
          httpClient: MockClient(
            (_) async => http.Response(jsonEncode(<String, dynamic>{}), 200),
          ),
        ),
        visionPicker: _DelayedVisionImagePicker(() {
          pickCount++;
          return completer.future;
        }),
      );
      addTearDown(controller.dispose);

      final first = controller.analyzePickedImage(
        source: VisionImageSource.camera,
      );
      final second = await controller.analyzePickedImage(
        source: VisionImageSource.gallery,
      );
      expect(second, isFalse);
      expect(pickCount, 1);

      completer.complete(null);
      expect(await first, isFalse);
    },
  );
}

class _DelayedVisionImagePicker implements VisionImagePicker {
  _DelayedVisionImagePicker(this._handler);

  final Future<PickedVisionImage?> Function() _handler;

  @override
  Future<PickedVisionImage?> pickImage(VisionImageSource source) => _handler();
}
