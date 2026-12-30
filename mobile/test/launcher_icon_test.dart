import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/device/launcher_icon.dart';
import 'package:jarvis_mobile/core/faces.dart';
import 'package:jarvis_mobile/core/models/domain_models.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';
import 'package:jarvis_mobile/features/profile/profile_controller.dart';
import 'package:jarvis_mobile/features/profile/settings_screen.dart';

const _main = 'android/app/src/main';

class _Phone implements LauncherIcon {
  _Phone({this.isSupported = true});

  @override
  final bool isSupported;
  final List<String> chosen = [];

  @override
  Future<void> choose(String name) async => chosen.add(name);
}

String _read(String path) => File('$_main/$path').readAsStringSync();

String? _value(String text, String name) =>
    RegExp('android:$name="([^"]*)"').firstMatch(text)?[1];

void main() {
  group('in the manifest', () {
    final manifest = _read('AndroidManifest.xml');
    final aliases = {
      for (final alias in RegExp(
        r'<activity-alias.*?</activity-alias>',
        dotAll: true,
      ).allMatches(manifest))
        _value(alias[0]!, 'name')!: alias[0]!,
    };
    final names = {
      for (final entry in RegExp(
        r'(\w+|"\w+") to "(\w+)"',
      ).allMatches(_read('kotlin/io/github/nancyfeuy/jarvis/LauncherIcon.kt')))
        entry[1]!.replaceAll('"', '').replaceAll('DEFAULT', 'wink'): entry[2]!,
    };

    test('every face has an alias, and only the default is switched on', () {
      expect(names.keys, JarvisFace.values.map((face) => face.name));
      expect(aliases.keys, names.values.map((name) => '.$name'));
      // Home screens remember these. They never change once released.
      expect(names.values, [
        'MainActivity',
        'IconNight',
        'IconSmile',
        'IconBowTie',
      ]);
      for (final MapEntry(key: name, value: alias) in aliases.entries) {
        expect(_value(alias, 'targetActivity'), '.AppActivity');
        expect(_value(alias, 'enabled'), '${name == '.MainActivity'}');
        expect(_value(alias, 'exported'), 'true');
        expect(_value(alias, 'label'), 'JARVIS');
        expect(alias, contains('android.intent.category.LAUNCHER'));
        expect(alias, contains('android:resource="@xml/shortcuts"'));
      }
    });

    test('Android finds the app itself, whatever icon is chosen', () {
      final app = RegExp(
        r'<activity\s+android:name="\.AppActivity".*?</activity>',
        dotAll: true,
      ).firstMatch(manifest)![0]!;
      expect(app, contains('android.intent.category.INFO'));
      expect(app, isNot(contains('android.intent.category.LAUNCHER')));
      for (final file in Directory(
        '$_main/kotlin',
      ).listSync(recursive: true).whereType<File>()) {
        final name = file.uri.pathSegments.last;
        expect(
          file.readAsStringSync(),
          isNot(contains('MainActivity::class')),
          reason: name,
        );
      }
    });

    test('the icons have the shapes and colours of the faces', () {
      final colours = {
        for (final colour in RegExp(
          r'<color name="(\w+)">#(\w+)</color>',
        ).allMatches(_read('res/values/launch.xml')))
          colour[1]!: Color(int.parse(colour[2]!, radix: 16)),
      };
      for (final face in JarvisFace.values) {
        final icon = _value(
          aliases['.${names[face.name]}']!,
          'icon',
        )!.replaceFirst('@mipmap/', '');
        final adaptive = _read('res/mipmap-anydpi-v26/$icon.xml');
        expect(
          colours[RegExp(r'@color/(\w+)').firstMatch(adaptive)![1]],
          face.ground,
        );
        expect(adaptive, contains('@drawable/${icon}_foreground'));
        expect(adaptive, contains('@drawable/${icon}_monochrome'));

        final foreground = _read('res/drawable/${icon}_foreground.xml');
        expect(_value(foreground, 'translateX'), '18');
        expect(_value(foreground, 'translateY'), '18');
        final shapes = [
          for (final path in RegExp(
            r'<path.*?/>',
            dotAll: true,
          ).allMatches(foreground))
            (
              path: _value(path[0]!, 'pathData')!,
              color: Color(
                int.parse(
                  (_value(path[0]!, 'fillColor') ??
                          _value(path[0]!, 'strokeColor'))!
                      .substring(1),
                  radix: 16,
                ),
              ),
              width: double.tryParse(_value(path[0]!, 'strokeWidth') ?? ''),
            ),
        ];
        expect(shapes, face.shapes, reason: face.name);

        // Android 7 has no adaptive icons.
        for (final density in ['m', 'h', 'xh', 'xxh', 'xxxh']) {
          expect(
            File('$_main/res/mipmap-${density}dpi/$icon.png').existsSync(),
            isTrue,
          );
        }
      }
    });
  });

  group('the choice', () {
    late _Phone phone;
    late MemoryTokenStorage storage;

    setUp(() {
      phone = _Phone();
      storage = MemoryTokenStorage(initialServerUrl: 'http://localhost:8000');
    });

    Future<AuthController> start() async {
      final auth = AuthController(
        apiClient: JarvisApiClient(
          storage: storage,
          httpClient: MockClient((_) async => http.Response('{}', 200)),
        ),
        storage: storage,
        launcherIcon: phone,
      );
      addTearDown(auth.dispose);
      await auth.bootstrap();
      return auth;
    }

    Future<void> show(WidgetTester tester, AuthController auth) async {
      final profile = ProfileController(apiClient: auth.apiClient);
      addTearDown(profile.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: JarvisTheme.light(),
          home: SettingsScreen(controller: profile, authController: auth),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('reaches the phone and is kept', (tester) async {
      final auth = await start();
      expect(phone.chosen, isEmpty);
      await show(tester, auth);
      await tester.ensureVisible(find.byKey(const Key('settings_icon')));
      await tester.tap(find.byKey(const Key('settings_icon')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('choice_bowTie')));
      await tester.pumpAndSettle();
      expect(phone.chosen, ['bowTie']);
      expect(find.textContaining('when you leave the app'), findsOneWidget);
      expect((await start()).icon, JarvisFace.bowTie);
    });

    test('comes back with a backup', () async {
      final auth = await start();
      auth.usePreferences(
        UserPreferences.fromJson({
          'look': {'launcher_icon': 'night'},
          'updated_at': '2026-12-30T10:00:00Z',
        }),
      );
      expect(phone.chosen, ['night']);
      expect(auth.icon, JarvisFace.night);
    });

    testWidgets('is not offered where it cannot work', (tester) async {
      phone = _Phone(isSupported: false);
      await show(tester, await start());
      expect(find.byKey(const Key('settings_icon')), findsNothing);
      expect(const DeviceLauncherIcon().isSupported, isFalse);
    });
  });
}
