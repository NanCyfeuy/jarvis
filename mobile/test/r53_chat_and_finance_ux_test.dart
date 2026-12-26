import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/core/utils/currency_formatter.dart';
import 'package:jarvis_mobile/core/voice/voice_service.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/chat/chat_controller.dart';
import 'package:jarvis_mobile/features/chat/chat_screen.dart';
import 'package:jarvis_mobile/features/home/home_controller.dart';
import 'package:jarvis_mobile/features/home/overview_screen.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';
import 'package:jarvis_mobile/shared/widgets/markdown_message_text.dart';

class _RecordingVoiceService implements VoiceInteractionService {
  final List<String?> listenLocaleIds = <String?>[];
  final List<String?> spokenLanguages = <String?>[];
  final List<String> spokenTexts = <String>[];

  @override
  Future<bool> initializeSpeech() async => true;

  @override
  Future<void> startListening({
    required void Function(String recognizedWords, bool finalResult) onResult,
    void Function(String message)? onError,
    void Function(bool listening)? onStatusChanged,
    String? localeId,
  }) async {
    listenLocaleIds.add(localeId);
    onStatusChanged?.call(true);
  }

  @override
  Future<void> stopListening() async {}

  @override
  Future<void> cancelListening() async {}

  @override
  Future<void> speak(
    String text, {
    String? languageCode,
    VoidCallback? onComplete,
  }) async {
    spokenTexts.add(text);
    spokenLanguages.add(languageCode);
  }

  @override
  Future<void> stopSpeaking() async {}

  @override
  Future<void> dispose() async {}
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

  Map<String, dynamic> baseHomeResponses(String path) {
    if (path == '/api/v1/dashboard/summary') {
      return {
        'today_tasks': <dynamic>[],
        'overdue_count': 0,
        'upcoming_reminders': <dynamic>[],
        'pending_approvals_count': 0,
        'active_memories_count': 1,
      };
    }
    if (path == '/api/v1/actions') {
      return {'items': <dynamic>[], 'total': 0};
    }
    if (path == '/api/v1/llm-configs') {
      return {
        'items': [
          {
            'slot': 'smart',
            'provider': 'gemini',
            'model_name': 'gemini-3.5-flash-lite',
            'base_url': null,
            'masked_api_key': '****1234',
            'has_api_key': true,
            'source': 'env',
            'is_active': true,
          },
        ],
      };
    }
    if (path == '/api/v1/briefings/today') {
      return {
        'id': 'b-today',
        'user_id': 'u-1',
        'briefing_date': '2026-12-23',
        'summary_text': 'All systems ready.',
        'highlights': <dynamic>[],
        'metrics': <String, dynamic>{},
        'created_at': '2026-12-23T01:00:00Z',
        'updated_at': '2026-12-23T01:00:00Z',
      };
    }
    return <String, dynamic>{};
  }

  Map<String, dynamic> sampleFinanceSummary({
    double totalIncome = 5000000,
    double totalExpense = 150000,
  }) {
    return {
      'period_start': '2026-12-01T00:00:00Z',
      'period_end': '2027-01-01T00:00:00Z',
      'currency': 'IDR',
      'total_income': totalIncome,
      'total_expense': totalExpense,
      'net_cashflow': totalIncome - totalExpense,
      'by_category': <dynamic>[],
      'budgets': <dynamic>[],
      'goals': <dynamic>[],
    };
  }

