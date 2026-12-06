import 'package:flutter/material.dart';

import '../tokens.dart';

/// Press feedback shared by every tappable kit component: scales to 0.97
/// over 120ms while the pointer is down and springs back on release.
///
/// Under reduced motion there is no scale; the ripple alone confirms the tap.
/// The ripple is drawn by an [InkWell] clipped to [borderRadius].
class WPressable extends StatefulWidget {
  const WPressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.borderRadius = WRadius.mdAll,
    this.enabled = true,
    this.scale = true,
    this.inkColor,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final BorderRadius borderRadius;
  final bool enabled;

  /// Set false for large surfaces (a full-width card) where scaling the
  /// whole block would feel heavy.
  final bool scale;

  /// Ripple colour; defaults to the theme's subtle ink. Pass the foreground
  /// colour of a filled control so the ripple shows on the fill.
  final Color? inkColor;

  @override
  State<WPressable> createState() => _WPressableState();
}

class _WPressableState extends State<WPressable> {
  bool _down = false;

  bool get _active =>
      widget.enabled && (widget.onTap != null || widget.onLongPress != null);

  void _set(bool down) {
    if (_down != down) setState(() => _down = down);
  }

  @override
  Widget build(BuildContext context) {
    final reduced = WMotion.reduced(context);
    final scaled = widget.scale && !reduced && _down && _active;
    return AnimatedScale(
      scale: scaled ? WMotion.pressScale : 1,
      duration: WDurations.press,
      curve: WCurves.standard,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: widget.borderRadius,
          onTap: _active ? widget.onTap : null,
          onLongPress: _active ? widget.onLongPress : null,
          onHighlightChanged: _set,
          splashColor: widget.inkColor?.withValues(alpha: 0.14),
          highlightColor: widget.inkColor?.withValues(alpha: 0.08),
          child: widget.child,
        ),
      ),
    );
  }
}
