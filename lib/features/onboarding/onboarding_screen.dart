import 'dart:async';

import 'package:flutter/material.dart';

import '../../design/design.dart';
import '../../domain/models/file_entry.dart';
import '../../state/whittle_app_state.dart';
import '../../widgets/whittle_rive_art.dart';
import 'access_primer.dart';

/// First run in two steps: what Whittle is, then access. A short scan
/// screen follows so Home opens with suggestions already in place.
///
/// With [isReplay] (from Settings) it shows the welcome only and closes.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, this.isReplay = false});

  final bool isReplay;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

enum _Step { welcome, access, scan }

class _OnboardingScreenState extends State<OnboardingScreen> {
  _Step _step = _Step.welcome;

  void _next() {
    if (widget.isReplay) {
      Navigator.of(context).maybePop();
      return;
    }
    final state = WhittleScope.read(context);
    setState(() {
      _step = state.accessStatus.hasAnyAccess ? _Step.scan : _Step.access;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final Widget body = switch (_step) {
      _Step.welcome => _Welcome(
        onStart: _next,
        cta: widget.isReplay ? 'Done' : 'Get started',
      ),
      _Step.access => AccessPrimer(
        onGranted: () => setState(() => _step = _Step.scan),
      ),
      _Step.scan => const _Scan(),
    };
    return PopScope(
      canPop: widget.isReplay || _step == _Step.welcome,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _step == _Step.access) {
          setState(() => _step = _Step.welcome);
        }
      },
      child: Scaffold(
        backgroundColor: c.paper,
        body: SafeArea(
          child: AnimatedSwitcher(
            duration: WMotion.duration(context, WDurations.page),
            switchInCurve: WCurves.standard,
            switchOutCurve: WCurves.standard,
            transitionBuilder: (child, a) => FadeTransition(
              opacity: a,
              child: SlideTransition(
                position: Tween(
                  begin: const Offset(0.04, 0),
                  end: Offset.zero,
                ).animate(a),
                child: child,
              ),
            ),
            child: KeyedSubtree(key: ValueKey(_step), child: body),
          ),
        ),
      ),
    );
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome({required this.onStart, required this.cta});

  final VoidCallback onStart;
  final String cta;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WSpace.gutter,
        WSpace.xl,
        WSpace.gutter,
        WSpace.md,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Spacer(),
          const Center(
            child: WhittleBirdMascot(mood: WhittleBirdMood.happy, size: 168),
          ),
          const SizedBox(height: WSpace.xl),
          Text(
            'Clear your phone,\na few files at a time.',
            style: WType.display.copyWith(color: c.ink),
          ),
          const SizedBox(height: WSpace.sm),
          Text(
            'Whittle shows you a batch of files. Discard, keep or move each '
            'one, then check everything before it happens.',
            style: WType.body.copyWith(color: c.inkMuted),
          ),
          const Spacer(flex: 2),
          Text(
            'No account. No internet. Nothing uploaded.',
            style: WType.figures(WType.caption).copyWith(color: c.inkMuted),
          ),
          const SizedBox(height: WSpace.md),
          WButton.primary(label: cta, expand: true, onPressed: onStart),
        ],
      ),
    );
  }
}

/// Indexes what Whittle can see, then hands over to Home.
class _Scan extends StatefulWidget {
  const _Scan();

  @override
  State<_Scan> createState() => _ScanState();
}

class _ScanState extends State<_Scan> {
  /// A large library goes on scanning behind Home, which fills in as it runs.
  static const _waitAtMost = Duration(seconds: 4);

  bool _done = false;
  Timer? _limit;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  @override
  void dispose() {
    _limit?.cancel();
    super.dispose();
  }

  Future<void> _run() async {
    final state = WhittleScope.read(context);
    final waited = Completer<void>();
    _limit = Timer(_waitAtMost, waited.complete);
    // Long enough to read, short enough not to wait on.
    await Future.wait([
      Future.any([state.libraryIndex.refresh(), waited.future]),
      Future<void>.delayed(const Duration(milliseconds: 1100)),
    ]);
    _limit?.cancel();
    if (!mounted) return;
    setState(() => _done = true);
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (!mounted) return;
    await state.completeOnboarding();
  }

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final index = WhittleScope.of(context).libraryIndex;
    return ListenableBuilder(
      listenable: index,
      builder: (context, _) {
        final found =
            '${formatCount(index.totalCount)} '
            '${index.totalCount == 1 ? 'file' : 'files'}, '
            '${formatBytes(index.totalBytes)}';
        final result = !_done
            ? 'Looking through your files…'
            : !index.refreshing
            ? 'Found $found'
            : index.totalCount > 0
            ? 'Found $found so far'
            : 'Still looking. You can start now.';
        return Padding(
          padding: const EdgeInsets.all(WSpace.lg),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              WhittleBirdMascot(
                mood: _done ? WhittleBirdMood.happy : WhittleBirdMood.peck,
                size: 140,
              ),
              const SizedBox(height: WSpace.lg),
              Semantics(
                liveRegion: true,
                child: Text(
                  result,
                  textAlign: TextAlign.center,
                  style: WType.title.copyWith(color: c.ink),
                ),
              ),
              const SizedBox(height: WSpace.md),
              SizedBox(
                width: 200,
                child: WProgressBar(
                  value: _done ? 1 : null,
                  semanticLabel: 'Scanning files',
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
