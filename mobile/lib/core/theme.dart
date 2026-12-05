import 'package:flutter/material.dart';

class JarvisSpacing {
  const JarvisSpacing._();

  static const double screenHorizontal = 16;
  static const double topBarHorizontal = 20;
  static const double sectionGap = 12;
  static const double cardPadding = 14;
  static const double buttonGap = 8;
  static const double minTouchTarget = 48;
  static const double navBarHeight = 74;
}

class JarvisRadii {
  const JarvisRadii._();

  static const double card = 14;
  static const double banner = 12;
  static const double button = 10;
  static const double input = 10;
  static const double badge = 6;
  static const double checkbox = 6;
  static const double pill = 999;
}

@immutable
class JarvisTokens extends ThemeExtension<JarvisTokens> {
  const JarvisTokens({
    required this.bgCanvas,
    required this.bgSurface,
    required this.bgSurfaceRaised,
    required this.bgNav,
    required this.bgInput,
    required this.borderSubtle,
    required this.borderStrong,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.brandAccent,
    required this.brandOnAccent,
    required this.brandAccentContainer,
    required this.brandOnAccentContainer,
    required this.semanticSuccess,
    required this.semanticSuccessSurface,
    required this.semanticSuccessBorder,
    required this.semanticDanger,
    required this.semanticDangerSurface,
    required this.semanticDangerBorder,
    required this.semanticWarning,
    required this.semanticWarningSurface,
    required this.semanticWarningBorder,
  });

  final Color bgCanvas;
  final Color bgSurface;
  final Color bgSurfaceRaised;
  final Color bgNav;
  final Color bgInput;
  final Color borderSubtle;
  final Color borderStrong;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color brandAccent;
  final Color brandOnAccent;
  final Color brandAccentContainer;
  final Color brandOnAccentContainer;
  final Color semanticSuccess;
  final Color semanticSuccessSurface;
  final Color semanticSuccessBorder;
  final Color semanticDanger;
  final Color semanticDangerSurface;
  final Color semanticDangerBorder;
  final Color semanticWarning;
  final Color semanticWarningSurface;
  final Color semanticWarningBorder;

  static const JarvisTokens dark = JarvisTokens(
    bgCanvas: Color(0xFF121519),
    bgSurface: Color(0xFF1B2027),
    bgSurfaceRaised: Color(0xFF232A34),
    bgNav: Color(0xFF161A20),
    bgInput: Color(0xFF171C22),
    borderSubtle: Color(0xFF272F3A),
    borderStrong: Color(0xFF384352),
    textPrimary: Color(0xFFEDEBE4),
    textSecondary: Color(0xFF9FA9B6),
    textMuted: Color(0xFF7C8796),
    brandAccent: Color(0xFFD4814A),
    brandOnAccent: Color(0xFF121519),
    brandAccentContainer: Color(0xFF33241B),
    brandOnAccentContainer: Color(0xFFF1B48A),
    semanticSuccess: Color(0xFF5BC2AA),
    semanticSuccessSurface: Color(0xFF162622),
    semanticSuccessBorder: Color(0xFF2A5247),
    semanticDanger: Color(0xFFF06A6A),
    semanticDangerSurface: Color(0xFF2B181B),
    semanticDangerBorder: Color(0xFF632A2F),
    semanticWarning: Color(0xFFE5A54B),
    semanticWarningSurface: Color(0xFF292116),
    semanticWarningBorder: Color(0xFF5C4422),
  );

