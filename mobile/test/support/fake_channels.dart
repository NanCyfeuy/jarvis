import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/device/sound_device.dart';
import 'package:jarvis_mobile/core/notifications/notification_sounds.dart';

const _plugin = MethodChannel('dexterous.com/flutter/local_notifications');
const defaultSoundUri = 'content://settings/system/notification_sound';

class FakeChannel {
  FakeChannel(this.id, this.importance, this.sound, {this.vibrates = true});

  final String id;
  int importance;

  /// As the plugin reports it: a URI, the name of a resource, or null.
  String? sound;
  bool vibrates;
  bool isDeleted = false;

  /// Whether the user changed it, after which the app cannot.
  bool isLocked = false;
}

/// Stands in for Android and the plugin. Channels follow `PreferencesHelper` of
/// Android: a deleted one comes back with its old settings, and the app can
/// only lower the importance of one that the user never changed.
class FakeChannels {
  final Map<String, FakeChannel> all = {};
  final Map<int, Map<Object?, Object?>> alarms = {};
  final List<String> log = [];
  final Set<String> shown = {};
  final Set<String> missingResources = {};
  bool hasChannels = true;
  bool isReadable = true;

  Map<String, FakeChannel> get live => {
    for (final channel in all.values)
      if (!channel.isDeleted) channel.id: channel,
  };

  Set<String> get planned => {
    for (final alarm in alarms.values) detailsOf(alarm)['channelId']! as String,
  };

  static Map<Object?, Object?> detailsOf(Map<Object?, Object?> alarm) =>
      alarm['platformSpecifics']! as Map<Object?, Object?>;

  void install() {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_plugin, _handle);
    addTearDown(() => messenger.setMockMethodCallHandler(_plugin, null));
    addTearDown(() => notificationSounds.value = const {});
  }

  void _create(Map<Object?, Object?> args, String id) {
    final present = all[id];
    final importance = args['importance']! as int;
    if (present != null) {
      present.isDeleted = false;
      if (!present.isLocked && importance < present.importance) {
        present.importance = importance;
      }
      return;
    }
    all[id] = FakeChannel(
      id,
      importance,
      args['playSound'] == true
          ? args['sound'] as String? ?? defaultSoundUri
          : null,
      vibrates: args['enableVibration'] == true,
    );
  }

  /// Shows an alarm as the plugin does, which makes the channel when it is not
  /// there, and returns that channel.
  FakeChannel ring(Map<Object?, Object?> alarm) {
    final details = detailsOf(alarm);
    final id = details['channelId']! as String;
    if (!live.containsKey(id)) {
      _create(details, id);
    }
    return live[id]!;
  }

  Future<Object?> _handle(MethodCall call) async {
    final args = call.arguments;
    switch (call.method) {
      case 'initialize' ||
          'areNotificationsEnabled' ||
          'canScheduleExactNotifications':
        return true;
      case 'createNotificationChannel':
        log.add('create ${(args as Map)['id']}');
        if (hasChannels) {
          _create(args, args['id'] as String);
        }
      case 'deleteNotificationChannel':
        log.add('delete $args');
        expect(planned, isNot(contains(args)), reason: 'an alarm names it');
        expect(shown, isNot(contains(args)), reason: 'it is on the screen');
        all[args]!.isDeleted = true;
      case 'getNotificationChannels':
        if (!isReadable) {
          throw PlatformException(code: 'getNotificationChannelsError');
        }
        return [
          for (final channel in live.values)
            {
              'id': channel.id,
              'name': channel.id,
              'description': null,
              'groupId': null,
              'showBadge': true,
              'importance': channel.importance,
              'bypassDnd': false,
              'playSound': channel.sound != null,
              'sound': channel.sound,
              'soundSource': channel.sound == null
                  ? null
                  : channel.sound!.contains(':')
                  ? 1
                  : 0,
              'enableLights': false,
              'enableVibration': channel.vibrates,
              'vibrationPattern': null,
              'ledColor': 0,
              'audioAttributesUsage': 5,
            },
        ];
      case 'zonedSchedule' || 'show':
        final details = detailsOf((args as Map).cast<Object?, Object?>());
        if (missingResources.contains(details['sound'])) {
          throw PlatformException(code: 'invalid_sound');
        }
        log.add('${call.method} ${details['channelId']}');
        if (call.method == 'show') {
          ring(args.cast<Object?, Object?>());
        } else {
          alarms[args['id'] as int] = args.cast<Object?, Object?>();
        }
      case 'cancel':
        alarms.remove((args as Map)['id']);
      case 'cancelAll':
        alarms.clear();
      case 'pendingNotificationRequests':
        return [
          for (final alarm in alarms.values)
            {
              'id': alarm['id'],
              'title': alarm['title'],
              'payload': alarm['payload'],
            },
        ];
    }
    return null;
  }
}

class FakeSoundDevice implements SoundDevice {
  FakeSoundDevice([this.android]);

  final FakeChannels? android;
  NotificationSound? picked;
  bool hasPicker = true;

  /// What the phone says about a sound. Null when it does not say.
  bool? isThere = true;
  final List<String> played = [];
  final List<String> opened = [];
  int stops = 0;

  @override
  bool isSupported = true;

  @override
  Future<NotificationSound?> pick(NotificationSound? selected) async {
    if (!hasPicker) {
      throw PlatformException(code: 'NO_SOUND_PICKER');
    }
    return picked;
  }

  @override
  Future<bool?> isPlayable(String uri) async => isThere;

  @override
  Future<void> play(NotificationSound sound) async => played.add(sound.key);

  @override
  Future<void> stop() async => stops++;

  @override
  Future<BusyChannels?> readBusyChannels() async => (
    planned: android?.planned ?? const <String>{},
    shown: android?.shown ?? const <String>{},
  );

  @override
  Future<bool> openChannel(String id) async {
    opened.add(id);
    return true;
  }
}
