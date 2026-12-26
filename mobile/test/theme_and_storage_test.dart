import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';

void main() {
  group('JarvisTheme dual-mode tokens', () {
    test('dark theme binds color tokens exactly', () {
      final theme = JarvisTheme.dark();
      final tokens = theme.extension<JarvisTokens>();

      expect(tokens, isNotNull);
      expect(theme.brightness, Brightness.dark);
      expect(theme.scaffoldBackgroundColor, const Color(0xFF101218));
      expect(tokens!.bgCanvas, const Color(0xFF101218));
      expect(tokens.bgSurface, const Color(0xFF1B1E27));
      expect(tokens.bgSurfaceRaised, const Color(0xFF262A36));
      expect(tokens.bgNav, const Color(0xFF171A22));
      expect(tokens.bgInput, const Color(0xFF12151C));
      expect(tokens.borderSubtle, const Color(0xFF2A2E3A));
      expect(tokens.borderStrong, const Color(0xFF7F879A));
      expect(tokens.textPrimary, const Color(0xFFE8EAF0));
      expect(tokens.textSecondary, const Color(0xFFA7AEBF));
      expect(tokens.textMuted, const Color(0xFFA7AEBF));
      expect(tokens.brandAccent, const Color(0xFFA9C1FF));
      expect(tokens.brandOnAccent, const Color(0xFF0F2560));
      expect(tokens.brandAccentContainer, const Color(0xFF2A3A66));
      expect(tokens.brandOnAccentContainer, const Color(0xFFD6E1FF));
      expect(tokens.semanticSuccess, const Color(0xFF8FD8A6));
      expect(tokens.semanticSuccessSurface, const Color(0xFF2B3839));
      expect(tokens.semanticSuccessBorder, const Color(0xFF445F53));
      expect(tokens.semanticDanger, const Color(0xFFFFB4AB));
      expect(tokens.semanticDangerSurface, const Color(0xFF3B3339));
      expect(tokens.semanticDangerBorder, const Color(0xFF6B5255));
      expect(tokens.semanticWarning, const Color(0xFFFFB68A));
      expect(tokens.semanticWarningSurface, const Color(0xFF3B3335));
      expect(tokens.semanticWarningBorder, const Color(0xFF6B534A));
    });

    test('light theme binds color tokens exactly', () {
      final theme = JarvisTheme.light();
      final tokens = theme.extension<JarvisTokens>();

      expect(tokens, isNotNull);
      expect(theme.brightness, Brightness.light);
      expect(theme.scaffoldBackgroundColor, const Color(0xFFF3F5FA));
      expect(tokens!.bgCanvas, const Color(0xFFF3F5FA));
      expect(tokens.bgSurface, const Color(0xFFFFFFFF));
      expect(tokens.bgSurfaceRaised, const Color(0xFFEDF0F7));
      expect(tokens.bgNav, const Color(0xFFFFFFFF));
      expect(tokens.bgInput, const Color(0xFFF3F5FA));
      expect(tokens.borderSubtle, const Color(0xFFE8EBF2));
      expect(tokens.borderStrong, const Color(0xFF7C8498));
      expect(tokens.textPrimary, const Color(0xFF1B1E27));
      expect(tokens.textSecondary, const Color(0xFF5C6373));
      expect(tokens.textMuted, const Color(0xFF5C6373));
      expect(tokens.brandAccent, const Color(0xFF2F62E0));
      expect(tokens.brandOnAccent, const Color(0xFFFFFFFF));
      expect(tokens.brandAccentContainer, const Color(0xFFDFE8FD));
      expect(tokens.brandOnAccentContainer, const Color(0xFF1D46AD));
      expect(tokens.semanticSuccess, const Color(0xFF2B7A45));
      expect(tokens.semanticSuccessSurface, const Color(0xFFEEF4F0));
      expect(tokens.semanticSuccessBorder, const Color(0xFFBFD7C7));
      expect(tokens.semanticDanger, const Color(0xFFB3261E));
      expect(tokens.semanticDangerSurface, const Color(0xFFF9EEED));
      expect(tokens.semanticDangerBorder, const Color(0xFFE8BEBC));
      expect(tokens.semanticWarning, const Color(0xFFA84A0A));
      expect(tokens.semanticWarningSurface, const Color(0xFFF8F1EB));
      expect(tokens.semanticWarningBorder, const Color(0xFFE5C9B6));
    });

    test('JarvisTokens.lerp interpolates cleanly between dark and light', () {
      final mid = JarvisTokens.dark.lerp(JarvisTokens.light, 0.5);
      expect(mid.bgCanvas, Color.lerp(JarvisTokens.dark.bgCanvas, JarvisTokens.light.bgCanvas, 0.5));
      expect(mid.brandAccent, Color.lerp(JarvisTokens.dark.brandAccent, JarvisTokens.light.brandAccent, 0.5));
    });
  });

  group('MemoryTokenStorage', () {
    test('persists server URL and JWT tokens and clears tokens without losing URL', () async {
      final storage = MemoryTokenStorage();

      expect(await storage.readServerUrl(), isNull);
      expect(await storage.readAccessToken(), isNull);
      expect(await storage.readRefreshToken(), isNull);

      await storage.writeServerUrl('https://jarvis.home.lan:8000');
      await storage.saveTokens(
        accessToken: 'access-1',
        refreshToken: 'refresh-1',
      );

      expect(await storage.readServerUrl(), 'https://jarvis.home.lan:8000');
      expect(await storage.readAccessToken(), 'access-1');
      expect(await storage.readRefreshToken(), 'refresh-1');

      await storage.clearTokens();
      expect(await storage.readServerUrl(), 'https://jarvis.home.lan:8000');
      expect(await storage.readAccessToken(), isNull);
      expect(await storage.readRefreshToken(), isNull);

      await storage.clearAll();
      expect(await storage.readServerUrl(), isNull);
    });
  });
}
