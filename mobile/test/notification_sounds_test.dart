import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/notifications/notification_sounds.dart';
import 'package:jarvis_mobile/core/notifications/reminder_actions.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/notifications/routine_alerts.dart';
import 'package:jarvis_mobile/core/notifications/sound_settings.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import 'support/fake_channels.dart';

final _bell = NotificationSound.own[1];
final _tap = NotificationSound.own[2];
final _chime = NotificationSound.ofPhone(
  'content://media/internal/audio/media/7?title=Chime&canonical=1',
  'Chime',
);

ReminderItem _reminder(String id, {String? debt, String? subscription}) =>
    ReminderItem(
      id: id,
      taskId: null,
      debtId: debt,
      recurringId: subscription,
      title: 'Reminder $id',
      remindAt: DateTime.utc(2099, 12, 6, 10),
      status: 'scheduled',
      recurrenceRule: null,
      createdAt: DateTime.utc(2026, 12, 5),
      updatedAt: DateTime.utc(2026, 12, 5),
    );

RepeatingAlert _alert(String prefix) => RepeatingAlert(
  payload: '${prefix}x',
  name: prefix,
  weekday: null,
  firstTime: tz.TZDateTime.utc(2099, 12, 6, 7),
);

class _BrokenStorage extends MemoryTokenStorage {
  @override
  Future<String?> readNotificationSounds() async => throw StateError('broken');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tz_data.initializeTimeZones();

  late FakeChannels android;
  late FakeSoundDevice device;
  late MemoryTokenStorage storage;
  late SoundSettings settings;
  late LocalReminderNotificationService service;

  setUp(() {
    android = FakeChannels()..install();
    device = FakeSoundDevice(android);
    storage = MemoryTokenStorage();
    settings = SoundSettings(storage: storage, device: device);
    service = LocalReminderNotificationService();
  });

  Future<void> planAll() async {
    await service.syncReminders([
      _reminder('task'),
      _reminder('debt', debt: 'd1'),
      _reminder('subscription', subscription: 's1'),
    ]);
    await service.setCardAlerts([_alert(kCardAlertPayloadPrefix)]);
    await service.setHabitAlerts([_alert(kHabitAlertPayloadPrefix)]);
    await service.setWorkoutAlerts([_alert(kWorkoutAlertPayloadPrefix)]);
    await service.setClassAlerts([_alert(kClassAlertPayloadPrefix)]);
    await service.setFocusAlerts([_alert(kFocusAlertPayloadPrefix)]);
    await service.setWeeklyAlerts([_alert(kWeeklyAlertPayloadPrefix)]);
    await service.setRoutineAlerts([_alert(kRoutineAlertPayloadPrefix)]);
  }

  /// Everything the app does when the user chooses a sound.
  Future<void> choose(SoundGroup group, NotificationSound sound) async {
    expect(await settings.choose(group, sound), isTrue);
    await planAll();
    await settings.removeUnusedChannels();
  }

  Map<Object?, Object?> alarmOf(String text) => android.alarms.values
      .singleWhere((alarm) => '${alarm['payload']}'.contains(text));

  FakeChannel channelOf(String text) => android.ring(alarmOf(text));

  /// The app starts again and has only what is stored.
  Future<void> restart() async {
    notificationSounds.value = const {};
    await loadNotificationSounds(storage);
    settings = SoundSettings(storage: storage, device: device);
    service = LocalReminderNotificationService();
  }

  test('nothing changes until the user chooses', () async {
    await loadNotificationSounds(storage);
    await planAll();
    expect(await settings.repair(), isFalse);
    await settings.removeUnusedChannels();

    expect(android.planned, {
      'jarvis_reminders',
      'jarvis_cards',
      'jarvis_habits',
      'jarvis_workouts',
      'jarvis_classes',
      'jarvis_focus',
      'jarvis_weekly_summary',
      'jarvis_routines',
    });
    expect(android.log.where((line) => !line.startsWith('zoned')), isEmpty);
    final details = FakeChannels.detailsOf(alarmOf('debt'));
    expect(details['channelName'], 'Reminders');
    expect((details['sound'], details['playSound']), (null, true));
    expect(details['importance'], Importance.high.value);
    expect(await storage.readNotificationSounds(), isNull);
  });

