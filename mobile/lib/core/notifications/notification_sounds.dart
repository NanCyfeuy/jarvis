import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../l10n.dart';
import '../storage/token_storage.dart';

/// Kinds of notifications that share one sound. The names are stored.
enum SoundGroup { tasks, habits, rest, classes, focus, money, summary }

/// The notification channels of the app. Android fixes the sound of a channel
/// when it is made, so every other sound gets a channel of its own, whose id
/// starts with [id]. The names are stored, and Android remembers the ids.
enum AlertChannel {
  reminders('jarvis_reminders', SoundGroup.tasks, Importance.high),
  cards('jarvis_cards', SoundGroup.tasks, Importance.defaultImportance),
  habits('jarvis_habits', SoundGroup.habits, Importance.high),
  workouts('jarvis_workouts', SoundGroup.habits, Importance.high),
  rest('jarvis_rest_end', SoundGroup.rest, Importance.high),
  classes('jarvis_classes', SoundGroup.classes, Importance.high),
  focus('jarvis_focus', SoundGroup.focus, Importance.high),

  /// Shares the channel of the reminders until it gets a sound of its own.
  money('jarvis_money', SoundGroup.money, Importance.high, 'jarvis_reminders'),
  briefings(
    'jarvis_briefings',
    SoundGroup.summary,
    Importance.defaultImportance,
  ),
  weekly(
    'jarvis_weekly_summary',
    SoundGroup.summary,
    Importance.defaultImportance,
  ),
  routines('jarvis_routines', SoundGroup.summary, Importance.defaultImportance);

  const AlertChannel(this.id, this.group, this.importance, [String? defaultId])
    : defaultId = defaultId ?? id;

  final String id;
  final SoundGroup group;

  /// Until the user changes it in the settings of the phone.
  final Importance importance;

  /// The channel with the default sound.
  final String defaultId;

  /// Whose name the channel called [id] has, which can belong to two kinds.
  AlertChannel namesakeOf(String id) => id == reminders.id ? reminders : this;

  static List<AlertChannel> of(SoundGroup group) => [
    for (final channel in values)
      if (channel.group == group) channel,
  ];

  /// Whether the app made the channel called [id], for any sound.
  static bool isOwn(String id) => values.any(
    (channel) => id == channel.id || id.startsWith('${channel.id}_'),
  );

  String get label => switch (this) {
    reminders => tr('Reminders', 'Pengingat'),
    cards => tr('Flash cards', 'Kartu hafalan'),
    habits => tr('Habits', 'Kebiasaan'),
    workouts => tr('Workouts', 'Olahraga'),
    rest => tr('End of a rest', 'Istirahat selesai'),
    classes => tr('Classes', 'Kelas'),
    focus => tr('Focus', 'Fokus'),
    money => tr('Debts and subscriptions', 'Utang dan langganan'),
    briefings => tr('Daily summary', 'Ringkasan harian'),
    weekly => tr('Summary of the week', 'Ringkasan mingguan'),
    routines => tr('Routines', 'Rutinitas'),
  };

  String get description => switch (this) {
    reminders => tr(
      'Rings at the time of a reminder',
      'Berbunyi pada waktu pengingat',
    ),
    cards => tr(
      'Tells how many flash cards wait for a review',
      'Memberi tahu jumlah kartu yang menunggu diulang',
    ),
    habits => tr('Reminds you of your habits', 'Mengingatkan kebiasaan Anda'),
    workouts => tr(
      'Reminds you of your workouts',
      'Mengingatkan jadwal olahraga Anda',
    ),
    rest => tr(
      'Rings when a rest in a training is over',
      'Berbunyi saat istirahat latihan selesai',
    ),
    classes => tr(
      'Reminds you of your classes',
      'Mengingatkan jadwal kelas Anda',
    ),
    focus => tr(
      'Rings at the end of a focus session and of a break',
      'Berbunyi saat sesi fokus dan istirahat selesai',
    ),
    money => tr(
      'Reminds you of debts and subscriptions',
      'Mengingatkan utang dan langganan',
    ),
    briefings => tr('A summary of the day', 'Ringkasan hari ini'),
    weekly => tr(
      'Tells on Sunday when the summary of the week is ready',
      'Memberi tahu tiap Minggu saat ringkasan siap',
    ),
    routines => tr(
      'Tells when a routine is due while JARVIS is closed',
      'Memberi tahu waktu rutinitas saat JARVIS ditutup',
    ),
  };
}

/// What a notification sounds like.
@immutable
class NotificationSound {
  const NotificationSound._(this.key, {this.uri, this.title = ''});

  /// A ringtone or notification sound of the phone.
  factory NotificationSound.ofPhone(String uri, String title) {
    var hash = 0x811C9DC5;
    for (final unit in uri.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xFFFFFFFF;
    }
    return NotificationSound._(
      'phone_${hash.toRadixString(16).padLeft(8, '0')}',
      uri: uri,
      title: title,
    );
  }

  /// Whatever the user set for notifications on the phone.
  static const standard = NotificationSound._('default');
  static const vibration = NotificationSound._('vibrate');

  /// Made by `tool/make_sounds.py`, as `res/raw/sound_<key>.wav`.
  static const own = [
    NotificationSound._('two_notes'),
    NotificationSound._('bell'),
    NotificationSound._('tap'),
    NotificationSound._('call'),
  ];

