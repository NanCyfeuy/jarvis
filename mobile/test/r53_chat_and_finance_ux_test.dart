import 'dart:async';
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
import 'package:jarvis_mobile/features/home/home_screen.dart';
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

  Map<String, dynamic> sampleTransaction({
    required String id,
    required String description,
    String txType = 'expense',
    double amount = 35000,
    String category = 'food',
    String occurredAt = '2026-12-20T05:30:00Z',
  }) {
    return {
      'id': id,
      'user_id': 'u-1',
      'tx_type': txType,
      'amount': amount,
      'currency': 'IDR',
      'category': category,
      'description': description,
      'occurred_at': occurredAt,
      'notes': null,
      'created_at': occurredAt,
      'updated_at': occurredAt,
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
      await tester.tap(find.text('Chat'));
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

  group('K4: Finance History Sheet & HomeController transaction methods', () {
    test(
      'K4: HomeController fetchTransactions sends month and tx_type and deleteTransaction guards concurrency and refreshes',
      () async {
        final storage = MemoryTokenStorage(
          initialServerUrl: 'http://192.168.1.5:8000',
          initialAccessToken: 'tok-1',
          initialRefreshToken: 'ref-1',
        );

        final capturedQueries = <Map<String, String>>[];
        var deleteCalls = 0;
        var summaryCalls = 0;
        var briefingCalls = 0;
        var workspaceMutatedCalls = 0;
        final deleteGate = Completer<void>();

        final client = MockClient((request) async {
          final path = request.url.path;
          if (request.method == 'GET' && path == '/api/v1/finance/transactions') {
            capturedQueries.add(request.url.queryParameters);
            return http.Response(
              jsonEncode({
                'items': [
                  sampleTransaction(
                    id: 'tx-1',
                    description: 'Kopi Pagi',
                    amount: 25000,
                  ),
                ],
                'total': 1,
              }),
              200,
            );
          }
          if (request.method == 'DELETE' &&
              path == '/api/v1/finance/transactions/tx-1') {
            deleteCalls++;
            await deleteGate.future;
            return http.Response('', 204);
          }
          if (path == '/api/v1/finance/summary') {
            summaryCalls++;
            return http.Response(
              jsonEncode(sampleFinanceSummary(totalExpense: 125000)),
              200,
            );
          }
          if (path == '/api/v1/briefings/today') {
            briefingCalls++;
            return http.Response(jsonEncode(baseHomeResponses(path)), 200);
          }
          return http.Response('{}', 200);
        });

        final api = JarvisApiClient(storage: storage, httpClient: client);
        final controller = HomeController(
          apiClient: api,
          onWorkspaceMutated: () => workspaceMutatedCalls++,
        );
        addTearDown(controller.dispose);

        final items = await controller.fetchTransactions(
          month: '2026-12',
          txType: 'expense',
          limit: 50,
        );
        expect(items, hasLength(1));
        expect(items.first.id, 'tx-1');
        expect(capturedQueries.single, {
          'month': '2026-12',
          'tx_type': 'expense',
          'limit': '50',
        });

        final firstDelete = controller.deleteTransaction('tx-1');
        final duplicateDelete = await controller.deleteTransaction('tx-1');
        expect(duplicateDelete, isFalse);

        deleteGate.complete();
        expect(await firstDelete, isTrue);
        expect(deleteCalls, 1);
        expect(summaryCalls, 1);
        expect(briefingCalls, 1);
        expect(workspaceMutatedCalls, 1);
        expect(controller.financeSummary?.totalExpense, 125000);
      },
    );

    testWidgets(
      'K4: HomeScreen Finance Snapshot History button renders without overflow at 360x800 with and without onScanReceipt',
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
              body: HomeScreen(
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
            home: Scaffold(body: HomeScreen(controller: homeWithoutScan)),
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
      'K4: FinanceHistorySheet navigates months with rollover, filters by type, retries errors, shows empty state, and deletes with confirmation at 360x800',
      (WidgetTester tester) async {
        await setViewport(tester, const Size(360, 800));
        final storage = MemoryTokenStorage(
          initialServerUrl: 'http://192.168.1.5:8000',
          initialAccessToken: 'tok-1',
          initialRefreshToken: 'ref-1',
        );

        final now = DateTime.now();
        String fmtMonth(int y, int m) =>
            '${y.toString().padLeft(4, '0')}-${m.toString().padLeft(2, '0')}';
        final currentMonth = fmtMonth(now.year, now.month);
        final nextYear = now.month == 12 ? now.year + 1 : now.year;
        final nextMonthNum = now.month == 12 ? 1 : now.month + 1;
        final nextMonth = fmtMonth(nextYear, nextMonthNum);

        final txRequests = <Map<String, String>>[];
        final deletedIds = <String>[];
        var shouldFailNextFetch = false;
        var currentExpenseTotal = 150000.0;
        var currentItems = <Map<String, dynamic>>[
          sampleTransaction(
            id: 'tx-exp-1',
            description: 'Nasi Goreng',
            txType: 'expense',
            amount: 35000,
            category: 'food',
          ),
          sampleTransaction(
            id: 'tx-inc-1',
            description: 'Freelance Bonus',
            txType: 'income',
            amount: 500000,
            category: 'salary',
          ),
        ];

        final client = MockClient((request) async {
          final path = request.url.path;
          if (request.method == 'GET' && path == '/api/v1/finance/transactions') {
            txRequests.add(request.url.queryParameters);
            if (shouldFailNextFetch) {
              shouldFailNextFetch = false;
              return http.Response(
                jsonEncode({'detail': {'message': 'Server busy'}}),
                503,
              );
            }
            final month = request.url.queryParameters['month'];
            final txType = request.url.queryParameters['tx_type'];
            if (month != currentMonth) {
              return http.Response(
                jsonEncode({'items': <dynamic>[], 'total': 0}),
                200,
              );
            }
            final filtered = currentItems.where((item) {
              if (txType == null || txType.isEmpty) {
                return true;
              }
              return item['tx_type'] == txType;
            }).toList();
            return http.Response(
              jsonEncode({'items': filtered, 'total': filtered.length}),
              200,
            );
          }
          if (request.method == 'DELETE' &&
              path.startsWith('/api/v1/finance/transactions/')) {
            final id = path.split('/').last;
            deletedIds.add(id);
            currentItems = currentItems
                .where((item) => item['id'] != id)
                .toList();
            currentExpenseTotal = 115000.0;
            return http.Response('', 204);
          }
          if (path == '/api/v1/finance/summary') {
            return http.Response(
              jsonEncode(
                sampleFinanceSummary(totalExpense: currentExpenseTotal),
              ),
              200,
            );
          }
          if (baseHomeResponses(path).isNotEmpty) {
            return http.Response(jsonEncode(baseHomeResponses(path)), 200);
          }
          return http.Response('{}', 200);
        });

        final api = JarvisApiClient(storage: storage, httpClient: client);
        final home = HomeController(apiClient: api);
        addTearDown(home.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: JarvisTheme.dark(),
            home: Scaffold(
              body: HomeScreen(controller: home, onScanReceipt: (_) {}),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const Key('home_finance_history_btn')),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.byKey(const Key('home_finance_history_btn')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('finance_history_sheet')), findsOneWidget);
        expect(
          find.byKey(const Key('finance_history_month_label')),
          findsOneWidget,
        );
        expect(find.text('Nasi Goreng'), findsOneWidget);
        expect(find.text('Freelance Bonus'), findsOneWidget);
        expect(find.textContaining('IDR 35,000'), findsOneWidget);
        expect(txRequests.last['month'], currentMonth);

        // Filter Expense
        await tester.tap(find.widgetWithText(ChoiceChip, 'Expense'));
        await tester.pumpAndSettle();
        expect(txRequests.last['tx_type'], 'expense');
        expect(find.text('Nasi Goreng'), findsOneWidget);
        expect(find.text('Freelance Bonus'), findsNothing);

        // Filter Income
        await tester.tap(find.widgetWithText(ChoiceChip, 'Income'));
        await tester.pumpAndSettle();
        expect(txRequests.last['tx_type'], 'income');
        expect(find.text('Freelance Bonus'), findsOneWidget);
        expect(find.text('Nasi Goreng'), findsNothing);

        // Back to All
        await tester.tap(find.widgetWithText(ChoiceChip, 'All'));
        await tester.pumpAndSettle();
        expect(txRequests.last.containsKey('tx_type'), isFalse);

        // Next month -> empty state (also verifies Dec->Jan rollover when now.month == 12)
        await tester.tap(find.byKey(const Key('finance_history_next_month')));
        await tester.pumpAndSettle();
        expect(txRequests.last['month'], nextMonth);
        expect(find.textContaining('No transactions'), findsOneWidget);

        // Error state + Retry when navigating back to current month
        shouldFailNextFetch = true;
        await tester.tap(find.byKey(const Key('finance_history_prev_month')));
        await tester.pumpAndSettle();
        expect(find.text('Retry'), findsOneWidget);

        await tester.tap(find.text('Retry'));
        await tester.pumpAndSettle();
        expect(find.text('Nasi Goreng'), findsOneWidget);

        // Delete with confirmation dialog
        await tester.tap(find.byKey(const Key('finance_tx_delete_tx-exp-1')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('delete_transaction_dialog')),
          findsOneWidget,
        );

        await tester.tap(
          find.descendant(
            of: find.byKey(const Key('delete_transaction_dialog')),
            matching: find.text('Delete'),
          ),
        );
        await tester.pumpAndSettle();

        expect(deletedIds, ['tx-exp-1']);
        expect(find.text('Nasi Goreng'), findsNothing);
        expect(find.text('Freelance Bonus'), findsOneWidget);
        expect(home.financeSummary?.totalExpense, 115000.0);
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

    testWidgets(
      'Hold-out: FinanceHistorySheet cancelling delete dialog skips DELETE and preserves row',
      (WidgetTester tester) async {
        await setViewport(tester, const Size(360, 800));
        final storage = MemoryTokenStorage(
          initialServerUrl: 'http://192.168.1.5:8000',
          initialAccessToken: 'tok-1',
          initialRefreshToken: 'ref-1',
        );
        var deleteCalls = 0;

        final client = MockClient((request) async {
          final path = request.url.path;
          if (request.method == 'GET' && path == '/api/v1/finance/transactions') {
            return http.Response(
              jsonEncode({
                'items': [
                  sampleTransaction(
                    id: 'tx-keep-1',
                    description: 'Keep Coffee',
                    txType: 'expense',
                    amount: 25000,
                    category: 'food',
                  ),
                ],
                'total': 1,
              }),
              200,
            );
          }
          if (request.method == 'DELETE' &&
              path.startsWith('/api/v1/finance/transactions/')) {
            deleteCalls++;
            return http.Response('', 204);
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
        final home = HomeController(apiClient: api);
        addTearDown(home.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: JarvisTheme.light(),
            home: Scaffold(body: HomeScreen(controller: home)),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const Key('home_finance_history_btn')),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.byKey(const Key('home_finance_history_btn')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('finance_tx_delete_tx-keep-1')));
        await tester.pumpAndSettle();

        await tester.tap(
          find.descendant(
            of: find.byKey(const Key('delete_transaction_dialog')),
            matching: find.text('Cancel'),
          ),
        );
        await tester.pumpAndSettle();

        expect(deleteCalls, 0);
        expect(find.text('Keep Coffee'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
