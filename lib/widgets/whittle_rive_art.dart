import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:rive/rive.dart' as rive;

import '../theme/whittle_motion.dart';
import '../theme/whittle_tokens.dart';

enum WhittleRiveSlot {
  accessVault('assets/rive/access_vault.riv', 'VaultSM'),
  emptyClean('assets/rive/empty_clean.riv', 'EmptySM'),
  scanRadar('assets/rive/scan_radar.riv', 'ScanSM'),
  cleanupDone('assets/rive/cleanup_done.riv', 'DoneSM');

  const WhittleRiveSlot(this.assetPath, this.stateMachine);
  final String assetPath;
  final String stateMachine;
}

enum WhittleRiveNavAsset {
  files('assets/rive/nav_files.riv'),
  cleanup('assets/rive/nav_cleanup.riv'),
  sessions('assets/rive/nav_sessions.riv');

  const WhittleRiveNavAsset(this.assetPath);
  final String assetPath;
}

enum WhittleRiveDockAsset {
  discard('assets/rive/dock_discard.riv'),
  keep('assets/rive/dock_keep.riv'),
  undo('assets/rive/dock_undo.riv');

  const WhittleRiveDockAsset(this.assetPath);
  final String assetPath;
}

enum WhittleBirdMood {
  idle(0),
  peck(1),
  rest(2),
  happy(3),
  surprised(4);

  const WhittleBirdMood(this.value);
  final double value;
}

/// Whittle's Rive-animated Woodpecker mascot (`assets/rive/whittle_bird.riv`,
/// State Machine `BirdSM`, input `mood` 0..4). Respects reduced-motion by
/// rendering a clean static vector silhouette when animations are disabled.
class WhittleBirdMascot extends StatefulWidget {
  const WhittleBirdMascot({
    super.key,
    this.mood = WhittleBirdMood.idle,
    this.size = 128,
    this.caption,
  });

  final WhittleBirdMood mood;
  final double size;
  final String? caption;

  @override
  State<WhittleBirdMascot> createState() => _WhittleBirdMascotState();
}