  /// Stands in the ids of channels and in the stored choice.
  final String key;

  /// Only for a sound of the phone.
  final String? uri;
  final String title;

  bool get isOwn => own.contains(this);

  /// What the plugin takes. Null for the default and for no sound.
  AndroidNotificationSound? get source {
    final uri = this.uri;
    return uri != null
        ? UriAndroidNotificationSound(uri)
        : isOwn
        ? RawResourceAndroidNotificationSound('sound_$key')
        : null;
  }

  bool get isAudible => this != vibration;

  String get label => switch (key) {
    'default' => tr("The phone's default", 'Bawaan HP'),
    'vibrate' => tr('Vibration only', 'Getar saja'),
    'two_notes' => tr('Two soft notes', 'Dua nada lembut'),
    'bell' => tr('Light bell', 'Lonceng ringan'),
    'tap' => tr('Wooden tap', 'Ketukan kayu'),
    'call' => tr('Rising call', 'Tiga nada naik'),
    _ => title.isEmpty ? tr('Sound of the phone', 'Nada dari HP') : title,
  };

  @override
  bool operator ==(Object other) =>
      other is NotificationSound && other.key == key && other.uri == uri;

  @override
  int get hashCode => Object.hash(key, uri);
}

/// The sound of one group, and the channels that play it.
@immutable
class SoundChoice {
  const SoundChoice({
    this.sound = NotificationSound.standard,
    this.isMissing = false,
    this.versions = const <AlertChannel, int>{},
  });

  /// Null for what this version of the app does not know.
  static SoundChoice? fromJson(Object? json) {
    if (json is! Map) {
      return null;
    }
    final uri = json['uri'];
    final sound = uri is String
        ? NotificationSound.ofPhone(uri, '${json['title'] ?? ''}')
        : [
            NotificationSound.standard,
            NotificationSound.vibration,
            ...NotificationSound.own,
          ].where((sound) => sound.key == json['sound']).firstOrNull;
    if (sound == null) {
      return null;
    }
    final versions = json['versions'];
    return SoundChoice(
      sound: sound,
      isMissing: json['missing'] == true,
      versions: {
        if (versions is Map)
          for (final channel in AlertChannel.values)
            if (versions[channel.name] case final int version) channel: version,
      },
    );
  }

  /// What the user chose.
  final NotificationSound sound;

  /// Whether the phone cannot play [sound] any more. The default stands in.
  final bool isMissing;

  /// A channel that the user changed in the settings of the phone keeps those
  /// changes for ever, also when it is deleted and made again. To choose its
  /// sound once more takes a channel with the next number. Without a number it
  /// is the first one.
  final Map<AlertChannel, int> versions;

  NotificationSound get played =>
      isMissing ? NotificationSound.standard : sound;

  String channelId(AlertChannel channel) {
    final version = versions[channel] ?? 1;
    if (version == 1 && played == NotificationSound.standard) {
      return channel.defaultId;
    }
    return '${channel.id}_${played.key}${version == 1 ? '' : '_$version'}';
  }

  Map<String, Object?> toJson() => {
    if (sound.uri case final uri?) ...{
      'uri': uri,
      'title': sound.title,
    } else
      'sound': sound.key,
    if (isMissing) 'missing': true,
    if (versions.isNotEmpty)
      'versions': {
        for (final MapEntry(:key, :value) in versions.entries) key.name: value,
      },
  };
}

typedef SoundChoices = Map<SoundGroup, SoundChoice>;

/// The sounds that the user chose. An alarm keeps the channel that it was set
/// with, so the alarms are set again after a change.
final ValueNotifier<SoundChoices> notificationSounds =
    ValueNotifier<SoundChoices>(const {});

SoundChoice soundOf(SoundGroup group) =>
    notificationSounds.value[group] ?? const SoundChoice();

/// The channel that a notification of this kind is shown on now.
String channelIdOf(AlertChannel channel) =>
    soundOf(channel.group).channelId(channel);

String encodeSounds(SoundChoices choices) => jsonEncode({
  for (final MapEntry(:key, :value) in choices.entries)
    key.name: value.toJson(),
});

/// Leaves out what cannot be understood, which then has the default.
SoundChoices decodeSounds(String? text) {
  Object? json;
  try {
    json = jsonDecode(text ?? '{}');
  } on FormatException {
    // As if nothing had been chosen.
  }
  return {
    if (json is Map)
      for (final group in SoundGroup.values)
        group: ?SoundChoice.fromJson(json[group.name]),
  };
}

/// Tells the listeners only when something is different.
void publishSounds(SoundChoices choices) {
  if (encodeSounds(choices) != encodeSounds(notificationSounds.value)) {
    notificationSounds.value = choices;
  }
}

/// Every isolate that shows or plans a notification calls this first. It never
/// fails or holds a notification back: the default sound is used instead.
Future<void> loadNotificationSounds(TokenStorage storage) async {
  try {
    publishSounds(
      decodeSounds(
        await storage.readNotificationSounds().timeout(
          const Duration(seconds: 3),
        ),
      ),
    );
  } catch (_) {
    // The default stays.
  }
}
