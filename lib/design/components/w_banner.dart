import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../tokens.dart';
import 'w_button.dart';
import 'w_icon_button.dart';

enum WBannerTone {
  /// Sunken neutral: "Seeing some of your photos".
  info,

  /// Amber tint: something needs attention but nothing is wrong yet.
  warning,
}

/// Inline, in-flow message with an optional action and dismiss.
///
/// Full tint, leading icon, no side stripe. One sentence; the action is a
/// verb ("Manage", "Exit").
class WBanner extends StatelessWidget {
  const WBanner({
    super.key,
    required this.message,
    this.tone = WBannerTone.info,
    this.icon,
    this.actionLabel,
    this.onAction,
    this.onDismiss,
    this.dismissTooltip = 'Dismiss',
    this.announce = false,
  });

  final String message;
  final WBannerTone tone;

  /// Overrides the tone's default icon.
  final IconData? icon;
  final String? actionLabel;
  final VoidCallback? onAction;
  final VoidCallback? onDismiss;
  final String dismissTooltip;

  /// Announce the banner to TalkBack when it appears. Set true only for a
  /// banner shown in response to something the user just did.
  final bool announce;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final warning = tone == WBannerTone.warning;
    final bg = warning ? c.warningTint : c.sunken;
    final fg = warning ? c.warning : c.ink;
    final glyph =
        icon ?? (warning ? Symbols.warning_rounded : Symbols.info_rounded);

    return Semantics(
      container: true,
      liveRegion: announce,
      child: DecoratedBox(
        decoration: BoxDecoration(color: bg, borderRadius: WRadius.mdAll),
        child: Padding(
          padding: EdgeInsets.only(
            left: WSpace.md,
            right: onDismiss != null ? WSpace.xxs : WSpace.xs,
            top: WSpace.xxs,
            bottom: WSpace.xxs,
          ),
          child: Row(
            children: [
              Icon(glyph, size: WSize.icon - 2, color: fg),
              const SizedBox(width: WSpace.sm),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: WSpace.sm),
                  child: Text(
                    message,
                    style: WType.label.copyWith(
                      color: warning ? c.warning : c.ink,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ),
              ),
              if (actionLabel != null)
                _ToneText(
                  color: fg,
                  child: WButton.text(label: actionLabel!, onPressed: onAction),
                ),
              if (onDismiss != null)
                WIconButton(
                  icon: Symbols.close_rounded,
                  tooltip: dismissTooltip,
                  onPressed: onDismiss,
                  color: fg,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Recolours a text [WButton] to the banner's tone by overriding the
/// palette's ink for its subtree.
class _ToneText extends StatelessWidget {
  const _ToneText({required this.color, required this.child});

  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = WColors.of(context);
    return Theme(
      data: theme.copyWith(extensions: [c.copyWith(ink: color)]),
      child: child,
    );
  }
}
