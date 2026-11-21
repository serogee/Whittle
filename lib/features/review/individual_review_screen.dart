import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../state/whittle_app_state.dart';
import '../../theme/whittle_motion.dart';
import '../../theme/whittle_tokens.dart';
import '../../widgets/file_preview_surface.dart';
import '../../widgets/whittle_primitives.dart';
import '../../widgets/whittle_rive_art.dart';
import '../files/file_preview_screen.dart';

class IndividualReviewScreen extends StatefulWidget {
  const IndividualReviewScreen({
    super.key,
    required this.sessionId,
    required this.initialIndex,
  });

  final String sessionId;
  final int initialIndex;

  @override
  State<IndividualReviewScreen> createState() => _IndividualReviewScreenState();
}

class _IndividualReviewScreenState extends State<IndividualReviewScreen>
    with SingleTickerProviderStateMixin {
  CleanupSession? _session;
  late int _currentIndex;
  bool _loading = true;
  bool _fullscreen = false;
  bool _animatingSwipe = false;
  int _discardTrigger = 0;
  int _undoTrigger = 0;
  int _keepTrigger = 0;

  // Physical card swipe state with spring physics
  Offset _dragOffset = Offset.zero;
  late final AnimationController _springController;
  Animation<Offset>? _springAnimation;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _springController = AnimationController.unbounded(vsync: this)
      ..addListener(() {
        if (_springAnimation != null && mounted) {
          setState(() => _dragOffset = _springAnimation!.value);
        }
      });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_session == null && _loading) {
      _load();
    }
  }

  @override
  void dispose() {
    _springController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final state = WhittleScope.of(context);
    final loaded = await state.db.loadSession(widget.sessionId);
    if (!mounted) return;
    setState(() {
      _session = loaded;
      if (loaded != null && loaded.items.isNotEmpty) {
        _currentIndex = _currentIndex.clamp(0, loaded.items.length - 1);
      }
      _loading = false;
    });
  }

  Future<void> _commitAction(
    DecisionType decision, {
    MovePreset? preset,
    double? swipeThrowDirection,
  }) async {
    final session = _session;
    if (session == null || _animatingSwipe) return;
    final state = WhittleScope.of(context);
    final reduce = WhittleMotion.reduceMotionOf(context);

    if (swipeThrowDirection != null && !reduce) {
      _animatingSwipe = true;
      final width = MediaQuery.sizeOf(context).width;
      final target = Offset(swipeThrowDirection * width * 1.15, 24);
      _springAnimation =
          Tween<Offset>(begin: _dragOffset, end: target).animate(
        CurvedAnimation(
          parent: _springController,
          curve: WhittleCurves.easeOut,
        ),
      );
      _springController.value = 0;
      await _springController.animateTo(
        1,
        duration: const Duration(milliseconds: 190),
        curve: WhittleCurves.easeOut,
      );
      _animatingSwipe = false;
    }

    final result = await state.sessionEngine.applyIndividualAction(
      session: session,
      itemIndex: _currentIndex,
      decision: decision,
      movePreset: preset,
    );

    if (!mounted) return;
    _dragOffset = Offset.zero;

    if (result.reachedEnd) {
      // After acting on the last item, return to Gallery View with final item visible.
      Navigator.of(context).pop(_currentIndex);
      return;
    }

    setState(() {
      _session = result.session;
      _currentIndex = result.session.currentIndex;
    });
  }

  Future<void> _undo() async {
    final session = _session;
    if (session == null || session.activeUndoCount == 0) return;
    final state = WhittleScope.of(context);
    final res = await state.sessionEngine.undo(session);
    if (!mounted) return;
    setState(() {
      _session = res.session;
      _currentIndex = res.session.currentIndex;
      _dragOffset = Offset.zero;
    });
  }

  void _snapBackSpring(Velocity velocity) {
    final sim = SpringSimulation(
      WhittleSprings.swipeCard,
      0.0,
      1.0,
      (velocity.pixelsPerSecond.dx.abs() / 1200).clamp(0.0, 2.5),
    );
    _springAnimation =
        Tween<Offset>(begin: _dragOffset, end: Offset.zero).animate(_springController);
    _springController.animateWith(sim);
  }

  void _handleBack() {
    if (_fullscreen) {
      setState(() => _fullscreen = false);
      return;
    }
    Navigator.of(context).pop(_currentIndex);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.whittle;
    final state = WhittleScope.of(context);

    if (_loading) {
      return const Scaffold(
        body: Center(child: CupertinoActivityIndicator(radius: 14)),
      );
    }

    final session = _session;
    if (session == null || session.items.isEmpty) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('No files in session.')),
      );
    }

    final item = session.items[_currentIndex];
    final file = item.file;
    final presets = state.visibleMovePresets;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
        backgroundColor: _fullscreen ? Colors.black : p.canvas,
        body: SafeArea(
          child: _fullscreen
              ? _buildFullscreenMode(file, state)
              : _buildReviewMode(p, session, item, presets, state),
        ),
      ),
    );
  }

  Widget _buildFullscreenMode(FileEntry file, WhittleAppState state) {
    return Stack(
      children: [
        Positioned.fill(
          child: FilePreviewSurface(
            file: file,
            gateway: state.gateway,
            interactive: true,
            onOpenWith: () => state.gateway.openWith(file),
          ),
        ),
        Positioned(
          top: 12,
          right: 16,
          child: WhittleCircleIconButton(
            icon: CupertinoIcons.xmark,
            size: 40,
            color: Colors.white,
            backgroundColor: Colors.black.withValues(alpha: 0.65),
            tooltip: 'Close full screen',
            onTap: () => setState(() => _fullscreen = false),
          ),
        ),
      ],
    );
  }

  Widget _buildReviewMode(
    WhittlePalette p,
    CleanupSession session,
    SessionItem item,
    List<MovePreset> presets,
    WhittleAppState state,
  ) {
    final file = item.file;
    final reduce = WhittleMotion.reduceMotionOf(context);
    final dragProgress = (_dragOffset.dx / 130).clamp(-1.0, 1.0);
    final rotation = reduce ? 0.0 : dragProgress * 0.11;

    return Column(
      children: [
        // Top header: Back, path, size, type, progress, file info button
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          child: Row(
            children: [
              WhittleCircleIconButton(
                icon: CupertinoIcons.back,
                size: 36,
                tooltip: 'Back to gallery',
                onTap: _handleBack,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    WhittlePathBreadcrumb(path: file.parentPath),
                    const SizedBox(height: 2),
                    Text(
                      '${formatBytes(file.sizeBytes)} · ${file.displayExtension} · ${_currentIndex + 1} / ${session.items.length}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: WhittleTextStyles.caption(p),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              WhittleCircleIconButton(
                icon: CupertinoIcons.info,
                size: 36,
                tooltip: 'File info',
                onTap: () => showFileInfoSheet(context, file),
              ),
            ],
          ),
        ),

        // Swipeable preview stage
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: GestureDetector(
              onHorizontalDragUpdate: (details) {
                if (_animatingSwipe) return;
                _springController.stop();
                setState(() {
                  _dragOffset += Offset(details.delta.dx, details.delta.dy * 0.2);
                });
              },
              onHorizontalDragEnd: (details) {
                if (_animatingSwipe) return;
                final vx = details.velocity.pixelsPerSecond.dx;
                if (_dragOffset.dx < -95 || vx < -650) {
                  HapticFeedback.lightImpact();
                  _commitAction(DecisionType.discard, swipeThrowDirection: -1);
                } else if (_dragOffset.dx > 95 || vx > 650) {
                  HapticFeedback.lightImpact();
                  _commitAction(DecisionType.keep, swipeThrowDirection: 1);
                } else {
                  _snapBackSpring(details.velocity);
                }
              },
              child: Transform.translate(
                offset: reduce ? Offset.zero : _dragOffset,
                child: Transform.rotate(
                  angle: rotation,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      WhittleGroupedCard(
                        radius: WhittleRadii.card,
                        child: Column(
                          children: [
                            Expanded(
                              child: FilePreviewSurface(
                                file: file,
                                gateway: state.gateway,
                                interactive: false,
                                onRequestFullscreen: () =>
                                    setState(() => _fullscreen = true),
                                onOpenWith: () => state.gateway.openWith(file),
                              ),
                            ),
                            // Crisp filename bar at bottom of card
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: p.surface,
                                border: Border(top: BorderSide(color: p.hairline)),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      file.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: WhittleTextStyles.bodyStrong(p),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  WhittleDecisionBadge(
                                    decision: item.decision,
                                    destinationLabel: item.destinationLabel,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),

                      // Live swipe feedback pill
                      if (dragProgress.abs() > 0.18)
                        Positioned(
                          top: 20,
                          left: dragProgress > 0 ? 20 : null,
                          right: dragProgress < 0 ? 20 : null,
                          child: Opacity(
                            opacity: ((dragProgress.abs() - 0.18) / 0.5)
                                .clamp(0.0, 1.0),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: dragProgress < 0 ? p.discard : p.keep,
                                borderRadius:
                                    BorderRadius.circular(WhittleRadii.pill),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    dragProgress < 0
                                        ? CupertinoIcons.trash_fill
                                        : CupertinoIcons.check_mark,
                                    size: 16,
                                    color: Colors.white,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    dragProgress < 0 ? 'Discard' : 'Keep',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13,
                                    ),
                                  ),
                                ],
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
        ),

        // Bottom review controls: Discard, Undo, Skip, Keep
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
          child: WhittleGroupedCard(
            radius: WhittleRadii.pill,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _dockAction(
                  p: p,
                  icon: CupertinoIcons.trash_fill,
                  riveAsset: WhittleRiveDockAsset.discard,
                  riveTrigger: _discardTrigger,
                  label: 'Discard',
                  color: p.discard,
                  bg: p.discardSoft,
                  onTap: () {
                    setState(() => _discardTrigger++);
                    _commitAction(
                      DecisionType.discard,
                      swipeThrowDirection: -1,
                    );
                  },
                ),
                _dockAction(
                  p: p,
                  icon: CupertinoIcons.arrow_uturn_left,
                  riveAsset: WhittleRiveDockAsset.undo,
                  riveTrigger: _undoTrigger,
                  label: 'Undo',
                  color: p.inkPrimary,
                  bg: p.surfaceSecondary,
                  enabled: session.activeUndoCount > 0,
                  onTap: () {
                    setState(() => _undoTrigger++);
                    _undo();
                  },
                ),
                _dockAction(
                  p: p,
                  icon: CupertinoIcons.forward_fill,
                  label: 'Skip',
                  color: p.inkSecondary,
                  bg: p.surfaceSecondary,
                  onTap: () => _commitAction(DecisionType.unmarked),
                ),
                _dockAction(
                  p: p,
                  icon: CupertinoIcons.check_mark,
                  riveAsset: WhittleRiveDockAsset.keep,
                  riveTrigger: _keepTrigger,
                  label: 'Keep',
                  color: p.keep,
                  bg: p.keepSoft,
                  onTap: () {
                    setState(() => _keepTrigger++);
                    _commitAction(
                      DecisionType.keep,
                      swipeThrowDirection: 1,
                    );
                  },
                ),
              ],
            ),
          ),
        ),

        // Move preset chips directly below the review buttons (horizontally scrollable)
        SizedBox(
          height: 44,
          child: presets.isEmpty
              ? Center(
                  child: Text(
                    'Add Move folder presets in Settings',
                    style: WhittleTextStyles.caption(p),
                  ),
                )
              : ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  itemCount: presets.length,
                  separatorBuilder: (context, index) =>
                      const SizedBox(width: 8),
                  itemBuilder: (context, idx) {
                    final preset = presets[idx];
                    final isChosen = item.decision == DecisionType.move &&
                        item.destinationPresetId == preset.id;
                    return WhittlePressable(
                      onTap: () => _commitAction(
                        DecisionType.move,
                        preset: preset,
                      ),
                      child: AnimatedContainer(
                        duration: WhittleDurations.badge,
                        curve: WhittleCurves.easeOut,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: isChosen ? p.move : p.surface,
                          borderRadius:
                              BorderRadius.circular(WhittleRadii.pill),
                          border: Border.all(
                            color: isChosen ? Colors.transparent : p.hairline,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              CupertinoIcons.folder_fill,
                              size: 13,
                              color: isChosen ? Colors.white : p.move,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              preset.label,
                              style: WhittleTextStyles.caption(p).copyWith(
                                fontSize: 12,
                                color: isChosen ? Colors.white : p.inkPrimary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _dockAction({
    required WhittlePalette p,
    required IconData icon,
    required String label,
    required Color color,
    required Color bg,
    required VoidCallback onTap,
    WhittleRiveDockAsset? riveAsset,
    int riveTrigger = 0,
    bool enabled = true,
  }) {
    return Expanded(
      child: WhittlePressable(
        enabled: enabled,
        onTap: enabled ? onTap : null,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 4),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(WhittleRadii.pill),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (riveAsset != null)
                WhittleRiveDockIcon(
                  asset: riveAsset,
                  triggerCount: riveTrigger,
                  fallbackIcon: icon,
                  fallbackColor: color,
                  size: 22,
                )
              else
                Icon(icon, size: 18, color: color),
              const SizedBox(height: 2),
              Text(
                label,
                style: WhittleTextStyles.caption(p).copyWith(
                  fontSize: 11,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
