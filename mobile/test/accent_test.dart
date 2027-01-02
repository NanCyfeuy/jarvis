import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis_mobile/core/network/jarvis_api_client.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';
import 'package:jarvis_mobile/features/auth/auth_controller.dart';

double _contrast(Color a, Color b) {
  final (first, second) = (a.computeLuminance(), b.computeLuminance());
  final (light, dark) = first > second ? (first, second) : (second, first);
  return (light + 0.05) / (dark + 0.05);
}

void main() {
  test('every accent can be read in light and dark', () {
    for (final accent in JarvisAccent.values) {
      for (final brightness in Brightness.values) {
        final tokens = accent.tokens(brightness);
        for (final (front, back) in [
          (tokens.brandAccent, tokens.bgCanvas),
          (tokens.brandAccent, tokens.bgSurface),
          (tokens.brandAccent, tokens.bgSurfaceRaised),
          (tokens.brandOnAccent, tokens.brandAccent),
          (tokens.brandOnAccentContainer, tokens.brandAccentContainer),
          (tokens.textPrimary, tokens.brandAccentContainer),
        ]) {
          expect(
            _contrast(front, back),
            greaterThanOrEqualTo(4.5),
            reason: '${accent.name}, ${brightness.name}: $front on $back',
          );
        }
      }
    }
  });

  test('every mixed colour can be read in light and dark', () {
    for (var hue = 0; hue <= 360; hue += 10) {
      for (final strength in [0, 50, 100]) {
        for (final brightness in Brightness.values) {
          final tokens = CustomAccent(hue, strength).tokens(brightness);
          for (final (front, back) in [
            (tokens.brandAccent, tokens.bgCanvas),
            (tokens.brandAccent, tokens.bgSurface),
            (tokens.brandAccent, tokens.bgSurfaceRaised),
            (tokens.brandOnAccent, tokens.brandAccent),
            (tokens.brandOnAccentContainer, tokens.brandAccentContainer),
            (tokens.textPrimary, tokens.brandAccentContainer),
          ]) {
            expect(
              _contrast(front, back),
              greaterThanOrEqualTo(4.5),
              reason: '$hue:$strength, ${brightness.name}: $front on $back',
            );
          }
        }
      }
    }
  });

  test('blue is the default and has the colours of the tokens', () {
    expect(
      JarvisAccent.blue.tokens(Brightness.light).brandAccent,
      JarvisTokens.light.brandAccent,
    );
    expect(
      JarvisAccent.blue.tokens(Brightness.dark).brandAccentContainer,
      JarvisTokens.dark.brandAccentContainer,
    );
  });

  test('a mixed colour is stored as text that is read back', () {
    const accent = CustomAccent(360, 0);
    expect(accent.stored, 'custom:360:0');
    expect(AppAccent.parse(accent.stored), accent);
  });

  test('the chosen accent is back after a start', () async {
    for (final (stored, expected) in <(String?, AppAccent)>[
      (null, JarvisAccent.blue),
      ('violet', JarvisAccent.violet),
      ('unknown', JarvisAccent.blue),
      ('custom:210:70', const CustomAccent(210, 70)),
      ('custom:361:70', JarvisAccent.blue),
      ('custom:210', JarvisAccent.blue),
      ('custom:a:b', JarvisAccent.blue),
    ]) {
      final storage = MemoryTokenStorage(initialAccent: stored);
      final controller = AuthController(
        apiClient: JarvisApiClient(
          storage: storage,
          httpClient: MockClient((_) async => http.Response('{}', 200)),
        ),
        storage: storage,
      );
      addTearDown(controller.dispose);
      await controller.bootstrap();
      expect(controller.accent, expected);
    }
  });
}
