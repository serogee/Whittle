// Whittle design tokens: the "workbench" world.
//
// Ink on paper. The only saturated colours are the three decisions
// (Discard, Keep, Move) plus a muted amber reserved for warnings.
// Every screen reads tokens from here or from `WColors.of(context)`;
// never hard-code a colour, size or duration in a screen.

import 'package:flutter/material.dart';

import '../theme/whittle_motion.dart';

// ---------------------------------------------------------------------------
// Decisions
// ---------------------------------------------------------------------------

/// The three decisions a user can make about a file.
///
/// Kept separate from the domain's `DecisionType` so the kit has no
/// dependency on the data layer. Screens map one to the other.
enum WDecision { discard, keep, move }

// ---------------------------------------------------------------------------
// Colour
// ---------------------------------------------------------------------------

/// The Whittle palette, resolved for the current brightness.
///
/// Read it with `WColors.of(context)`. It is registered on both themes in
/// `theme.dart` as a [ThemeExtension].
@immutable
class WColors extends ThemeExtension<WColors> {
  const WColors({
    required this.brightness,
    required this.paper,
    required this.surface,
    required this.sunken,
    required this.ink,
    required this.inkMuted,
    required this.inkSubtle,
    required this.onInk,
    required this.hairline,
    required this.border,
    required this.scrim,
    required this.onScrim,
    required this.discard,
    required this.discardTint,
    required this.onDiscard,
    required this.keep,
    required this.keepTint,
    required this.onKeep,
    required this.move,
    required this.moveTint,
    required this.onMove,
    required this.warning,
    required this.warningTint,
  });

  final Brightness brightness;

  /// Screen background: warm off-white paper (light), warm near-black (dark).
  final Color paper;

  /// Raised work surface: cards, sheets, the segmented thumb.
  final Color surface;

  /// Recessed fill: icon tiles, tracks, info banners, partial chips.
  final Color sunken;

  /// Primary text, icons and the primary button fill.
  final Color ink;

  /// Secondary text (subtitles, helper text). AA on paper, surface, sunken.
  final Color inkMuted;

  /// Tertiary text: placeholders, disabled labels. AA on paper and surface.
  final Color inkSubtle;

  /// Text and icons on an [ink] fill.
  final Color onInk;

  /// 1dp dividers and card outlines.
  final Color hairline;

  /// Stronger outline: secondary buttons, unselected chips, inputs.
  final Color border;

  /// Modal barrier behind sheets and dark overlay pills.
  final Color scrim;

  /// High-contrast light text and icons placed on top of [scrim].
  final Color onScrim;

  /// Clay-red. Discard only.
  final Color discard;
  final Color discardTint;
  final Color onDiscard;

  /// Moss-green. Keep only.
  final Color keep;
  final Color keepTint;
  final Color onKeep;

  /// Ink-blue. Move only.
  final Color move;
  final Color moveTint;
  final Color onMove;

  /// Muted amber. Warnings only; never a decision.
  final Color warning;
  final Color warningTint;

  bool get isDark => brightness == Brightness.dark;

  /// Strong colour for a decision (text, icon, fill).
  Color decision(WDecision d) => switch (d) {
    WDecision.discard => discard,
    WDecision.keep => keep,
    WDecision.move => move,
  };

  /// Soft tint for a decision (badge and cell backgrounds).
  Color decisionTint(WDecision d) => switch (d) {
    WDecision.discard => discardTint,
    WDecision.keep => keepTint,
    WDecision.move => moveTint,
  };

  /// Text and icons on a solid decision fill.
  Color onDecision(WDecision d) => switch (d) {
    WDecision.discard => onDiscard,
    WDecision.keep => onKeep,
    WDecision.move => onMove,
  };

  static const WColors light = WColors(
    brightness: Brightness.light,
    paper: Color(0xFFF6F3EE),
    surface: Color(0xFFFFFDF9),
    sunken: Color(0xFFEDE9E2),
    ink: Color(0xFF1F1C19),
    inkMuted: Color(0xFF5F5953),
    inkSubtle: Color(0xFF6F6862),
    onInk: Color(0xFFFAF8F5),
    hairline: Color(0xFFE4DFD7),
    border: Color(0xFFCFC8BE),
    scrim: Color(0x661F1C19),
    onScrim: Color(0xFFFAF8F5),
    discard: Color(0xFFA8402C),
    discardTint: Color(0xFFF5E2DC),
    onDiscard: Color(0xFFFAF8F5),
    keep: Color(0xFF3D6B31),
    keepTint: Color(0xFFE3EDDC),
    onKeep: Color(0xFFFAF8F5),
    move: Color(0xFF2D5786),
    moveTint: Color(0xFFDFE8F2),
    onMove: Color(0xFFFAF8F5),
    warning: Color(0xFF7D5A10),
    warningTint: Color(0xFFF4EAD2),
  );

