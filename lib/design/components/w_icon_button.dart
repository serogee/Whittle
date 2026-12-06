import 'package:flutter/material.dart';

import '../tokens.dart';
import 'w_pressable.dart';

/// A 48dp icon button. [tooltip] is required: it is the accessible name.
///
/// [selected] draws a sunken fill behind the icon, for toggles such as a
/// grid/list switch. Pass [color] only for a decision control (a Discard
/// button in the review dock); everything else stays ink.
class WIconButton extends StatelessWidget {
  const WIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.selected = false,
    this.color,
    this.badge,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool selected;
  final Color? color;

  /// Optional count shown top-right (e.g. undo depth). Mono, tabular.
  final int? badge;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final enabled = onPressed != null;
    final fg = enabled ? (color ?? c.ink) : c.inkSubtle;
    final duration = WMotion.duration(context, WDurations.state);

    Widget glyph = Icon(
      icon,
      size: WSize.icon,
      color: fg,
      fill: selected ? 1 : 0,
    );
    if (badge != null && badge! > 0) {
      glyph = Badge(
        label: Text(
          badge! > 99 ? '99+' : '$badge',
          style: WType.figures(WType.caption)
              .copyWith(color: c.onInk, height: 1),
        ),
        backgroundColor: c.ink,
        offset: const Offset(6, -4),
        child: glyph,
      );
    }

    return Tooltip(
      message: tooltip,
      child: Semantics(
        container: true,
        button: true,
        enabled: enabled,
        selected: selected,
        label: tooltip,
        // The glyph is hidden from TalkBack, so the action is given here.
        onTap: enabled ? onPressed : null,
        excludeSemantics: true,
        child: SizedBox.square(
          dimension: WSize.target,
          child: WPressable(
            onTap: onPressed,
            borderRadius: WRadius.pillAll,
            child: Center(
              child: AnimatedContainer(
                duration: duration,
                curve: WCurves.standard,
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: selected ? c.sunken : Colors.transparent,
                  borderRadius: WRadius.pillAll,
                ),
                alignment: Alignment.center,
                child: glyph,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
