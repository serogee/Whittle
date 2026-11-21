import 'package:flutter/widgets.dart';

/// Fluid motion curves, durations, and spring physics tokens.
/// Uses immediate-response ease-out curves for UI entries and exits.
class WhittleCurves {
  /// Strong ease-out curve: fast immediate response, smooth calm deceleration.
  static const Curve easeOut = Cubic(0.23, 1.0, 0.32, 1.0);

  /// Snappy ease-in-out for spatial handoffs and sliding indicators.
  static const Curve easeInOut = Cubic(0.4, 0.0, 0.2, 1.0);
}

class WhittleDurations {
  /// Tactile button press feedback (`scale(0.97)`).
  static const Duration press = Duration(milliseconds: 90);

  /// High-frequency tile mark/badge state change.
  static const Duration badge = Duration(milliseconds: 150);

  /// Standard UI transition (strictly under 300ms).
  static const Duration standard = Duration(milliseconds: 220);

  /// Modal / sheet entrance.
  static const Duration sheet = Duration(milliseconds: 260);

  /// Reduced-motion gentle opacity crossfade.
  static const Duration reducedFade = Duration(milliseconds: 140);
}

class WhittleSprings {
  /// Interruptible spring for Individual Review swipe cards.
  static const SpringDescription swipeCard = SpringDescription(
    mass: 1.0,
    stiffness: 360.0,
    damping: 28.0,
  );

  /// Crisp non-bouncy interactive spring for docks and controls.
  static const SpringDescription interactive = SpringDescription(
    mass: 1.0,
    stiffness: 440.0,
    damping: 34.0,
  );
}

class WhittleMotion {
  static bool reduceMotionOf(BuildContext context) {
    return MediaQuery.disableAnimationsOf(context);
  }

  static Duration durationOf(BuildContext context, Duration normal) {
    return reduceMotionOf(context) ? WhittleDurations.reducedFade : normal;
  }
}
