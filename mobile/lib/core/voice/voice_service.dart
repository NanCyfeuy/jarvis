import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../../core/l10n.dart';
import 'speech_settings.dart';

/// Ends each line of a list or a heading, so that it is not read on into the
/// next one.
String sentencesOfLines(String text) => text.trim().replaceAllMapped(
  RegExp(r'([^\s.,;:!?])[ \t]*\n\s*'),
  (match) => '${match.group(1)}.\n',
);

/// Says what a voice would spell out or skip.
String _pronounceable(String text) => text
    .replaceAll(
      RegExp(
        r'[\p{Extended_Pictographic}\u{1F1E6}-\u{1F1FF}\u{1F3FB}-\u{1F3FF}\u200d\ufe0f\u20e3]',
        unicode: true,
      ),
      '',
    )
    .replaceAll('→', tr(' to ', ' menjadi '))
    // `14.00–15.00`, and `jam 14.00`, which would be read as a number.
    .replaceAllMapped(
      RegExp(r'\b(\d{1,2})[.:](\d{2})\s*[–-]\s*(\d{1,2})[.:](\d{2})\b'),
      (match) =>
          '${match[1]}:${match[2]} ${tr('to', 'sampai')} '
          '${match[3]}:${match[4]}',
    )
    .replaceAllMapped(
      RegExp(r'\b(jam|pukul)\s+(\d{1,2})\.(\d{2})\b', caseSensitive: false),
      (match) => '${match[1]} ${match[2]}:${match[3]}',
    );

String sanitizeTextForSpeech(String raw) {
  if (raw.trim().isEmpty) {
    return '';
  }

  var text = _pronounceable(raw);
  text = text.replaceAllMapped(
    RegExp(r'\[([^\]]+)\]\([^)]+\)'),
    (match) => match.group(1) ?? '',
  );
  text = text.replaceAll(RegExp(r'```[a-zA-Z0-9_-]*'), ' ');
  text = text.replaceAll('`', '');
  text = text.replaceAll(RegExp(r'^\s*#{1,6}\s+', multiLine: true), '');
  text = text.replaceAll(RegExp(r'^\s*[-*•]\s+', multiLine: true), '');
  text = text.replaceAll('**', '');
  text = text.replaceAll('__', '');
  text = text.replaceAll('*', '');
  text = text.replaceAllMapped(
    RegExp(r'(^|[\s(])_([^_\n]+)_(?=$|[\s.,!?;:)])'),
    (match) => '${match.group(1) ?? ''}${match.group(2) ?? ''}',
  );
  text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return text;
}

abstract class VoiceInteractionService {
  Future<bool> initializeSpeech();

  Future<void> startListening({
    required void Function(String recognizedWords, bool finalResult) onResult,
    void Function(String message)? onError,
    void Function(bool listening)? onStatusChanged,
    String? localeId,
  });

  Future<void> stopListening();

  Future<void> cancelListening();

  Future<void> speak(
    String text, {
    String? languageCode,
    VoidCallback? onComplete,
  });

  Future<void> stopSpeaking();

  Future<void> dispose();
}

class DeviceVoiceInteractionService implements VoiceInteractionService {
  SpeechToText? _speech;
  static FlutterTts? _sharedTts;

  /// One for the whole app: another one would take its callbacks away.
  static FlutterTts get _phoneTts => _sharedTts ??= FlutterTts();

  FlutterTts? _tts;
  bool _speechInitialized = false;
  void Function(String message)? _activeErrorCallback;
  void Function(bool listening)? _activeStatusCallback;

  SpeechToText _ensureSpeech() => _speech ??= SpeechToText();

  FlutterTts _ensureTts() => _tts ??= _phoneTts;

