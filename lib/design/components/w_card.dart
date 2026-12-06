import 'package:flutter/material.dart';

import '../tokens.dart';
import 'w_pressable.dart';

/// The one card: a white work surface with a hairline outline, 12dp radius,
/// no shadow. Never nest a card inside a card.
///
/// With [onTap] the whole card is one target with a ripple; it does not
/// scale (a full-width block scaling feels heavy).
class WCard extends StatelessWidget {
  const WCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(WSpace.md),
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap;

  /// Use [EdgeInsets.zero] when the card holds [WListRow]s, which pad
  /// themselves.
  final EdgeInsetsGeometry padding;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    Widget body = Padding(padding: padding, child: child);
    if (onTap != null) {
      body = WPressable(
        onTap: onTap,
        scale: false,
        borderRadius: WRadius.mdAll,
        child: body,
      );
    }
    return Semantics(
      container: true,
      label: semanticLabel,
      button: onTap != null,
      child: Material(
        color: c.surface,
        shape: RoundedRectangleBorder(
          borderRadius: WRadius.mdAll,
          side: BorderSide(color: c.hairline),
        ),
        clipBehavior: Clip.antiAlias,
        child: body,
      ),
    );
  }
}
