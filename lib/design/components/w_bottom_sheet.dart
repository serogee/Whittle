import 'package:flutter/material.dart';

import '../tokens.dart';

/// Shows a Whittle bottom sheet: drag handle, optional title, a scrolling
/// body and an optional sticky [footer] (usually one expanded [WButton]
/// such as "Review 128 files · 1.2 GB").
///
/// Enters on the drawer curve `Cubic(0.32, 0.72, 0, 1)` in 280ms and leaves
/// in 200ms. Under reduced motion it fades in and out over 140ms with no
/// slide, and drag-to-dismiss is off (tap outside or Back closes it).
Future<T?> showWBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  String? title,
  WidgetBuilder? footer,
  bool isDismissible = true,
  bool useRootNavigator = false,
  bool scrollable = true,
}) {
  final c = WColors.of(context);
  Widget sheet(BuildContext ctx) => WBottomSheet(
    title: title,
    footer: footer?.call(ctx),
    scrollable: scrollable,
    child: builder(ctx),
  );

  if (WMotion.reduced(context)) {
    return Navigator.of(context, rootNavigator: useRootNavigator).push<T>(
      _FadeSheetRoute<T>(
        builder: sheet,
        barrierColor: c.scrim,
        dismissible: isDismissible,
        barrierLabel: MaterialLocalizations.of(context)
            .modalBarrierDismissLabel,
        capturedThemes: InheritedTheme.capture(
          from: context,
          to: Navigator.of(context, rootNavigator: useRootNavigator).context,
        ),
      ),
    );
  }

  return showModalBottomSheet<T>(
    context: context,
    builder: sheet,
    isScrollControlled: true,
    useSafeArea: true,
    isDismissible: isDismissible,
    enableDrag: isDismissible,
    showDragHandle: false,
    useRootNavigator: useRootNavigator,
    backgroundColor: c.surface,
    barrierColor: c.scrim,
    elevation: 0,
    shape: const RoundedRectangleBorder(borderRadius: WRadius.sheetTop),
    clipBehavior: Clip.antiAlias,
    sheetAnimationStyle: const AnimationStyle(
      curve: WCurves.drawer,
      duration: WDurations.sheetIn,
      reverseCurve: WCurves.standard,
      reverseDuration: WDurations.sheetOut,
    ),
  );
}

/// The sheet's layout, usable on its own inside any modal route.
///
/// Height follows content up to 90% of the screen; the body scrolls and the
/// footer stays pinned above the system navigation bar.
///
/// Set [scrollable] false when the child owns its scrolling (a lazy
/// `ListView.builder`); it then gets the remaining height, bounded.
class WBottomSheet extends StatelessWidget {
  const WBottomSheet({
    super.key,
    required this.child,
    this.title,
    this.footer,
    this.scrollable = true,
    this.bodyPadding = const EdgeInsets.fromLTRB(
      WSpace.gutter,
      0,
      WSpace.gutter,
      WSpace.md,
    ),
  });

  final Widget child;
  final String? title;

  /// Sticky call to action, separated from the body by a hairline.
  final Widget? footer;
  final bool scrollable;
  final EdgeInsetsGeometry bodyPadding;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final mq = MediaQuery.of(context);
    final bottomInset = mq.viewInsets.bottom;
    final safeBottom = mq.viewPadding.bottom;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: mq.size.height * 0.9),
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const WDragHandle(),
            if (title != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  WSpace.gutter,
                  WSpace.xxs,
                  WSpace.gutter,
                  WSpace.sm,
                ),
                child: Semantics(
                  header: true,
                  child: Text(
                    title!,
                    style: WType.title.copyWith(color: c.ink),
                  ),
                ),
              ),
            Flexible(
              child: WSheetInset(
                child: scrollable
                    ? SingleChildScrollView(padding: bodyPadding, child: child)
                    : Padding(padding: bodyPadding, child: child),
              ),
            ),
            if (footer != null)
              DecoratedBox(
                decoration: BoxDecoration(
                  color: c.surface,
                  border: Border(top: BorderSide(color: c.hairline)),
                ),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    WSpace.gutter,
                    WSpace.sm,
                    WSpace.gutter,
                    WSpace.sm + (bottomInset > 0 ? 0 : safeBottom),
                  ),
                  child: footer,
                ),
              )
            else
              SizedBox(height: bottomInset > 0 ? 0 : safeBottom),
          ],
        ),
      ),
    );
  }
}

/// Marks content that already sits inside the sheet's side padding, so
/// list rows in it don't add their own and line up with the title.
class WSheetInset extends InheritedWidget {
  const WSheetInset({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WSheetInset>() != null;

  @override
  bool updateShouldNotify(WSheetInset oldWidget) => false;
}

/// 36 × 4 drag handle in a 24dp band at the top of a sheet.
class WDragHandle extends StatelessWidget {
  const WDragHandle({super.key});

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return SizedBox(
      height: WSpace.lg,
      child: Center(
        child: Container(
          width: 36,
          height: 4,
          decoration: BoxDecoration(
            color: c.border,
            borderRadius: WRadius.pillAll,
          ),
        ),
      ),
    );
  }
}

/// Reduced-motion sheet route: a 140ms fade, anchored to the bottom.
class _FadeSheetRoute<T> extends PopupRoute<T> {
  _FadeSheetRoute({
    required this.builder,
    required this.barrierColor,
    required this.dismissible,
    required this.barrierLabel,
    required this.capturedThemes,
  });

  final WidgetBuilder builder;
  final bool dismissible;
  final CapturedThemes capturedThemes;

  @override
  final Color barrierColor;

  @override
  final String barrierLabel;

  @override
  bool get barrierDismissible => dismissible;

  @override
  Duration get transitionDuration => WDurations.reducedFade;

  @override
  Duration get reverseTransitionDuration => WDurations.reducedFade;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final c = WColors.of(context);
    return capturedThemes.wrap(
      Align(
        alignment: Alignment.bottomCenter,
        child: SafeArea(
          bottom: false,
          child: Material(
            color: c.surface,
            shape: const RoundedRectangleBorder(borderRadius: WRadius.sheetTop),
            clipBehavior: Clip.antiAlias,
            child: Builder(builder: builder),
          ),
        ),
      ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return FadeTransition(opacity: animation, child: child);
  }
}
