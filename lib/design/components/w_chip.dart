import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../tokens.dart';
import 'w_pressable.dart';

/// The one chip: filters, categories, Quick Move destinations.
///
/// States: off (outlined), [selected] (ink fill with a check), [partial]
/// (sunken fill with a dash: some of this category's formats are on).
/// [onRemove] adds a trailing remove control with its own 48dp target.
/// [count] shows a mono figure after the label ("Photos 214").
///
/// Visual height is 36dp; the tap target is 48dp.
class WChip extends StatelessWidget {
  const WChip({
    super.key,
    required this.label,
    this.selected = false,
    this.partial = false,
    this.onTap,
    this.onRemove,
    this.icon,
    this.count,
    this.removeTooltip,
  });

  final String label;
  final bool selected;

  /// Ignored when [selected] is true.
  final bool partial;
  final VoidCallback? onTap;
  final VoidCallback? onRemove;

  /// Leading icon, shown when neither selected nor partial.
  final IconData? icon;
  final String? count;

  /// Accessible name of the remove control. Defaults to "Remove <label>".
  final String? removeTooltip;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final isPartial = partial && !selected;
    final enabled = onTap != null;
    final duration = WMotion.duration(context, WDurations.state);

    final Color bg = selected
        ? c.ink
        : isPartial
        ? c.sunken
        : c.surface;
    final Color fg = selected
        ? c.onInk
        : (enabled || onRemove != null ? c.ink : c.inkSubtle);
    final Color borderColor = selected
        ? c.ink
        : isPartial
        ? c.inkMuted
        : c.border;

    final IconData? lead = selected
        ? Symbols.check_rounded
        : isPartial
        ? Symbols.remove_rounded
        : icon;

    Widget toggleSemantics(Widget child) => Semantics(
      button: enabled,
      // Checkbox semantics: TalkBack says "checked", "not checked" or
      // "partially checked" itself, so the label carries no state words.
      checked: enabled ? selected : null,
      mixed: isPartial ? true : null,
      label: [label, ?count].join(', '),
      // Children are hidden from TalkBack, so the action is given here.
      onTap: onTap,
      excludeSemantics: true,
      child: child,
    );

    final decoration = BoxDecoration(
      color: bg,
      borderRadius: WRadius.pillAll,
      border: Border.all(color: borderColor),
    );

    final labelRow = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (lead != null) ...[
          Icon(lead, size: WSize.iconSmall, color: fg, weight: 500),
          const SizedBox(width: WSpace.xxs + 2),
        ],
        Text(label, style: WType.label.copyWith(color: fg)),
        if (count != null) ...[
          const SizedBox(width: WSpace.xs - 2),
          Text(
            count!,
            style: WType.figures(WType.label).copyWith(
              color: selected ? c.onInk.withValues(alpha: 0.8) : c.inkMuted,
            ),
          ),
        ],
      ],
    );

    final mainPadding = EdgeInsets.only(
      left: lead != null ? WSpace.xs : WSpace.sm,
      right: onRemove != null ? 0 : WSpace.sm,
    );

    final Widget body;
    if (onRemove == null) {
      // One target: the whole pill scales on press.
      body = Center(
        widthFactor: 1,
        child: WPressable(
          onTap: onTap,
          borderRadius: WRadius.pillAll,
          inkColor: fg,
          child: AnimatedContainer(
            key: ValueKey(c.brightness),
            duration: duration,
            curve: WCurves.standard,
            height: WSize.control,
            padding: mainPadding,
            decoration: decoration,
            child: labelRow,
          ),
        ),
      );
    } else {
      // Two adjacent targets inside one pill: the label (toggle) and a full
      // 48 x 48 remove at the end. The pill contains the whole remove target
      // so the chip's layout box ends at the pill and spaces evenly in a Wrap.
      const removeTarget = WSize.target;
      const iconInset = 14.0;
      body = Stack(
        children: [
          Positioned(
            left: 0,
            right: 0,
            top: (WSize.target - WSize.control) / 2,
            bottom: (WSize.target - WSize.control) / 2,
            child: AnimatedContainer(
              key: ValueKey(c.brightness),
              duration: duration,
              curve: WCurves.standard,
              decoration: decoration,
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              toggleSemantics(
                Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    onTap: onTap,
                    customBorder: const StadiumBorder(),
                    splashColor: fg.withValues(alpha: 0.14),
                    highlightColor: fg.withValues(alpha: 0.08),
                    child: SizedBox(
                      height: WSize.target,
                      child: Padding(
                        padding: mainPadding,
                        child: Center(widthFactor: 1, child: labelRow),
                      ),
                    ),
                  ),
                ),
              ),
              Semantics(
                button: true,
                label: removeTooltip ?? 'Remove $label',
                onTap: onRemove,
                excludeSemantics: true,
                child: Tooltip(
                  message: removeTooltip ?? 'Remove $label',
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkResponse(
                      onTap: onRemove,
                      radius: 20,
                      splashColor: fg.withValues(alpha: 0.14),
                      highlightColor: fg.withValues(alpha: 0.08),
                      child: SizedBox(
                        width: removeTarget,
                        height: WSize.target,
                        child: Padding(
                          padding: const EdgeInsets.only(left: iconInset),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Icon(
                              Symbols.close_rounded,
                              size: WSize.iconSmall,
                              color: fg,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      );
    }

    return SizedBox(
      height: WSize.target,
      child: onRemove == null ? toggleSemantics(body) : body,
    );
  }
}