class _WhittleBirdMascotState extends State<WhittleBirdMascot> {
  static const String _assetPath = 'assets/rive/whittle_bird.riv';
  bool _hasAsset = false;
  rive.SMINumber? _moodInput;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final ok = await _RiveAssetPresence.exists(_assetPath);
    if (mounted) setState(() => _hasAsset = ok);
  }

  @override
  void didUpdateWidget(covariant WhittleBirdMascot oldWidget) {
    super.didUpdateWidget(oldWidget);
    _moodInput?.value = widget.mood.value;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.whittle;
    final reduce = WhittleMotion.reduceMotionOf(context);

    final birdWidget = (_hasAsset && !reduce)
        ? SizedBox(
            width: widget.size,
            height: widget.size,
            child: rive.RiveAnimation.asset(
              _assetPath,
              fit: BoxFit.contain,
              stateMachines: const ['BirdSM'],
              onInit: (artboard) {
                final ctrl = rive.StateMachineController.fromArtboard(
                  artboard,
                  'BirdSM',
                );
                if (ctrl != null) {
                  artboard.addController(ctrl);
                  _moodInput = ctrl.findSMI<rive.SMINumber>('mood');
                  _moodInput?.value = widget.mood.value;
                }
              },
            ),
          )
        : SizedBox(
            width: widget.size,
            height: widget.size,
            child: CustomPaint(
              painter: _StaticBirdPainter(mood: widget.mood, palette: p),
            ),
          );

    if (widget.caption == null || widget.caption!.isEmpty) {
      return birdWidget;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedSwitcher(
          duration: WhittleMotion.durationOf(context, WhittleDurations.badge),
          switchInCurve: WhittleCurves.easeOut,
          child: Container(
            key: ValueKey(widget.caption),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(WhittleRadii.pill),
              border: Border.all(color: p.hairline),
              boxShadow: p.cardShadows,
            ),
            child: Text(
              widget.caption!,
              textAlign: TextAlign.center,
              style: WhittleTextStyles.meta(p).copyWith(
                color: p.inkPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        birdWidget,
      ],
    );
  }
}

class _StaticBirdPainter extends CustomPainter {
  const _StaticBirdPainter({required this.mood, required this.palette});

  final WhittleBirdMood mood;
  final WhittlePalette palette;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide / 220.0;
    canvas.save();
    canvas.scale(s, s);

    // Subtle backdrop disc
    canvas.drawCircle(
      const Offset(110, 114),
      84,
      Paint()..color = const Color(0x249E9EA4),
    );
    // Red crest
    final crest = Path()
      ..moveTo(88, 94)
      ..lineTo(80, 74)
      ..lineTo(100, 76)
      ..lineTo(90, 66)
      ..lineTo(124, 74)
      ..lineTo(134, 92)
      ..close();
    canvas.drawPath(crest, Paint()..color = const Color(0xFFE53935));
    // Body + tail
    final tail = Path()
      ..moveTo(94, 148)
      ..lineTo(58, 134)
      ..lineTo(48, 104)
      ..lineTo(82, 118)
      ..close();
    canvas.drawPath(tail, Paint()..color = const Color(0xFF1D1A18));
    canvas.drawOval(
      Rect.fromCenter(center: const Offset(106, 122), width: 76, height: 72),
      Paint()..color = const Color(0xFF1D1A18),
    );
    // Blue beak
    final beak = Path()
      ..moveTo(142, 105)
      ..lineTo(180, 114)
      ..lineTo(142, 123)
      ..close();
    canvas.drawPath(beak, Paint()..color = const Color(0xFF0A84FF));
    // White eye + pupil
    canvas.drawCircle(
      const Offset(122, 110),
      16,
      Paint()..color = const Color(0xFFFFFFFF),
    );
    canvas.drawCircle(
      const Offset(125, 110),
      8,
      Paint()..color = const Color(0xFF181615),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _StaticBirdPainter oldDelegate) =>
      oldDelegate.mood != mood || oldDelegate.palette != palette;
}

class _RiveAssetPresence {
  static Set<String>? _assets;

  static Future<bool> exists(String assetPath) async {
    if (_assets == null) {
      try {
        final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
        _assets = manifest.listAssets().toSet();
      } catch (_) {
        _assets = const {};
      }
    }
    return _assets!.contains(assetPath);
  }
}

/// Interactive Rive bottom-navigation icon driven by `NavSM` (`isSelected: bool`).
class WhittleRiveNavIcon extends StatefulWidget {
  const WhittleRiveNavIcon({
    super.key,
    required this.asset,
    required this.selected,
    required this.fallbackIcon,
    required this.fallbackColor,
    this.size = 24,
  });

  final WhittleRiveNavAsset asset;
  final bool selected;
  final IconData fallbackIcon;
  final Color fallbackColor;
  final double size;

  @override
  State<WhittleRiveNavIcon> createState() => _WhittleRiveNavIconState();
}

class _WhittleRiveNavIconState extends State<WhittleRiveNavIcon> {
  bool _hasAsset = false;
  rive.SMIBool? _selectedInput;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final ok = await _RiveAssetPresence.exists(widget.asset.assetPath);
    if (mounted) setState(() => _hasAsset = ok);
  }

  @override
  void didUpdateWidget(covariant WhittleRiveNavIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    _selectedInput?.value = widget.selected;
  }

  @override
  Widget build(BuildContext context) {
    final reduce = WhittleMotion.reduceMotionOf(context);
    if (!_hasAsset || reduce) {
      return Icon(
        widget.fallbackIcon,
        size: widget.size - 4,
        color: widget.fallbackColor,
      );
    }

    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: rive.RiveAnimation.asset(
        widget.asset.assetPath,
        fit: BoxFit.contain,
        stateMachines: const ['NavSM'],
        onInit: (artboard) {
          final ctrl =
              rive.StateMachineController.fromArtboard(artboard, 'NavSM');
          if (ctrl != null) {
            artboard.addController(ctrl);
            _selectedInput = ctrl.findSMI<rive.SMIBool>('isSelected');
            _selectedInput?.value = widget.selected;
          }
        },
      ),
    );
  }
}

/// Interactive Review dock icon driven by `DockSM` (`pressed: trigger`).
/// Incrementing [triggerCount] fires the Rive animation immediately without
/// blocking or delaying the user's review action.
class WhittleRiveDockIcon extends StatefulWidget {
  const WhittleRiveDockIcon({
    super.key,
    required this.asset,
    required this.triggerCount,
    required this.fallbackIcon,
    required this.fallbackColor,
    this.size = 24,
  });

  final WhittleRiveDockAsset asset;
  final int triggerCount;
  final IconData fallbackIcon;
  final Color fallbackColor;
  final double size;

  @override
  State<WhittleRiveDockIcon> createState() => _WhittleRiveDockIconState();
}

