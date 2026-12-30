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
      expect(theme.scaffoldBackgroundColor, const Color(0xFF0C0D0E));
      expect(tokens!.bgCanvas, const Color(0xFF0C0D0E));
      expect(tokens.bgSurface, const Color(0xFF17181A));
      expect(tokens.bgSurfaceRaised, const Color(0xFF242528));
      expect(tokens.bgNav, const Color(0xFF0C0D0E));
      expect(tokens.bgInput, const Color(0xFF0F1011));
      expect(tokens.borderSubtle, const Color(0xFF27282C));
      expect(tokens.borderStrong, const Color(0xFF7F8189));
      expect(tokens.textPrimary, const Color(0xFFF2F2F3));
      expect(tokens.textSecondary, const Color(0xFFA5A7AF));
      expect(tokens.textMuted, const Color(0xFFA5A7AF));
      expect(tokens.brandAccent, const Color(0xFF86A8FF));
      expect(tokens.brandOnAccent, const Color(0xFF0A1838));
      expect(tokens.brandAccentContainer, const Color(0xFF1D2B52));
      expect(tokens.brandOnAccentContainer, const Color(0xFFCFDCFF));
      expect(tokens.semanticSuccess, const Color(0xFF86D7A0));
      expect(tokens.semanticSuccessSurface, const Color(0xFF1B2C22));
      expect(tokens.semanticSuccessBorder, const Color(0xFF345741));
      expect(tokens.semanticDanger, const Color(0xFFFF9F95));
      expect(tokens.semanticDangerSurface, const Color(0xFF341D1C));
      expect(tokens.semanticDangerBorder, const Color(0xFF68403C));
      expect(tokens.semanticWarning, const Color(0xFFFFB37F));
      expect(tokens.semanticWarningSurface, const Color(0xFF33241A));
      expect(tokens.semanticWarningBorder, const Color(0xFF664733));
    });

    test('light theme binds color tokens exactly', () {
      final theme = JarvisTheme.light();
      final tokens = theme.extension<JarvisTokens>();

      expect(tokens, isNotNull);
      expect(theme.brightness, Brightness.light);
      expect(theme.scaffoldBackgroundColor, const Color(0xFFFFFFFF));
      expect(tokens!.bgCanvas, const Color(0xFFFFFFFF));
      expect(tokens.bgSurface, const Color(0xFFF5F5F6));
      expect(tokens.bgSurfaceRaised, const Color(0xFFEAEAED));
      expect(tokens.bgNav, const Color(0xFFFFFFFF));
      expect(tokens.bgInput, const Color(0xFFFFFFFF));
      expect(tokens.borderSubtle, const Color(0xFFE5E5E8));
      expect(tokens.borderStrong, const Color(0xFF7D7F87));
      expect(tokens.textPrimary, const Color(0xFF131416));
      expect(tokens.textSecondary, const Color(0xFF5B5D65));
      expect(tokens.textMuted, const Color(0xFF5B5D65));
      expect(tokens.brandAccent, const Color(0xFF2456E6));
      expect(tokens.brandOnAccent, const Color(0xFFFFFFFF));
      expect(tokens.brandAccentContainer, const Color(0xFFE2E9FE));
      expect(tokens.brandOnAccentContainer, const Color(0xFF173FB4));
      expect(tokens.semanticSuccess, const Color(0xFF1F7340));
      expect(tokens.semanticSuccessSurface, const Color(0xFFE8F4EC));
      expect(tokens.semanticSuccessBorder, const Color(0xFFBBD9C5));
      expect(tokens.semanticDanger, const Color(0xFFB8231B));
      expect(tokens.semanticDangerSurface, const Color(0xFFFBECEB));
      expect(tokens.semanticDangerBorder, const Color(0xFFEDC3C0));
      expect(tokens.semanticWarning, const Color(0xFF9E4508));
      expect(tokens.semanticWarningSurface, const Color(0xFFFAF0E8));
      expect(tokens.semanticWarningBorder, const Color(0xFFE8CBB5));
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
