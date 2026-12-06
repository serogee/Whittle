import 'package:flutter/material.dart';

import '../tokens.dart';
import 'w_button.dart';

/// Empty state: an art slot (the Rive bird or a large icon), one line, one
/// button. "All caught up" + "View Trash"; "No folders yet" + "Add folder".
class WEmptyState extends StatelessWidget {
  const WEmptyState({
    super.key,
    required this.message,
    this.art,
    this.actionLabel,
    this.onAction,
    this.artSize = 160,
  });

  /// One short sentence.
  final String message;

  /// Bird animation, illustration or a [WEmptyState.icon] glyph.
  final Widget? art;
  final String? actionLabel;
  final VoidCallback? onAction;
  final double artSize;

  /// Convenience art: a large ink icon on a sunken disc.
  static Widget icon(IconData icon) => _IconArt(icon);

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: WSpace.xl,
          vertical: WSpace.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (art != null) ...[
              SizedBox.square(
                dimension: artSize,
                child: Center(child: art),
              ),
              const SizedBox(height: WSpace.md),
            ],
            Text(
              message,
              textAlign: TextAlign.center,
              style: WType.body.copyWith(color: c.ink),
            ),
            if (actionLabel != null) ...[
              const SizedBox(height: WSpace.lg),
              WButton.secondary(label: actionLabel!, onPressed: onAction),
            ],
          ],
        ),
      ),
    );
  }
}

class _IconArt extends StatelessWidget {
  const _IconArt(this.icon);

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Container(
      width: 96,
      height: 96,
      decoration: BoxDecoration(color: c.sunken, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: ExcludeSemantics(
        child: Icon(icon, size: 40, color: c.inkMuted, weight: 300),
      ),
    );
  }
}
