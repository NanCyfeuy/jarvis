import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/assistant_name.dart';
import 'package:jarvis_mobile/core/background/proactive_sync_service.dart';
import 'package:jarvis_mobile/core/device/lock_device.dart';
import 'package:jarvis_mobile/core/faces.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/notifications/notification_privacy.dart';
import 'package:jarvis_mobile/core/notifications/reminder_notification_service.dart';
import 'package:jarvis_mobile/core/on_device/on_device_server.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/utils/pin_hash.dart';
import 'package:jarvis_mobile/features/alarms/alarms_screen.dart';
import 'package:jarvis_mobile/features/app_lock/app_lock.dart';
import 'package:jarvis_mobile/features/app_lock/lock_screen.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/cards/decks_screen.dart';
import 'package:jarvis_mobile/features/shell/jarvis_shell.dart';
import 'package:jarvis_mobile/features/weekly_summary/weekly_summary_screen.dart';
import 'package:jarvis_mobile/main.dart';
import 'package:jarvis_mobile/shared/widgets/app_ui.dart';

import 'support/fake_server.dart';

const _pin = '481902';

class _Phone extends LockDevice {
  Duration sinceStart = const Duration(hours: 3);
  bool isLockSet = true;
  bool isFingerprintSet = true;
  PhoneAnswer answer = PhoneAnswer.accepted;
  final List<bool> questions = [];
  bool? isPreviewHidden;

  @override
  Future<Duration?> timeSinceStart() async => sinceStart;

  @override
  Future<void> hidePreview(bool isHidden) async => isPreviewHidden = isHidden;

  @override
  Future<bool> hasPhoneLock() async => isLockSet;

  @override
  Future<bool> hasFingerprint() async => isFingerprintSet;

  @override
  Future<PhoneAnswer> ask(
    String reason, {
    required bool fingerprintOnly,
  }) async {
    questions.add(fingerprintOnly);
    return answer;
  }
}

class _NoServer implements OnDeviceServer {
  @override
  bool get isSupported => true;

  @override
  Future<OnDeviceAddress> start() async =>
      const OnDeviceAddress(url: 'http://127.0.0.1:4000', appKey: 'k1');

  @override
  Future<void> restartApp() async {}
}