  test('each group has its own sound', () async {
    await planAll();
    await choose(SoundGroup.money, _bell);
    expect(channelOf('debt').id, 'jarvis_money_bell');
    expect(channelOf('subscription').sound, 'sound_bell');
    expect(channelOf('task').id, 'jarvis_reminders');

    await choose(SoundGroup.tasks, _tap);
    expect(channelOf('task').sound, 'sound_tap');
    expect(channelOf('cards:').id, 'jarvis_cards_tap');
    expect(channelOf('debt').sound, 'sound_bell');
    expect(channelOf('habit:').sound, defaultSoundUri);

    await service.showBriefingNotification(title: 'Day', body: 'Text');
    expect(android.live['jarvis_briefings']!.sound, defaultSoundUri);
    await choose(SoundGroup.summary, _chime);
    await service.showBriefingNotification(title: 'Day', body: 'Text');
    expect(android.log.last, 'show jarvis_briefings_${_chime.key}');
    expect(channelOf('week:').sound, _chime.uri);
    expect(channelOf('routine:').sound, _chime.uri);
  });

  test('makes the channel, then plans, then deletes the old one', () async {
    await planAll();
    android.alarms.values.toList().forEach(android.ring);
    android.log.clear();
    await choose(SoundGroup.habits, _bell);

    final log = android.log;
    int at(String line) {
      expect(log, contains(line));
      return log.indexOf(line);
    }

    for (final id in ['jarvis_habits', 'jarvis_workouts']) {
      expect(at('create ${id}_bell'), lessThan(at('zonedSchedule ${id}_bell')));
      expect(at('zonedSchedule ${id}_bell'), lessThan(at('delete $id')));
    }
    expect(log.where((line) => line.startsWith('delete')), hasLength(2));
  });

  test('an alarm is replaced without a moment without it', () async {
    await planAll();
    final before = android.alarms.length;
    final counts = <int>[];
    notificationSounds.addListener(() => counts.add(android.alarms.length));
    await settings.choose(SoundGroup.classes, _bell);
    final planning = service.setClassAlerts([_alert(kClassAlertPayloadPrefix)]);
    for (var i = 0; i < 50; i++) {
      await Future<void>.delayed(Duration.zero);
      counts.add(android.alarms.length);
    }
    await planning;
    expect(counts.toSet(), {before});
    expect(channelOf('class:').sound, 'sound_bell');
  });

  test('keeps channels that an alarm or the screen still needs', () async {
    await planAll();
    android.alarms.values.toList().forEach(android.ring);
    await settings.choose(SoundGroup.tasks, _bell);
    await settings.choose(SoundGroup.money, _bell);
    // The server cannot be reached, so nothing is planned again.
    await settings.removeUnusedChannels();
    expect(android.live, contains('jarvis_reminders'));
    expect(channelOf('task').sound, defaultSoundUri);

    android.shown.add('jarvis_reminders');
    await planAll();
    await settings.removeUnusedChannels();
    expect(android.live, contains('jarvis_reminders'));
    android.shown.clear();
    await settings.removeUnusedChannels();
    expect(android.live, isNot(contains('jarvis_reminders')));
  });

  test('the next start ends a change that was cut off', () async {
    await planAll();
    android.alarms.values.toList().forEach(android.ring);
    await settings.choose(SoundGroup.focus, _bell);
    await restart();
    expect(soundOf(SoundGroup.focus).sound, _bell);
    expect(channelOf('focus:').sound, defaultSoundUri, reason: 'rings on');

    expect(await settings.repair(), isTrue);
    await planAll();
    await settings.removeUnusedChannels();
    expect(await settings.repair(), isFalse);
    expect(channelOf('focus:').sound, 'sound_bell');
    expect(android.live, isNot(contains('jarvis_focus')));
  });

  test('a channel that was made but not stored goes away', () async {
    await planAll();
    android.all['jarvis_focus_bell'] = FakeChannel(
      'jarvis_focus_bell',
      4,
      'sound_bell',
    );
    android.all['someone_else'] = FakeChannel('someone_else', 4, null);
    await restart();
    await settings.removeUnusedChannels();
    expect(android.live.keys, ['someone_else']);
  });

