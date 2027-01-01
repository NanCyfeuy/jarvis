import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/core/voice/speech_settings.dart';
import 'package:jarvis_mobile/core/voice/spoken_decision.dart';
import 'package:jarvis_mobile/core/voice/voice_service.dart';
import 'package:jarvis_mobile/features/chat/spoken_reply.dart';
import 'package:jarvis_mobile/features/quick_voice/speech_page.dart';

import 'support/fake_assistant.dart';

InlineActionItem _action(
  String type,
  String title, {
  Map<String, dynamic> payload = const {},
  String status = 'pending',
}) => InlineActionItem(
  proposalId: title,
  actionType: type,
  summary: title,
  isApprovalCard: status == 'pending',
  riskLevel: '3',
  payload: payload,
  canUndo: false,
  status: status,
);

ChatMessageItem _reply(
  String content, [
  List<InlineActionItem> actions = const [],
]) => ChatMessageItem(
  id: 'm',
  conversationId: 'c',
  role: 'assistant',
  content: content,
  metadata: null,
  createdAt: DateTime(2027),
).copyWith(inlineActions: actions);

void main() {
  tearDown(() {
    appLanguage.value = AppLanguage.en;
    speechSettings.value = const SpeechSettings();
  });

  group('an answer', () {
    const approve = SpokenDecision.approve;
    const reject = SpokenDecision.reject;
    const unclear = SpokenDecision.unclear;
    // What was said, then what it means, and what it means for a deletion.
    const answers = {
      'Setuju': (approve, approve),
      'setuju semua': (approve, approve),
      'saya setuju': (approve, approve),
      'ya': (approve, unclear),
      'Iya, boleh dong': (approve, unclear),
      'oke lanjut': (approve, unclear),
      'ya, hapus': (approve, approve),
      'ya kirim saja': (approve, approve),
      'yes, delete it': (approve, approve),
      'hapus': (unclear, unclear),
      'tidak': (reject, reject),
      'nggak usah': (unclear, unclear),
      'tidak setuju': (reject, reject),
      'jangan dihapus': (unclear, unclear),
      'jangan hapus': (reject, reject),
      "don't": (reject, reject),
      'tolak saja': (reject, reject),
      'batalkan': (reject, reject),
      'jangan tolak': (unclear, unclear),
      'tidak batal': (unclear, unclear),
      'setuju atau tolak': (unclear, unclear),
      'setuju tolak': (unclear, unclear),
      'ya tapi jam tiga': (unclear, unclear),
      'besok hujan': (unclear, unclear),
      '': (unclear, unclear),
    };
    for (final MapEntry(key: words, value: (usual, strict))
        in answers.entries) {
      test('“$words”', () {
        expect(readDecision(words, isStrict: false), usual);
        expect(readDecision(words, isStrict: true), strict);
      });
    }
  });

  group('what is read aloud', () {
    test('a short reply as it is, without emoji and marks', () {
      expect(
        spokenReply(_reply('**Siap!** Rapat jam 14.00 👍'), asks: true),
        'Siap! Rapat jam 14:00.',
      );
    });

    test('a list as sentences, and only the beginning of a long reply', () {
      appLanguage.value = AppLanguage.id;
      final long = [
        'Tugas minggu ini:',
        for (var i = 1; i < 30; i++) '- Tugas nomor $i',
      ].join('\n');
      final spoken = spokenReply(_reply(long), asks: false);
      expect(spoken, startsWith('Tugas minggu ini: Tugas nomor 1. Tugas'));
      expect(spoken, endsWith('Selengkapnya ada di layar.'));
      expect(spoken.length, lessThan(340));
    });

    test('what waits for approval, with its details', () {
      appLanguage.value = AppLanguage.id;
      final event = _action(
        'add_events',
        'Kegiatan “Rapat”',
        payload: {
          'events': [
            {
              'title': 'Rapat',
              'day': '2020-05-04',
              'start_time': '14:00',
              'end_time': '15:00',
            },
          ],
        },
      );
      expect(
        spokenReply(_reply('Saya siapkan.', [event]), asks: true),
        'Saya siapkan. Kegiatan “Rapat”. 4 Mei 2020, 14:00 sampai 15:00. '
        'Setuju atau tolak?',
      );
      expect(
        spokenReply(_reply('', [event]), asks: false),
        endsWith('Putuskan di layar.'),
      );
      final mail = _action(
        'send_email',
        'Kirim email',
        payload: {'to': 'dina@example.com', 'subject': 'Izin'},
      );
      expect(
        spokenReply(_reply('', [mail]), asks: true),
        contains('kepada dina@example.com, tentang Izin'),
      );
    });

    test('too many actions are not approved by ear', () {
      final many = [for (var i = 0; i < 4; i++) _action('create_task', 'T$i')];
      expect(
        spokenReply(_reply('', many), asks: true),
        '4 actions wait for you. Decide on the screen.',
      );
    });

    test('what was done when the reply has no words', () {
      final done = _action('create_task', 'Buy milk', status: 'executed');
      expect(spokenReply(_reply('', [done]), asks: true), contains('Buy milk'));
    });

    test('nothing for a number that only looks like a time', () {
      expect(sanitizeTextForSpeech('IPK 3.50'), 'IPK 3.50');
    });
  });

  test('the settings are kept, also those of older versions', () {
    expect(SpeechSettings.parse(null).replies, SpokenReplies.whenSpoken);
    expect(SpeechSettings.parse('false').replies, SpokenReplies.whenSpoken);
    expect(SpeechSettings.parse('true').replies, SpokenReplies.always);
    const voice = SpeechVoice(name: 'v', locale: 'id-ID');
    final read = SpeechSettings.parse(
      const SpeechSettings(
        replies: SpokenReplies.never,
        pace: SpeechPace.fast,
        voice: voice,
      ).encode(),
    );
    expect(read.replies, SpokenReplies.never);
    expect(read.pace, SpeechPace.fast);
    expect(read.voice, voice);
    expect(voice.speaks('id'), isTrue);
    expect(voice.speaks('en-US'), isFalse);
  });

  group('the page', () {
    Future<(MemoryTokenStorage, FakeVoice)> open(
      WidgetTester tester, {
      List<SpeechVoice> voices = const [],
      double scale = 1,
    }) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final storage = MemoryTokenStorage();
      final voice = FakeVoice();
      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.dark(),
          home: SpeechPage(
            storage: storage,
            voice: voice,
            readVoices: (_) async => voices,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (storage, voice);
    }

    Future<void> choose(WidgetTester tester, String row, String option) async {
      await tester.tap(find.byKey(Key(row)));
      await tester.pumpAndSettle();
      await tester.tap(find.text(option).last);
      await tester.pumpAndSettle();
    }

    testWidgets('keeps which language is spoken', (tester) async {
      final (storage, voice) = await open(tester, voices: const []);
      expect(listeningLocale('en'), 'en_US');
      await choose(tester, 'speech_language', 'Indonesia');
      expect(listeningLocale('en'), 'id_ID');
      expect(
        SpeechSettings.parse(await storage.readSpeech()).language,
        SpeechLanguage.id,
      );
      expect(voice.spoken, isEmpty);
    });

    testWidgets('keeps what is chosen and lets it be heard', (tester) async {
      final (storage, voice) = await open(
        tester,
        voices: const [
          SpeechVoice(name: 'a', locale: 'en-US'),
          SpeechVoice(name: 'b', locale: 'en-US', needsNetwork: true),
        ],
      );
      await choose(tester, 'speech_replies', 'Always');
      expect(voice.spoken, isEmpty);
      await choose(tester, 'speech_voice', 'Voice 2, needs internet');
      await choose(tester, 'speech_pace', 'Slow');
      expect(voice.spoken, hasLength(2));
      final kept = SpeechSettings.parse(await storage.readSpeech());
      expect(kept.replies, SpokenReplies.always);
      expect(kept.voice?.name, 'b');
      expect(kept.pace, SpeechPace.slow);
      await choose(tester, 'speech_voice', 'Voice of the phone');
      expect(speechSettings.value.voice, isNull);
    });

    testWidgets('says when the phone has no voice, with large text too', (
      tester,
    ) async {
      await open(tester, scale: 2);
      expect(find.byKey(const Key('speech_voice')), findsNothing);
      await tester.scrollUntilVisible(
        find.textContaining('has no voice for English'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
