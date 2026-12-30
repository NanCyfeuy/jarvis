import 'package:flutter/material.dart';

class JarvisSpacing {
  const JarvisSpacing._();

  static const double screenHorizontal = 16;
  static const double topBarHorizontal = 16;
  static const double sectionGap = 12;
  static const double cardPadding = 16;
  static const double buttonGap = 8;
  static const double minTouchTarget = 48;
  static const double navBarHeight = 80;
}

class JarvisRadii {
  const JarvisRadii._();

  static const double card = 16;
  static const double banner = 12;
  static const double button = 22;
  static const double input = 12;
  static const double badge = 8;
  static const double checkbox = 6;
  static const double pill = 999;
  static const double sheet = 28;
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
    bgCanvas: Color(0xFF101218),
    bgSurface: Color(0xFF1B1E27),
    bgSurfaceRaised: Color(0xFF262A36),
    bgNav: Color(0xFF171A22),
    bgInput: Color(0xFF12151C),
    borderSubtle: Color(0xFF2A2E3A),
    borderStrong: Color(0xFF7F879A),
    textPrimary: Color(0xFFE8EAF0),
    textSecondary: Color(0xFFA7AEBF),
    textMuted: Color(0xFFA7AEBF),
    brandAccent: Color(0xFFA9C1FF),
    brandOnAccent: Color(0xFF0F2560),
    brandAccentContainer: Color(0xFF2A3A66),
    brandOnAccentContainer: Color(0xFFD6E1FF),
    semanticSuccess: Color(0xFF8FD8A6),
    semanticSuccessSurface: Color(0xFF2B3839),
    semanticSuccessBorder: Color(0xFF445F53),
    semanticDanger: Color(0xFFFFB4AB),
    semanticDangerSurface: Color(0xFF3B3339),
    semanticDangerBorder: Color(0xFF6B5255),
    semanticWarning: Color(0xFFFFB68A),
    semanticWarningSurface: Color(0xFF3B3335),
    semanticWarningBorder: Color(0xFF6B534A),
  );

  static const JarvisTokens light = JarvisTokens(
    bgCanvas: Color(0xFFF3F5FA),
    bgSurface: Color(0xFFFFFFFF),
    bgSurfaceRaised: Color(0xFFEDF0F7),
    bgNav: Color(0xFFFFFFFF),
    bgInput: Color(0xFFF3F5FA),
    borderSubtle: Color(0xFFE8EBF2),
    borderStrong: Color(0xFF7C8498),
    textPrimary: Color(0xFF1B1E27),
    textSecondary: Color(0xFF5C6373),
    textMuted: Color(0xFF5C6373),
    brandAccent: Color(0xFF2F62E0),
    brandOnAccent: Color(0xFFFFFFFF),
    brandAccentContainer: Color(0xFFDFE8FD),
    brandOnAccentContainer: Color(0xFF1D46AD),
    semanticSuccess: Color(0xFF2B7A45),
    semanticSuccessSurface: Color(0xFFEEF4F0),
    semanticSuccessBorder: Color(0xFFBFD7C7),
    semanticDanger: Color(0xFFB3261E),
    semanticDangerSurface: Color(0xFFF9EEED),
    semanticDangerBorder: Color(0xFFE8BEBC),
    semanticWarning: Color(0xFFA84A0A),
    semanticWarningSurface: Color(0xFFF8F1EB),
    semanticWarningBorder: Color(0xFFE5C9B6),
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

/// The main colour of the app, chosen by the user. Every pair of colours has a
/// contrast of at least 4.5, also on the canvas and on raised surfaces.
enum JarvisAccent {
  blue(
    (Color(0xFF2F62E0), Color(0xFFFFFFFF), Color(0xFFDFE8FD), Color(0xFF1D46AD)),
    (Color(0xFFA9C1FF), Color(0xFF0F2560), Color(0xFF2A3A66), Color(0xFFD6E1FF)),
  ),
  violet(
    (Color(0xFF7048C6), Color(0xFFFFFFFF), Color(0xFFEBE3FB), Color(0xFF52309C)),
    (Color(0xFFCDB6FF), Color(0xFF2E1665), Color(0xFF413365), Color(0xFFE9DEFF)),
  ),
  teal(
    (Color(0xFF0B7285), Color(0xFFFFFFFF), Color(0xFFD8EFF4), Color(0xFF095566)),
    (Color(0xFF7FD6EA), Color(0xFF06333D), Color(0xFF1F4650), Color(0xFFCDF1F9)),
  ),
  green(
    (Color(0xFF2B7A45), Color(0xFFFFFFFF), Color(0xFFDDF0E3), Color(0xFF1C5A31)),
    (Color(0xFF8FD8A6), Color(0xFF0C3419), Color(0xFF284A35), Color(0xFFD0F2DA)),
  ),
  orange(
    (Color(0xFFB04E0B), Color(0xFFFFFFFF), Color(0xFFFBE6D8), Color(0xFF853A06)),
    (Color(0xFFFFB68A), Color(0xFF4A2106), Color(0xFF5A3A27), Color(0xFFFFE1CF)),
  ),
  pink(
    (Color(0xFFB8357A), Color(0xFFFFFFFF), Color(0xFFFBE1EE), Color(0xFF8C2259)),
    (Color(0xFFFFB0D3), Color(0xFF551036), Color(0xFF5E3049), Color(0xFFFFDCEB)),
  );

  const JarvisAccent(this._light, this._dark);

  /// Accent, text on it, its container, and text on the container.
  final (Color, Color, Color, Color) _light;
  final (Color, Color, Color, Color) _dark;

  JarvisTokens tokens(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final (accent, onAccent, container, onContainer) = isDark ? _dark : _light;
    return (isDark ? JarvisTokens.dark : JarvisTokens.light).copyWith(
      brandAccent: accent,
      brandOnAccent: onAccent,
      brandAccentContainer: container,
      brandOnAccentContainer: onContainer,
    );
  }
}

/// Colours that tell things apart, such as courses and habits. They never carry
/// a state.
enum JarvisHue {
  orange(Color(0xFFC2560C), Color(0xFFFFB68A)),
  blue(Color(0xFF2F62E0), Color(0xFFA9C1FF)),
  cyan(Color(0xFF0B7A92), Color(0xFF7FD6EA)),
  violet(Color(0xFF7048C6), Color(0xFFCDB6FF)),
  green(Color(0xFF2B7A45), Color(0xFF8FD8A6)),
  grey(Color(0xFF5C6373), Color(0xFFA7AEBF)),
  red(Color(0xFFB3261E), Color(0xFFFFB4AB));

  const JarvisHue(this._light, this._dark);

  final Color _light;
  final Color _dark;

  Color foreground(BuildContext context) =>
      foregroundIn(Theme.of(context).brightness);

  /// The tint behind an icon or a label in this colour, on a card.
  Color background(BuildContext context) =>
      backgroundIn(Theme.of(context).brightness);

  Color foregroundIn(Brightness brightness) =>
      brightness == Brightness.dark ? _dark : _light;

  Color backgroundIn(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    return Color.lerp(
      (isDark ? JarvisTokens.dark : JarvisTokens.light).bgSurface,
      foregroundIn(brightness),
      isDark ? 0.2 : 0.13,
    )!;
  }
}

class JarvisTheme {
  const JarvisTheme._();

  static ThemeData light([JarvisAccent accent = JarvisAccent.blue]) =>
      _buildTheme(Brightness.light, accent.tokens(Brightness.light));

  static ThemeData dark([JarvisAccent accent = JarvisAccent.blue]) =>
      _buildTheme(Brightness.dark, accent.tokens(Brightness.dark));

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

    TextStyle style(
      double size,
      FontWeight weight, {
      double? height,
      Color? color,
    }) => TextStyle(
      fontFamily: 'Roboto',
      fontSize: size,
      fontWeight: weight,
      height: height,
      letterSpacing: 0,
      color: color ?? tokens.textPrimary,
    );

    final textTheme = baseTextTheme.copyWith(
      headlineSmall: style(24, FontWeight.w500, height: 1.25),
      titleLarge: style(20, FontWeight.w500, height: 1.25),
      titleMedium: style(16, FontWeight.w500),
      titleSmall: style(14, FontWeight.w500, color: tokens.textSecondary),
      bodyLarge: style(16, FontWeight.w400, height: 1.35),
      bodyMedium: style(14, FontWeight.w400, height: 1.35),
      bodySmall: style(14, FontWeight.w400, height: 1.35, color: tokens.textSecondary),
      labelLarge: style(15, FontWeight.w500),
      labelMedium: style(13, FontWeight.w500, color: tokens.textSecondary),
      labelSmall: style(12, FontWeight.w500, color: tokens.textSecondary),
    );

    final subtleOutline = OutlineInputBorder(
      borderRadius: BorderRadius.circular(JarvisRadii.input),
      borderSide: BorderSide(color: tokens.borderSubtle),
    );

    final strongOutline = OutlineInputBorder(
      borderRadius: BorderRadius.circular(JarvisRadii.input),
      borderSide: BorderSide(color: tokens.brandAccent, width: 2),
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
        iconTheme: IconThemeData(color: tokens.textPrimary, size: 24),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: tokens.bgSurface,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(JarvisRadii.card),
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
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(JarvisRadii.button),
          ),
          textStyle: const TextStyle(
            fontFamily: 'Roboto',
            fontSize: 15,
            fontWeight: FontWeight.w500,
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
            fontSize: 15,
            fontWeight: FontWeight.w500,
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
            fontSize: 15,
            fontWeight: FontWeight.w500,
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
            size: 22,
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
            fontWeight: FontWeight.w500,
            color: selected ? tokens.textPrimary : tokens.textSecondary,
          );
        }),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: tokens.brandAccent,
        foregroundColor: tokens.brandOnAccent,
        elevation: 3,
        highlightElevation: 3,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(JarvisRadii.card),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: tokens.bgSurface,
        surfaceTintColor: Colors.transparent,
        dragHandleColor: tokens.borderStrong,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(JarvisRadii.sheet),
          ),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: tokens.bgSurface,
        surfaceTintColor: Colors.transparent,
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
