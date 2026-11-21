import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

class WhittleRadii {
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double card = 22;
  static const double pill = 999;
}

class WhittleSpacing {
  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 20;
  static const double xl = 24;
  static const double xxl = 32;
}

@immutable
class WhittlePalette extends ThemeExtension<WhittlePalette> {
  const WhittlePalette({
    required this.canvas,
    required this.surface,
    required this.surfaceSecondary,
    required this.surfaceGlass,
    required this.inkPrimary,
    required this.inkSecondary,
    required this.inkTertiary,
    required this.hairline,
    required this.actionPrimary,
    required this.onActionPrimary,
    required this.discard,
    required this.discardSoft,
    required this.keep,
    required this.keepSoft,
    required this.move,
    required this.moveSoft,
    required this.warning,
    required this.warningSoft,
    required this.isDark,
  });

  final Color canvas;
  final Color surface;
  final Color surfaceSecondary;
  final Color surfaceGlass;
  final Color inkPrimary;
  final Color inkSecondary;
  final Color inkTertiary;
  final Color hairline;
  final Color actionPrimary;
  final Color onActionPrimary;
  final Color discard;
  final Color discardSoft;
  final Color keep;
  final Color keepSoft;
  final Color move;
  final Color moveSoft;
  final Color warning;
  final Color warningSoft;
  final bool isDark;

  static const WhittlePalette light = WhittlePalette(
    canvas: Color(0xFFF5F5F7),
    surface: Color(0xFFFFFFFF),
    surfaceSecondary: Color(0xFFEFEFF4),
    surfaceGlass: Color(0xD9FFFFFF),
    inkPrimary: Color(0xFF1D1D1F),
    inkSecondary: Color(0xFF6E6E73),
    inkTertiary: Color(0xFFAEAEB2),
    hairline: Color(0x12000000),
    actionPrimary: Color(0xFF1D1D1F),
    onActionPrimary: Color(0xFFFFFFFF),
    discard: Color(0xFFFF3B30),
    discardSoft: Color(0x18FF3B30),
    keep: Color(0xFF28A745),
    keepSoft: Color(0x1828A745),
    move: Color(0xFF007AFF),
    moveSoft: Color(0x16007AFF),
    warning: Color(0xFFFF9500),
    warningSoft: Color(0x1AFF9500),
    isDark: false,
  );

  static const WhittlePalette dark = WhittlePalette(
    canvas: Color(0xFF000000),
    surface: Color(0xFF1C1C1E),
    surfaceSecondary: Color(0xFF2C2C2E),
    surfaceGlass: Color(0xD91C1C1E),
    inkPrimary: Color(0xFFF5F5F7),
    inkSecondary: Color(0xFF98989D),
    inkTertiary: Color(0xFF636366),
    hairline: Color(0x1AFFFFFF),
    actionPrimary: Color(0xFFF5F5F7),
    onActionPrimary: Color(0xFF000000),
    discard: Color(0xFFFF453A),
    discardSoft: Color(0x26FF453A),
    keep: Color(0xFF30D158),
    keepSoft: Color(0x2630D158),
    move: Color(0xFF0A84FF),
    moveSoft: Color(0x260A84FF),
    warning: Color(0xFFFF9F0A),
    warningSoft: Color(0x26FF9F0A),
    isDark: true,
  );

  List<BoxShadow> get cardShadows => isDark
      ? const [
          BoxShadow(
            color: Color(0x4D000000),
            blurRadius: 24,
            offset: Offset(0, 8),
          ),
        ]
      : const [
          BoxShadow(
            color: Color(0x0A000000),
            blurRadius: 2,
            offset: Offset(0, 1),
          ),
          BoxShadow(
            color: Color(0x0D000000),
            blurRadius: 20,
            offset: Offset(0, 6),
          ),
        ];