  static const JarvisTokens light = JarvisTokens(
    bgCanvas: Color(0xFFF6F4EF),
    bgSurface: Color(0xFFFFFFFF),
    bgSurfaceRaised: Color(0xFFEFECE4),
    bgNav: Color(0xFFEFECE4),
    bgInput: Color(0xFFFFFFFF),
    borderSubtle: Color(0xFFDFDCD3),
    borderStrong: Color(0xFFC7C2B4),
    textPrimary: Color(0xFF191E24),
    textSecondary: Color(0xFF535C66),
    textMuted: Color(0xFF6B7480),
    brandAccent: Color(0xFF256B52),
    brandOnAccent: Color(0xFFFFFFFF),
    brandAccentContainer: Color(0xFFD7E8E0),
    brandOnAccentContainer: Color(0xFF1A4D3B),
    semanticSuccess: Color(0xFF1E5C46),
    semanticSuccessSurface: Color(0xFFE8F3EE),
    semanticSuccessBorder: Color(0xFFB4D7C7),
    semanticDanger: Color(0xFFB83223),
    semanticDangerSurface: Color(0xFFFDF1F0),
    semanticDangerBorder: Color(0xFFE6B4AE),
    semanticWarning: Color(0xFF9A5B0E),
    semanticWarningSurface: Color(0xFFFAF1E1),
    semanticWarningBorder: Color(0xFFE3C89A),
  );

  @override
  JarvisTokens copyWith({
    Color? bgCanvas,
    Color? bgSurface,
    Color? bgSurfaceRaised,
    Color? bgNav,
    Color? bgInput,
    Color? borderSubtle,
    Color? borderStrong,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? brandAccent,
    Color? brandOnAccent,
    Color? brandAccentContainer,
    Color? brandOnAccentContainer,
    Color? semanticSuccess,
    Color? semanticSuccessSurface,
    Color? semanticSuccessBorder,
    Color? semanticDanger,
    Color? semanticDangerSurface,
    Color? semanticDangerBorder,
    Color? semanticWarning,
    Color? semanticWarningSurface,
    Color? semanticWarningBorder,
  }) {
    return JarvisTokens(
      bgCanvas: bgCanvas ?? this.bgCanvas,
      bgSurface: bgSurface ?? this.bgSurface,
      bgSurfaceRaised: bgSurfaceRaised ?? this.bgSurfaceRaised,
      bgNav: bgNav ?? this.bgNav,
      bgInput: bgInput ?? this.bgInput,
      borderSubtle: borderSubtle ?? this.borderSubtle,
      borderStrong: borderStrong ?? this.borderStrong,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      brandAccent: brandAccent ?? this.brandAccent,
      brandOnAccent: brandOnAccent ?? this.brandOnAccent,
      brandAccentContainer: brandAccentContainer ?? this.brandAccentContainer,
      brandOnAccentContainer:
          brandOnAccentContainer ?? this.brandOnAccentContainer,
      semanticSuccess: semanticSuccess ?? this.semanticSuccess,
      semanticSuccessSurface:
          semanticSuccessSurface ?? this.semanticSuccessSurface,
      semanticSuccessBorder:
          semanticSuccessBorder ?? this.semanticSuccessBorder,
      semanticDanger: semanticDanger ?? this.semanticDanger,
      semanticDangerSurface:
          semanticDangerSurface ?? this.semanticDangerSurface,
      semanticDangerBorder: semanticDangerBorder ?? this.semanticDangerBorder,
      semanticWarning: semanticWarning ?? this.semanticWarning,
      semanticWarningSurface:
          semanticWarningSurface ?? this.semanticWarningSurface,
      semanticWarningBorder:
          semanticWarningBorder ?? this.semanticWarningBorder,
    );
  }

