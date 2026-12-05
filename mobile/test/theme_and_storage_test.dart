import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis_mobile/core/storage/token_storage.dart';
import 'package:jarvis_mobile/core/theme.dart';

void main() {
  group('JarvisTheme dual-mode tokens', () {
    test('dark theme binds Graphite Folio color tokens exactly', () {
      final theme = JarvisTheme.dark();
      final tokens = theme.extension<JarvisTokens>();

      expect(tokens, isNotNull);
      expect(theme.brightness, Brightness.dark);
      expect(theme.scaffoldBackgroundColor, const Color(0xFF121519));
      expect(tokens!.bgCanvas, const Color(0xFF121519));
      expect(tokens.bgSurface, const Color(0xFF1B2027));
      expect(tokens.bgSurfaceRaised, const Color(0xFF232A34));
      expect(tokens.bgNav, const Color(0xFF161A20));
      expect(tokens.bgInput, const Color(0xFF171C22));
      expect(tokens.borderSubtle, const Color(0xFF272F3A));
      expect(tokens.borderStrong, const Color(0xFF384352));
      expect(tokens.textPrimary, const Color(0xFFEDEBE4));
      expect(tokens.textSecondary, const Color(0xFF9FA9B6));
      expect(tokens.textMuted, const Color(0xFF7C8796));
      expect(tokens.brandAccent, const Color(0xFFD4814A));
      expect(tokens.brandOnAccent, const Color(0xFF121519));
      expect(tokens.brandAccentContainer, const Color(0xFF33241B));
      expect(tokens.brandOnAccentContainer, const Color(0xFFF1B48A));
      expect(tokens.semanticSuccess, const Color(0xFF5BC2AA));
      expect(tokens.semanticSuccessSurface, const Color(0xFF162622));
      expect(tokens.semanticSuccessBorder, const Color(0xFF2A5247));
      expect(tokens.semanticDanger, const Color(0xFFF06A6A));
      expect(tokens.semanticDangerSurface, const Color(0xFF2B181B));
      expect(tokens.semanticDangerBorder, const Color(0xFF632A2F));
      expect(tokens.semanticWarning, const Color(0xFFE5A54B));
      expect(tokens.semanticWarningSurface, const Color(0xFF292116));
      expect(tokens.semanticWarningBorder, const Color(0xFF5C4422));
    });

    test('light theme binds Pocket Field Ledger color tokens exactly', () {
      final theme = JarvisTheme.light();
      final tokens = theme.extension<JarvisTokens>();

      expect(tokens, isNotNull);
      expect(theme.brightness, Brightness.light);
      expect(theme.scaffoldBackgroundColor, const Color(0xFFF6F4EF));
      expect(tokens!.bgCanvas, const Color(0xFFF6F4EF));
      expect(tokens.bgSurface, const Color(0xFFFFFFFF));
      expect(tokens.bgSurfaceRaised, const Color(0xFFEFECE4));
      expect(tokens.bgNav, const Color(0xFFEFECE4));
      expect(tokens.bgInput, const Color(0xFFFFFFFF));
      expect(tokens.borderSubtle, const Color(0xFFDFDCD3));
      expect(tokens.borderStrong, const Color(0xFFC7C2B4));
      expect(tokens.textPrimary, const Color(0xFF191E24));
      expect(tokens.textSecondary, const Color(0xFF535C66));
      expect(tokens.textMuted, const Color(0xFF6B7480));
      expect(tokens.brandAccent, const Color(0xFF256B52));
      expect(tokens.brandOnAccent, const Color(0xFFFFFFFF));
      expect(tokens.brandAccentContainer, const Color(0xFFD7E8E0));
      expect(tokens.brandOnAccentContainer, const Color(0xFF1A4D3B));
      expect(tokens.semanticSuccess, const Color(0xFF1E5C46));
      expect(tokens.semanticSuccessSurface, const Color(0xFFE8F3EE));
      expect(tokens.semanticSuccessBorder, const Color(0xFFB4D7C7));
      expect(tokens.semanticDanger, const Color(0xFFB83223));
      expect(tokens.semanticDangerSurface, const Color(0xFFFDF1F0));
      expect(tokens.semanticDangerBorder, const Color(0xFFE6B4AE));
      expect(tokens.semanticWarning, const Color(0xFF9A5B0E));
      expect(tokens.semanticWarningSurface, const Color(0xFFFAF1E1));
      expect(tokens.semanticWarningBorder, const Color(0xFFE3C89A));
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