void main() {
  late _Phone phone;
  late MemoryTokenStorage storage;
  late DateTime now;

  AppLock create() =>
      AppLock(storage: storage, device: phone, pinRounds: 2, clock: () => now);

  /// The app is closed and starts again.
  Future<AppLock> restart() async {
    final lock = create();
    await lock.load();
    return lock;
  }

  setUp(() {
    phone = _Phone();
    storage = MemoryTokenStorage(
      initialServerMode: ServerMode.remote,
      initialServerUrl: 'http://localhost:8000',
      initialAccessToken: 'a',
      initialRefreshToken: 'r',
    );
    now = DateTime(2028, 2, 29, 23, 59);
  });
  tearDown(() {
    hidesNotificationContents.value = false;
    chosenAssistantName.value = kAppName;
  });

  void pass(Duration time) {
    phone.sinceStart += time;
    now = now.add(time);
  }

  test('every way into the app on Android leads to the lock', () {
    // The lock stands before all pages of the app and before the voice panel,
    // the only activities that show anything (`voice_panel_test.dart`).
    const main = 'android/app/src/main';
    final manifest = File('$main/AndroidManifest.xml').readAsStringSync();
    String? value(String text, String name) =>
        RegExp('android:$name="([^"]*)"').firstMatch(text)?[1];
    for (final activity in RegExp(
      r'<activity\s[^>]*>',
    ).allMatches(manifest).map((match) => match[0]!)) {
      if (value(activity, 'name') == '.VoicePanelActivity') {
        expect(value(activity, 'exported'), 'false');
      } else if (value(activity, 'name') != '.AppActivity') {
        expect(value(activity, 'theme'), '@android:style/Theme.NoDisplay');
      }
    }
    final aliases = RegExp(r'<activity-alias\s[^>]*>').allMatches(manifest);
    expect(aliases, isNotEmpty);
    for (final alias in aliases) {
      expect(value(alias[0]!, 'targetActivity'), '.AppActivity');
    }
    final activities = [
      for (final file in Directory(
        '$main/kotlin',
      ).listSync(recursive: true).whereType<File>())
        ...RegExp(
          r'class (\w+) : Flutter\w*Activity\(',
        ).allMatches(file.readAsStringSync()).map((match) => match[1]),
    ];
    expect(activities, unorderedEquals(['AppActivity', 'VoicePanelActivity']));
  });

  group('the hash of a PIN', () {
    test('is PBKDF2', () {
      String hex(int rounds) => [
        for (final byte in stretch(
          utf8.encode('password'),
          utf8.encode('salt'),
          rounds,
        ))
          byte.toRadixString(16).padLeft(2, '0'),
      ].join();
      expect(
        hex(1),
        '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
      );
      expect(
        hex(4096),
        'c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a',
      );
    });

    test('is salted, slow and holds no PIN', () async {
      final one = await hashPin(_pin, rounds: 2);
      final two = await hashPin(_pin, rounds: 2);
      expect(one, isNot(two));
      expect(one, isNot(contains(_pin)));
      expect(await isPin(_pin, one), isTrue);
      expect(await isPin('481903', one), isFalse);
      expect(await isPin(_pin, 'nonsense'), isFalse);
      expect(await hashPin(_pin), startsWith('100000\$'));
    });
  });

  group('the clock', () {
    test('is off until the user turns it on', () async {
      final lock = await restart();
      expect((lock.isOn, lock.isClosed), (false, false));
      await lock.hide();
      await lock.show();
      expect(lock.isClosed, isFalse);
      expect(phone.isPreviewHidden, isNull);
    });

    test('a start always locks', () async {
      final lock = await restart();
      await lock.usePhone();
      await lock.setMinutes(15);
      expect(lock.isLocked, isFalse);
      expect(phone.isPreviewHidden, isTrue);
      expect((await restart()).isLocked, isTrue);
      final again = await restart();
      await again.turnOff();
      expect(phone.isPreviewHidden, isFalse);
      expect((await restart()).isOn, isFalse);
    });

    test('locks after the chosen time and not before', () async {
      final lock = await restart();
      await lock.usePhone();
      for (final minutes in [1, 5, 15]) {
        await lock.setMinutes(minutes);
        await lock.hide();
        expect((lock.isClosed, lock.isLocked), (true, false));
        pass(Duration(minutes: minutes) - const Duration(seconds: 1));
        await lock.show();
        expect(lock.isClosed, isFalse, reason: '$minutes');
        await lock.hide();
        pass(Duration(minutes: minutes));
        await lock.show();
        expect(lock.isLocked, isTrue, reason: '$minutes');
        lock.open();
      }
      await lock.setMinutes(0);
      await lock.hide();
      await lock.show();
      expect(lock.isLocked, isTrue);
    });

    test('turning the clock of the phone back does not help', () async {
      final lock = await restart();
      await lock.usePhone();
      await lock.hide();
      phone.sinceStart += const Duration(minutes: 2);
      now = now.subtract(const Duration(days: 1));
      await lock.show();
      expect(lock.isLocked, isTrue);
    });

    test('going away during the check does not open it', () async {
      final lock = await restart();
      await lock.usePhone();
      await lock.hide();
      final check = lock.show();
      await lock.hide();
      pass(const Duration(minutes: 2));
      await check;
      expect(lock.isClosed, isTrue);
      await lock.show();
      expect(lock.isLocked, isTrue);
    });
  });

  group('wrong PINs', () {
    test('wait longer and longer, also after closing the app', () async {
      var lock = await restart();
      await lock.usePin(_pin);
      for (var tries = 0; tries < 4; tries++) {
        expect(await lock.tryPin('111111'), PinAnswer.wrong);
        expect(await lock.waitLeft(), Duration.zero);
      }
      expect(await lock.tryPin('111111'), PinAnswer.wrong);
      expect(await lock.waitLeft(), const Duration(seconds: 30));

      lock = await restart();
      expect(lock.isLocked, isTrue);
      // Not even the right one is looked at.
      expect(await lock.tryPin(_pin), PinAnswer.waiting);
      now = now.add(const Duration(days: 1));
      expect(await lock.tryPin(_pin), PinAnswer.waiting);
      pass(const Duration(seconds: 30));
      expect(await lock.tryPin('111111'), PinAnswer.wrong);
      expect(await lock.waitLeft(), const Duration(minutes: 1));

      // After a new start of the phone the wait begins again.
      phone.sinceStart = const Duration(seconds: 40);
      lock = await restart();
      expect(await lock.waitLeft(), const Duration(minutes: 1));
      pass(const Duration(minutes: 1));
      expect(await lock.tryPin(_pin), PinAnswer.accepted);
      expect(lock.isLocked, isFalse);
      expect(await storage.readLockTries(), isNull);
    });

    test('the wait ends at an hour', () {
      expect(waitAfter(4), Duration.zero);
      expect(waitAfter(9), const Duration(hours: 1));
      expect(waitAfter(1000), const Duration(hours: 1));
    });

    test('two PINs at once are one try', () async {
      final lock = await restart();
      await lock.usePin(_pin);
      await Future.wait([lock.tryPin('111111'), lock.tryPin('222222')]);
      expect(jsonDecode((await storage.readLockTries())!)['count'], 1);
    });
  });

  group('the app', () {
    late FakeServer server;
    late AuthController auth;
    late AppLock lock;
    late bool isPasswordRight;
    late List<String> voiceCalls;
    var isSpeechWanted = false;

    setUp(() {
      server = FakeServer();
      server.bodies['/preferences'] = {'language': 'en', 'timezone': 'UTC'};
      isPasswordRight = true;
      isSpeechWanted = false;
      voiceCalls = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('jarvis/quick_voice'), (
            call,
          ) async {
            voiceCalls.add(call.method);
            final answer = call.method == 'takeRequest' && isSpeechWanted;
            if (answer) {
              isSpeechWanted = false;
            }
            return answer;
          });
    });
    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('jarvis/quick_voice'),
            null,
          );
    });

    Future<http.Response> answer(http.Request request) async {
      const headers = {'content-type': 'application/json'};
      final user = {
        'id': 'u1',
        'username': 'owner',
        'email': 'owner@example.com',
        'role': 'owner',
        'is_active': true,
        'created_at': '2026-12-05T00:00:00Z',
      };
      switch (request.url.path) {
        case '/api/v1/auth/me':
          return http.Response(jsonEncode(user), 200, headers: headers);
        case '/api/v1/auth/status':
          return http.Response(
            '{"needs_setup":false,"allow_signup":false}',
            200,
            headers: headers,
          );
        case '/api/v1/auth/login' || '/api/v1/auth/on-device':
          return isPasswordRight
              ? http.Response(
                  jsonEncode({
                    'access_token': 'a',
                    'refresh_token': 'r',
                    'user': user,
                  }),
                  200,
                  headers: headers,
                )
              : http.Response(
                  '{"error":{"code":"INVALID_CREDENTIALS",'
                  '"message":"Wrong password","details":{}}}',
                  401,
                  headers: headers,
                );
      }
      return server.handle(request);
    }

    Finder key(String name) => find.byKey(Key(name));

    Future<void> start(
      WidgetTester tester, {
      LockMethod? method,
      bool fingerprint = false,
      Size size = const Size(412, 915),
      double scale = 1,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      if (method != null) {
        final before = create();
        method == LockMethod.pin
            ? await before.usePin(_pin)
            : await before.usePhone();
        if (fingerprint) {
          await before.setFingerprint(true);
        }
      }
      lock = await restart();
      auth = AuthController(
        apiClient: JarvisApiClient(
          storage: storage,
          httpClient: MockClient(answer),
        ),
        storage: storage,
        appLock: lock,
        onDeviceServer: _NoServer(),
        notificationScheduler: InMemoryReminderNotificationScheduler(),
        backgroundSyncScheduler: InMemoryBackgroundSyncScheduler(),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(JarvisApp(authController: auth));
      await tester.pumpAndSettle();
    }

    Future<void> tap(WidgetTester tester, String name) async {
      await tester.ensureVisible(key(name));
      await tester.pumpAndSettle();
      await tester.tap(key(name));
      await tester.pumpAndSettle();
    }

    Future<void> type(WidgetTester tester, String pin) async {
      for (final digit in pin.split('')) {
        await tap(tester, 'pin_$digit');
      }
    }

    Future<void> leave(WidgetTester tester, Duration time) async {
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();
      pass(time);
    }

    Future<void> comeBack(WidgetTester tester) async {
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pumpAndSettle();
    }

    testWidgets('is as before without a lock', (tester) async {
      await start(tester);
      expect(find.byType(LockScreen), findsNothing);
      expect(key('nav_today'), findsOneWidget);
    });

    testWidgets('shows nothing of itself until the fingerprint', (
      tester,
    ) async {
      phone.answer = PhoneAnswer.refused;
      await start(tester, method: LockMethod.phone);
      expect(find.text('JARVIS is locked'), findsOneWidget);
      expect(phone.questions, hasLength(1));
      expect(tester.getCenter(key('lock_ask')).dx, 206);
      // It runs behind the lock, but nothing of it is seen or can be touched.
      expect(find.byType(JarvisShell), findsNothing);
      expect(find.byType(JarvisShell, skipOffstage: false), findsOneWidget);

      phone.answer = PhoneAnswer.accepted;
      await tap(tester, 'lock_ask');
      expect(find.byType(LockScreen), findsNothing);
      expect(key('nav_today').hitTestable(), findsOneWidget);
    });

    testWidgets('carries the name and the face that were chosen', (
      tester,
    ) async {
      phone.answer = PhoneAnswer.refused;
      server.bodies['/preferences'] = {
        'timezone': 'Asia/Jakarta',
        'assistant_name': 'Friday',
        'look': {'face': 'night'},
        'updated_at': '2026-12-30T10:00:00Z',
      };
      server.bodies['/preferences'] = {
        'timezone': 'Asia/Jakarta',
        'assistant_name': 'Friday',
        'look': {'face': 'night'},
        'updated_at': '2026-12-30T10:00:00Z',
      };
      await storage.writeLook('{"values":{"face":"night"},"is_unsent":false}');
      await storage.writeAssistantName('Friday');
      await loadAssistantName(storage);
      await start(tester, method: LockMethod.phone);
      expect(find.text('Friday is locked'), findsOneWidget);
      expect(
        tester.widget<JarvisMark>(find.byType(JarvisMark)).face,
        JarvisFace.night,
      );
    });

    testWidgets('locks again after a minute away, and keeps the page', (
      tester,
    ) async {
      await start(tester, method: LockMethod.phone);
      await tap(tester, 'home_open_features');
      phone.answer = PhoneAnswer.refused;
      await leave(tester, const Duration(seconds: 59));
      // The picture in the list of recent apps is empty already.
      expect(find.byType(JarvisShell), findsNothing);
      await comeBack(tester);
      expect(find.byType(LockScreen), findsNothing);
      await leave(tester, const Duration(minutes: 1));
      await comeBack(tester);
      expect(find.byType(LockScreen), findsOneWidget);
      // Asked once, not again and again.
      expect(phone.questions, hasLength(2));
      phone.answer = PhoneAnswer.accepted;
      await tap(tester, 'lock_ask');
      expect(key('feature_focus').hitTestable(), findsOneWidget);
    });

    testWidgets('what a notification opens waits behind the lock', (
      tester,
    ) async {
      phone.answer = PhoneAnswer.refused;
      await start(tester, method: LockMethod.phone);
      weeklySummaryIsWanted.value = true;
      await tester.pumpAndSettle();
      expect(find.byType(WeeklySummaryScreen), findsNothing);
      // Back leaves the app and does not walk through its pages.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(voiceCalls, contains('leaveApp'));
      phone.answer = PhoneAnswer.accepted;
      await tap(tester, 'lock_ask');
      expect(find.byType(WeeklySummaryScreen).hitTestable(), findsOneWidget);
    });

    testWidgets('the page of the reminders lies behind the lock', (
      tester,
    ) async {
      await start(tester, method: LockMethod.phone);
      await tap(tester, 'home_open_features');
      await tester.scrollUntilVisible(
        key('feature_alarms'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tap(tester, 'feature_alarms');
      expect(find.byType(AlarmsScreen), findsOneWidget);
      phone.answer = PhoneAnswer.refused;
      await leave(tester, const Duration(minutes: 1));
      await comeBack(tester);
      expect(find.byType(LockScreen), findsOneWidget);
      expect(find.byType(AlarmsScreen), findsNothing);
      // So does what the notification of the flash cards opens.
      cardsAreWanted.value = true;
      await tester.pumpAndSettle();
      expect(find.byType(DecksScreen), findsNothing);
      phone.answer = PhoneAnswer.accepted;
      await tap(tester, 'lock_ask');
      expect(find.byType(DecksScreen).hitTestable(), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a spoken request waits for the lock', (tester) async {
      isSpeechWanted = true;
      phone.answer = PhoneAnswer.refused;
      await start(tester, method: LockMethod.phone);
      expect(find.byType(BottomSheet, skipOffstage: false), findsNothing);
      phone.answer = PhoneAnswer.accepted;
      await tester.tap(key('lock_ask'));
      for (var frame = 0; frame < 5; frame++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(key('quick_voice_status'), findsOneWidget);
    });

    testWidgets('opens with the PIN, and counts the wrong ones', (
      tester,
    ) async {
      await start(tester, method: LockMethod.pin);
      expect(phone.questions, isEmpty);
      for (var tries = 0; tries < 4; tries++) {
        await type(tester, '111111');
        expect(find.text('This PIN is wrong.'), findsOneWidget);
      }
      for (final digit in '111111'.split('')) {
        await tester.tap(key('pin_$digit'));
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('Wait 0:30'), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(
              find.descendant(
                of: key('pin_4'),
                matching: find.byType(TextButton),
              ),
            )
            .onPressed,
        isNull,
      );
      pass(const Duration(seconds: 30));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      await type(tester, _pin);
      expect(find.byType(LockScreen), findsNothing);
    });

    testWidgets('the PIN still works when the fingerprints are gone', (
      tester,
    ) async {
      phone
        ..isFingerprintSet = false
        ..answer = PhoneAnswer.missing;
      await start(tester, method: LockMethod.pin, fingerprint: true);
      await type(tester, _pin);
      expect(find.byType(LockScreen), findsNothing);
    });

    testWidgets('a phone without any lock left does not keep the user out', (
      tester,
    ) async {
      phone
        ..isLockSet = false
        ..isFingerprintSet = false
        ..answer = PhoneAnswer.missing;
      await start(tester, method: LockMethod.phone);
      expect(find.byType(LockScreen), findsNothing);
      expect(lock.isOn, isFalse);
    });

    testWidgets('the password of the account replaces a forgotten PIN', (
      tester,
    ) async {
      await start(tester, method: LockMethod.pin);
      await tap(tester, 'lock_forgot');
      await tap(tester, 'forgot_check');
      expect(find.text('Enter your password.'), findsOneWidget);
      isPasswordRight = false;
      await tester.enterText(key('forgot_password'), 'not this one');
      await tap(tester, 'forgot_check');
      expect(key('forgot_error'), findsOneWidget);
      expect(lock.isLocked, isTrue);

      isPasswordRight = true;
      await tap(tester, 'forgot_check');
      await type(tester, '123456');
      expect(find.textContaining('easy to guess'), findsOneWidget);
      await type(tester, '730184');
      await type(tester, '730185');
      expect(find.textContaining('not the same'), findsOneWidget);
      await type(tester, '730184');
      await type(tester, '730184');
      expect(find.byType(LockScreen), findsNothing);
      expect(await (await restart()).tryPin('730184'), PinAnswer.accepted);
    });

    testWidgets('on the phone its lock replaces a forgotten PIN', (
      tester,
    ) async {
      await storage.writeServerMode(ServerMode.onDevice);
      await start(tester, method: LockMethod.pin);
      expect(auth.isOnDevice, isTrue);
      await tap(tester, 'lock_forgot');
      expect(key('forgot_password'), findsNothing);
      phone.isLockSet = false;
      await tap(tester, 'forgot_check');
      expect(find.textContaining('This phone has no lock'), findsOneWidget);
      phone.isLockSet = true;
      await tap(tester, 'forgot_check');
      expect(phone.questions, [false]);
      // Leaving here keeps the old PIN and the lock.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(LockScreen), findsOneWidget);
      expect(lock.isLocked, isTrue);
    });

    testWidgets('is set up in the settings', (tester) async {
      await start(tester);
      await tap(tester, 'home_open_features');
      await tap(tester, 'feature_lock');
      await tap(tester, 'lock_switch');
      expect(lock.method, LockMethod.phone);
      await tap(tester, 'lock_minutes');
      phone.answer = PhoneAnswer.refused;
      await tap(tester, 'choice_5');
      expect(lock.minutes, 1);
      await tap(tester, 'lock_minutes');
      await tap(tester, 'choice_0');
      expect(lock.minutes, 0);
      // Whoever holds the open phone cannot take the lock away.
      await tap(tester, 'lock_switch');
      expect(lock.isOn, isTrue);

      phone.answer = PhoneAnswer.accepted;
      await tap(tester, 'lock_method');
      await tap(tester, 'choice_pin');
      await type(tester, _pin);
      await type(tester, _pin);
      expect(lock.method, LockMethod.pin);
      await tap(tester, 'lock_switch');
      await type(tester, '111111');
      expect(lock.isOn, isTrue);
      await type(tester, _pin);
      expect(lock.isOn, isFalse);
      expect(await storage.readAppLock(), isNull);
    });

    testWidgets('on the phone a PIN needs the lock of the phone', (
      tester,
    ) async {
      await storage.writeServerMode(ServerMode.onDevice);
      phone.isLockSet = false;
      await start(tester);
      await tap(tester, 'home_open_features');
      await tap(tester, 'feature_lock');
      await tap(tester, 'lock_switch');
      expect(find.textContaining('Set a lock on the phone'), findsOneWidget);
      expect(lock.isOn, isFalse);
    });

    testWidgets('the contents of notifications hide by themselves', (
      tester,
    ) async {
      await start(tester);
      await tap(tester, 'home_open_features');
      await tap(tester, 'feature_lock');
      await tap(tester, 'hide_notifications');
      expect(hidesNotificationContents.value, isTrue);
      expect(await storage.readHideNotifications(), isTrue);
      expect(lock.isOn, isFalse);
    });

    testWidgets('fits a small screen with large text', (tester) async {
      phone.answer = PhoneAnswer.refused;
      await start(
        tester,
        method: LockMethod.pin,
        fingerprint: true,
        size: const Size(320, 568),
        scale: 2,
      );
      expect(tester.takeException(), isNull);
      await tap(tester, 'lock_use_pin');
      expect(tester.takeException(), isNull);
    });
  });
}
