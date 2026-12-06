import 'package:flutter/material.dart';

import '../tokens.dart';

/// Thin progress bar on a sunken pill track.
///
/// [value] 0–1 animates to its new position in 150ms (instant under reduced
/// motion); null shows an indeterminate bar. Ink by default; pass a
/// [decision] when the bar measures one (e.g. Discard share of a batch).
class WProgressBar extends StatelessWidget {
  const WProgressBar({
    super.key,
    required this.value,
    this.decision,
    this.semanticLabel,
    this.semanticValue,
  });

  final double? value;
  final WDecision? decision;

  /// "Session progress".
  final String? semanticLabel;

  /// Spoken value, e.g. "142 of 380". Defaults to a percentage.
  final String? semanticValue;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final fill = decision == null ? c.ink : c.decision(decision!);
    final reduced = WMotion.reduced(context);

    Widget bar(double? v) => ClipRRect(
      borderRadius: WRadius.pillAll,
      child: LinearProgressIndicator(
        value: v,
        minHeight: WSize.track,
        color: fill,
        backgroundColor: c.sunken,
        borderRadius: WRadius.pillAll,
      ),
    );

    final target = value?.clamp(0.0, 1.0);
    final spoken =
        semanticValue ?? (target == null ? null : '${(target * 100).round()}%');

    return Semantics(
      label: semanticLabel,
      value: spoken,
      excludeSemantics: true,
      child: target == null || reduced
          ? bar(target)
          : TweenAnimationBuilder<double>(
              tween: Tween(end: target),
              duration: WDurations.state,
              curve: WCurves.standard,
              builder: (context, v, _) => bar(v),
            ),
    );
  }
}