  @override
  Future<bool> initializeSpeech() async {
    if (_speechInitialized && (_speech?.isAvailable ?? false)) {
      return true;
    }
    try {
      final speech = _ensureSpeech();
      final available = await speech.initialize(
        onError: (error) {
          _activeErrorCallback?.call(error.errorMsg);
          _activeStatusCallback?.call(false);
        },
        onStatus: (status) {
          final listening = status == 'listening';
          _activeStatusCallback?.call(listening);
        },
      );
      _speechInitialized = available;
      return available;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> startListening({
    required void Function(String recognizedWords, bool finalResult) onResult,
    void Function(String message)? onError,
    void Function(bool listening)? onStatusChanged,
    String? localeId,
  }) async {
    _activeErrorCallback = onError;
    _activeStatusCallback = onStatusChanged;
    try {
      final speech = _ensureSpeech();
      onStatusChanged?.call(true);
      await speech.listen(
        listenOptions: SpeechListenOptions(
          localeId: localeId,
          partialResults: true,
          cancelOnError: true,
          listenMode: ListenMode.dictation,
        ),
        onResult: (result) {
          onResult(result.recognizedWords, result.finalResult);
        },
      );
    } on MissingPluginException {
      onStatusChanged?.call(false);
      onError?.call(tr('Voice input is not supported on this device.', 'HP ini tidak mendukung input suara.'));
    } catch (e) {
      onStatusChanged?.call(false);
      onError?.call(e.toString());
    }
  }

  @override
  Future<void> stopListening() async {
    final speech = _speech;
    if (speech == null) {
      return;
    }
    try {
      await speech.stop();
    } on MissingPluginException {
      return;
    } catch (_) {
      return;
    } finally {
      _activeStatusCallback?.call(false);
    }
  }

  @override
  Future<void> cancelListening() async {
    final speech = _speech;
    if (speech == null) {
      return;
    }
    try {
      await speech.cancel();
    } on MissingPluginException {
      return;
    } catch (_) {
      return;
    } finally {
      _activeStatusCallback?.call(false);
    }
  }

  @override
  Future<void> speak(
    String text, {
    String? languageCode,
    VoidCallback? onComplete,
  }) async {
    final cleaned = text.trim();
    if (cleaned.isEmpty) {
      onComplete?.call();
      return;
    }
    try {
      final tts = _ensureTts();
      final locale = _resolveTtsLocale(languageCode);
      try {
        await tts.setLanguage(locale);
        final settings = speechSettings.value;
        await tts.setSpeechRate(settings.pace.rate);
        final voice = settings.voice;
        if (voice != null && voice.speaks(locale)) {
          await tts.setVoice({'name': voice.name, 'locale': voice.locale});
        }
      } catch (_) {}

      try {
        tts.setCompletionHandler(() {
          onComplete?.call();
        });
        tts.setCancelHandler(() {
          onComplete?.call();
        });
        tts.setErrorHandler((_) {
          onComplete?.call();
        });
      } catch (_) {}

      // Music gets quieter meanwhile.
      await tts.speak(cleaned, focus: true);
    } on MissingPluginException {
      onComplete?.call();
    } catch (_) {
      onComplete?.call();
    }
  }

  @override
  Future<void> stopSpeaking() async {
    final tts = _tts;
    if (tts == null) {
      return;
    }
    try {
      await tts.stop();
    } on MissingPluginException {
      return;
    } catch (_) {
      return;
    }
  }

  @override
  Future<void> dispose() async {
    _activeErrorCallback = null;
    _activeStatusCallback = null;
    if (_speech != null) {
      try {
        await _speech!.cancel();
      } catch (_) {}
    }
    if (_tts != null) {
      try {
        await _tts!.stop();
      } catch (_) {}
    }
  }

  String _resolveTtsLocale(String? languageCode) {
    final normalized = (languageCode ?? 'id').trim().toLowerCase();
    if (normalized == 'en' || normalized.startsWith('en-') || normalized.startsWith('en_')) {
      return 'en-US';
    }
    if (normalized == 'id' || normalized.startsWith('id-') || normalized.startsWith('id_')) {
      return 'id-ID';
    }
    return normalized;
  }
}

/// The voices of the phone for [languageCode], those that work offline first.
Future<List<SpeechVoice>> readPhoneVoices(String languageCode) async {
  try {
    final voices = await DeviceVoiceInteractionService._phoneTts.getVoices;
    if (voices is! List) {
      return const [];
    }
    final found = {
      for (final voice in voices.whereType<Map<Object?, Object?>>())
        if (!'${voice['features']}'.contains('notInstalled'))
          SpeechVoice(
            name: '${voice['name']}',
            locale: '${voice['locale']}',
            needsNetwork: '${voice['network_required']}' == '1',
          ),
    }.where((voice) => voice.speaks(languageCode)).toList();
    return found..sort(
      (a, b) => a.needsNetwork == b.needsNetwork
          ? a.name.compareTo(b.name)
          : a.needsNetwork
          ? 1
          : -1,
    );
  } catch (_) {
    return const [];
  }
}