  @override
  JarvisTokens lerp(covariant ThemeExtension<JarvisTokens>? other, double t) {
    if (other is! JarvisTokens) {
      return this;
    }
    return JarvisTokens(
      bgCanvas: Color.lerp(bgCanvas, other.bgCanvas, t)!,
      bgSurface: Color.lerp(bgSurface, other.bgSurface, t)!,
      bgSurfaceRaised: Color.lerp(bgSurfaceRaised, other.bgSurfaceRaised, t)!,
      bgNav: Color.lerp(bgNav, other.bgNav, t)!,
      bgInput: Color.lerp(bgInput, other.bgInput, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      brandAccent: Color.lerp(brandAccent, other.brandAccent, t)!,
      brandOnAccent: Color.lerp(brandOnAccent, other.brandOnAccent, t)!,
      brandAccentContainer: Color.lerp(
        brandAccentContainer,
        other.brandAccentContainer,
        t,
      )!,
      brandOnAccentContainer: Color.lerp(
        brandOnAccentContainer,
        other.brandOnAccentContainer,
        t,
      )!,
      semanticSuccess: Color.lerp(semanticSuccess, other.semanticSuccess, t)!,
      semanticSuccessSurface: Color.lerp(
        semanticSuccessSurface,
        other.semanticSuccessSurface,
        t,
      )!,
      semanticSuccessBorder: Color.lerp(
        semanticSuccessBorder,
        other.semanticSuccessBorder,
        t,
      )!,
      semanticDanger: Color.lerp(semanticDanger, other.semanticDanger, t)!,
      semanticDangerSurface: Color.lerp(
        semanticDangerSurface,
        other.semanticDangerSurface,
        t,
      )!,
      semanticDangerBorder: Color.lerp(
        semanticDangerBorder,
        other.semanticDangerBorder,
        t,
      )!,
      semanticWarning: Color.lerp(semanticWarning, other.semanticWarning, t)!,
      semanticWarningSurface: Color.lerp(
        semanticWarningSurface,
        other.semanticWarningSurface,
        t,
      )!,
      semanticWarningBorder: Color.lerp(
        semanticWarningBorder,
        other.semanticWarningBorder,
        t,
      )!,
    );
  }
}

extension JarvisThemeContext on BuildContext {
  JarvisTokens get jarvis {
    final theme = Theme.of(this);
    return theme.extension<JarvisTokens>() ??
        (theme.brightness == Brightness.dark
            ? JarvisTokens.dark
            : JarvisTokens.light);
  }
}

class JarvisTheme {
  const JarvisTheme._();

  static ThemeData light() => _buildTheme(Brightness.light, JarvisTokens.light);

  static ThemeData dark() => _buildTheme(Brightness.dark, JarvisTokens.dark);

  static ThemeData _buildTheme(Brightness brightness, JarvisTokens tokens) {
    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: tokens.brandAccent,
      onPrimary: tokens.brandOnAccent,
      primaryContainer: tokens.brandAccentContainer,
      onPrimaryContainer: tokens.brandOnAccentContainer,
      secondary: tokens.semanticSuccess,
      onSecondary: tokens.brandOnAccent,
      secondaryContainer: tokens.semanticSuccessSurface,
      onSecondaryContainer: tokens.semanticSuccess,
      tertiary: tokens.semanticWarning,
      onTertiary: tokens.brandOnAccent,
      tertiaryContainer: tokens.semanticWarningSurface,
      onTertiaryContainer: tokens.semanticWarning,
      error: tokens.semanticDanger,
      onError: tokens.brandOnAccent,
      errorContainer: tokens.semanticDangerSurface,
      onErrorContainer: tokens.semanticDanger,
      surface: tokens.bgSurface,
      onSurface: tokens.textPrimary,
      onSurfaceVariant: tokens.textSecondary,
      surfaceContainerLowest: tokens.bgCanvas,
      surfaceContainerLow: tokens.bgNav,
      surfaceContainer: tokens.bgSurface,
      surfaceContainerHigh: tokens.bgSurfaceRaised,
      surfaceContainerHighest: tokens.bgSurfaceRaised,
      outline: tokens.borderStrong,
      outlineVariant: tokens.borderSubtle,
      shadow: Colors.transparent,
      scrim: Colors.black54,
      inverseSurface: tokens.textPrimary,
      onInverseSurface: tokens.bgCanvas,
      inversePrimary: tokens.brandAccent,
    );

    final baseTextTheme = ThemeData(
      brightness: brightness,
      fontFamily: 'Roboto',
    ).textTheme;