  group('K1: Chat Markdown rendering', () {
    testWidgets(
      'K1: MarkdownMessageText renders bold, inline code, bullet lists, and preserves unpaired markers',
      (WidgetTester tester) async {
        const sample =
            'Hello **JARVIS** with `flutter test`.\n'
            '- First **bullet** item\n'
            '* Second `code` bullet\n'
            'Unpaired *star and **open and `tick stay literal.';

        await tester.pumpWidget(
          MaterialApp(
            theme: JarvisTheme.dark(),
            home: const Scaffold(
              body: Padding(
                padding: EdgeInsets.all(16),
                child: MarkdownMessageText(text: sample),
              ),
            ),
          ),
        );

        final richTexts = tester.widgetList<RichText>(find.byType(RichText));
        final allSpans = <TextSpan>[];
        void collectSpans(InlineSpan span) {
          if (span is TextSpan) {
            allSpans.add(span);
            final children = span.children;
            if (children != null) {
              for (final child in children) {
                collectSpans(child);
              }
            }
          }
        }

        for (final rt in richTexts) {
          collectSpans(rt.text);
        }

        final boldJarvis = allSpans.where(
          (s) => s.text == 'JARVIS' && s.style?.fontWeight == FontWeight.w700,
        );
        expect(boldJarvis, isNotEmpty);

        final boldBullet = allSpans.where(
          (s) => s.text == 'bullet' && s.style?.fontWeight == FontWeight.w700,
        );
        expect(boldBullet, isNotEmpty);

        final codeSpan = allSpans.where(
          (s) =>
              s.text == 'flutter test' &&
              s.style?.fontFamily == 'monospace' &&
              s.style?.backgroundColor != null,
        );
        expect(codeSpan, isNotEmpty);

        expect(find.text('• '), findsNWidgets(2));
        expect(find.textContaining('**JARVIS**'), findsNothing);
        expect(
          find.textContaining(
            'Unpaired *star and **open and `tick stay literal.',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'K1: ChatScreen assistant bubble uses MarkdownMessageText with chat_markdown key and preserves textContaining',
      (WidgetTester tester) async {
        await setViewport(tester, const Size(390, 844));
        final storage = MemoryTokenStorage(
          initialServerUrl: 'http://192.168.1.5:8000',
          initialAccessToken: 'tok-1',
          initialRefreshToken: 'ref-1',
        );
        final client = MockClient((request) async {
          final path = request.url.path;
          if (path == '/api/v1/conversations') {
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'id': 'conv-1',
                    'user_id': 'u-1',
                    'title': 'Markdown Chat',
                    'last_message_at': '2026-12-23T09:00:00Z',
                    'created_at': '2026-12-23T09:00:00Z',
                    'updated_at': '2026-12-23T09:00:00Z',
                  },
                ],
                'total': 1,
              }),
              200,
            );
          }
          if (path == '/api/v1/conversations/conv-1') {
            return http.Response(
              jsonEncode({
                'id': 'conv-1',
                'user_id': 'u-1',
                'title': 'Markdown Chat',
                'last_message_at': '2026-12-23T09:00:00Z',
                'created_at': '2026-12-23T09:00:00Z',
                'updated_at': '2026-12-23T09:00:00Z',
                'messages': [
                  {
                    'id': 'm-asst-1',
                    'conversation_id': 'conv-1',
                    'role': 'assistant',
                    'content':
                        'Task **Beli kopi** dibuat untuk `09:00 WIB`.\n- Cek saldo',
                    'created_at': '2026-12-23T09:00:01Z',
                  },
                ],
                'total_messages': 1,
              }),
              200,
            );
          }
          return http.Response('{}', 200);
        });

        final api = JarvisApiClient(storage: storage, httpClient: client);
        final chat = ChatController(apiClient: api);
        addTearDown(chat.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: JarvisTheme.dark(),
            home: Scaffold(body: ChatScreen(controller: chat)),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('chat_markdown_m-asst-1')), findsOneWidget);
        expect(find.textContaining('Beli kopi'), findsOneWidget);
        expect(find.textContaining('09:00 WIB'), findsOneWidget);
        expect(find.textContaining('**Beli kopi**'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('K2: STT/TTS language sync in JarvisShell', () {
    Future<void> pumpShellWithLanguage(
      WidgetTester tester, {
      required String? preferencesLanguage,
      required _RecordingVoiceService voiceService,
    }) async {
      await setViewport(tester, const Size(390, 844));
      final storage = MemoryTokenStorage(
        initialServerUrl: 'http://192.168.1.5:8000',
        initialAccessToken: 'tok-1',
        initialRefreshToken: 'ref-1',
      );
      final client = MockClient((request) async {
        final path = request.url.path;
        if (path == '/api/v1/preferences') {
          if (preferencesLanguage == null) {
            return http.Response('{}', 500);
          }
          return http.Response(
            jsonEncode({
              'language': preferencesLanguage,
              'timezone': 'Asia/Jakarta',
              'proactivity_level': 'balanced',
              'quiet_hours_enabled': false,
              'quiet_hours_start': '22:00',
              'quiet_hours_end': '07:00',
              'autonomy_rules': <String, dynamic>{},
            }),
            200,
          );
        }
        if (path == '/api/v1/memories' ||
            path == '/api/v1/integrations' ||
            path == '/api/v1/tasks' ||
            path == '/api/v1/reminders' ||
            path == '/api/v1/routines' ||
            path == '/api/v1/routines/presets') {
          return http.Response(jsonEncode({'items': <dynamic>[], 'total': 0}), 200);
        }
        if (path == '/api/v1/conversations') {
          return http.Response(
            jsonEncode({
              'items': [
                {
                  'id': 'conv-1',
                  'user_id': 'u-1',
                  'title': 'Voice Sync',
                  'last_message_at': '2026-12-23T09:00:00Z',
                  'created_at': '2026-12-23T09:00:00Z',
                  'updated_at': '2026-12-23T09:00:00Z',
                },
              ],
              'total': 1,
            }),
            200,
          );
        }
        if (path == '/api/v1/conversations/conv-1') {
          return http.Response(
            jsonEncode({
              'id': 'conv-1',
              'user_id': 'u-1',
              'title': 'Voice Sync',
              'last_message_at': '2026-12-23T09:00:00Z',
              'created_at': '2026-12-23T09:00:00Z',
              'updated_at': '2026-12-23T09:00:00Z',
              'messages': [
                {
                  'id': 'm-voice-1',
                  'conversation_id': 'conv-1',
                  'role': 'assistant',
                  'content': 'Ready to assist you.',
                  'created_at': '2026-12-23T09:00:01Z',
                },
              ],
              'total_messages': 1,
            }),
            200,
          );
        }
        if (path == '/api/v1/finance/summary') {
          return http.Response(jsonEncode(sampleFinanceSummary()), 200);
        }
        if (baseHomeResponses(path).isNotEmpty) {
          return http.Response(jsonEncode(baseHomeResponses(path)), 200);
        }
        return http.Response('{}', 200);
      });

      final api = JarvisApiClient(storage: storage, httpClient: client);
      final auth = AuthController(storage: storage, apiClient: api);
      addTearDown(auth.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: JarvisShell(authController: auth, voiceService: voiceService),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Chat tab and trigger Listen + Mic.
      await tester.tap(find.byKey(const Key('nav_chat')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('chat_speak_button_m-voice-1')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('chat_mic_button')));
      await tester.pumpAndSettle();
    }

    testWidgets(
      'K2: JarvisShell passes English language code to STT and TTS when profile preference is en',
      (WidgetTester tester) async {
        final voice = _RecordingVoiceService();
        await pumpShellWithLanguage(
          tester,
          preferencesLanguage: 'en',
          voiceService: voice,
        );
        expect(voice.spokenLanguages, ['en']);
        expect(voice.listenLocaleIds, ['en_US']);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'K2: JarvisShell falls back to Indonesian language code when profile preference is id or unloaded',
      (WidgetTester tester) async {
        final voiceId = _RecordingVoiceService();
        await pumpShellWithLanguage(
          tester,
          preferencesLanguage: 'id',
          voiceService: voiceId,
        );
        expect(voiceId.spokenLanguages, ['id']);
        expect(voiceId.listenLocaleIds, ['id_ID']);

        final voiceFallback = _RecordingVoiceService();
        await pumpShellWithLanguage(
          tester,
          preferencesLanguage: null,
          voiceService: voiceFallback,
        );
        expect(voiceFallback.spokenLanguages, ['id']);
        expect(voiceFallback.listenLocaleIds, ['id_ID']);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('K3: Shared currency_formatter utility', () {
    test(
      'K3: formatMoney and formatFinanceNumber format values and guard non-finite numbers',
      () {
        expect(formatMoney(35000, 'IDR'), 'IDR 35,000');
        expect(formatMoney(-1250.5, 'USD'), '-USD 1,250.50');
        expect(formatMoney(0, 'IDR'), 'IDR 0');
        expect(formatMoney(1000, ''), '1,000');
        expect(formatMoney(double.nan, 'IDR'), 'IDR 0');
        expect(formatMoney(double.infinity, 'USD'), 'USD 0');
        expect(formatMoney(double.negativeInfinity, '  '), '0');

        expect(formatFinanceNumber(50000, 'IDR'), 'IDR 50,000');
        expect(formatFinanceNumber('1200.75', 'USD'), 'USD 1,200.75');
        expect(formatFinanceNumber(double.nan, 'IDR'), 'NaN');
        expect(formatFinanceNumber(double.infinity, 'IDR'), 'Infinity');
        expect(formatFinanceNumber('abc', 'IDR'), 'abc');
        expect(formatFinanceNumber(null, 'IDR'), '');
      },
    );
  });

  group('K4: Finance Snapshot History button', () {
    testWidgets(
      'K4: OverviewScreen Finance Snapshot History button renders without overflow at 360x800 with and without onScanReceipt',
      (WidgetTester tester) async {
        await setViewport(tester, const Size(360, 800));
        final storage = MemoryTokenStorage(
          initialServerUrl: 'http://192.168.1.5:8000',
          initialAccessToken: 'tok-1',
          initialRefreshToken: 'ref-1',
        );
        final client = MockClient((request) async {
          final path = request.url.path;
          if (path == '/api/v1/finance/summary') {
            return http.Response(jsonEncode(sampleFinanceSummary()), 200);
          }
          if (baseHomeResponses(path).isNotEmpty) {
            return http.Response(jsonEncode(baseHomeResponses(path)), 200);
          }
          return http.Response('{}', 200);
        });
        final api = JarvisApiClient(storage: storage, httpClient: client);

        // With onScanReceipt
        final homeWithScan = HomeController(apiClient: api);
        addTearDown(homeWithScan.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: JarvisTheme.dark(),
            home: Scaffold(
              body: OverviewScreen(
                controller: homeWithScan,
                onScanReceipt: (_) {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final card = find.byKey(const Key('home_finance_card'));
        await tester.scrollUntilVisible(
          card,
          300,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.byKey(const Key('home_finance_scan_btn')), findsOneWidget);
        expect(
          find.byKey(const Key('home_finance_history_btn')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);

        // Without onScanReceipt
        final homeWithoutScan = HomeController(apiClient: api);
        addTearDown(homeWithoutScan.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: JarvisTheme.dark(),
            home: Scaffold(body: OverviewScreen(controller: homeWithoutScan)),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const Key('home_finance_card')),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.byKey(const Key('home_finance_scan_btn')), findsNothing);
        expect(
          find.byKey(const Key('home_finance_history_btn')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Hold-out: MarkdownMessageText keeps **stars** literal inside inline code and handles CRLF bullets safely',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: JarvisTheme.dark(),
            home: const Scaffold(
              body: MarkdownMessageText(
                text: 'Run `echo **raw**` now\r\n* Item with `` and ****',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('echo **raw**'), findsOneWidget);
        expect(find.text('• '), findsOneWidget);
        expect(find.textContaining('Item with `` and ****'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
