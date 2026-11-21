import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../../state/whittle_app_state.dart';
import '../../theme/whittle_motion.dart';
import '../../theme/whittle_tokens.dart';
import '../../widgets/whittle_primitives.dart';
import '../../widgets/whittle_rive_art.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    this.isReplay = false,
  });

  final bool isReplay;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen>
    with SingleTickerProviderStateMixin {
  final PageController _pageController = PageController();
  int _pageIndex = 0;

  // Step 2: Interactive 1-card tutorial state
  Offset _dragOffset = Offset.zero;
  String? _tutorialDecision; // 'discard' | 'keep' | 'move'
  late final AnimationController _springController;
  Animation<Offset>? _springAnim;

  // Step 4: Optional quick preset added feedback
  String? _addedPresetName;

  @override
  void initState() {
    super.initState();
    _springController = AnimationController.unbounded(vsync: this)
      ..addListener(() {
        if (_springAnim != null && mounted) {
          setState(() => _dragOffset = _springAnim!.value);
        }
      });
  }

  @override
  void dispose() {
    _pageController.dispose();
    _springController.dispose();
    super.dispose();
  }

  void _goToPage(int page) {
    final target = page.clamp(0, 3);
    setState(() => _pageIndex = target);
    if (WhittleMotion.reduceMotionOf(context)) {
      _pageController.jumpToPage(target);
    } else {
      _pageController.animateToPage(
        target,
        duration: WhittleDurations.sheet,
        curve: WhittleCurves.easeOut,
      );
    }
  }

  Future<void> _finishOnboarding(WhittleAppState state) async {
    await state.completeOnboarding();
    if (widget.isReplay && mounted) {
      Navigator.of(context).pop();
    }
  }

  void _snapPracticeBack(Velocity velocity) {
    final sim = SpringSimulation(
      WhittleSprings.swipeCard,
      0.0,
      1.0,
      (velocity.pixelsPerSecond.dx.abs() / 1200).clamp(0.0, 2.5),
    );
    _springAnim =
        Tween<Offset>(begin: _dragOffset, end: Offset.zero).animate(_springController);
    _springController.animateWith(sim);
  }

  void _completePractice(String decision) {
    HapticFeedback.lightImpact();
    setState(() {
      _tutorialDecision = decision;
      _dragOffset = Offset.zero;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.whittle;
    final state = WhittleScope.of(context);
    final progress = (_pageIndex + 1) / 4.0;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            // Top progress bar and Skip action
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
              child: Row(
                children: [
                  if (_pageIndex > 0)
                    WhittleCircleIconButton(
                      icon: CupertinoIcons.back,
                      size: 34,
                      tooltip: 'Back',
                      onTap: () => _goToPage(_pageIndex - 1),
                    )
                  else
                    const SizedBox(width: 34),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: TweenAnimationBuilder<double>(
                        tween: Tween<double>(end: progress),
                        duration: WhittleMotion.durationOf(
                          context,
                          WhittleDurations.standard,
                        ),
                        curve: WhittleCurves.easeOut,
                        builder: (context, value, _) {
                          return LinearProgressIndicator(
                            value: value,
                            minHeight: 5,
                            backgroundColor: p.surfaceSecondary,
                            color: p.move,
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  TextButton(
                    onPressed: () {
                      if (_pageIndex < 2) {
                        _goToPage(2);
                      } else {
                        _finishOnboarding(state);
                      }
                    },
                    child: Text(
                      _pageIndex < 2 ? 'Skip' : 'Done',
                      style: WhittleTextStyles.meta(p)
                          .copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),

            // 4 Onboarding Steps
            Expanded(
              child: PageView(
                controller: _pageController,
                physics: const NeverScrollableScrollPhysics(),
                onPageChanged: (i) => setState(() => _pageIndex = i),
                children: [
                  _buildWelcomeStep(p),
                  _buildInteractiveTutorialStep(p),
                  _buildPermissionsStep(p, state),
                  _buildMovePresetStep(p, state),
                ],
              ),
            ),

            // Anchored bottom CTA
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
              child: _buildBottomCta(p, state),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWelcomeStep(WhittlePalette p) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      children: [
        const Center(
          child: WhittleBirdMascot(
            mood: WhittleBirdMood.idle,
            size: 168,
            caption: 'Hi! Ready to clear some space?',
          ),
        ),
        const SizedBox(height: 24),
        Text(
          'Whittle down the clutter.',
          textAlign: TextAlign.center,
          style: WhittleTextStyles.largeTitle(p),
        ),
        const SizedBox(height: 8),
        Text(
          'Sort screenshots, downloads, and duplicates calmly at your own pace.',
          textAlign: TextAlign.center,
          style: WhittleTextStyles.body(p).copyWith(color: p.inkSecondary),
        ),
        const SizedBox(height: 24),
        WhittleGroupedCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              _trustRow(
                p,
                CupertinoIcons.wifi_slash,
                p.move,
                '100% offline on your device',
                'No account, no cloud uploads, zero internet permission.',
              ),
              Divider(height: 22, color: p.hairline),
              _trustRow(
                p,
                CupertinoIcons.checkmark_shield_fill,
                p.keep,
                'Nothing changes until Final Review',
                'Pause halfway, resume later, or undo back to the start.',
              ),
              Divider(height: 22, color: p.hairline),
              _trustRow(
                p,
                CupertinoIcons.square_grid_2x2_fill,
                p.inkPrimary,
                'Grid + one-file view together',
                'Tap fast in a gallery or hold any file to inspect closely.',
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _trustRow(
    WhittlePalette p,
    IconData icon,
    Color color,
    String title,
    String subtitle,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 17, color: color),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: WhittleTextStyles.bodyStrong(p)),
              const SizedBox(height: 2),
              Text(subtitle, style: WhittleTextStyles.meta(p)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildInteractiveTutorialStep(WhittlePalette p) {
    final reduce = WhittleMotion.reduceMotionOf(context);
    final dragProgress = (_dragOffset.dx / 110).clamp(-1.0, 1.0);
    final practiced = _tutorialDecision != null;

    final birdCaption = switch (_tutorialDecision) {
      'discard' => 'Queued to Discard — safe until Final Review!',
      'keep' => 'Marked Keep — stays right where it is!',
      'move' => 'Queued for Move — 1-tap filing!',
      _ => 'Try swiping this card left or right!',
    };

    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
      children: [
        Center(
          child: WhittleBirdMascot(
            mood: practiced ? WhittleBirdMood.happy : WhittleBirdMood.idle,
            size: 108,
            caption: birdCaption,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Decide in one gesture',
          textAlign: TextAlign.center,
          style: WhittleTextStyles.sectionTitle(p).copyWith(fontSize: 21),
        ),
        const SizedBox(height: 4),
        Text(
          'Swipe left to Discard, right to Keep, or tap a Move chip below.',
          textAlign: TextAlign.center,
          style: WhittleTextStyles.meta(p),
        ),
        const SizedBox(height: 14),

        // Interactive practice card
        if (practiced)
          WhittleGroupedCard(
            radius: WhittleRadii.card,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  _tutorialDecision == 'discard'
                      ? CupertinoIcons.trash_fill
                      : _tutorialDecision == 'move'
                          ? CupertinoIcons.folder_fill
                          : CupertinoIcons.check_mark_circled_solid,
                  size: 32,
                  color: _tutorialDecision == 'discard'
                      ? p.discard
                      : _tutorialDecision == 'move'
                          ? p.move
                          : p.keep,
                ),
                const SizedBox(height: 8),
                Text(
                  'You got it!',
                  style: WhittleTextStyles.sectionTitle(p),
                ),
                const SizedBox(height: 4),
                Text(
                  'In Gallery View: tap to cycle marks, hold to inspect, Undo anytime.',
                  textAlign: TextAlign.center,
                  style: WhittleTextStyles.meta(p),
                ),
                const SizedBox(height: 4),
                TextButton(
                  onPressed: () => setState(() => _tutorialDecision = null),
                  child: const Text('Try card again'),
                ),
              ],
            ),
          )
        else
          SizedBox(
            height: 156,
            child: GestureDetector(
                  onHorizontalDragUpdate: (d) {
                    _springController.stop();
                    setState(() {
                      _dragOffset += Offset(d.delta.dx, d.delta.dy * 0.15);
                    });
                  },
                  onHorizontalDragEnd: (d) {
                    final vx = d.velocity.pixelsPerSecond.dx;
                    if (_dragOffset.dx < -70 || vx < -500) {
                      _completePractice('discard');
                    } else if (_dragOffset.dx > 70 || vx > 500) {
                      _completePractice('keep');
                    } else {
                      _snapPracticeBack(d.velocity);
                    }
                  },
                  child: Transform.translate(
                    offset: reduce ? Offset.zero : _dragOffset,
                    child: Transform.rotate(
                      angle: reduce ? 0.0 : dragProgress * 0.09,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          WhittleGroupedCard(
                            radius: WhittleRadii.card,
                            padding: const EdgeInsets.all(18),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      width: 44,
                                      height: 44,
                                      decoration: BoxDecoration(
                                        color: p.moveSoft,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Icon(
                                        CupertinoIcons.photo_fill,
                                        color: p.move,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'Screenshot_Old_Menu.png',
                                            style: WhittleTextStyles.bodyStrong(p),
                                          ),
                                          Text(
                                            'Screenshots · 1.4 MB · Practice card',
                                            style: WhittleTextStyles.meta(p),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const Spacer(),
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      '← Swipe to Discard',
                                      style: WhittleTextStyles.caption(p)
                                          .copyWith(color: p.discard),
                                    ),
                                    Text(
                                      'Swipe to Keep →',
                                      style: WhittleTextStyles.caption(p)
                                          .copyWith(color: p.keep),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          if (dragProgress.abs() > 0.16)
                            Positioned(
                              top: 14,
                              right: dragProgress < 0 ? 14 : null,
                              left: dragProgress > 0 ? 14 : null,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: dragProgress < 0 ? p.discard : p.keep,
                                  borderRadius:
                                      BorderRadius.circular(WhittleRadii.pill),
                                ),
                                child: Text(
                                  dragProgress < 0 ? 'Discard' : 'Keep',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
        ),

        const SizedBox(height: 10),
        if (!practiced)
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              WhittlePillButton(
                label: 'Discard',
                compact: true,
                variant: WhittleButtonVariant.secondary,
                onTap: () => _completePractice('discard'),
              ),
              WhittlePillButton(
                label: 'Move to Archive',
                compact: true,
                variant: WhittleButtonVariant.softMove,
                onTap: () => _completePractice('move'),
              ),
              WhittlePillButton(
                label: 'Keep',
                compact: true,
                variant: WhittleButtonVariant.secondary,
                onTap: () => _completePractice('keep'),
              ),
            ],
          ),
      ],
    );
  }

  Widget _buildPermissionsStep(WhittlePalette p, WhittleAppState state) {
    final status = state.accessStatus;
    final hasSaf = status.locations.any((l) => l.sourceType.name == 'saf');
    final hasAnyReal = status.hasMediaAccess || hasSaf;

    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 10, 24, 24),
      children: [
        Center(
          child: WhittleBirdMascot(
            mood: hasAnyReal || status.isDemoMode
                ? WhittleBirdMood.happy
                : WhittleBirdMood.surprised,
            size: 132,
            caption: hasAnyReal
                ? 'Storage connected! Ready when you are.'
                : 'Point me at the folders you want to tidy.',
          ),
        ),
        const SizedBox(height: 16),
        Text(
          'Storage access',
          textAlign: TextAlign.center,
          style: WhittleTextStyles.largeTitle(p),
        ),
        const SizedBox(height: 6),
        Text(
          'Grant only what you want Whittle to browse and clean.',
          textAlign: TextAlign.center,
          style: WhittleTextStyles.meta(p),
        ),
        const SizedBox(height: 18),

        // Storage permissions checklist
        WhittleGroupedCard(
          child: Column(
            children: [
              ListTile(
                leading: Icon(CupertinoIcons.photo_on_rectangle, color: p.move),
                title: Text('Shared Media',
                    style: WhittleTextStyles.bodyStrong(p)),
                subtitle: Text('Photos, screenshots, videos & audio',
                    style: WhittleTextStyles.meta(p)),
                trailing: status.hasMediaAccess
                    ? Text(
                        'Enabled',
                        style: WhittleTextStyles.bodyStrong(p)
                            .copyWith(color: p.keep, fontSize: 13),
                      )
                    : WhittlePillButton(
                        label: 'Enable',
                        compact: true,
                        variant: WhittleButtonVariant.softMove,
                        onTap: () => state.requestMediaPermissions(),
                      ),
              ),
              Divider(height: 1, color: p.hairline),
              ListTile(
                leading: Icon(CupertinoIcons.folder_fill, color: p.move),
                title: Text('Local Folders',
                    style: WhittleTextStyles.bodyStrong(p)),
                subtitle: Text(
                  hasSaf
                      ? '${status.locations.where((l) => l.sourceType.name == 'saf').length} folder(s) connected'
                      : 'Downloads, Documents, or custom folders',
                  style: WhittleTextStyles.meta(p),
                ),
                trailing: WhittlePillButton(
                  label: hasSaf ? 'Add more' : 'Choose',
                  compact: true,
                  variant: WhittleButtonVariant.secondary,
                  onTap: () => state.addLocalFolder(),
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 12),
        Text(
          'Whittle has no internet permission. Files stay in place until you tap Apply changes in Final Review.',
          textAlign: TextAlign.center,
          style: WhittleTextStyles.caption(p),
        ),

        const SizedBox(height: 16),
        WhittleGroupedCard(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          elevated: false,
          backgroundColor: p.surfaceSecondary,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Explore with Demo Sandbox',
                        style: WhittleTextStyles.bodyStrong(p)
                            .copyWith(fontSize: 14)),
                    Text('Try sample photos & duplicates without touching real files.',
                        style: WhittleTextStyles.caption(p)),
                  ],
                ),
              ),
              Switch(
                value: state.gateway.isDemoMode,
                onChanged: (v) => state.setDemoMode(v),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMovePresetStep(WhittlePalette p, WhittleAppState state) {
    final presets = state.movePresets;
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
      children: [
        Center(
          child: WhittleBirdMascot(
            mood: _addedPresetName != null || presets.isNotEmpty
                ? WhittleBirdMood.happy
                : WhittleBirdMood.idle,
            size: 136,
            caption: _addedPresetName != null
                ? 'Added "$_addedPresetName" chip!'
                : 'Optional: add 1-tap Move chips.',
          ),
        ),
        const SizedBox(height: 18),
        Text(
          'Quick Move destinations',
          textAlign: TextAlign.center,
          style: WhittleTextStyles.sectionTitle(p).copyWith(fontSize: 22),
        ),
        const SizedBox(height: 6),
        Text(
          'Move preset chips sit right under the review dock so you can file receipts, notes, or archives in a single tap.',
          textAlign: TextAlign.center,
          style: WhittleTextStyles.meta(p),
        ),
        const SizedBox(height: 20),
        if (presets.isNotEmpty) ...[
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final preset in presets)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    color: p.moveSoft,
                    borderRadius: BorderRadius.circular(WhittleRadii.pill),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(CupertinoIcons.folder_fill, size: 14, color: p.move),
                      const SizedBox(width: 6),
                      Text(
                        preset.label,
                        style: WhittleTextStyles.bodyStrong(p)
                            .copyWith(fontSize: 13, color: p.move),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        WhittlePillButton(
          label: 'Pick a Move preset folder',
          icon: CupertinoIcons.folder_badge_plus,
          variant: WhittleButtonVariant.secondary,
          expanded: true,
          onTap: () async {
            final picked = await state.gateway.pickFolderTree();
            if (picked != null) {
              await state.addMovePreset(label: picked.label, location: picked);
              if (mounted) {
                setState(() => _addedPresetName = picked.label);
              }
            }
          },
        ),
        const SizedBox(height: 8),
        Text(
          'You can add, rename, or hide presets anytime in Settings.',
          textAlign: TextAlign.center,
          style: WhittleTextStyles.caption(p),
        ),
      ],
    );
  }

  Widget _buildBottomCta(WhittlePalette p, WhittleAppState state) {
    switch (_pageIndex) {
      case 0:
        return WhittlePillButton(
          label: 'Get started',
          expanded: true,
          onTap: () => _goToPage(1),
        );
      case 1:
        return WhittlePillButton(
          label: _tutorialDecision != null ? 'Continue' : 'Next',
          expanded: true,
          onTap: () => _goToPage(2),
        );
      case 2:
        final ready = state.accessStatus.hasAnyAccess;
        return WhittlePillButton(
          label: ready ? 'Continue' : 'Grant access or enable Demo above',
          expanded: true,
          enabled: ready,
          onTap: () => _goToPage(3),
        );
      default:
        return WhittlePillButton(
          label: 'Start whittling',
          icon: CupertinoIcons.sparkles,
          expanded: true,
          onTap: () => _finishOnboarding(state),
        );
    }
  }
}
