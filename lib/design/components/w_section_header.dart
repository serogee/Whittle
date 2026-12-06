import 'package:flutter/material.dart';

import '../tokens.dart';
import 'w_button.dart';

/// Section header in sentence case ("Suggested cleanups"), never upper-cased.
///
/// Optional [value] is a mono figure ("1.2 GB"); optional [actionLabel] is a
/// text button ("See all").
class WSectionHeader extends StatelessWidget {
  const WSectionHeader({
    super.key,
    required this.title,
    this.value,
    this.actionLabel,
    this.onAction,
    this.padding = const EdgeInsets.fromLTRB(
      WSpace.gutter,
      WSpace.lg,
      WSpace.xxs,
      WSpace.xxs,
    ),
  });

  final String title;
  final String? value;
  final String? actionLabel;
  final VoidCallback? onAction;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Padding(
      padding: padding,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: WSize.target),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(
                  title,
                  style: WType.label.copyWith(color: c.inkMuted),
                ),
              ),
            ),
            if (value != null)
              Padding(
                padding: EdgeInsets.only(
                  right: actionLabel == null ? WSpace.sm : WSpace.xs,
                ),
                child: Text(
                  value!,
                  style: WType.figures(WType.label).copyWith(color: c.inkMuted),
                ),
              ),
            if (actionLabel != null)
              WButton.text(label: actionLabel!, onPressed: onAction),
          ],
        ),
      ),
    );
  }
}
