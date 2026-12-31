import 'package:flutter/services.dart';

import '../background/android_host_check_stub.dart'
    if (dart.library.io) '../background/android_host_check_io.dart';
import '../notifications/notification_sounds.dart';

/// The channels that notifications name: those that are planned, and those on
/// the screen right now.
typedef BusyChannels = ({Set<String> planned, Set<String> shown});

/// What the phone itself does for the sounds of notifications.
abstract class SoundDevice {
  bool get isSupported;

  /// Lets the user choose one of the sounds of the phone. Null when they do
  /// not. Fails when the phone has no such page.
  Future<NotificationSound?> pick(NotificationSound? selected);

  /// Whether the app may read the sound and it is there. Null when the phone
  /// does not say.
  Future<bool?> isPlayable(String uri);

  /// Plays [sound] once, as loud as a notification.
  Future<void> play(NotificationSound sound);

  Future<void> stop();

  /// Null when the phone does not say.
  Future<BusyChannels?> readBusyChannels();

  /// Opens the page of the phone for one channel. False when it has none.
  Future<bool> openChannel(String id);
}

class AndroidSoundDevice implements SoundDevice {
  const AndroidSoundDevice();

  static const _channel = MethodChannel('jarvis/notification_sounds');

  @override
  bool get isSupported => isAndroidHost;

  @override
  Future<NotificationSound?> pick(NotificationSound? selected) async {
    final picked = await _channel.invokeMapMethod<String, String>(
      'pick',
      selected?.uri,
    );
    final uri = picked?['uri'];
    return uri == null
        ? null
        : NotificationSound.ofPhone(uri, picked?['title'] ?? '');
  }

  @override
  Future<bool?> isPlayable(String uri) =>
      _ask(() => _channel.invokeMethod<bool>('isPlayable', uri));

  @override
  Future<void> play(NotificationSound sound) =>
      _ask(() => _channel.invokeMethod<void>('play', sound.uri ?? sound.key));

  @override
  Future<void> stop() => _ask(() => _channel.invokeMethod<void>('stop'));

  @override
  Future<BusyChannels?> readBusyChannels() => _ask(() async {
    final busy = await _channel.invokeMapMethod<String, List<Object?>>(
      'busyChannels',
    );
    Set<String> ids(String key) => {...busy![key]!.cast<String>()};
    return busy == null ? null : (planned: ids('planned'), shown: ids('shown'));
  });

  @override
  Future<bool> openChannel(String id) async =>
      await _ask(() => _channel.invokeMethod<bool>('openChannel', id)) ?? false;

  static Future<T?> _ask<T>(Future<T?> Function() question) async {
    try {
      return await question();
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
