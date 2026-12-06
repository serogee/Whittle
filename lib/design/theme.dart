// Material 3 themes for Whittle, built only from `tokens.dart`.
//
// Dynamic colour is deliberately off: every role is set explicitly so no
// seed-generated tonal palette (and no violet) can leak into a screen.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'tokens.dart';

abstract final class WTheme {
  static ThemeData light() => _build(WColors.light);
  static ThemeData dark() => _build(WColors.dark);

  static ThemeData _build(WColors c) {
    final scheme = ColorScheme(
      brightness: c.brightness,
      primary: c.ink,
      onPrimary: c.onInk,
      primaryContainer: c.sunken,
      onPrimaryContainer: c.ink,
      primaryFixed: c.sunken,
      primaryFixedDim: c.sunken,
      onPrimaryFixed: c.ink,
      onPrimaryFixedVariant: c.inkMuted,
      secondary: c.inkMuted,
      onSecondary: c.onInk,
      secondaryContainer: c.sunken,
      onSecondaryContainer: c.ink,
      secondaryFixed: c.sunken,
      secondaryFixedDim: c.sunken,
      onSecondaryFixed: c.ink,
      onSecondaryFixedVariant: c.inkMuted,
      // Decision hues never enter chrome: tertiary stays in the ink family
      // and errors use the warning amber, so red/green/blue only ever mean
      // Discard/Keep/Move.
      tertiary: c.ink,
      onTertiary: c.onInk,
      tertiaryContainer: c.sunken,
      onTertiaryContainer: c.ink,
      tertiaryFixed: c.sunken,
      tertiaryFixedDim: c.sunken,
      onTertiaryFixed: c.ink,
      onTertiaryFixedVariant: c.inkMuted,
      error: c.warning,
      onError: c.onInk,
      errorContainer: c.warningTint,
      onErrorContainer: c.warning,
      surface: c.paper,
      onSurface: c.ink,
      onSurfaceVariant: c.inkMuted,
      surfaceDim: c.sunken,
      surfaceBright: c.surface,
      surfaceContainerLowest: c.surface,
      surfaceContainerLow: c.surface,
      surfaceContainer: c.surface,
      surfaceContainerHigh: c.surface,
      surfaceContainerHighest: c.sunken,
      outline: c.border,
      outlineVariant: c.hairline,
      shadow: Colors.black,
      scrim: c.scrim,
      inverseSurface: c.ink,
      onInverseSurface: c.onInk,
      inversePrimary: c.onInk,
      surfaceTint: Colors.transparent,
    );

    final textTheme = _textTheme(c);
    final buttonShape = const RoundedRectangleBorder(
      borderRadius: WRadius.mdAll,
    );
    const buttonSize = Size(64, WSize.target);
    const buttonPadding = EdgeInsets.symmetric(horizontal: WSpace.lg);

    return ThemeData(
      useMaterial3: true,
      brightness: c.brightness,
      colorScheme: scheme,
      fontFamily: WType.sans,
      textTheme: textTheme,
      primaryTextTheme: textTheme,
      scaffoldBackgroundColor: c.paper,
      canvasColor: c.paper,
      cardColor: c.surface,
      dividerColor: c.hairline,
      disabledColor: c.inkSubtle,
      hintColor: c.inkSubtle,
      splashFactory: InkRipple.splashFactory,
      splashColor: c.ink.withValues(alpha: 0.06),
      highlightColor: c.ink.withValues(alpha: 0.04),
      hoverColor: c.ink.withValues(alpha: 0.04),
      focusColor: c.ink.withValues(alpha: 0.10),
      materialTapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
      extensions: <ThemeExtension<dynamic>>[c],
      iconTheme: IconThemeData(color: c.ink, size: WSize.icon),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: WSharedAxisPageTransitionsBuilder(),
          TargetPlatform.iOS: WSharedAxisPageTransitionsBuilder(),
          TargetPlatform.linux: WSharedAxisPageTransitionsBuilder(),
          TargetPlatform.macOS: WSharedAxisPageTransitionsBuilder(),
          TargetPlatform.windows: WSharedAxisPageTransitionsBuilder(),
          TargetPlatform.fuchsia: WSharedAxisPageTransitionsBuilder(),
        },
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: c.paper,
        foregroundColor: c.ink,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleSpacing: WSpace.gutter,
        titleTextStyle: WType.title.copyWith(color: c.ink),
        iconTheme: IconThemeData(color: c.ink, size: WSize.icon),
        actionsIconTheme: IconThemeData(color: c.ink, size: WSize.icon),
        systemOverlayStyle: c.isDark
            ? SystemUiOverlayStyle.light.copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: Colors.transparent,
              )
            : SystemUiOverlayStyle.dark.copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: Colors.transparent,
              ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: c.ink,
          foregroundColor: c.onInk,
          disabledBackgroundColor: c.sunken,
          disabledForegroundColor: c.inkSubtle,
          minimumSize: buttonSize,
          padding: buttonPadding,
          shape: buttonShape,
          textStyle: WType.label,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: c.ink,
          minimumSize: buttonSize,
          padding: buttonPadding,
          shape: buttonShape,
          side: BorderSide(color: c.border),
          textStyle: WType.label,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: c.ink,
          minimumSize: const Size(48, WSize.target),
          padding: const EdgeInsets.symmetric(horizontal: WSpace.sm),
          shape: buttonShape,
          textStyle: WType.label,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: c.ink,
          minimumSize: const Size.square(WSize.target),
          iconSize: WSize.icon,
        ),
      ),
      cardTheme: CardThemeData(
        color: c.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: WRadius.mdAll,
          side: BorderSide(color: c.hairline),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: c.hairline,
        thickness: WSize.stroke,
        space: WSize.stroke,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: c.ink,
        textColor: c.ink,
        titleTextStyle: WType.body.copyWith(color: c.ink),
        subtitleTextStyle: WType.caption.copyWith(color: c.inkMuted),
        minVerticalPadding: WSpace.sm,
        contentPadding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: c.surface,
        selectedColor: c.ink,
        disabledColor: c.sunken,
        labelStyle: WType.label.copyWith(color: c.ink),
        secondaryLabelStyle: WType.label.copyWith(color: c.onInk),
        side: BorderSide(color: c.border),
        shape: const StadiumBorder(),
        checkmarkColor: c.onInk,
        showCheckmark: true,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.surface,
        modalBackgroundColor: c.surface,
        surfaceTintColor: Colors.transparent,
        modalBarrierColor: c.scrim,
        elevation: 0,
        modalElevation: 0,
        showDragHandle: false,
        dragHandleColor: c.border,
        dragHandleSize: const Size(36, 4),
        shape: const RoundedRectangleBorder(borderRadius: WRadius.sheetTop),
        clipBehavior: Clip.antiAlias,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: c.ink,
        contentTextStyle: WType.body.copyWith(color: c.onInk),
        actionTextColor: c.onInk,
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        shape: const RoundedRectangleBorder(borderRadius: WRadius.mdAll),
        insetPadding: const EdgeInsets.fromLTRB(
          WSpace.gutter,
          0,
          WSpace.gutter,
          WSpace.md,
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: c.ink,
        linearTrackColor: c.sunken,
        circularTrackColor: Colors.transparent,
        linearMinHeight: WSize.track,
        borderRadius: WRadius.pillAll,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: const RoundedRectangleBorder(borderRadius: WRadius.lgAll),
        titleTextStyle: WType.title.copyWith(color: c.ink),
        contentTextStyle: WType.body.copyWith(color: c.inkMuted),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.onInk : c.inkMuted,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.ink : c.sunken,
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.ink : c.border,
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.ink : Colors.transparent,
        ),
        checkColor: WidgetStatePropertyAll(c.onInk),
        side: BorderSide(color: c.border, width: 1.5),
        shape: const RoundedRectangleBorder(borderRadius: WRadius.smAll),
      ),
      radioTheme: RadioThemeData(fillColor: WidgetStatePropertyAll(c.ink)),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.surface,
        hintStyle: WType.body.copyWith(color: c.inkSubtle),
        labelStyle: WType.body.copyWith(color: c.inkMuted),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: WSpace.md,
          vertical: WSpace.sm,
        ),
        border: OutlineInputBorder(
          borderRadius: WRadius.mdAll,
          borderSide: BorderSide(color: c.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: WRadius.mdAll,
          borderSide: BorderSide(color: c.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: WRadius.mdAll,
          borderSide: BorderSide(color: c.ink, width: 1.5),
        ),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: c.ink,
        selectionColor: c.ink.withValues(alpha: 0.18),
        selectionHandleColor: c.ink,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(color: c.ink, borderRadius: WRadius.smAll),
        textStyle: WType.caption.copyWith(color: c.onInk),
      ),
    );
  }

  /// Maps the five steps onto Material's fifteen roles so stock widgets
  /// stay on the scale too.
  static TextTheme _textTheme(WColors c) {
    TextStyle s(TextStyle step, Color color) => step.copyWith(color: color);
    return TextTheme(
      displayLarge: s(WType.display, c.ink),
      displayMedium: s(WType.display, c.ink),
      displaySmall: s(WType.display, c.ink),
      headlineLarge: s(WType.display, c.ink),
      headlineMedium: s(WType.title, c.ink),
      headlineSmall: s(WType.title, c.ink),
      titleLarge: s(WType.title, c.ink),
      titleMedium: s(WType.body, c.ink).copyWith(fontWeight: FontWeight.w500),
      titleSmall: s(WType.label, c.ink),
      bodyLarge: s(WType.body, c.ink),
      bodyMedium: s(WType.body, c.ink),
      bodySmall: s(WType.caption, c.inkMuted),
      labelLarge: s(WType.label, c.ink),
      labelMedium: s(WType.label, c.ink),
      labelSmall: s(WType.caption, c.inkMuted),
    );
  }
}

