import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/l10n.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/notification_sounds.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/notifications/sound_settings.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/notification_sounds/notification_sounds_page.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';

import 'support/fake_channels.dart';
import 'support/fake_server.dart';

final _chime = NotificationSound.ofPhone('content://media/internal/7', 'Chime');

void main() {
  late FakeChannels android;
  late FakeSoundDevice device;
  late MemoryTokenStorage storage;
  late SoundSettings settings;

  setUp(() {
    android = FakeChannels()..install();
    device = FakeSoundDevice(android);
    storage = MemoryTokenStorage(
      initialServerUrl: 'http://x',
      initialAccessToken: 'a',
      initialRefreshToken: 'r',
    );
    settings = SoundSettings(storage: storage, device: device);
    addTearDown(() => appLanguage.value = AppLanguage.en);
  });

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(Key(key)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key(key)));
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, {bool isDark = false}) async {
    if (tester.view.physicalSize.width > 320) {
      tester.view
        ..physicalSize = const Size(400, 1400)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }
    await tester.pumpWidget(
      MaterialApp(
        theme: isDark ? JarvisTheme.dark() : JarvisTheme.light(),
        home: NotificationSoundsPage(settings: settings),
      ),
    );
    await tester.pumpAndSettle();
  }

  bool isSelected(WidgetTester tester, String key) => tester
      .widget<Semantics>(
        find
            .ancestor(
              of: find.byKey(Key(key)),
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is Semantics && widget.properties.selected != null,
              ),
            )
            .first,
      )
      .properties
      .selected!;

  testWidgets('a sound can be heard and chosen', (tester) async {
    await open(tester);
    expect(find.text("The phone's default"), findsNWidgets(6));
    await tap(tester, 'sounds_focus');
    expect(isSelected(tester, 'sound_default'), isTrue);

    await tap(tester, 'play_bell');
    await tap(tester, 'play_default');
    expect(device.played, ['bell', 'default']);
    expect(notificationSounds.value, isEmpty, reason: 'only heard');
    expect(find.byKey(const Key('play_vibrate')), findsNothing);

    await tap(tester, 'sound_bell');
    expect(isSelected(tester, 'sound_bell'), isTrue);
    expect(isSelected(tester, 'sound_default'), isFalse);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(device.stops, greaterThan(0));
    expect(find.text('Light bell'), findsOneWidget);
    expect(
      decodeSounds(
        await storage.readNotificationSounds(),
      )[SoundGroup.focus]!.sound.key,
      'bell',
    );
  });

  testWidgets('a sound of the phone needs its permission', (tester) async {
    await open(tester);
    await tap(tester, 'sounds_money');
    expect(find.textContaining('together with Reminders'), findsOneWidget);
    await tap(tester, 'sound_phone');
    expect(notificationSounds.value, isEmpty, reason: 'nothing was picked');

    device
      ..picked = _chime
      ..isThere = false;
    await tap(tester, 'sound_phone');
    expect(find.textContaining('does not let JARVIS use'), findsOneWidget);
    expect(notificationSounds.value, isEmpty);

    device.isThere = true;
    await tap(tester, 'sound_phone');
    expect(isSelected(tester, 'sound_phone'), isTrue);
    expect(find.text('Chime'), findsOneWidget);
    expect(find.textContaining('together with Reminders'), findsNothing);

    device.hasPicker = false;
    await tap(tester, 'sound_phone');
    expect(find.textContaining('Use its own page below'), findsOneWidget);
  });

  testWidgets('says what the phone does otherwise', (tester) async {
    await settings.choose(SoundGroup.tasks, _chime);
    await settings.choose(SoundGroup.habits, NotificationSound.own.first);
    android.live['jarvis_habits_two_notes']!.importance = 0;
    device.isThere = false;
    await open(tester);
    expect(find.textContaining('The chosen sound is gone'), findsOneWidget);
    expect(find.text('Habits: off in the phone settings'), findsOneWidget);

    await tap(tester, 'sounds_tasks');
    expect(find.text('The chosen sound is gone'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tap(tester, 'sounds_habits');
    expect(find.text('Off'), findsOneWidget);
    await tap(tester, 'channel_habits');
    expect(device.opened, ['jarvis_habits_two_notes']);
    // The user turns it on there and comes back.
    android.live['jarvis_habits_two_notes']!.importance = 4;
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Off'), findsNothing);
  });

  testWidgets('says when the change failed', (tester) async {
    await open(tester);
    await tap(tester, 'sounds_focus');
    android.isReadable = false;
    await tap(tester, 'sound_tap');
    expect(find.text('The sound was not changed.'), findsOneWidget);
    expect(isSelected(tester, 'sound_default'), isTrue);
  });

  for (final language in AppLanguage.values) {
    for (final isDark in [false, true]) {
      testWidgets('fits a small screen with large text '
          '(${language.name}, ${isDark ? 'dark' : 'light'})', (tester) async {
        tester.view
          ..physicalSize = const Size(320, 640)
          ..devicePixelRatio = 1;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        appLanguage.value = language;
        await settings.choose(SoundGroup.tasks, _chime);
        android.live['jarvis_cards_${_chime.key}']!.importance = 0;
        device.isThere = false;
        await open(tester, isDark: isDark);
        expect(
          find.text(
            language == AppLanguage.id
                ? 'Tugas dan pengingat'
                : 'Tasks and reminders',
          ),
          findsOneWidget,
        );
        for (final group in SoundGroup.values) {
          await tap(tester, 'sounds_${group.name}');
          await tester.drag(find.byType(ListView), const Offset(0, -3000));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          tester.state<NavigatorState>(find.byType(Navigator)).pop();
          await tester.pumpAndSettle();
        }
      });
    }
  }

  group('in the app', () {
    late AuthController auth;
    bool isServerUp = true;

    Future<void> start(WidgetTester tester) async {
      isServerUp = true;
      auth = AuthController(
        apiClient: JarvisApiClient(
          storage: storage,
          httpClient: MockClient((request) async {
            final path = request.url.path.replaceFirst('/api/v1', '');
            if (!isServerUp) {
              return http.Response('{}', 500);
            }
            return http.Response(
              jsonEncode(switch (path) {
                '/habits' => {
                  'today': isoDay(DateTime.now()),
                  'timezone': 'UTC',
                  'items': [habitJson('h1', 'Run', remind: '06:00')],
                },
                _ => {'items': <Object>[], 'total': 0},
              }),
              200,
            );
          }),
        ),
        storage: storage,
        notificationScheduler: LocalReminderNotificationService(),
        sounds: settings,
      );
      addTearDown(auth.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          home: JarvisShell(authController: auth),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> openHabitSounds(WidgetTester tester) async {
      await tap(tester, 'home_open_settings');
      await tap(tester, 'settings_sounds');
      await tap(tester, 'sounds_habits');
    }

    testWidgets('a choice moves the alarms and removes the old channel', (
      tester,
    ) async {
      await start(tester);
      expect(android.planned, {'jarvis_habits'});
      android.alarms.values.toList().forEach(android.ring);

      await openHabitSounds(tester);
      await tap(tester, 'sound_call');
      expect(android.planned, {'jarvis_habits_call'});
      expect(android.live, isNot(contains('jarvis_habits')));
    });

    testWidgets('without the server the alarms ring on as before', (
      tester,
    ) async {
      await start(tester);
      android.alarms.values.toList().forEach(android.ring);
      await openHabitSounds(tester);
      isServerUp = false;
      await tap(tester, 'sound_call');
      expect(android.planned, {'jarvis_habits'});
      expect(android.live, contains('jarvis_habits'));

      // The next start ends it.
      await tester.pumpWidget(const SizedBox());
      await start(tester);
      expect(android.planned, {'jarvis_habits_call'});
      expect(android.live, isNot(contains('jarvis_habits')));
    });

    testWidgets('only Android has the page', (tester) async {
      device.isSupported = false;
      await start(tester);
      await tap(tester, 'home_open_settings');
      expect(find.byKey(const Key('settings_language')), findsOneWidget);
      expect(find.byKey(const Key('settings_sounds')), findsNothing);
    });
  });
}