class _WhittleRiveDockIconState extends State<WhittleRiveDockIcon> {
  bool _hasAsset = false;
  rive.SMITrigger? _pressedTrigger;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final ok = await _RiveAssetPresence.exists(widget.asset.assetPath);
    if (mounted) setState(() => _hasAsset = ok);
  }

  @override
  void didUpdateWidget(covariant WhittleRiveDockIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.triggerCount != oldWidget.triggerCount) {
      _pressedTrigger?.fire();
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduce = WhittleMotion.reduceMotionOf(context);
    if (!_hasAsset || reduce) {
      return Icon(
        widget.fallbackIcon,
        size: widget.size - 5,
        color: widget.fallbackColor,
      );
    }

    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: rive.RiveAnimation.asset(
        widget.asset.assetPath,
        fit: BoxFit.contain,
        stateMachines: const ['DockSM'],
        onInit: (artboard) {
          final ctrl =
              rive.StateMachineController.fromArtboard(artboard, 'DockSM');
          if (ctrl != null) {
            artboard.addController(ctrl);
            _pressedTrigger = ctrl.findSMI<rive.SMITrigger>('pressed');
          }
        },
      ),
    );
  }
}

/// Rive-ready milestone animation container:
/// Loads compiled `.riv` assets from `assets/rive/` and binds State Machine
/// inputs; falls back to a calm custom painter if reduced-motion is enabled
/// or an asset is absent.
class WhittleRiveArt extends StatefulWidget {
  const WhittleRiveArt({
    super.key,
    required this.slot,
    this.size = 112,
    this.progress = 0.0,
    this.isActive = true,
  });

  final WhittleRiveSlot slot;
  final double size;
  final double progress;
  final bool isActive;

  @override
  State<WhittleRiveArt> createState() => _WhittleRiveArtState();
}

class _WhittleRiveArtState extends State<WhittleRiveArt>
    with SingleTickerProviderStateMixin {
  bool _hasRiveAsset = false;
  rive.SMINumber? _progressInput;
  rive.SMIBool? _activeInput;
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.slot == WhittleRiveSlot.cleanupDone
          ? const Duration(milliseconds: 700)
          : const Duration(milliseconds: 2800),
    );
    if (widget.slot == WhittleRiveSlot.cleanupDone) {
      _controller.forward();
    } else if (widget.isActive) {
      _controller.repeat();
    }
    _checkRiveAsset();
  }

  Future<void> _checkRiveAsset() async {
    final exists = await _RiveAssetPresence.exists(widget.slot.assetPath);
    if (mounted) setState(() => _hasRiveAsset = exists);
  }

  @override
  void didUpdateWidget(covariant WhittleRiveArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    _progressInput?.value = widget.progress * 100;
    if (widget.slot == WhittleRiveSlot.accessVault) {
      _activeInput?.value = !widget.isActive;
    } else {
      _activeInput?.value = widget.isActive;
    }
    if (widget.slot != WhittleRiveSlot.cleanupDone) {
      if (widget.isActive && !_controller.isAnimating) {
        _controller.repeat();
      } else if (!widget.isActive && _controller.isAnimating) {
        _controller.stop();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.whittle;
    final reduce = WhittleMotion.reduceMotionOf(context);

    if (_hasRiveAsset && !reduce) {
      return SizedBox(
        width: widget.size,
        height: widget.size,
        child: rive.RiveAnimation.asset(
          widget.slot.assetPath,
          fit: BoxFit.contain,
          stateMachines: [widget.slot.stateMachine],
          onInit: (artboard) {
            final ctrl = rive.StateMachineController.fromArtboard(
              artboard,
              widget.slot.stateMachine,
            );
            if (ctrl != null) {
              artboard.addController(ctrl);
              _progressInput = ctrl.findSMI<rive.SMINumber>('progress');
              _activeInput = ctrl.findSMI<rive.SMIBool>('isScanning') ??
                  ctrl.findSMI<rive.SMIBool>('isUnlocked');
              _progressInput?.value = widget.progress * 100;
              if (widget.slot == WhittleRiveSlot.accessVault) {
                _activeInput?.value = !widget.isActive;
              } else {
                _activeInput?.value = widget.isActive;
              }
              ctrl.findSMI<rive.SMITrigger>('triggerSuccess')?.fire();
            }
          },
        ),
      );
    }

    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final t = reduce ? 1.0 : _controller.value;
          return CustomPaint(
            painter: _WhittleFallbackArtPainter(
              slot: widget.slot,
              t: t,
              progress: widget.progress,
              palette: palette,
              reduceMotion: reduce,
            ),
            child: Center(child: _centerGlyph(palette, t, reduce)),
          );
        },
      ),
    );
  }

  Widget _centerGlyph(WhittlePalette p, double t, bool reduce) {
    switch (widget.slot) {
      case WhittleRiveSlot.accessVault:
        final dy = reduce ? 0.0 : math.sin(t * math.pi * 2) * 3.0;
        return Transform.translate(
          offset: Offset(0, dy),
          child: Icon(
            CupertinoIcons.folder_badge_plus,
            size: widget.size * 0.34,
            color: p.move,
          ),
        );
      case WhittleRiveSlot.emptyClean:
        final dy = reduce ? 0.0 : math.sin(t * math.pi * 2) * 3.5;
        return Transform.translate(
          offset: Offset(0, dy),
          child: Icon(
            CupertinoIcons.sparkles,
            size: widget.size * 0.32,
            color: p.inkPrimary,
          ),
        );
      case WhittleRiveSlot.scanRadar:
        return Icon(
          CupertinoIcons.doc_on_doc_fill,
          size: widget.size * 0.28,
          color: p.move,
        );
      case WhittleRiveSlot.cleanupDone:
        final eased = WhittleCurves.easeOut.transform(t.clamp(0.0, 1.0));
        final scale = reduce ? 1.0 : 0.88 + (0.12 * eased);
        return Transform.scale(
          scale: scale,
          child: Icon(
            CupertinoIcons.check_mark,
            size: widget.size * 0.34,
            color: p.keep,
          ),
        );
    }
  }
}

