import 'package:flutter/material.dart';

import '../tokens.dart';
import 'w_pressable.dart';

/// One option of a [WSegmented].
@immutable
class WSegment<T> {
  const WSegment({required this.value, required this.label, this.icon});

  final T value;
  final String label;
  final IconData? icon;
}

/// Segmented control for two to four mutually exclusive views
/// ("Grid | Cards", "Trash | Delete now").
///
/// A sunken pill track with an ink thumb (like a selected [WChip]) that
/// slides to the selected segment in 150ms; under reduced motion the thumb
/// moves instantly and only the label colours fade (140ms). Equal-width
/// segments; 36dp visual height inside a full-height 48dp target, with a
/// ripple and press scale on each segment.
class WSegmented<T> extends StatelessWidget {
  const WSegmented({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
    this.expand = false,
  }) : assert(segments.length >= 2 && segments.length <= 4);

  final List<WSegment<T>> segments;
  final T selected;

  /// Null disables the control.
  final ValueChanged<T>? onChanged;

  /// Fill the available width instead of sizing to the widest label.
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final reduced = WMotion.reduced(context);
    final index = segments.indexWhere((s) => s.value == selected);
    final duration = reduced ? WDurations.reducedFade : WDurations.state;

    Widget control = LayoutBuilder(
      builder: (context, constraints) {
        // Size each segment to the widest label when not expanding.
        final painter = TextPainter(
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        );
        double widest = 0;
        for (final s in segments) {
          painter.text = TextSpan(text: s.label, style: WType.label);
          painter.layout();
          final w =
              painter.width +
              (s.icon != null ? WSize.iconSmall + WSpace.xs - 2 : 0);
          if (w > widest) widest = w;
        }
        painter.dispose();
        final natural = (widest + WSpace.md * 2) * segments.length + 6;
        final width = expand || !constraints.hasBoundedWidth
            ? (constraints.hasBoundedWidth ? constraints.maxWidth : natural)
            : natural.clamp(0.0, constraints.maxWidth);
        final segWidth = (width - 6) / segments.length;

        final thumbTop = (WSize.target - WSize.control) / 2;
        return SizedBox(
          width: width,
          height: WSize.target,
          child: Stack(
            children: [
              // Track.
              Positioned(
                left: 0,
                right: 0,
                top: thumbTop - 2,
                bottom: thumbTop - 2,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: c.sunken,
                    borderRadius: WRadius.pillAll,
                  ),
                ),
              ),
              // Thumb.
              if (index >= 0)
                reduced
                    ? Positioned(
                        left: 3 + index * segWidth,
                        top: thumbTop + 1,
                        bottom: thumbTop + 1,
                        width: segWidth,
                        child: _Thumb(color: c.ink, border: c.ink),
                      )
                    : AnimatedPositioned(
                        duration: duration,
                        curve: WCurves.standard,
                        left: 3 + index * segWidth,
                        top: thumbTop + 1,
                        bottom: thumbTop + 1,
                        width: segWidth,
                        child: _Thumb(color: c.ink, border: c.ink),
                      ),
              // Full-height 48dp targets.
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: Row(
                  children: [
                    for (var i = 0; i < segments.length; i++)
                      SizedBox(
                        width: segWidth,
                        height: WSize.target,
                        child: _SegmentButton<T>(
                          segment: segments[i],
                          selected: i == index,
                          duration: duration,
                          onTap: onChanged == null
                              ? null
                              : () {
                                  if (i != index) onChanged!(segments[i].value);
                                },
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );

    return Semantics(container: true, child: control);
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.color, required this.border});

  final Color color;
  final Color border;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color,
        borderRadius: WRadius.pillAll,
        border: Border.all(color: border),
      ),
    );
  }
}

class _SegmentButton<T> extends StatelessWidget {
  const _SegmentButton({
    required this.segment,
    required this.selected,
    required this.duration,
    required this.onTap,
  });

  final WSegment<T> segment;
  final bool selected;
  final Duration duration;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final fg = onTap == null
        ? c.inkSubtle
        : selected
        ? c.onInk
        : c.inkMuted;
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      label: segment.label,
      onTap: onTap,
      excludeSemantics: true,
      child: WPressable(
        onTap: onTap,
        borderRadius: WRadius.pillAll,
        inkColor: selected ? c.onInk : c.ink,
        child: Center(
          child: AnimatedDefaultTextStyle(
            key: ValueKey(c.brightness),
            duration: duration,
            curve: WCurves.standard,
            style: WType.label.copyWith(color: fg),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (segment.icon != null) ...[
                  Icon(
                    segment.icon,
                    size: WSize.iconSmall,
                    color: fg,
                    fill: selected ? 1 : 0,
                  ),
                  const SizedBox(width: WSpace.xs - 2),
                ],
                Flexible(
                  child: Text(
                    segment.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