  List<BoxShadow> get floatingShadows => isDark
      ? const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 28,
            offset: Offset(0, 10),
          ),
        ]
      : const [
          BoxShadow(
            color: Color(0x0D000000),
            blurRadius: 4,
            offset: Offset(0, 2),
          ),
          BoxShadow(
            color: Color(0x16000000),
            blurRadius: 28,
            offset: Offset(0, 12),
          ),
        ];

  @override
  WhittlePalette copyWith({
    Color? canvas,
    Color? surface,
    Color? surfaceSecondary,
    Color? surfaceGlass,
    Color? inkPrimary,
    Color? inkSecondary,
    Color? inkTertiary,
    Color? hairline,
    Color? actionPrimary,
    Color? onActionPrimary,
    Color? discard,
    Color? discardSoft,
    Color? keep,
    Color? keepSoft,
    Color? move,
    Color? moveSoft,
    Color? warning,
    Color? warningSoft,
    bool? isDark,
  }) {
    return WhittlePalette(
      canvas: canvas ?? this.canvas,
      surface: surface ?? this.surface,
      surfaceSecondary: surfaceSecondary ?? this.surfaceSecondary,
      surfaceGlass: surfaceGlass ?? this.surfaceGlass,
      inkPrimary: inkPrimary ?? this.inkPrimary,
      inkSecondary: inkSecondary ?? this.inkSecondary,
      inkTertiary: inkTertiary ?? this.inkTertiary,
      hairline: hairline ?? this.hairline,
      actionPrimary: actionPrimary ?? this.actionPrimary,
      onActionPrimary: onActionPrimary ?? this.onActionPrimary,
      discard: discard ?? this.discard,
      discardSoft: discardSoft ?? this.discardSoft,
      keep: keep ?? this.keep,
      keepSoft: keepSoft ?? this.keepSoft,
      move: move ?? this.move,
      moveSoft: moveSoft ?? this.moveSoft,
      warning: warning ?? this.warning,
      warningSoft: warningSoft ?? this.warningSoft,
      isDark: isDark ?? this.isDark,
    );
  }

  @override
  WhittlePalette lerp(ThemeExtension<WhittlePalette>? other, double t) {
    if (other is! WhittlePalette) return this;
    return WhittlePalette(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceSecondary:
          Color.lerp(surfaceSecondary, other.surfaceSecondary, t)!,
      surfaceGlass: Color.lerp(surfaceGlass, other.surfaceGlass, t)!,
      inkPrimary: Color.lerp(inkPrimary, other.inkPrimary, t)!,
      inkSecondary: Color.lerp(inkSecondary, other.inkSecondary, t)!,
      inkTertiary: Color.lerp(inkTertiary, other.inkTertiary, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      actionPrimary: Color.lerp(actionPrimary, other.actionPrimary, t)!,
      onActionPrimary: Color.lerp(onActionPrimary, other.onActionPrimary, t)!,
      discard: Color.lerp(discard, other.discard, t)!,
      discardSoft: Color.lerp(discardSoft, other.discardSoft, t)!,
      keep: Color.lerp(keep, other.keep, t)!,
      keepSoft: Color.lerp(keepSoft, other.keepSoft, t)!,
      move: Color.lerp(move, other.move, t)!,
      moveSoft: Color.lerp(moveSoft, other.moveSoft, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningSoft: Color.lerp(warningSoft, other.warningSoft, t)!,
      isDark: t < 0.5 ? isDark : other.isDark,
    );
  }
}

class WhittleTextStyles {
  static const List<FontFeature> tabular = [FontFeature.tabularFigures()];

  static TextStyle largeTitle(WhittlePalette p) => TextStyle(
        fontSize: 28,
        height: 34 / 28,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.6,
        color: p.inkPrimary,
      );

  static TextStyle sectionTitle(WhittlePalette p) => TextStyle(
        fontSize: 17,
        height: 22 / 17,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.3,
        color: p.inkPrimary,
      );

  static TextStyle bodyStrong(WhittlePalette p) => TextStyle(
        fontSize: 15,
        height: 20 / 15,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
        color: p.inkPrimary,
      );

  static TextStyle body(WhittlePalette p) => TextStyle(
        fontSize: 15,
        height: 20 / 15,
        fontWeight: FontWeight.w400,
        letterSpacing: -0.1,
        color: p.inkPrimary,
      );

  static TextStyle meta(WhittlePalette p) => TextStyle(
        fontSize: 13,
        height: 18 / 13,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.0,
        color: p.inkSecondary,
        fontFeatures: tabular,
      );

  static TextStyle caption(WhittlePalette p) => TextStyle(
        fontSize: 11,
        height: 14 / 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.2,
        color: p.inkSecondary,
        fontFeatures: tabular,
      );

  static TextStyle monoPreview(WhittlePalette p) => TextStyle(
        fontSize: 13,
        height: 19 / 13,
        fontFamily: 'monospace',
        color: p.inkPrimary,
        fontFeatures: tabular,
      );
}

class WhittleTheme {
  static ThemeData light() => _build(WhittlePalette.light, Brightness.light);
  static ThemeData dark() => _build(WhittlePalette.dark, Brightness.dark);

  static ThemeData _build(WhittlePalette p, Brightness brightness) {
    final scheme = ColorScheme(
      brightness: brightness,
      primary: p.actionPrimary,
      onPrimary: p.onActionPrimary,
      secondary: p.move,
      onSecondary: Colors.white,
      error: p.discard,
      onError: Colors.white,
      surface: p.surface,
      onSurface: p.inkPrimary,
      outline: p.hairline,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: p.canvas,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      dividerColor: p.hairline,
      extensions: [p],
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: CupertinoPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.linux: CupertinoPageTransitionsBuilder(),
        },
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: p.canvas,
        foregroundColor: p.inkPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: WhittleTextStyles.sectionTitle(p),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.surfaceSecondary,
        hintStyle: WhittleTextStyles.body(p).copyWith(color: p.inkTertiary),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(WhittleRadii.md),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(WhittleRadii.md),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(WhittleRadii.md),
          borderSide: BorderSide(color: p.move, width: 1.5),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.all(Colors.white),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return p.keep;
          return p.surfaceSecondary;
        }),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
      cupertinoOverrideTheme: CupertinoThemeData(
        brightness: brightness,
        primaryColor: p.move,
        scaffoldBackgroundColor: p.canvas,
      ),
    );
  }
}

extension WhittleContextX on BuildContext {
  WhittlePalette get whittle =>
      Theme.of(this).extension<WhittlePalette>() ?? WhittlePalette.light;
}