  static const WColors dark = WColors(
    brightness: Brightness.dark,
    paper: Color(0xFF161412),
    surface: Color(0xFF201D1A),
    sunken: Color(0xFF2A2622),
    ink: Color(0xFFEEE9E2),
    inkMuted: Color(0xFFADA59C),
    inkSubtle: Color(0xFF948C83),
    onInk: Color(0xFF161412),
    hairline: Color(0xFF332F2A),
    border: Color(0xFF4A443E),
    scrim: Color(0x99000000),
    onScrim: Color(0xFFFAF8F5),
    discard: Color(0xFFEC8C78),
    discardTint: Color(0xFF3B231E),
    onDiscard: Color(0xFF161412),
    keep: Color(0xFF97C283),
    keepTint: Color(0xFF243020),
    onKeep: Color(0xFF161412),
    move: Color(0xFF8DB2DE),
    moveTint: Color(0xFF1E2937),
    onMove: Color(0xFF161412),
    warning: Color(0xFFDDB563),
    warningTint: Color(0xFF342A19),
  );

  /// The palette for the nearest theme; falls back by brightness.
  static WColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<WColors>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  @override
  WColors copyWith({
    Brightness? brightness,
    Color? paper,
    Color? surface,
    Color? sunken,
    Color? ink,
    Color? inkMuted,
    Color? inkSubtle,
    Color? onInk,
    Color? hairline,
    Color? border,
    Color? scrim,
    Color? onScrim,
    Color? discard,
    Color? discardTint,
    Color? onDiscard,
    Color? keep,
    Color? keepTint,
    Color? onKeep,
    Color? move,
    Color? moveTint,
    Color? onMove,
    Color? warning,
    Color? warningTint,
  }) {
    return WColors(
      brightness: brightness ?? this.brightness,
      paper: paper ?? this.paper,
      surface: surface ?? this.surface,
      sunken: sunken ?? this.sunken,
      ink: ink ?? this.ink,
      inkMuted: inkMuted ?? this.inkMuted,
      inkSubtle: inkSubtle ?? this.inkSubtle,
      onInk: onInk ?? this.onInk,
      hairline: hairline ?? this.hairline,
      border: border ?? this.border,
      scrim: scrim ?? this.scrim,
      onScrim: onScrim ?? this.onScrim,
      discard: discard ?? this.discard,
      discardTint: discardTint ?? this.discardTint,
      onDiscard: onDiscard ?? this.onDiscard,
      keep: keep ?? this.keep,
      keepTint: keepTint ?? this.keepTint,
      onKeep: onKeep ?? this.onKeep,
      move: move ?? this.move,
      moveTint: moveTint ?? this.moveTint,
      onMove: onMove ?? this.onMove,
      warning: warning ?? this.warning,
      warningTint: warningTint ?? this.warningTint,
    );
  }

  @override
  WColors lerp(ThemeExtension<WColors>? other, double t) {
    if (other is! WColors) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return WColors(
      brightness: t < 0.5 ? brightness : other.brightness,
      paper: l(paper, other.paper),
      surface: l(surface, other.surface),
      sunken: l(sunken, other.sunken),
      ink: l(ink, other.ink),
      inkMuted: l(inkMuted, other.inkMuted),
      inkSubtle: l(inkSubtle, other.inkSubtle),
      onInk: l(onInk, other.onInk),
      hairline: l(hairline, other.hairline),
      border: l(border, other.border),
      scrim: l(scrim, other.scrim),
      onScrim: l(onScrim, other.onScrim),
      discard: l(discard, other.discard),
      discardTint: l(discardTint, other.discardTint),
      onDiscard: l(onDiscard, other.onDiscard),
      keep: l(keep, other.keep),
      keepTint: l(keepTint, other.keepTint),
      onKeep: l(onKeep, other.onKeep),
      move: l(move, other.move),
      moveTint: l(moveTint, other.moveTint),
      onMove: l(onMove, other.onMove),
      warning: l(warning, other.warning),
      warningTint: l(warningTint, other.warningTint),
    );
  }
}

// ---------------------------------------------------------------------------
// Type
// ---------------------------------------------------------------------------

/// Five-step type scale. Geist for words; Geist Mono with tabular figures
/// for sizes, counts and anything that lines up in a column.
///
/// Sentence case everywhere. No step is ever upper-cased or letter-spaced
/// out as a label.
abstract final class WType {
  static const String sans = 'Geist';
  static const String mono = 'GeistMono';

  static const List<FontFeature> _tabular = [FontFeature.tabularFigures()];

  /// 28 / 34, semibold. Screen heroes ("340 MB will be freed").
  static const TextStyle display = TextStyle(
    fontFamily: sans,
    fontSize: 28,
    height: 34 / 28,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.6,
  );

  /// 20 / 26, semibold. App bar titles, sheet titles, card headings.
  static const TextStyle title = TextStyle(
    fontFamily: sans,
    fontSize: 20,
    height: 26 / 20,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.3,
  );

