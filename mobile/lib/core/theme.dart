import 'package:flutter/material.dart';

class JarvisSpacing {
  const JarvisSpacing._();

  static const double screenHorizontal = 16;
  static const double topBarHorizontal = 16;
  static const double sectionGap = 16;
  static const double cardPadding = 16;
  static const double buttonGap = 8;
  static const double minTouchTarget = 48;
  static const double navBarHeight = 68;
}

class JarvisRadii {
  const JarvisRadii._();

  static const double card = 16;
  static const double banner = 12;
  static const double button = 14;
  static const double input = 12;
  static const double badge = 8;
  static const double checkbox = 6;
  static const double pill = 999;
  static const double sheet = 24;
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
    bgCanvas: Color(0xFF0C0D0E),
    bgSurface: Color(0xFF17181A),
    bgSurfaceRaised: Color(0xFF242528),
    bgNav: Color(0xFF0C0D0E),
    bgInput: Color(0xFF0F1011),
    borderSubtle: Color(0xFF27282C),
    borderStrong: Color(0xFF7F8189),
    textPrimary: Color(0xFFF2F2F3),
    textSecondary: Color(0xFFA5A7AF),
    textMuted: Color(0xFFA5A7AF),
    brandAccent: Color(0xFF86A8FF),
    brandOnAccent: Color(0xFF0A1838),
    brandAccentContainer: Color(0xFF1D2B52),
    brandOnAccentContainer: Color(0xFFCFDCFF),
    semanticSuccess: Color(0xFF86D7A0),
    semanticSuccessSurface: Color(0xFF1B2C22),
    semanticSuccessBorder: Color(0xFF345741),
    semanticDanger: Color(0xFFFF9F95),
    semanticDangerSurface: Color(0xFF341D1C),
    semanticDangerBorder: Color(0xFF68403C),
    semanticWarning: Color(0xFFFFB37F),
    semanticWarningSurface: Color(0xFF33241A),
    semanticWarningBorder: Color(0xFF664733),
  );

  static const JarvisTokens light = JarvisTokens(
    bgCanvas: Color(0xFFFFFFFF),
    bgSurface: Color(0xFFF5F5F6),
    bgSurfaceRaised: Color(0xFFEAEAED),
    bgNav: Color(0xFFFFFFFF),
    bgInput: Color(0xFFFFFFFF),
    borderSubtle: Color(0xFFE5E5E8),
    borderStrong: Color(0xFF7D7F87),
    textPrimary: Color(0xFF131416),
    textSecondary: Color(0xFF5B5D65),
    textMuted: Color(0xFF5B5D65),
    brandAccent: Color(0xFF2456E6),
    brandOnAccent: Color(0xFFFFFFFF),
    brandAccentContainer: Color(0xFFE2E9FE),
    brandOnAccentContainer: Color(0xFF173FB4),
    semanticSuccess: Color(0xFF1F7340),
    semanticSuccessSurface: Color(0xFFE8F4EC),
    semanticSuccessBorder: Color(0xFFBBD9C5),
    semanticDanger: Color(0xFFB8231B),
    semanticDangerSurface: Color(0xFFFBECEB),
    semanticDangerBorder: Color(0xFFEDC3C0),
    semanticWarning: Color(0xFF9E4508),
    semanticWarningSurface: Color(0xFFFAF0E8),
    semanticWarningBorder: Color(0xFFE8CBB5),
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

/// [hue] and [strength] made as light as [model].
Color _asLightAs(Color model, int hue, int strength) {
  // Luminance only rises with the lightness of HSL, so halving finds it.
  final target = model.computeLuminance();
  final saturation = 0.25 + 0.75 * strength / 100;
  Color at(double lightness) => HSLColor.fromAHSL(
    1,
    hue.toDouble(),
    saturation,
    lightness,
  ).toColor();
  var (low, high) = (0.0, 1.0);
  for (var step = 0; step < 16; step++) {
    final middle = (low + high) / 2;
    if (at(middle).computeLuminance() < target) {
      low = middle;
    } else {
      high = middle;
    }
  }
  return at(high);
}

/// The main colour of the app, chosen by the user. Every pair of colours has a
/// contrast of at least 4.5, also on the canvas and on raised surfaces.
abstract interface class AppAccent {
  /// What [parse] reads back.
  String get stored;

  JarvisTokens tokens(Brightness brightness);

  /// The default for what this version does not know.
  static AppAccent parse(String? stored) =>
      JarvisAccent.values.asNameMap()[stored] ??
      CustomAccent.tryParse(stored) ??
      JarvisAccent.blue;
}

/// The colours that come with the app.
enum JarvisAccent implements AppAccent {
  blue(
    (
      Color(0xFF2456E6),
      Color(0xFFFFFFFF),
      Color(0xFFE2E9FE),
      Color(0xFF173FB4),
    ),
    (
      Color(0xFF86A8FF),
      Color(0xFF0A1838),
      Color(0xFF1D2B52),
      Color(0xFFCFDCFF),
    ),
  ),
  violet(
    (
      Color(0xFF7048C6),
      Color(0xFFFFFFFF),
      Color(0xFFEBE3FB),
      Color(0xFF52309C),
    ),
    (
      Color(0xFFCDB6FF),
      Color(0xFF2E1665),
      Color(0xFF413365),
      Color(0xFFE9DEFF),
    ),
  ),
  teal(
    (
      Color(0xFF0B7285),
      Color(0xFFFFFFFF),
      Color(0xFFD8EFF4),
      Color(0xFF095566),
    ),
    (
      Color(0xFF7FD6EA),
      Color(0xFF06333D),
      Color(0xFF1F4650),
      Color(0xFFCDF1F9),
    ),
  ),
  green(
    (
      Color(0xFF1F7340),
      Color(0xFFFFFFFF),
      Color(0xFFDDF0E3),
      Color(0xFF1C5A31),
    ),
    (
      Color(0xFF8FD8A6),
      Color(0xFF0C3419),
      Color(0xFF284A35),
      Color(0xFFD0F2DA),
    ),
  ),
  orange(
    (
      Color(0xFFA8490A),
      Color(0xFFFFFFFF),
      Color(0xFFFBE6D8),
      Color(0xFF853A06),
    ),
    (
      Color(0xFFFFB68A),
      Color(0xFF4A2106),
      Color(0xFF5A3A27),
      Color(0xFFFFE1CF),
    ),
  ),
  pink(
    (
      Color(0xFFB8357A),
      Color(0xFFFFFFFF),
      Color(0xFFFBE1EE),
      Color(0xFF8C2259),
    ),
    (
      Color(0xFFFFB0D3),
      Color(0xFF551036),
      Color(0xFF5E3049),
      Color(0xFFFFDCEB),
    ),
  );

  const JarvisAccent(this._light, this._dark);

  /// Accent, text on it, its container, and text on the container.
  final (Color, Color, Color, Color) _light;
  final (Color, Color, Color, Color) _dark;

  @override
  String get stored => name;

  @override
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

/// A colour that the user mixed. Each of its colours is as light as the one of
/// blue in the same place, and contrast depends on nothing else, so that every
/// hue and strength can be read.
@immutable
class CustomAccent implements AppAccent {
  const CustomAccent(this.hue, this.strength)
    : assert(hue >= 0 && hue <= 360),
      assert(strength >= 0 && strength <= 100);

  /// Degrees on the colour wheel.
  final int hue;

  /// From soft at 0 to strong at 100.
  final int strength;

  static final RegExp _pattern = RegExp(r'^custom:(\d{1,3}):(\d{1,3})$');

  static CustomAccent? tryParse(String? stored) {
    final match = _pattern.firstMatch(stored ?? '');
    if (match == null) {
      return null;
    }
    final hue = int.parse(match[1]!);
    final strength = int.parse(match[2]!);
    return hue <= 360 && strength <= 100 ? CustomAccent(hue, strength) : null;
  }

  @override
  String get stored => 'custom:$hue:$strength';

  @override
  JarvisTokens tokens(Brightness brightness) {
    final blue = JarvisAccent.blue.tokens(brightness);
    return blue.copyWith(
      brandAccent: _asLightAs(blue.brandAccent, hue, strength),
      brandOnAccent: _asLightAs(blue.brandOnAccent, hue, strength),
      brandAccentContainer: _asLightAs(
        blue.brandAccentContainer,
        hue,
        strength,
      ),
      brandOnAccentContainer: _asLightAs(
        blue.brandOnAccentContainer,
        hue,
        strength,
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CustomAccent &&
      other.hue == hue &&
      other.strength == strength;

  @override
  int get hashCode => Object.hash(hue, strength);
}

/// How large everything in the app is drawn, chosen by the user. The size of
/// the text in the settings of the phone still counts on top of it.
enum DisplaySize {
  small(0.8),
  medium(0.88),
  large(1),
  extraLarge(1.12);

  const DisplaySize(this.scale);

  final double scale;
}

/// A colour that tells things apart, as each theme draws it.
abstract interface class AppHue {
  Color foreground(BuildContext context);

  /// The tint behind an icon or a label in this colour, on a card.
  Color background(BuildContext context);

  Color foregroundIn(Brightness brightness);

  Color backgroundIn(Brightness brightness);
}

/// What every [AppHue] makes of its foreground.
mixin HueColors implements AppHue {
  @override
  Color foreground(BuildContext context) =>
      foregroundIn(Theme.of(context).brightness);

  @override
  Color background(BuildContext context) =>
      backgroundIn(Theme.of(context).brightness);

  @override
  Color backgroundIn(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    return Color.lerp(
      (isDark ? JarvisTokens.dark : JarvisTokens.light).bgSurface,
      foregroundIn(brightness),
      isDark ? 0.2 : 0.13,
    )!;
  }
}

/// Colours that tell things apart, such as courses and habits. They never carry
/// a state.
enum JarvisHue with HueColors {
  orange(Color(0xFFC2560C), Color(0xFFFFB68A)),
  blue(Color(0xFF2456E6), Color(0xFF86A8FF)),
  cyan(Color(0xFF0B7A92), Color(0xFF7FD6EA)),
  violet(Color(0xFF7048C6), Color(0xFFCDB6FF)),
  green(Color(0xFF1F7340), Color(0xFF8FD8A6)),
  grey(Color(0xFF5B5D65), Color(0xFFA5A7AF)),
  red(Color(0xFFB3261E), Color(0xFFFFB4AB));

  const JarvisHue(this._light, this._dark);

  final Color _light;
  final Color _dark;

  @override
  Color foregroundIn(Brightness brightness) =>
      brightness == Brightness.dark ? _dark : _light;
}

/// Further colours of a habit. Notes and courses do not have them.
enum ExtraHue with HueColors {
  pink(Color(0xFFB0246F), Color(0xFFFF9BD0)),
  yellow(Color(0xFF7A6100), Color(0xFFF2D45C)),
  lime(Color(0xFF4A6B00), Color(0xFFC2E45C)),
  teal(Color(0xFF00735C), Color(0xFF45DDB8)),
  indigo(Color(0xFF32309E), Color(0xFFA39BFF)),
  brown(Color(0xFF7D4B32), Color(0xFFCBA088));

  const ExtraHue(this._light, this._dark);

  final Color _light;
  final Color _dark;

  @override
  Color foregroundIn(Brightness brightness) =>
      brightness == Brightness.dark ? _dark : _light;
}

/// A colour that the user mixed, as light as the blue of [JarvisHue] in each
/// theme, so that it can be read whatever the hue and strength.
@immutable
class CustomHue with HueColors {
  const CustomHue(this.hue, this.strength);

  /// Degrees on the colour wheel.
  final int hue;

  /// From soft at 0 to strong at 100.
  final int strength;

  static CustomHue? tryParse(String? stored) {
    final mixed = CustomAccent.tryParse(stored);
    return mixed == null ? null : CustomHue(mixed.hue, mixed.strength);
  }

  String get stored => CustomAccent(hue, strength).stored;

  @override
  Color foregroundIn(Brightness brightness) => _asLightAs(
    JarvisHue.blue.foregroundIn(brightness),
    hue,
    strength,
  );

  @override
  bool operator ==(Object other) =>
      other is CustomHue && other.hue == hue && other.strength == strength;

  @override
  int get hashCode => Object.hash(hue, strength);
}

class JarvisTheme {
  const JarvisTheme._();

  /// Bundled, so that the app looks the same on phones that replace Roboto.
  static const String fontFamily = 'Geist';

  static ThemeData light([AppAccent accent = JarvisAccent.blue]) =>
      _buildTheme(Brightness.light, accent.tokens(Brightness.light));

  static ThemeData dark([AppAccent accent = JarvisAccent.blue]) =>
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
      fontFamily: fontFamily,
    ).textTheme;

    TextStyle style(
      double size,
      FontWeight weight, {
      double height = 1.35,
      double spacing = 0,
      Color? color,
    }) => TextStyle(
      fontFamily: fontFamily,
      fontSize: size,
      fontWeight: weight,
      height: height,
      letterSpacing: spacing,
      color: color ?? tokens.textPrimary,
    );

    final textTheme = baseTextTheme.copyWith(
      displaySmall: style(38, FontWeight.w700, height: 1.1, spacing: -1.1),
      headlineMedium: style(30, FontWeight.w700, height: 1.15, spacing: -0.8),
      headlineSmall: style(28, FontWeight.w700, height: 1.2, spacing: -0.6),
      titleLarge: style(19, FontWeight.w600, height: 1.25, spacing: -0.2),
      titleMedium: style(16, FontWeight.w600),
      titleSmall: style(17, FontWeight.w600, height: 1.25, spacing: -0.2),
      bodyLarge: style(16, FontWeight.w400),
      bodyMedium: style(14, FontWeight.w400),
      bodySmall: style(14, FontWeight.w400, color: tokens.textSecondary),
      labelLarge: style(15, FontWeight.w500, height: 1.25),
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

    // Groups on a sheet need another tone than the sheet itself.
    final sheet = brightness == Brightness.dark
        ? const Color(0xFF121314)
        : tokens.bgCanvas;

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: fontFamily,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: tokens.bgCanvas,
      textTheme: textTheme,
      // Chosen chips look like the chosen pills of the app.
      chipTheme: ChipThemeData(
        selectedColor: tokens.brandAccentContainer,
        checkmarkColor: tokens.brandOnAccentContainer,
        labelStyle: textTheme.labelLarge?.copyWith(
          color: WidgetStateColor.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? tokens.brandOnAccentContainer
                : tokens.textPrimary,
          ),
        ),
      ),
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
            fontFamily: fontFamily,
            fontSize: 15,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      switchTheme: SwitchThemeData(
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? tokens.brandAccent
              : tokens.borderStrong,
        ),
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? tokens.brandOnAccent
              : Colors.white,
        ),
        // One size, so that only the place and colour of the knob change.
        thumbIcon: const WidgetStatePropertyAll(Icon(null)),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: tokens.textPrimary,
          minimumSize: const Size(0, JarvisSpacing.minTouchTarget),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          backgroundColor: tokens.bgSurfaceRaised,
          side: BorderSide.none,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(JarvisRadii.button),
          ),
          textStyle: const TextStyle(
            fontFamily: fontFamily,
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
            fontFamily: fontFamily,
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
        indicatorColor: Colors.transparent,
        indicatorShape: const StadiumBorder(),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 24,
            color: selected ? tokens.textPrimary : tokens.textSecondary,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontFamily: fontFamily,
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? tokens.textPrimary : tokens.textSecondary,
          );
        }),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: tokens.brandAccent,
        foregroundColor: tokens.brandOnAccent,
        elevation: 0,
        highlightElevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(JarvisRadii.card),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: sheet,
        surfaceTintColor: Colors.transparent,
        dragHandleColor: tokens.borderStrong,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(JarvisRadii.sheet),
          ),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: sheet,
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
