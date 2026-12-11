import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../tokens.dart';

/// Icon for each decision. Always paired with a word or a semantic label:
/// a decision is never told by colour alone.
IconData wDecisionIcon(WDecision d) => switch (d) {
  WDecision.discard => Symbols.delete_rounded,
  WDecision.keep => Symbols.check_rounded,
  WDecision.move => Symbols.drive_file_move_rounded,
};

/// The word for each decision.
String wDecisionLabel(WDecision d) => switch (d) {
  WDecision.discard => 'Discard',
  WDecision.keep => 'Keep',
  WDecision.move => 'Move',
};

/// The same once it is done.
String wAppliedLabel(WDecision d) => switch (d) {
  WDecision.discard => 'Discarded',
  WDecision.keep => 'Kept',
  WDecision.move => 'Moved',
};

/// The signature mark: a decision as a tinted tag with its icon and word.
///
/// Move carries its destination: "Move to Screenshots". [compact] drops the
/// word (for grid tiles) but keeps it as the semantic label.
///
/// When [decision] changes the badge settles in from 0.9 scale with its
/// tint over 150ms; under reduced motion it crossfades in 140ms.
class WDecisionBadge extends StatelessWidget {
  const WDecisionBadge({
    super.key,
    required this.decision,
    this.destination,
    this.compact = false,
    this.applied = false,
  });

  final WDecision decision;

  /// Move destination label, e.g. a Quick Move folder name.
  final String? destination;
  final bool compact;

  /// Says what was done instead of what will be.
  final bool applied;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final reduced = WMotion.reduced(context);
    final fg = c.decision(decision);
    final bg = c.decisionTint(decision);
    final word = applied ? wAppliedLabel(decision) : wDecisionLabel(decision);
    final hasDestination =
        decision == WDecision.move && (destination?.isNotEmpty ?? false);
    final spoken = hasDestination ? '$word to $destination' : word;

    final badge = Container(
      key: ValueKey('$decision$destination$compact$applied'),
      height: 28,
      constraints: compact ? const BoxConstraints(minWidth: 28) : null,
      padding: EdgeInsets.symmetric(horizontal: compact ? 5 : WSpace.xs),
      decoration: BoxDecoration(color: bg, borderRadius: WRadius.smAll),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            wDecisionIcon(decision),
            size: WSize.iconSmall,
            color: fg,
            fill: 1,
            weight: 500,
          ),
          if (!compact) ...[
            const SizedBox(width: WSpace.xxs),
            Text(
              word,
              style: WType.caption.copyWith(
                color: fg,
                fontWeight: FontWeight.w500,
              ),
            ),
            if (hasDestination) ...[
              Text(' to ', style: WType.caption.copyWith(color: fg)),
              Flexible(
                child: Text(
                  destination!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: WType.caption.copyWith(color: fg),
                ),
              ),
            ],
          ],
        ],
      ),
    );

    return Semantics(
      label: spoken,
      excludeSemantics: true,
      child: AnimatedSwitcher(
        duration: reduced ? WDurations.reducedFade : WDurations.state,
        switchInCurve: WCurves.standard,
        switchOutCurve: WCurves.standard,
        transitionBuilder: (child, animation) {
          final fade = FadeTransition(opacity: animation, child: child);
          if (reduced) return fade;
          return ScaleTransition(
            scale: Tween<double>(begin: 0.9, end: 1).animate(animation),
            child: fade,
          );
        },
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.centerLeft,
          children: [...previous, ?current],
        ),
        child: badge,
      ),
    );
  }
}