  /// 16 / 24, regular. Row titles, body copy, banner text.
  static const TextStyle body = TextStyle(
    fontFamily: sans,
    fontSize: 16,
    height: 24 / 16,
    fontWeight: FontWeight.w400,
    letterSpacing: -0.1,
  );

  /// 14 / 20, medium. Buttons, chips, section headers, segmented labels.
  static const TextStyle label = TextStyle(
    fontFamily: sans,
    fontSize: 14,
    height: 20 / 14,
    fontWeight: FontWeight.w500,
    letterSpacing: 0,
  );

  /// 12 / 16, regular. Subtitles under a row, helper text, badge text.
  static const TextStyle caption = TextStyle(
    fontFamily: sans,
    fontSize: 12,
    height: 16 / 12,
    fontWeight: FontWeight.w400,
    letterSpacing: 0.1,
  );

  /// The same step set in Geist Mono with tabular figures, for numbers
  /// ("1.2 GB", "142 of 380"). Pass any step: `WType.figures(WType.body)`.
  static TextStyle figures(TextStyle step) => step.copyWith(
    fontFamily: mono,
    fontFeatures: _tabular,
    letterSpacing: 0,
    fontWeight: step.fontWeight == FontWeight.w600
        ? FontWeight.w500
        : step.fontWeight,
  );
}

// ---------------------------------------------------------------------------
// Space, radius, size
// ---------------------------------------------------------------------------

/// 4dp spacing grid.
abstract final class WSpace {
  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
  static const double xxl = 48;

  /// Horizontal page gutter on phones.
  static const double gutter = 16;
}

/// One radius scale: 8 / 12 / 20 / pill.
abstract final class WRadius {
  /// Thumbnails, icon tiles, badges.
  static const double sm = 8;

  /// Buttons, cards, banners, list groups.
  static const double md = 12;

  /// Bottom sheets (top corners), empty-state art frames.
  static const double lg = 20;

  /// Chips, segmented control, progress track.
  static const double pill = 999;

  static const BorderRadius smAll = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius mdAll = BorderRadius.all(Radius.circular(md));
  static const BorderRadius lgAll = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius pillAll = BorderRadius.all(Radius.circular(pill));
  static const BorderRadius sheetTop = BorderRadius.vertical(
    top: Radius.circular(lg),
  );
}

/// Fixed component sizes.
abstract final class WSize {
  /// Minimum touch target for anything tappable.
  static const double target = 48;

  /// Visual height of a chip or segmented control inside its 48dp target.
  static const double control = 36;

  /// Standard icon and the smaller in-control icon.
  static const double icon = 24;
  static const double iconSmall = 18;

  /// Leading tile in a list row.
  static const double leading = 40;

  /// Progress bar track thickness.
  static const double track = 6;

  /// Hairline stroke.
  static const double stroke = 1;
}

// ---------------------------------------------------------------------------
// Elevation
// ---------------------------------------------------------------------------

/// Depth is hairlines and tone; the kit uses no shadows. Sheets are
/// separated from the page by the scrim, snackbars by their ink fill.
abstract final class WElevation {
  /// Every kit surface: no shadow, a hairline border instead.
  static const List<BoxShadow> flat = [];
}

// ---------------------------------------------------------------------------
// Motion
// ---------------------------------------------------------------------------

/// Curves. Reuses the incumbent curves in `whittle_motion.dart`.
abstract final class WCurves {
  /// Strong ease-out `Cubic(0.23, 1, 0.32, 1)`: state changes, entrances.
  static const Curve standard = WhittleCurves.easeOut;

  /// Ease-in-out for elements moving on screen (segmented thumb).
  static const Curve move = WhittleCurves.easeInOut;

  /// Drawer curve `Cubic(0.32, 0.72, 0, 1)`: bottom sheets.
  static const Curve drawer = Cubic(0.32, 0.72, 0, 1);
}

/// Durations. Every UI animation stays under 300ms.
abstract final class WDurations {
  /// Press feedback: scale to [WMotion.pressScale].
  static const Duration press = Duration(milliseconds: 120);

  /// State change: selection, mark, badge, progress value.
  static const Duration state = Duration(milliseconds: 150);

  /// Shared-axis page transition.
  static const Duration page = Duration(milliseconds: 250);

  /// Bottom sheet enter; exit is faster.
  static const Duration sheetIn = Duration(milliseconds: 280);
  static const Duration sheetOut = Duration(milliseconds: 200);

  /// Everything collapses to this fade under reduced motion.
  static const Duration reducedFade = WhittleDurations.reducedFade;
}

/// Motion helpers that honour the system "Remove animations" setting.
abstract final class WMotion {
  static const double pressScale = 0.97;

  /// Horizontal travel of the shared-axis page transition.
  static const double pageTravel = 30;

  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// [normal] unless motion is reduced, then the 140ms fade.
  static Duration duration(BuildContext context, Duration normal) =>
      reduced(context) ? WDurations.reducedFade : normal;
}
