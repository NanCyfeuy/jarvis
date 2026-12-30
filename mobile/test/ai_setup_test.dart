import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/profile/ai_model_page.dart';
import 'package:jarvis_mobile/features/profile/ai_services.dart';
import 'package:jarvis_mobile/features/profile/profile_controller.dart';

const _key = 'demo-key-1234';

Map<String, dynamic> _slot(
  String slot, {
  String provider = '',
  String model = '',
  String? baseUrl,
  String key = '',
  String source = 'unconfigured',
}) => {
  'slot': slot,
  'provider': provider,
  'model_name': model,
  'base_url': baseUrl,
  'masked_api_key': key.isEmpty ? '' : '****${key.substring(key.length - 4)}',
  'has_api_key': key.isNotEmpty,
  'source': source,
  'is_active': source != 'unconfigured',
};

void main() {
  late Map<String, Map<String, dynamic>> slots;
  late List<({String call, Map<String, dynamic> body})> changes;
  late Map<String, dynamic> answer;

  setUp(() {
    slots = {'smart': _slot('smart'), 'fast': _slot('fast')};
    changes = [];
    answer = {'ok': true, 'message': 'Connection successful'};
    addTearDown(() => appLanguage.value = AppLanguage.en);
  });

  http.Response reply(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path.replaceFirst('/api/v1', '');
    final body = request.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(request.body) as Map<String, dynamic>;
    if (request.method != 'GET') {
      changes.add((call: '${request.method} $path', body: body));
    }
    if (path.endsWith('/test')) {
      final stored = slots['smart']!;
      return reply({
        'slot': 'smart',
        'provider': body['provider'] ?? stored['provider'],
        'model_name': body['model_name'] ?? stored['model_name'],
        'source': 'unconfigured',
        'latency_ms': 12,
        ...answer,
      });
    }
    if (path.startsWith('/llm-configs/')) {
      final name = path.split('/').last;
      slots[name] = request.method == 'DELETE'
          ? _slot(name)
          : {
              ..._slot(
                name,
                provider: body['provider'] as String,
                model: body['model_name'] as String,
                baseUrl: body['base_url'] as String?,
                key: body['api_key'] as String? ?? 'kept-9999',
                source: 'db',
              ),
            };
      return reply(slots[name]!);
    }
    if (path == '/llm-configs') {
      return reply({'items': slots.values.toList()});
    }
    return reply({'items': <Object>[], 'total': 0});
  }

  Future<ProfileController> open(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = ProfileController(
      apiClient: JarvisApiClient(
        storage: MemoryTokenStorage(
          initialServerUrl: 'http://localhost:8000',
          initialAccessToken: 'tok',
          initialRefreshToken: 'ref',
        ),
        httpClient: MockClient(handle),
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: JarvisTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: AiModelPage(controller: controller),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  Future<void> submitKey(WidgetTester tester, [String key = _key]) async {
    await tester.enterText(find.byKey(const Key('ai_key_field')), key);
    await tap(tester, 'ai_key_save');
  }

  testWidgets('a pasted key is all that a service needs', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async =>
          call.method == 'Clipboard.getData' ? {'text': ' $_key\n'} : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await open(tester);
    expect(find.text('Connect AI'), findsOneWidget);
    await tap(tester, 'ai_service_openai');
    await tap(tester, 'ai_key_paste');
    await tap(tester, 'ai_key_save');

    final expected = {
      'provider': 'openai',
      'model_name': 'gpt-6-luna',
      'base_url': null,
      'api_key': _key,
    };
    expect(changes.map((change) => change.call), [
      'POST /llm-configs/smart/test',
      'PUT /llm-configs/smart',
    ]);
    expect(changes.first.body, expected);
    expect(changes.last.body, {...expected, 'is_active': true});
    expect(find.text('OpenAI is ready'), findsOneWidget);
    expect(find.text('GPT-6 Luna'), findsOneWidget);
    expect(find.textContaining('1234'), findsNothing);
  });

  testWidgets('a key that fails is explained and not stored', (tester) async {
    await open(tester);
    await tap(tester, 'ai_service_gemini');
    await tap(tester, 'ai_key_save');
    expect(find.text('Paste the key first.'), findsOneWidget);
    expect(changes, isEmpty);

    final texts = <String>{};
    for (final (reason, canSave) in [
      ('key', false),
      ('refused', false),
      ('model', false),
      ('quota', true),
      ('network', true),
      ('busy', true),
      ('other', false),
    ]) {
      answer = {
        'ok': false,
        'reason': reason,
        'message': 'HTTP 400: {"error": {"message": "Unknown field"}}',
      };
      await submitKey(tester);
      texts.add(
        tester.widget<Text>(find.byKey(const Key('ai_key_error'))).data!,
      );
      expect(
        find.byKey(const Key('ai_key_save_untried')),
        canSave ? findsOneWidget : findsNothing,
        reason: reason,
      );
    }
    expect(texts, hasLength(7));
    expect(texts.last, 'Google answered: Unknown field');
    expect(changes.where((change) => change.call.startsWith('PUT')), isEmpty);
  });

  testWidgets('a right key without quota can be stored untried', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, 'ai_service_gemini');
    answer = {'ok': false, 'reason': 'quota', 'message': 'HTTP 429'};
    await submitKey(tester);
    await tap(tester, 'ai_key_save_untried');
    expect(slots['smart']!['source'], 'db');
    expect(find.text('Google is connected'), findsOneWidget);
    expect(find.text('The key is stored'), findsOneWidget);
  });

  testWidgets('the model is changed without the key', (tester) async {
    slots['smart'] = _slot(
      'smart',
      provider: 'anthropic',
      model: 'claude-haiku-5-5',
      key: _key,
      source: 'db',
    );
    await open(tester);
    await tap(tester, 'ai_model');
    await tap(tester, 'choice_claude-sonnet-5-6');
    expect(changes.single.body, {
      'provider': 'anthropic',
      'model_name': 'claude-sonnet-5-6',
      'base_url': null,
      'is_active': true,
    });
    expect(find.text('Claude Sonnet 5.6'), findsOneWidget);
  });

  testWidgets('a new key keeps the model and reaches the fast model too', (
    tester,
  ) async {
    slots = {
      'smart': _slot(
        'smart',
        provider: 'gemini',
        model: 'my-model',
        baseUrl: 'https://proxy.example',
        key: 'old-5678',
        source: 'db',
      ),
      'fast': _slot(
        'fast',
        provider: 'gemini',
        model: 'my-fast-model',
        key: 'old-5678',
        source: 'db',
      ),
    };
    await open(tester);
    await tap(tester, 'ai_replace_key');
    await submitKey(tester);
    expect(
      [
        for (final change in changes)
          (
            change.call,
            change.body['model_name'],
            change.body['base_url'],
            change.body['api_key'],
          ),
      ],
      [
        (
          'POST /llm-configs/smart/test',
          'my-model',
          'https://proxy.example',
          _key,
        ),
        ('PUT /llm-configs/smart', 'my-model', 'https://proxy.example', _key),
        ('PUT /llm-configs/fast', 'my-fast-model', null, _key),
      ],
    );
  });

  testWidgets('disconnecting asks first and removes every key', (tester) async {
    for (final slot in ['smart', 'fast']) {
      slots[slot] = _slot(
        slot,
        provider: 'gemini',
        model: 'gemini-3.5-flash-lite',
        key: _key,
        source: 'db',
      );
    }
    await open(tester);
    await tap(tester, 'ai_disconnect');
    expect(changes, isEmpty);
    await tap(tester, 'ai_disconnect_confirm');
    expect(changes.map((change) => change.call), [
      'DELETE /llm-configs/smart',
      'DELETE /llm-configs/fast',
    ]);
    expect(find.text('Connect AI'), findsOneWidget);
  });

  testWidgets('a model from the server settings cannot be disconnected here', (
    tester,
  ) async {
    slots['smart'] = _slot(
      'smart',
      provider: 'gemini',
      model: 'gemini-helium',
      key: _key,
      source: 'env',
    );
    await open(tester);
    expect(find.text('Gemini Helium'), findsOneWidget);
    expect(find.byKey(const Key('ai_disconnect')), findsNothing);
    expect(find.byKey(const Key('ai_replace_key')), findsNothing);
    await tap(tester, 'ai_change_service');
    await tap(tester, 'ai_service_anthropic');
    await submitKey(tester);
    expect(find.text('Anthropic is ready'), findsOneWidget);
    expect(find.byKey(const Key('ai_disconnect')), findsOneWidget);
  });

  testWidgets('another service opens the full form', (tester) async {
    await open(tester);
    await tap(tester, 'ai_service_other');
    await tap(tester, 'llm_provider_ollama');
    await tester.enterText(
      find.byKey(const Key('llm_model_field')),
      'local-model',
    );
    await tap(tester, 'llm_save_button');
    expect(find.text('Ollama is connected'), findsOneWidget);
    expect(find.byKey(const Key('ai_replace_key')), findsNothing);
  });

  test('every service has a key page and models of its own', () {
    for (final service in aiServices) {
      expect(Uri.parse(service.keyPage).scheme, 'https');
      expect(service.models, isNotEmpty);
      expect(
        service.models.map((model) => model.id).toSet(),
        hasLength(service.models.length),
      );
    }
  });

  for (final language in AppLanguage.values) {
    testWidgets('both steps fit 320x640 at text scale 2.0 (${language.name})', (
      tester,
    ) async {
      appLanguage.value = language;
      await open(tester, size: const Size(320, 640), textScale: 2);
      expect(tester.takeException(), isNull);
      await tap(tester, 'ai_service_openrouter');
      answer = {'ok': false, 'reason': 'quota', 'message': 'HTTP 402'};
      await submitKey(tester);
      expect(tester.takeException(), isNull);
      answer = {'ok': true, 'message': ''};
      await tap(tester, 'ai_key_save');
      expect(find.byKey(const Key('ai_state')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
