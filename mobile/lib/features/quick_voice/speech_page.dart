import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/assistant_name.dart';
import '../../core/l10n.dart';
import '../../core/storage/token_storage.dart';
import '../../core/voice/speech_settings.dart';
import '../../core/voice/voice_service.dart';
import '../../shared/widgets/app_ui.dart';
import '../../shared/widgets/option_sheet.dart';

/// When the assistant speaks, and how it sounds.
class SpeechPage extends StatefulWidget {
  const SpeechPage({
    super.key,
    required this.storage,
    this.voice,
    this.readVoices = readPhoneVoices,
  });

  final TokenStorage storage;
  final VoiceInteractionService? voice;
  final Future<List<SpeechVoice>> Function(String languageCode) readVoices;

  @override
  State<SpeechPage> createState() => _SpeechPageState();
}

class _SpeechPageState extends State<SpeechPage> {
  /// Stands for the voice of the phone in the list of choices.
  static const _usual = SpeechVoice(name: '', locale: '');

  late final VoiceInteractionService _voice =
      widget.voice ?? DeviceVoiceInteractionService();

  /// Null until the phone has answered.
  List<SpeechVoice>? _voices;
  bool _isPlaying = false;

  String get _language => appLanguage.value.name;

  @override
  void initState() {
    super.initState();
    _readVoices();
  }

  Future<void> _readVoices() async {
    final voices = await widget.readVoices(_language);
    if (mounted) {
      setState(() => _voices = voices);
    }
  }

  @override
  void dispose() {
    unawaited(_voice.dispose());
    super.dispose();
  }

  Future<void> _use(SpeechSettings settings, {bool plays = true}) async {
    await useSpeechSettings(widget.storage, settings);
    if (mounted && plays) {
      await _play();
    }
  }

  Future<void> _play() async {
    await _voice.stopSpeaking();
    if (!mounted) {
      return;
    }
    setState(() => _isPlaying = true);
    await _voice.speak(
      tr(
        'This is how I sound. Your meeting is at two. Approve or reject?',
        'Beginilah suara saya. Rapat Anda jam 14:00. Setuju atau tolak?',
      ),
      languageCode: _language,
      onComplete: () {
        if (mounted) {
          setState(() => _isPlaying = false);
        }
      },
    );
  }

  Future<void> _stop() async {
    await _voice.stopSpeaking();
    if (mounted) {
      setState(() => _isPlaying = false);
    }
  }

  /// Their names, such as `id-id-x-idc-local`, say nothing to the user.
  String _nameOf(SpeechVoice voice) {
    final index = _voices?.indexOf(voice) ?? -1;
    if (voice == _usual || index < 0) {
      return tr('Voice of the phone', 'Bawaan HP');
    }
    final name = tr('Voice ${index + 1}', 'Suara ${index + 1}');
    return _voices![index].needsNetwork
        ? tr('$name, needs internet', '$name, perlu internet')
        : name;
  }

  Future<void> _chooseLanguage(SpeechSettings settings) async {
    final picked = await pickOption(context, {
      for (final item in SpeechLanguage.values) item: item.label,
    }, settings.language);
    if (picked != null) {
      await _use(settings.copyWith(language: picked), plays: false);
    }
  }

  Future<void> _chooseReplies(SpeechSettings settings) async {
    final picked = await pickOption(context, {
      for (final item in SpokenReplies.values) item: item.label,
    }, settings.replies);
    if (picked != null) {
      await _use(settings.copyWith(replies: picked), plays: false);
    }
  }

  Future<void> _choosePace(SpeechSettings settings) async {
    final picked = await pickOption(context, {
      for (final item in SpeechPace.values) item: item.label,
    }, settings.pace);
    if (picked != null) {
      await _use(settings.copyWith(pace: picked));
    }
  }

  Future<void> _chooseVoice(SpeechSettings settings) async {
    final voices = [_usual, ...?_voices];
    final picked = await pickOption(context, {
      for (final (index, voice) in voices.indexed) index: _nameOf(voice),
    }, max(0, voices.indexOf(settings.voice ?? _usual)));
    if (picked != null) {
      await _use(
        settings.copyWith(voice: () => picked == 0 ? null : voices[picked]),
      );
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: speechSettings,
    builder: (context, settings, _) => SubPage(
      title: tr('Spoken replies', 'Jawaban bersuara'),
      children: [
        AppCard(
          children: [
            ValueRow(
              key: const Key('speech_language'),
              icon: LucideIcons.languages,
              label: tr('Language you speak', 'Bahasa bicara'),
              value: settings.language.label,
              onTap: () => _chooseLanguage(settings),
            ),
            ValueRow(
              key: const Key('speech_replies'),
              icon: LucideIcons.volume2,
              label: tr('Read aloud', 'Dibacakan'),
              value: settings.replies.label,
              onTap: () => _chooseReplies(settings),
            ),
            if (_voices?.isNotEmpty ?? false)
              ValueRow(
                key: const Key('speech_voice'),
                icon: LucideIcons.audioLines,
                label: tr('Voice', 'Suara'),
                value: _nameOf(settings.voice ?? _usual),
                onTap: () => _chooseVoice(settings),
              ),
            ValueRow(
              key: const Key('speech_pace'),
              icon: LucideIcons.gauge,
              label: tr('Speed', 'Kecepatan'),
              value: settings.pace.label,
              onTap: () => _choosePace(settings),
            ),
            AppRow(
              key: const Key('speech_play'),
              minHeight: 52,
              leading: Icon(
                _isPlaying ? LucideIcons.circleStop : LucideIcons.play,
                size: 22,
              ),
              title: _isPlaying
                  ? tr('Stop', 'Berhenti')
                  : tr('Hear a sample', 'Dengarkan contoh'),
              onTap: _isPlaying ? _stop : _play,
            ),
          ],
        ),
        if (_voices?.isEmpty ?? false)
          EmptyText(
            tr(
              'This phone has no voice for English yet. Download one in its '
                  'settings, under Text-to-speech output.',
              'HP ini belum punya suara Bahasa Indonesia. Unduh di setelan '
                  'HP, bagian Output text-to-speech.',
            ),
          ),
        EmptyText(
          tr(
            'When you speak, $assistantName answers aloud and asks before it '
                'changes something. Say “approve” or “reject”. A deletion or a '
                'mail needs “approve” or “yes, delete”. A tap on the screen '
                'ends the voice.',
            'Kalau Anda bicara, $assistantName menjawab dengan suara dan '
                'bertanya dulu sebelum mengubah sesuatu. Jawab “setuju” atau '
                '“tolak”. Untuk menghapus atau mengirim email, ucapkan '
                '“setuju” atau “ya, hapus”. Ketuk layar untuk menghentikan '
                'suaranya.',
          ),
        ),
      ],
    ),
  );
}
