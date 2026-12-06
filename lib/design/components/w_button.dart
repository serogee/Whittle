import 'package:flutter/material.dart';

import '../tokens.dart';
import 'w_pressable.dart';

enum WButtonVariant {
  /// Ink fill. The one main action on a screen.
  primary,

  /// Outlined on the page. The alternative next to a primary.
  secondary,

  /// Bare label. Low-stakes actions ("Keep reviewing", "See all").
  text,

  /// Clay fill. Only for the action that discards files.
  destructive,
}

/// Whittle's button. One primary/secondary pair, a text button and a
/// destructive variant; every one is at least 48dp tall.
///
/// Labels are verb + object in sentence case: "Free 340 MB", "Add folder".
/// While [loading] the button keeps its label, shows a spinner in place of
/// the icon, and ignores taps.
class WButton extends StatelessWidget {
  const WButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.variant = WButtonVariant.primary,
    this.icon,
    this.loading = false,
    this.expand = false,
  });

  const WButton.primary({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.loading = false,
    this.expand = false,
  }) : variant = WButtonVariant.primary;

  const WButton.secondary({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.loading = false,
    this.expand = false,
  }) : variant = WButtonVariant.secondary;

  const WButton.text({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.loading = false,
    this.expand = false,
  }) : variant = WButtonVariant.text;

  const WButton.destructive({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.loading = false,
    this.expand = false,
  }) : variant = WButtonVariant.destructive;

  final String label;

  /// Null disables the button.
  final VoidCallback? onPressed;
  final WButtonVariant variant;

  /// Leading Material Symbols Rounded icon.
  final IconData? icon;
  final bool loading;

  /// Fill the available width (sheet footers, empty states).
  final bool expand;

  bool get _enabled => onPressed != null && !loading;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final disabled = onPressed == null;

    final (Color bg, Color fg, BorderSide? side) = switch (variant) {
      WButtonVariant.primary => (
        disabled ? c.sunken : c.ink,
        disabled ? c.inkSubtle : c.onInk,
        null,
      ),
      WButtonVariant.destructive => (
        disabled ? c.sunken : c.discard,
        disabled ? c.inkSubtle : c.onDiscard,
        null,
      ),
      WButtonVariant.secondary => (
        Colors.transparent,
        disabled ? c.inkSubtle : c.ink,
        BorderSide(color: disabled ? c.hairline : c.border),
      ),
      WButtonVariant.text => (
        Colors.transparent,
        disabled ? c.inkSubtle : c.ink,
        null,
      ),
    };

    final isText = variant == WButtonVariant.text;
    final duration = WMotion.duration(context, WDurations.state);

    Widget? lead;
    if (loading) {
      lead = SizedBox.square(
        key: const ValueKey('loading'),
        dimension: WSize.iconSmall,
        child: CircularProgressIndicator(strokeWidth: 2, color: fg),
      );
    } else if (icon != null) {
      lead = Icon(
        icon,
        key: ValueKey(icon),
        size: WSize.iconSmall + 2,
        color: fg,
      );
    }

    final content = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        AnimatedSwitcher(
          duration: duration,
          switchInCurve: WCurves.standard,
          switchOutCurve: WCurves.standard,
          transitionBuilder: (child, a) =>
              FadeTransition(opacity: a, child: child),
          child: lead == null
              ? const SizedBox.shrink(key: ValueKey('none'))
              : Padding(
                  key: lead.key,
                  padding: const EdgeInsets.only(right: WSpace.xs),
                  child: lead,
                ),
        ),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: WType.label.copyWith(color: fg),
          ),
        ),
      ],
    );

    return Semantics(
      // Its own node: inside a card the label and action stay separate.
      container: true,
      button: true,
      enabled: _enabled,
      label: loading ? '$label, working' : null,
      excludeSemantics: loading,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: WSize.target,
          minWidth: isText ? WSize.target : 64,
        ),
        child: WPressable(
          onTap: _enabled ? onPressed : null,
          borderRadius: WRadius.mdAll,
          inkColor: fg,
          child: Ink(
            decoration: BoxDecoration(
              color: bg,
              borderRadius: WRadius.mdAll,
              border: side == null ? null : Border.fromBorderSide(side),
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: isText ? WSpace.sm : WSpace.lg,
                vertical: WSpace.sm,
              ),
              child: Center(
                widthFactor: expand ? null : 1,
                heightFactor: 1,
                child: content,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