class _WhittleFallbackArtPainter extends CustomPainter {
  const _WhittleFallbackArtPainter({
    required this.slot,
    required this.t,
    required this.progress,
    required this.palette,
    required this.reduceMotion,
  });

  final WhittleRiveSlot slot;
  final double t;
  final double progress;
  final WhittlePalette palette;
  final bool reduceMotion;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide * 0.42;

    switch (slot) {
      case WhittleRiveSlot.accessVault:
        final pulse = reduceMotion ? 0.0 : math.sin(t * math.pi * 2) * 0.06;
        canvas.drawCircle(
          center,
          radius * (1.0 + pulse),
          Paint()..color = palette.moveSoft,
        );
        canvas.drawCircle(
          center,
          radius * 0.76,
          Paint()
            ..color = palette.surface
            ..style = PaintingStyle.fill,
        );
        canvas.drawCircle(
          center,
          radius * 0.76,
          Paint()
            ..color = palette.hairline
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2,
        );

      case WhittleRiveSlot.emptyClean:
        final offset = reduceMotion ? 0.0 : math.sin(t * math.pi * 2) * 3.0;
        final backRect = RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: center + Offset(-6, -4 - offset * 0.4),
            width: radius * 1.4,
            height: radius * 1.15,
          ),
          const Radius.circular(18),
        );
        canvas.drawRRect(
          backRect,
          Paint()..color = palette.surfaceSecondary,
        );
        final frontRect = RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: center + Offset(4, 4 + offset * 0.5),
            width: radius * 1.45,
            height: radius * 1.2,
          ),
          const Radius.circular(18),
        );
        canvas.drawRRect(frontRect, Paint()..color = palette.surface);
        canvas.drawRRect(
          frontRect,
          Paint()
            ..color = palette.hairline
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2,
        );

      case WhittleRiveSlot.scanRadar:
        for (final factor in [1.0, 0.72, 0.46]) {
          canvas.drawCircle(
            center,
            radius * factor,
            Paint()
              ..color = palette.move.withValues(alpha: 0.14)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.4,
          );
        }
        final sweepAngle = reduceMotion ? 0.0 : t * math.pi * 2;
        final sweepPaint = Paint()
          ..shader = SweepGradient(
            startAngle: 0,
            endAngle: math.pi * 0.7,
            colors: [
              palette.move.withValues(alpha: 0.0),
              palette.move.withValues(alpha: 0.32),
            ],
            transform: GradientRotation(sweepAngle),
          ).createShader(Rect.fromCircle(center: center, radius: radius));
        canvas.drawCircle(center, radius, sweepPaint);

        if (progress > 0) {
          canvas.drawArc(
            Rect.fromCircle(center: center, radius: radius),
            -math.pi / 2,
            math.pi * 2 * progress.clamp(0.0, 1.0),
            false,
            Paint()
              ..color = palette.move
              ..style = PaintingStyle.stroke
              ..strokeWidth = 3.0
              ..strokeCap = StrokeCap.round,
          );
        }

      case WhittleRiveSlot.cleanupDone:
        final eased = WhittleCurves.easeOut.transform(t.clamp(0.0, 1.0));
        canvas.drawCircle(
          center,
          radius * (0.88 + 0.12 * eased),
          Paint()..color = palette.keepSoft,
        );
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius * 0.78),
          -math.pi / 2,
          math.pi * 2 * eased,
          false,
          Paint()
            ..color = palette.keep
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.2
            ..strokeCap = StrokeCap.round,
        );
    }
  }

  @override
  bool shouldRepaint(covariant _WhittleFallbackArtPainter oldDelegate) {
    return oldDelegate.t != t ||
        oldDelegate.progress != progress ||
        oldDelegate.palette != palette ||
        oldDelegate.slot != slot;
  }
}