  group('an earlier sound again', () {
    test('finds its channel', () async {
      for (final sound in [_bell, _tap, _bell, NotificationSound.standard]) {
        await choose(SoundGroup.focus, sound);
      }
      expect(channelOf('focus:').id, 'jarvis_focus');
      expect(channelOf('focus:').sound, defaultSoundUri);
      await choose(SoundGroup.focus, _bell);
      expect(channelOf('focus:').id, 'jarvis_focus_bell');
    });

    test('gets a new channel when the user changed the old one', () async {
      await planAll();
      channelOf('focus:')
        ..sound = 'content://media/internal/audio/media/99'
        ..isLocked = true;
      await choose(SoundGroup.focus, _bell);
      await choose(SoundGroup.focus, NotificationSound.standard);
      expect(channelOf('focus:').id, 'jarvis_focus_default_2');
      expect(channelOf('focus:').sound, defaultSoundUri);

      // The choice of the same sound is a way back from the change, too.
      channelOf('focus:').sound = null;
      await choose(SoundGroup.focus, NotificationSound.standard);
      expect(channelOf('focus:').id, 'jarvis_focus_default_3');
      await restart();
      await planAll();
      expect(channelOf('focus:').id, 'jarvis_focus_default_3');
    });

    test('does not bring back what the user changed since', () async {
      await choose(SoundGroup.focus, _bell);
      channelOf('focus:').isLocked = true;
      await choose(SoundGroup.focus, _tap);
      channelOf('focus:')
        ..importance = Importance.none.value
        ..isLocked = true;
      await choose(SoundGroup.focus, _bell);
      expect(channelOf('focus:').importance, Importance.none.value);
      expect(channelOf('focus:').sound, 'sound_bell');
    });

    test('ends on a phone that reports every sound in its own way', () async {
      await planAll();
      channelOf('focus:').sound = 'x:odd';
      for (var i = 2; i < 6; i++) {
        android.all['jarvis_focus_default_$i'] = FakeChannel(
          'jarvis_focus_default_$i',
          4,
          'x:odd',
        );
      }
      expect(
        await settings.choose(SoundGroup.focus, NotificationSound.standard),
        isTrue,
      );
    });
  });

  test('what is off or silent on the phone stays so', () async {
    await planAll();
    channelOf('habit:')
      ..importance = Importance.none.value
      ..isLocked = true;
    channelOf('workout:')
      ..importance = Importance.low.value
      ..vibrates = false
      ..isLocked = true;
    await choose(SoundGroup.habits, _bell);
    expect(channelOf('habit:').importance, Importance.none.value);
    expect(channelOf('workout:').importance, Importance.low.value);
    expect(channelOf('workout:').vibrates, isFalse);
    expect(await settings.readStates(), {
      AlertChannel.habits: ChannelState.off,
      AlertChannel.workouts: ChannelState.silent,
    });
  });

  test('one group never changes the channel that another one uses', () async {
    await planAll();
    channelOf('task');
    await choose(SoundGroup.tasks, _bell);
    channelOf('task')
      ..importance = Importance.low.value
      ..isLocked = true;
    await choose(SoundGroup.tasks, NotificationSound.standard);
    expect(channelOf('task').importance, Importance.low.value);
    expect(channelOf('debt').id, 'jarvis_reminders');
    expect(channelOf('debt').importance, Importance.high.value);
  });

  test('vibration only still pops up', () async {
    await planAll();
    await choose(SoundGroup.classes, NotificationSound.vibration);
    final channel = channelOf('class:');
    expect(channel.sound, isNull);
    expect(channel.vibrates, isTrue);
    expect(channel.importance, Importance.high.value);
    expect(FakeChannels.detailsOf(alarmOf('class:'))['playSound'], isFalse);
  });

  test('the default stands in for a sound that is gone', () async {
    await choose(SoundGroup.focus, _chime);
    device.isThere = null;
    expect(await settings.repair(), isFalse);
    expect(channelOf('focus:').sound, _chime.uri, reason: 'nobody knows');

    device.isThere = false;
    expect(await settings.repair(), isTrue);
    expect(soundOf(SoundGroup.focus).isMissing, isTrue);
    await planAll();
    expect(channelOf('focus:').sound, defaultSoundUri);
    await restart();
    expect(soundOf(SoundGroup.focus).sound.title, 'Chime');

    device.isThere = true;
    await settings.repair();
    await planAll();
    expect(channelOf('focus:').sound, _chime.uri);
  });

  test('a sound that is not in the app does not stop an alarm', () async {
    await settings.choose(SoundGroup.tasks, _bell);
    await settings.choose(SoundGroup.focus, _bell);
    android.missingResources.add('sound_bell');
    await planAll();
    expect(channelOf('task').sound, defaultSoundUri);
    expect(channelOf('focus:').sound, defaultSoundUri);
  });