/// Material shared-axis (horizontal) page transition at 250ms.
///
/// Incoming page fades in while travelling 30dp from the trailing edge; the
/// outgoing page fades out travelling 30dp toward the leading edge. Under
/// reduced motion it collapses to a 140ms crossfade with no travel.
class WSharedAxisPageTransitionsBuilder extends PageTransitionsBuilder {
  const WSharedAxisPageTransitionsBuilder();

  @override
  Duration get transitionDuration => WDurations.page;

  @override
  Duration get reverseTransitionDuration => WDurations.page;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // Let the system predictive-back preview drive a back swipe.
    if (route.popGestureInProgress) {
      return const PredictiveBackPageTransitionsBuilder().buildTransitions(
        route,
        context,
        animation,
        secondaryAnimation,
        child,
      );
    }
    if (WMotion.reduced(context)) {
      // The incoming page fades in on top over 140ms of the 250ms route,
      // then holds; the page underneath does not move.
      return FadeTransition(
        opacity: animation.drive(
          CurveTween(curve: const Interval(0, 140 / 250)),
        ),
        child: child,
      );
    }
    return _SharedAxis(
      animation: animation,
      secondaryAnimation: secondaryAnimation,
      child: child,
    );
  }
}

class _SharedAxis extends StatefulWidget {
  const _SharedAxis({
    required this.animation,
    required this.secondaryAnimation,
    required this.child,
  });

  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final Widget child;

