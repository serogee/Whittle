import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rive/rive.dart' as rive;

import '../design/tokens.dart';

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
  });

  final WhittleBirdMood mood;
  final double size;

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
    final reduce = WMotion.reduced(context);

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
              painter: _StaticBirdPainter(mood: widget.mood),
            ),
          );

    // The bird is drawn in near-black; on a dark page it sits on a light
    // disc so it doesn't disappear.
    final dark = Theme.of(context).brightness == Brightness.dark;
    final art = dark
        ? Stack(
            alignment: const Alignment(0, 0.04),
            children: [
              Container(
                width: widget.size * 0.78,
                height: widget.size * 0.78,
                decoration: const BoxDecoration(
                  color: Color(0xFFE9E4DC),
                  shape: BoxShape.circle,
                ),
              ),
              birdWidget,
            ],
          )
        : birdWidget;

    // Decoration: the words next to it carry the meaning.
    return ExcludeSemantics(child: art);
  }
}

class _StaticBirdPainter extends CustomPainter {
  const _StaticBirdPainter({required this.mood});

  final WhittleBirdMood mood;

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
      oldDelegate.mood != mood;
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
