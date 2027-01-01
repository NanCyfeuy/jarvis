import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../l10n.dart';
import '../storage/token_storage.dart';

/// Which replies of the assistant are read aloud.
enum SpokenReplies {
  /// Those to what was said, not to what was typed.
  whenSpoken,
  always,
  never;

  String get label => switch (this) {
    whenSpoken => tr('When I speak', 'Saat saya bicara'),
    always => tr('Always', 'Selalu'),
    never => tr('Never', 'Tidak pernah'),
  };
}

enum SpeechPace {
  slow(0.4),
  normal(0.5),
  fast(0.62);

  const SpeechPace(this.rate);

  /// As the speech plugin counts it, where 0.5 is the speed of the phone.
  final double rate;

  String get label => switch (this) {
    slow => tr('Slow', 'Pelan'),
    normal => tr('Normal', 'Biasa'),
    fast => tr('Fast', 'Cepat'),
  };
}

/// A voice of the phone.
@immutable
class SpeechVoice {
  const SpeechVoice({
    required this.name,
    required this.locale,
    this.needsNetwork = false,
  });

  final String name;

  /// Such as `id-ID`.
  final String locale;
  final bool needsNetwork;

  bool speaks(String languageCode) =>
      locale.toLowerCase().split(RegExp('[-_]')).first ==
      languageCode.toLowerCase().split(RegExp('[-_]')).first;

  @override
  bool operator ==(Object other) =>
      other is SpeechVoice && other.name == name && other.locale == locale;

  @override
  int get hashCode => Object.hash(name, locale);
}

@immutable
class SpeechSettings {
  const SpeechSettings({
    this.replies = SpokenReplies.whenSpoken,
    this.pace = SpeechPace.normal,
    this.voice,
  });

  /// Reads what [encode] wrote. Older versions only knew `true` for reading
  /// every reply.
  factory SpeechSettings.parse(String? text) {
    if (text == 'true') {
      return const SpeechSettings(replies: SpokenReplies.always);
    }
    try {
      final json = jsonDecode(text ?? '');
      if (json is Map) {
        final voice = json['voice'];
        return SpeechSettings(
          replies:
              SpokenReplies.values.asNameMap()['${json['replies']}'] ??
              SpokenReplies.whenSpoken,
          pace:
              SpeechPace.values.asNameMap()['${json['pace']}'] ??
              SpeechPace.normal,
          voice: voice is Map
              ? SpeechVoice(
                  name: '${voice['name']}',
                  locale: '${voice['locale']}',
                )
              : null,
        );
      }
    } on FormatException {
      // Nothing was chosen yet.
    }
    return const SpeechSettings();
  }

  final SpokenReplies replies;
  final SpeechPace pace;

  /// Null for the one that the phone uses.
  final SpeechVoice? voice;

  String encode() => jsonEncode({
    'replies': replies.name,
    'pace': pace.name,
    if (voice case final voice?)
      'voice': {'name': voice.name, 'locale': voice.locale},
  });

  SpeechSettings copyWith({
    SpokenReplies? replies,
    SpeechPace? pace,
    SpeechVoice? Function()? voice,
  }) => SpeechSettings(
    replies: replies ?? this.replies,
    pace: pace ?? this.pace,
    voice: voice == null ? this.voice : voice(),
  );
}

/// What holds in this isolate. The voice panel has one of its own and reads it
/// again for every request.
final ValueNotifier<SpeechSettings> speechSettings = ValueNotifier(
  const SpeechSettings(),
);

Future<void> loadSpeechSettings(TokenStorage storage) async {
  try {
    speechSettings.value = SpeechSettings.parse(await storage.readSpeech());
  } catch (_) {
    // What was known before still holds.
  }
}

Future<void> useSpeechSettings(
  TokenStorage storage,
  SpeechSettings settings,
) async {
  speechSettings.value = settings;
  try {
    await storage.writeSpeech(settings.encode());
  } catch (_) {
    // It holds until the app is closed.
  }
}