  @override
  State<_SharedAxis> createState() => _SharedAxisState();
}

class _SharedAxisState extends State<_SharedAxis> {
  late CurvedAnimation _inCurve;
  late CurvedAnimation _outCurve;
  late CurvedAnimation _fadeIn;
  late CurvedAnimation _fadeOut;

  @override
  void initState() {
    super.initState();
    _create();
  }

  @override
  void didUpdateWidget(_SharedAxis old) {
    super.didUpdateWidget(old);
    if (old.animation != widget.animation ||
        old.secondaryAnimation != widget.secondaryAnimation) {
      _dispose();
      _create();
    }
  }

  void _create() {
    _inCurve = CurvedAnimation(
      parent: widget.animation,
      curve: WCurves.standard,
      reverseCurve: WCurves.standard.flipped,
    );
    _outCurve = CurvedAnimation(
      parent: widget.secondaryAnimation,
      curve: WCurves.standard,
      reverseCurve: WCurves.standard.flipped,
    );
    // Fade-through: the incoming page fades in over the last 70%, the
    // outgoing page fades out over the first 30%, so they never double up.
    _fadeIn = CurvedAnimation(
      parent: widget.animation,
      curve: const Interval(0.3, 1, curve: Curves.easeOut),
    );
    _fadeOut = CurvedAnimation(
      parent: widget.secondaryAnimation,
      curve: const Interval(0, 0.3, curve: Curves.easeOut),
    );
  }

  void _dispose() {
    _inCurve.dispose();
    _outCurve.dispose();
    _fadeIn.dispose();
    _fadeOut.dispose();
  }

  @override
  void dispose() {
    _dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dir = Directionality.of(context) == TextDirection.rtl ? -1.0 : 1.0;
    final paper = WColors.of(context).paper;
    // Order matters: the incoming (top) route fades in together with its
    // paper, so the outgoing route stays visible underneath; the outgoing
    // route keeps its paper and fades only its content.
    return FadeTransition(
      opacity: _fadeIn,
      child: AnimatedBuilder(
        animation: _inCurve,
        builder: (context, child) => Transform.translate(
          offset: Offset((1 - _inCurve.value) * WMotion.pageTravel * dir, 0),
          child: child,
        ),
        child: ColoredBox(
          color: paper,
          child: FadeTransition(
            opacity: ReverseAnimation(_fadeOut),
            child: AnimatedBuilder(
              animation: _outCurve,
              builder: (context, child) => Transform.translate(
                offset: Offset(-_outCurve.value * WMotion.pageTravel * dir, 0),
                child: child,
              ),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}
