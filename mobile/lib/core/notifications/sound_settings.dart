import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../device/sound_device.dart';
import '../storage/token_storage.dart';
import 'notification_sounds.dart';

/// How a channel is set in the settings of the phone.
enum ChannelState { usual, silent, off, otherSound }

/// Changes the sounds of notifications.
///
/// A new sound needs new channels. No reminder may be lost on the way, so
/// [choose] makes the channels first and only then stores the choice. Whoever
/// listens to [notificationSounds] sets the alarms again. The old channels go
/// last, in [removeUnusedChannels], and only when no alarm names them. The app
/// can stop after any of these steps: [repair] goes on at the next start.
class SoundSettings {
  SoundSettings({
    required TokenStorage storage,
    this.device = const AndroidSoundDevice(),
  }) : _storage = storage;

  /// The sound of a channel that was made without one.
  static const _defaultUri = 'content://settings/system/notification_sound';

  /// A phone that reports a channel in another way than it was made would never
  /// match.
  static const _maxVersions = 5;

  final TokenStorage _storage;
  final SoundDevice device;
  Future<void>? _work;

  bool get isSupported => device.isSupported;

  AndroidFlutterLocalNotificationsPlugin get _plugin =>
      FlutterLocalNotificationsPlugin()
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()!;

  /// One at a time, so that no channel is removed while another is made.
  Future<T> _run<T>(Future<T> Function() task) {
    final result = _work?.then((_) => task()) ?? task();
    _work = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  Future<Map<String, AndroidNotificationChannel>> _readChannels() async => {
    for (final channel in (await _plugin.getNotificationChannels())!)
      channel.id: channel,
  };

  /// Gives [group] another sound. False when that failed and nothing changed.
  Future<bool> choose(SoundGroup group, NotificationSound sound) =>
      _run(() async {
        try {
          await _change(group, sound, isMissing: false);
          return true;
        } catch (error) {
          debugPrint('Unable to change the sound of notifications: $error');
          return false;
        }
      });

  Future<void> _change(
    SoundGroup group,
    NotificationSound sound, {
    required bool isMissing,
  }) async {
    // Read again: what could not be read at the start must not be overwritten.
    final choices = decodeSounds(await _storage.readNotificationSounds());
    final present = choices[group] ?? const SoundChoice();
    var next = SoundChoice(sound: sound, isMissing: isMissing);
    for (final channel in AlertChannel.of(group)) {
      next = await _makeChannel(channel, present, next);
    }
    choices[group] = next;
    await _storage.writeNotificationSounds(encodeSounds(choices));
    publishSounds(choices);
  }

  /// Returns [next] with the version whose channel sounds as it should.
  Future<SoundChoice> _makeChannel(
    AlertChannel channel,
    SoundChoice present,
    SoundChoice next,
  ) async {
    var channels = await _readChannels();
    final old = channels[present.channelId(channel)];
    // What the user turned off or made silent on the phone stays that way.
    final importance = old?.importance ?? channel.importance;
    final vibrates = !next.played.isAudible || (old?.enableVibration ?? true);
    for (var version = 1; ; version++) {
      final candidate = SoundChoice(
        sound: next.sound,
        isMissing: next.isMissing,
        versions: {...next.versions, if (version > 1) channel: version},
      );
      final id = candidate.channelId(channel);
      // One that exists is left alone, as another group may use it, and Android
      // would lower its importance to the new one.
      if (!channels.containsKey(id)) {
        await _create(id, channel, next.played, importance, vibrates);
        channels = await _readChannels();
      }
      final made = channels[id];
      // Null before Android 8, which has no channels.
      if (made == null ||
          version == _maxVersions ||
          made.importance == importance &&
              made.enableVibration == vibrates &&
              _sounds(made, next.played)) {
        return candidate;
      }
    }
  }

  Future<void> _create(
    String id,
    AlertChannel channel,
    NotificationSound sound,
    Importance importance,
    bool vibrates,
  ) => _plugin.createNotificationChannel(
    AndroidNotificationChannel(
      id,
      channel.namesakeOf(id).label,
      description: channel.namesakeOf(id).description,
      importance: importance,
      playSound: sound.isAudible,
      sound: sound.source,
      enableVibration: vibrates,
    ),
  );

  static bool _sounds(
    AndroidNotificationChannel channel,
    NotificationSound sound,
  ) {
    if (!sound.isAudible) {
      return !channel.playSound;
    }
    final present = channel.sound;
    final wanted =
        sound.source ?? const UriAndroidNotificationSound(_defaultUri);
    return channel.playSound &&
        present != null &&
        present.sound == wanted.sound &&
        present is UriAndroidNotificationSound ==
            wanted is UriAndroidNotificationSound;
  }

  /// Uses the default for sounds that are gone from the phone, and the chosen
  /// ones again when they are back. Returns whether an alarm still names a
  /// channel of an earlier choice and has to be set again.
  Future<bool> repair() => _run(() async {
    if (!isSupported) {
      return false;
    }
    try {
      final choices = decodeSounds(await _storage.readNotificationSounds());
      publishSounds(choices);
      for (final MapEntry(key: group, value: choice) in choices.entries) {
        final uri = choice.sound.uri;
        final isPlayable = uri == null ? null : await device.isPlayable(uri);
        if (isPlayable != null && isPlayable == choice.isMissing) {
          await _change(group, choice.sound, isMissing: !isPlayable);
        }
      }
      final used = _usedIds();
      final busy = await device.readBusyChannels();
      return busy?.planned.any(
            (id) => AlertChannel.isOwn(id) && !used.contains(id),
          ) ??
          false;
    } catch (error) {
      debugPrint('Unable to check the sounds of notifications: $error');
      return false;
    }
  });

  static Set<String> _usedIds() => {
    for (final channel in AlertChannel.values) channelIdOf(channel),
  };

  /// Deletes the channels of earlier choices. Android also takes the
  /// notifications of a deleted channel off the screen, so those stay too.
  Future<void> removeUnusedChannels() => _run(() async {
    if (!isSupported) {
      return;
    }
    try {
      publishSounds(decodeSounds(await _storage.readNotificationSounds()));
      final unused = {
        for (final id in (await _readChannels()).keys)
          if (AlertChannel.isOwn(id)) id,
      }.difference(_usedIds());
      if (unused.isEmpty) {
        return;
      }
      final busy = await device.readBusyChannels();
      if (busy == null) {
        return;
      }
      for (final id in unused.difference(busy.planned.union(busy.shown))) {
        await _plugin.deleteNotificationChannel(channelId: id);
      }
    } catch (error) {
      // Tried again at the next start.
      debugPrint('Unable to remove notification channels: $error');
    }
  });

  /// How the phone is set for each kind of notification that it knows.
  Future<Map<AlertChannel, ChannelState>> readStates() async {
    try {
      final channels = await _readChannels();
      return {
        for (final channel in AlertChannel.values)
          if (channels[channelIdOf(channel)] case final present?)
            channel: _stateOf(present, soundOf(channel.group).played),
      };
    } catch (_) {
      return const {};
    }
  }

  static ChannelState _stateOf(
    AndroidNotificationChannel channel,
    NotificationSound sound,
  ) => channel.importance == Importance.none
      ? ChannelState.off
      : channel.importance.value < Importance.defaultImportance.value
      ? ChannelState.silent
      : _sounds(channel, sound)
      ? ChannelState.usual
      : ChannelState.otherSound;

  /// Opens the page of the phone for [channel].
  Future<void> openOnPhone(AlertChannel channel) => _run(() async {
    try {
      final id = channelIdOf(channel);
      // Android makes a channel with its first notification.
      if (!(await _readChannels()).containsKey(id)) {
        final sound = soundOf(channel.group).played;
        await _create(id, channel, sound, channel.importance, true);
      }
      if (await device.openChannel(id)) {
        return;
      }
    } catch (error) {
      debugPrint('Unable to open a notification channel: $error');
    }
    try {
      await _plugin.openAppNotificationSettings();
    } catch (_) {
      // This phone has no such page.
    }
  });
}