    final textTheme = baseTextTheme.copyWith(
      headlineSmall: TextStyle(
        fontFamily: 'Roboto',
        fontSize: 24,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.4,
        color: tokens.textPrimary,
      ),
      titleLarge: TextStyle(
        fontFamily: 'Roboto',
        fontSize: 20,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.4,
        color: tokens.textPrimary,
      ),
      titleMedium: TextStyle(
        fontFamily: 'Roboto',
        fontSize: 16,
        fontWeight: FontWeight.w700,
        color: tokens.textPrimary,
      ),
      titleSmall: TextStyle(
        fontFamily: 'Roboto',
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: tokens.textPrimary,
      ),
      bodyLarge: TextStyle(
        fontFamily: 'Roboto',
        fontSize: 14,
        fontWeight: FontWeight.w500,
        height: 1.4,
        color: tokens.textPrimary,
      ),
      bodyMedium: TextStyle(
        fontFamily: 'Roboto',
        fontSize: 14,
        fontWeight: FontWeight.w400,
        height: 1.4,
        color: tokens.textPrimary,
      ),
      bodySmall: TextStyle(
        fontFamily: 'Roboto',
        fontSize: 12,
        fontWeight: FontWeight.w400,
        height: 1.4,
        color: tokens.textSecondary,
      ),
      labelLarge: TextStyle(
        fontFamily: 'Roboto',
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: tokens.textPrimary,
      ),
      labelMedium: TextStyle(
        fontFamily: 'Roboto',
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: tokens.textSecondary,
      ),
      labelSmall: TextStyle(
        fontFamily: 'Roboto',
        fontSize: 11,
        fontWeight: FontWeight.w700,
        color: tokens.textSecondary,
      ),
    );

    final subtleOutline = OutlineInputBorder(
      borderRadius: BorderRadius.circular(JarvisRadii.input),
      borderSide: BorderSide(color: tokens.borderSubtle),
    );

    final strongOutline = OutlineInputBorder(
      borderRadius: BorderRadius.circular(JarvisRadii.input),
      borderSide: BorderSide(color: tokens.borderStrong, width: 1.5),
    );

    final dangerOutline = OutlineInputBorder(
      borderRadius: BorderRadius.circular(JarvisRadii.input),
      borderSide: BorderSide(color: tokens.semanticDanger),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: 'Roboto',
      colorScheme: colorScheme,
      scaffoldBackgroundColor: tokens.bgCanvas,
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: tokens.bgCanvas,
        foregroundColor: tokens.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleSpacing: JarvisSpacing.topBarHorizontal,
        titleTextStyle: textTheme.titleLarge,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: tokens.bgSurface,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(JarvisRadii.card),
          side: BorderSide(color: tokens.borderSubtle),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: tokens.bgInput,
        hintStyle: TextStyle(color: tokens.textMuted),
        labelStyle: TextStyle(color: tokens.textSecondary),
        prefixIconColor: tokens.textSecondary,
        suffixIconColor: tokens.textSecondary,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
        border: subtleOutline,
        enabledBorder: subtleOutline,
        focusedBorder: strongOutline,
        errorBorder: dangerOutline,
        focusedErrorBorder: dangerOutline.copyWith(
          borderSide: BorderSide(color: tokens.semanticDanger, width: 1.5),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: tokens.brandAccent,
          foregroundColor: tokens.brandOnAccent,
          disabledBackgroundColor: tokens.bgSurfaceRaised,
          disabledForegroundColor: tokens.textMuted,
          minimumSize: const Size(0, JarvisSpacing.minTouchTarget),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(JarvisRadii.banner),
          ),
          textStyle: const TextStyle(
            fontFamily: 'Roboto',
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: tokens.textPrimary,
          minimumSize: const Size(0, JarvisSpacing.minTouchTarget),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          side: BorderSide(color: tokens.borderStrong),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(JarvisRadii.button),
          ),
          textStyle: const TextStyle(
            fontFamily: 'Roboto',
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: tokens.brandAccent,
          minimumSize: const Size(0, JarvisSpacing.minTouchTarget),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          textStyle: const TextStyle(
            fontFamily: 'Roboto',
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: tokens.bgNav,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        height: JarvisSpacing.navBarHeight,
        indicatorColor: tokens.brandAccentContainer,
        indicatorShape: const StadiumBorder(),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 20,
            color: selected
                ? tokens.brandOnAccentContainer
                : tokens.textSecondary,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontFamily: 'Roboto',
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? tokens.textPrimary : tokens.textSecondary,
          );
        }),
      ),
      dividerTheme: DividerThemeData(
        color: tokens.borderSubtle,
        thickness: 1,
        space: 1,
      ),
      extensions: <ThemeExtension<dynamic>>[tokens],
    );
  }
}
