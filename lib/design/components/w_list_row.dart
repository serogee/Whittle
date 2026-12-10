import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../tokens.dart';
import 'w_bottom_sheet.dart';
import 'w_pressable.dart';

/// A list row: leading icon or thumbnail, title, optional subtitle, and a
/// trailing value (mono, tabular) and/or chevron.
///
/// ```dart
/// WListRow(
///   leading: const WRowIcon(Symbols.screenshot_rounded),
///   title: 'Screenshots',
///   subtitle: '214 files',
///   value: '1.3 GB',
///   chevron: true,
///   onTap: openScreenshots,
/// )
/// ```
final RegExp _hasDigit = RegExp(r'\d');

class WListRow extends StatelessWidget {
  const WListRow({
    super.key,
    required this.title,
    this.subtitle,
    this.note,
    this.leading,
    this.value,
    this.chevron = false,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.enabled = true,
  });

  final String title;
  final String? subtitle;

  /// A line under the subtitle that stands out a little, for what is going on
  /// with this row right now.
  final String? note;

  /// Usually a [WRowIcon] or [WRowThumbnail].
  final Widget? leading;

  /// Right-aligned figure ("1.3 GB", "142"). Set in Geist Mono.
  final String? value;

  /// Shows a trailing chevron: this row navigates.
  final bool chevron;

  /// Replaces [value] and [chevron] with a custom widget (a switch, a badge).
  final Widget? trailing;

  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final titleColor = enabled ? c.ink : c.inkSubtle;

    // With large text there's no room beside the title: the value
    // moves underneath it instead of squeezing it.
    final bigText = MediaQuery.textScalerOf(context).scale(1) >= 1.5;
    final stackValue = value != null && trailing == null && bigText;
    final valueText = value == null
        ? null
        : Text(
            value!,
            // Figures line up in mono; words ("Move to Trash") stay in Geist.
            style:
                (_hasDigit.hasMatch(value!)
                        ? WType.figures(WType.label)
                        : WType.label)
                    .copyWith(color: c.inkMuted, fontWeight: FontWeight.w400),
          );

    final trailingParts = <Widget>[
      if (trailing != null)
        trailing!
      else ...[
        if (valueText != null && !stackValue) valueText,
        if (chevron)
          Padding(
            padding: const EdgeInsets.only(left: WSpace.xxs),
            child: Icon(
              Symbols.chevron_right_rounded,
              size: WSize.icon,
              color: c.inkSubtle,
            ),
          ),
      ],
    ];

    final row = ConstrainedBox(
      constraints: BoxConstraints(minHeight: subtitle == null ? 56 : 72),
      child: Padding(
        padding: EdgeInsets.symmetric(
          // Inside a sheet the body already has the side padding.
          horizontal: WSheetInset.of(context) ? 0 : WSpace.gutter,
          vertical: WSpace.xs,
        ),
        child: Row(
          children: [
            if (leading != null) ...[
              leading!,
              const SizedBox(width: WSpace.sm),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: bigText ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: WType.body.copyWith(color: titleColor),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      maxLines: stackValue ? 3 : 2,
                      overflow: TextOverflow.ellipsis,
                      style: WType.caption.copyWith(color: c.inkMuted),
                    ),
                  if (note != null)
                    Text(
                      note!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: WType.figures(WType.caption)
                          .copyWith(color: c.ink, fontWeight: FontWeight.w500),
                    ),
                  if (stackValue) valueText!,
                ],
              ),
            ),
            if (trailingParts.isNotEmpty) ...[
              const SizedBox(width: WSpace.sm),
              ...trailingParts,
            ],
          ],
        ),
      ),
    );

    // One node per row, read as a sentence. A row holding its own control
    // (a switch, a ⋯ button) stays apart so that control can be reached.
    Widget wrap(Widget child) => trailing == null
        ? MergeSemantics(child: child)
        : Semantics(container: true, child: child);

    if (onTap == null && onLongPress == null) return wrap(row);
    return wrap(
      Semantics(
        button: true,
        enabled: enabled,
        child: WPressable(
          onTap: enabled ? onTap : null,
          onLongPress: enabled ? onLongPress : null,
          borderRadius: BorderRadius.zero,
          scale: false,
          child: row,
        ),
      ),
    );
  }
}

/// 40dp sunken tile holding an icon. Ink by default; pass [color] only for
/// a decision.
class WRowIcon extends StatelessWidget {
  const WRowIcon(this.icon, {super.key, this.color, this.background});

  final IconData icon;
  final Color? color;
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Container(
      width: WSize.leading,
      height: WSize.leading,
      decoration: BoxDecoration(
        color: background ?? c.sunken,
        borderRadius: WRadius.smAll,
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: WSize.icon - 2, color: color ?? c.ink),
    );
  }
}

/// 40dp rounded thumbnail frame. Put an [Image] (or `FileThumbnail`) inside;
/// it is clipped and sits on a sunken fill while it loads.
class WRowThumbnail extends StatelessWidget {
  const WRowThumbnail({
    super.key,
    required this.child,
    this.size = WSize.leading,
  });

  final Widget child;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return ClipRRect(
      borderRadius: WRadius.smAll,
      child: SizedBox.square(
        dimension: size,
        child: ColoredBox(color: c.sunken, child: child),
      ),
    );
  }
}