  test('a choice that cannot be read or made changes nothing', () async {
    await choose(SoundGroup.focus, _bell);
    final broken = _BrokenStorage();
    notificationSounds.value = const {};
    await loadNotificationSounds(broken);
    await planAll();
    expect(channelOf('focus:').sound, defaultSoundUri);
    final deletions = android.log.where((line) => line.startsWith('delete'));
    final before = deletions.length;
    final blind = SoundSettings(storage: broken, device: device);
    expect(await blind.repair(), isFalse);
    await blind.removeUnusedChannels();
    expect(await blind.choose(SoundGroup.tasks, _bell), isFalse);
    expect(deletions.length, before);

    await loadNotificationSounds(storage);
    android.isReadable = false;
    expect(await settings.choose(SoundGroup.focus, _tap), isFalse);
    expect(soundOf(SoundGroup.focus).sound, _bell);
  });

  test('works on a phone without channels', () async {
    android.hasChannels = false;
    await choose(SoundGroup.focus, _bell);
    expect(FakeChannels.detailsOf(alarmOf('focus:'))['sound'], 'sound_bell');
  });

  test('a snoozed debt keeps the sound of its group', () async {
    await choose(SoundGroup.money, _bell);
    final payload = ReminderPayload.parse(
      alarmOf('debt\n')['payload']! as String,
    )!;
    expect((payload.reminderId, payload.isMoney), ('debt', true));
    await service.snooze(payload, DateTime.now());
    final snoozed = alarmOf('snooze:');
    expect(android.ring(snoozed).sound, 'sound_bell');
    final parsed = ReminderPayload.parse(snoozed['payload']! as String)!;
    expect((parsed.isSnoozed, parsed.isMoney), (true, true));
    expect(parsed.title, 'Reminder debt');
  });

  test('the page of the phone gets a channel that exists', () async {
    await settings.openOnPhone(AlertChannel.money);
    expect(device.opened, ['jarvis_reminders']);
    expect(android.live.keys, ['jarvis_reminders']);
  });

  test('stored choices survive, and unknown ones become the default', () async {
    final choices = {
      SoundGroup.tasks: SoundChoice(
        sound: _chime,
        isMissing: true,
        versions: const {AlertChannel.cards: 3},
      ),
      SoundGroup.focus: const SoundChoice(sound: NotificationSound.vibration),
    };
    final text = encodeSounds(choices);
    expect(encodeSounds(decodeSounds(text)), text);
    expect(decodeSounds(text)[SoundGroup.tasks]!.sound.title, 'Chime');
    for (final odd in [
      '',
      '[]',
      'x',
      '{"tasks":3}',
      '{"tasks":{"sound":"z"}}',
    ]) {
      expect(decodeSounds(odd), isEmpty, reason: odd);
    }

    await storage.writeNotificationSounds(text);
    await storage.clearTokens();
    await storage.clearAll();
    expect(await storage.readNotificationSounds(), text);
  });

  test('each sound of the app is a short file without clicks', () {
    const raw = 'android/app/src/main/res/raw';
    expect(File('$raw/keep.xml').readAsStringSync(), contains('@raw/sound_*'));
    final names = {
      for (final file in Directory(raw).listSync())
        if (file.path.endsWith('.wav')) file.uri.pathSegments.last,
    };
    expect(names, {
      for (final sound in NotificationSound.own) 'sound_${sound.key}.wav',
    });
    for (final name in names) {
      final bytes = File('$raw/$name').readAsBytesSync();
      expect(bytes.length, lessThan(100000));
      final header = ByteData.sublistView(bytes, 0, 44);
      expect(header.getUint16(22, Endian.little), 1, reason: 'mono');
      expect(header.getUint32(24, Endian.little), 44100);
      final data = ByteData.sublistView(bytes, 44);
      final samples = [
        for (var i = 0; i < data.lengthInBytes; i += 2)
          data.getInt16(i, Endian.little),
      ];
      expect(samples.length / 44100, lessThan(2));
      final peak = samples.map((sample) => sample.abs()).reduce(max) / 32768;
      expect(20 * log(peak) / ln10, closeTo(-6, 0.1));
      expect(samples.take(2).followedBy(samples.skip(samples.length - 9)), [
        for (var i = 0; i < 11; i++) inInclusiveRange(-8, 8),
      ]);
    }
  });
}
