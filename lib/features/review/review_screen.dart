import 'dart:async';
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../data/storage_gateway.dart';
import '../../design/design.dart';
import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../domain/path_formatter.dart';
import '../../state/review_controller.dart';
import '../../state/whittle_app_state.dart';
import '../../theme/whittle_motion.dart';
import '../../widgets/file_preview_surface.dart';
import '../../widgets/file_thumbnail.dart';
import '../../widgets/preview_image_cache.dart';
import '../../widgets/tab_visibility.dart';
import '../files/file_preview_screen.dart';
import '../settings/quick_move_screen.dart';
import '../shell/app_shell.dart';
import 'final_review_screen.dart';

WDecision? wDecisionOf(DecisionType d) => switch (d) {
  DecisionType.discard => WDecision.discard,
  DecisionType.keep => WDecision.keep,
  DecisionType.move => WDecision.move,
  DecisionType.unmarked => null,
};

/// Reviewing one session: a grid to mark many files fast, and Individual
/// review to look closely at one file at a time. Both share one controller
/// and one SQLite undo stack.
class ReviewScreen extends StatefulWidget {
  const ReviewScreen({
    super.key,
    required this.sessionId,
    this.initialMode = ReviewMode.cards,
    this.onIndividualModeChanged,
    this.idleTimeout = const Duration(minutes: 2),
    this.setAside,
    this.startAt,
    this.onUntouched,
  });

  final String sessionId;
  final ReviewMode initialMode;

  /// Notifies a hosting shell when Individual mode is active or exited.
  final ValueChanged<bool>? onIndividualModeChanged;

  /// Inactivity cutoff after which review time stops accumulating until the
  /// user interacts with the review screen again.
  final Duration idleTimeout;

  /// Files skipped in Final Review during this visit, left out of the review.
  final Set<String>? setAside;

  /// The item to open on, instead of the first file left.
  final String? startAt;

  /// The review was left without doing anything, and its cleanup is removed.
  /// Only for files picked by hand, which can be given back here.
  final VoidCallback? onUntouched;

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen>
    with WidgetsBindingObserver {
  ReviewController? _controller;
  WhittleAppState? _state;
  final ScrollController _gridScroll = ScrollController();
  DateTime? _activeSince;
  DateTime? _lastInteraction;
  Timer? _idleTimer;
  bool _appResumed = true;
  bool _tabActive = true;
  bool _inShell = false;
  bool _routeCovered = false;
  bool _idlePaused = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  /// Other screens show what is left, which changed if files were marked.
  void _refreshCounts() {
    final state = _state;
    if (state == null || _controller?.changed != true) return;
    unawaited(() async {
      try {
        await state.refreshSessions();
      } catch (_) {
        // The app is closing; everything is saved already.
      }
    }());
  }

  void _closeIfNothingToDo() {
    final state = _state;
    final controller = _controller;
    if (state == null || controller == null) return;
    final onUntouched = widget.onUntouched;
    unawaited(() async {
      await controller.saved;
      try {
        final untouched = await state.leftCleanup(
          widget.sessionId,
          fromReview: true,
          picked: onUntouched != null,
        );
        if (untouched) onUntouched?.call();
      } catch (_) {
        // The app is closing. The next start does this.
      }
    }());
  }

  bool get _isRouteVisible {
    if (_routeCovered) return false;
    if (!mounted) return false;
    return ModalRoute.of(context)?.isCurrent ?? true;
  }

  void _armIdleTimer() {
    _idleTimer?.cancel();
    _idleTimer = null;
    if (widget.idleTimeout <= Duration.zero) return;
    final last = _lastInteraction ?? DateTime.now();
    final remaining = widget.idleTimeout - DateTime.now().difference(last);
    if (remaining <= Duration.zero) {
      _onIdleTimeout();
      return;
    }
    _idleTimer = Timer(remaining, _onIdleTimeout);
  }

  void _onIdleTimeout() {
    if (!mounted) return;
    _idleTimer?.cancel();
    _idleTimer = null;
    _idlePaused = true;
    unawaited(_flushActiveDuration());
  }

  void _onUserActivity() {
    if (!_appResumed || !_tabActive || !_isRouteVisible) return;
    _lastInteraction = DateTime.now();
    if (_idlePaused) {
      _idlePaused = false;
    }
    _syncActiveTimer();
  }

  void _syncActiveTimer({bool forcePause = false}) {
    final shouldRun =
        !forcePause &&
        _appResumed &&
        _tabActive &&
        _isRouteVisible &&
        !_idlePaused;
    if (shouldRun) {
      final now = DateTime.now();
      _activeSince ??= now;
      _lastInteraction ??= now;
      _armIdleTimer();
    } else {
      _idleTimer?.cancel();
      _idleTimer = null;
      _flushActiveDuration();
    }
  }

  Future<void> _flushActiveDuration() async {
    final started = _activeSince;
    _activeSince = null;
    if (started == null) return;
    final now = DateTime.now();
    var effectiveEnd = now;
    final last = _lastInteraction;
    if (last != null && widget.idleTimeout > Duration.zero) {
      final cutoff = last.add(widget.idleTimeout);
      if (effectiveEnd.isAfter(cutoff)) {
        effectiveEnd = cutoff;
      }
    }
    final elapsedMs = effectiveEnd.difference(started).inMilliseconds;
    if (elapsedMs <= 0) return;
    final controller = _controller;
    if (controller == null) return;
    try {
      await controller.db.addSessionReviewDuration(widget.sessionId, elapsedMs);
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    if (_appResumed && _isRouteVisible && _tabActive) {
      _lastInteraction = DateTime.now();
      _idlePaused = false;
      // Files can be deleted in another app meanwhile.
      _controller?.dropMissing();
    }
    _syncActiveTimer();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final wasActive = _tabActive;
    _tabActive = AppTabVisibility.isActiveOf(context);
    _inShell = AppShellScope.maybeOf(context) != null;
    if (_controller != null) {
      if (wasActive && !_tabActive) _refreshCounts();
      if (!wasActive && _tabActive) {
        _controller!.refresh().then((_) {
          if (mounted) _controller?.dropMissing();
        });
      }
      if (_tabActive && _isRouteVisible && _appResumed) {
        _lastInteraction ??= DateTime.now();
      }
      _syncActiveTimer();
      return;
    }
    final state = _state = WhittleScope.read(context);
    _controller = ReviewController(
      sessionId: widget.sessionId,
      db: state.db,
      engine: state.sessionEngine,
      initialMode: widget.initialMode,
      setAside: widget.setAside,
    )..addListener(_onChange);
    _controller!
        .load(startAt: widget.startAt)
        .then((_) => _controller?.dropMissing());
    widget.onIndividualModeChanged?.call(
      widget.initialMode == ReviewMode.cards,
    );
    _lastInteraction = DateTime.now();
    _syncActiveTimer();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _idleTimer?.cancel();
    _idleTimer = null;
    _flushActiveDuration();
    // Its tab closed. A pushed review is followed up by whoever pushed it.
    if (_inShell && _tabActive) _refreshCounts();
    _closeIfNothingToDo();
    widget.onIndividualModeChanged?.call(false);
    _controller?.removeListener(_onChange);
    _controller?.dispose();
    _gridScroll.dispose();
    super.dispose();
  }

  ReviewMode? _lastMode;

  void _onChange() {
    final c = _controller!;
    final err = c.takeError();
    if (err != null && mounted) showWSnackbar(context, err);
    if (c.takeElsewhere() case (:final count, :final markedIn) when mounted) {
      final files = count == 1 ? '1 file was' : '$count files were';
      showWSnackbar(
        context,
        markedIn == null
            ? '$files reviewed in another cleanup'
            : '$files marked in $markedIn',
      );
    }
    if (_lastMode != c.mode) {
      widget.onIndividualModeChanged?.call(c.mode == ReviewMode.cards);
    }
    if (_lastMode == ReviewMode.cards && c.mode == ReviewMode.grid) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final i = c.focusIndex ?? c.currentIndex;
        _scrollToIndex(i);
      });
    }
    _lastMode = c.mode;
  }

  void _scrollToIndex(int index) {
    if (!mounted || !_gridScroll.hasClients) return;
    final cols = WhittleScope.read(context).settings.galleryDensity.columns;
    final width = MediaQuery.sizeOf(context).width - WSpace.gutter * 2;
    final tile = (width - (cols - 1) * WSpace.xxs) / cols + WSpace.xxs;
    final target = ((index ~/ cols) * tile - tile).clamp(
      0.0,
      _gridScroll.position.maxScrollExtent,
    );
    if (WMotion.reduced(context)) {
      _gridScroll.jumpTo(target);
    } else {
      _gridScroll.animateTo(
        target,
        duration: WDurations.page,
        curve: WCurves.standard,
      );
    }
  }

  Future<void> _openFinalReview() async {
    final c = _controller!;
    setState(() => _routeCovered = true);
    _idleTimer?.cancel();
    _idleTimer = null;
    await _flushActiveDuration();
    if (!mounted) return;
    String? goTo;
    try {
      goTo = await Navigator.of(context).push(
        MaterialPageRoute<String>(
          builder: (_) => FinalReviewScreen(
            sessionId: c.sessionId,
            openedFromReview: true,
            setAside: c.setAside,
          ),
        ),
      );
    } finally {
      _routeCovered = false;
    }
    if (!mounted) return;
    setState(() {});
    _lastInteraction = DateTime.now();
    _idlePaused = false;
    _syncActiveTimer();
    await c.reload(goTo: goTo);
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller!;
    final state = WhittleScope.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final colors = WColors.of(context);
        final session = controller.session;
        if (controller.loading) {
          return Scaffold(backgroundColor: colors.paper);
        }
        if (session == null) {
          return Scaffold(
            backgroundColor: colors.paper,
            appBar: AppBar(),
            body: const WEmptyState(message: 'This session no longer exists.'),
          );
        }
        final inIndividual = controller.mode == ReviewMode.cards;
        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) => _onUserActivity(),
          onPointerMove: (_) => _onUserActivity(),
          child: Scaffold(
            backgroundColor: colors.paper,
            body: SafeArea(
              child: Column(
                children: [
                  _TopBar(
                    controller: controller,
                    session: session,
                    proceedInTopBar: state.settings.proceedInTopBar,
                    onProceed: _openFinalReview,
                  ),
                  if (!inIndividual && controller.length > 0) ...[
                    _RunningTotal(controller: controller),
                    _LeftLine(controller: controller),
                  ],
                  if (controller.unavailableCount > 0)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        WSpace.gutter,
                        WSpace.xxs,
                        WSpace.gutter,
                        WSpace.xs,
                      ),
                      child: WBanner(
                        tone: WBannerTone.warning,
                        icon: Symbols.warning_rounded,
                        message:
                            '${controller.unavailableCount} '
                            '${controller.unavailableCount == 1 ? 'file is' : 'files are'} '
                            'no longer available.',
                        actionLabel: 'Remove',
                        onAction: controller.removeUnavailableItems,
                      ),
                    ),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: WMotion.duration(context, WDurations.state),
                      switchInCurve: WCurves.standard,
                      switchOutCurve: WCurves.standard,
                      child: inIndividual
                          ? _IndividualView(
                              key: const ValueKey('individual'),
                              controller: controller,
                              covered: _routeCovered,
                              proceedInTopBar: state.settings.proceedInTopBar,
                              swipeAnimationsEnabled:
                                  state.settings.swipeAnimationsEnabled,
                              onProceed: _openFinalReview,
                            )
                          : _GridView(
                              key: const ValueKey('grid'),
                              controller: controller,
                              scroll: _gridScroll,
                              onReview: _openFinalReview,
                            ),
                    ),
                  ),
                  if (!inIndividual && controller.length > 0)
                    _GridFooter(
                      controller: controller,
                      onReview: _openFinalReview,
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.controller,
    required this.session,
    required this.proceedInTopBar,
    required this.onProceed,
  });

  final ReviewController controller;
  final CleanupSession session;
  final bool proceedInTopBar;
  final VoidCallback onProceed;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final inIndividual = controller.mode == ReviewMode.cards;
    final undoCount = session.activeUndoCount;
    return Padding(
      padding: const EdgeInsets.all(WSpace.xxs),
      child: Row(
        children: [
          WIconButton(
            icon: Symbols.arrow_back_rounded,
            tooltip: 'Save and exit',
            onPressed: () {
              final shell = AppShellScope.maybeOf(context);
              if (shell?.navigateBack != null &&
                  !Navigator.of(context).canPop()) {
                shell!.navigateBack!();
              } else {
                Navigator.of(context).maybePop();
              }
            },
          ),
          const SizedBox(width: WSpace.xxs),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  session.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: WType.title.copyWith(color: c.ink),
                ),
                Text(
                  '${controller.decidedCount} of ${controller.totalCount} '
                  '(${percentOf(controller.decidedCount, controller.totalCount)}%)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  semanticsLabel:
                      '${controller.decidedCount} of '
                      '${controller.totalCount} reviewed',
                  style: WType.figures(WType.caption)
                      .copyWith(color: c.inkMuted),
                ),
              ],
            ),
          ),
          if (!inIndividual)
            WIconButton(
              icon: Symbols.undo_rounded,
              tooltip: undoCount > 0 ? 'Undo ($undoCount)' : 'Nothing to undo',
              badge: undoCount > 0 ? undoCount : null,
              onPressed: undoCount > 0 ? controller.undo : null,
            ),
          if (inIndividual && proceedInTopBar) ...[
            Semantics(
              button: true,
              label: 'Proceed to Final Review',
              child: WPressable(
                borderRadius: WRadius.pillAll,
                onTap: onProceed,
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: c.keep,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Symbols.arrow_forward_rounded,
                    color: c.onKeep,
                    size: 22,
                  ),
                ),
              ),
            ),
            const SizedBox(width: WSpace.xs),
          ],
          _ReviewModeSwapPill(
            inIndividual: inIndividual,
            onToggle: () => controller.setMode(
              inIndividual ? ReviewMode.grid : ReviewMode.cards,
            ),
          ),
          const SizedBox(width: WSpace.xxs),
        ],
      ),
    );
  }
}

class _ReviewModeSwapPill extends StatelessWidget {
  const _ReviewModeSwapPill({
    required this.inIndividual,
    required this.onToggle,
  });

  final bool inIndividual;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final label = inIndividual ? 'Grid' : 'Individual';
    return Semantics(
      button: true,
      label: label,
      child: WPressable(
        borderRadius: WRadius.pillAll,
        onTap: onToggle,
        child: SizedBox(
          height: WSize.target,
          child: Center(
            child: Container(
              width: 112,
              height: WSize.control,
              padding: const EdgeInsets.symmetric(horizontal: WSpace.xs),
              decoration: BoxDecoration(
                color: c.sunken,
                borderRadius: WRadius.pillAll,
                border: Border.all(color: c.hairline),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Symbols.swap_horiz_rounded,
                    size: WSize.iconSmall,
                    color: c.ink,
                  ),
                  const SizedBox(width: WSpace.xxs + 2),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: WType.label.copyWith(color: c.ink),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RunningTotal extends StatelessWidget {
  const _RunningTotal({required this.controller});

  final ReviewController controller;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final n = controller.discardCount;
    final text = n == 0
        ? 'Tap a file to mark it. Hold to look closer.'
        : 'Freeing ${formatBytes(controller.discardBytes)}, $n to discard';
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WSpace.gutter,
        WSpace.xs,
        WSpace.gutter,
        WSpace.xs,
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: AnimatedSwitcher(
          duration: WMotion.duration(context, WDurations.state),
          child: Text(
            text,
            key: ValueKey(n == 0),
            style: (n == 0 ? WType.caption : WType.figures(WType.label))
                .copyWith(color: n == 0 ? c.inkMuted : c.discard),
          ),
        ),
      ),
    );
  }
}

/// What is left to decide, and the way back to files reviewed earlier.
class _LeftLine extends StatelessWidget {
  const _LeftLine({required this.controller});

  final ReviewController controller;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final left = controller.totalCount - controller.decidedCount;
    final skipped = controller.skippedCount;
    final earlier = controller.earlierCount;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WSpace.gutter,
        0,
        WSpace.gutter,
        WSpace.xs,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              left == 0
                  ? 'Every file is marked'
                  : [
                      '$left left',
                      if (skipped > 0) '$skipped skipped',
                    ].join(', '),
              style: WType.figures(WType.caption).copyWith(color: c.inkMuted),
            ),
          ),
          if (earlier > 0)
            WChip(
              label: 'Show $earlier reviewed',
              icon: Symbols.visibility_rounded,
              onTap: controller.showEarlier,
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- Grid

class _GridView extends StatelessWidget {
  const _GridView({
    super.key,
    required this.controller,
    required this.scroll,
    required this.onReview,
  });

  final ReviewController controller;
  final ScrollController scroll;
  final VoidCallback onReview;

  @override
  Widget build(BuildContext context) {
    final state = WhittleScope.of(context);
    final items = controller.session!.items;
    final cols = state.settings.galleryDensity.columns;
    if (items.isEmpty) {
      return _NothingLeft(controller: controller, onReview: onReview);
    }
    return GridView.builder(
      controller: scroll,
      padding: const EdgeInsets.fromLTRB(
        WSpace.gutter,
        0,
        WSpace.gutter,
        WSpace.md,
      ),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: cols,
        crossAxisSpacing: WSpace.xxs,
        mainAxisSpacing: WSpace.xxs,
      ),
      itemCount: items.length,
      itemBuilder: (context, i) => _Tile(
        item: items[i],
        gateway: state.gateway,
        focused: controller.focusIndex == i,
        onTap: () {
          HapticFeedback.selectionClick();
          controller.cycle(i);
        },
        onLongPress: () => controller.openCardsAt(i),
      ),
    );
  }
}

/// No file here needs a choice: what can be done now, and the way back to the
/// files reviewed earlier.
class _NothingLeft extends StatelessWidget {
  const _NothingLeft({required this.controller, required this.onReview});

  final ReviewController controller;
  final VoidCallback onReview;

  @override
  Widget build(BuildContext context) {
    final setAside = controller.setAside.length;
    final reviewed = controller.earlierCount;
    final message = controller.totalCount == 0
        ? 'Nothing left to review here.'
        : setAside > 0
        ? 'Nothing else to review. $setAside skipped '
              '${setAside == 1 ? 'file' : 'files'} will be here next time.'
        : controller.markedCount > 0
        ? 'Everything is marked'
        : 'Everything here is already applied.';
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(
          horizontal: WSpace.xl,
          vertical: WSpace.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: WType.body.copyWith(color: WColors.of(context).ink),
              ),
            ),
            if (controller.markedCount > 0) ...[
              const SizedBox(height: WSpace.lg),
              WButton.primary(label: 'Check and apply', onPressed: onReview),
            ],
            if (reviewed > 0) ...[
              const SizedBox(height: WSpace.xs),
              WButton.text(
                label: 'Show $reviewed reviewed',
                onPressed: controller.showEarlier,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

bool _isVisual(FileEntry f) =>
    f.category == FileCategory.images ||
    f.category == FileCategory.animatedImages ||
    f.category == FileCategory.videos;

class _Tile extends StatelessWidget {
  const _Tile({
    required this.item,
    required this.gateway,
    required this.focused,
    required this.onTap,
    required this.onLongPress,
  });

  final SessionItem item;
  final StorageGateway gateway;
  final bool focused;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final decision = wDecisionOf(item.decision);
    final discard = item.decision == DecisionType.discard;
    final unavailable =
        !item.applied && item.executionStatus == ExecutionStatus.unavailable;
    final dur = WMotion.duration(context, WDurations.state);
    final visual = _isVisual(item.file);
    final done = !item.applied || decision == null
        ? null
        : decision == WDecision.move && item.destinationLabel != null
        ? 'Moved to ${item.destinationLabel}'
        : wAppliedLabel(decision);
    final label = [
      item.file.name,
      formatBytes(item.file.sizeBytes),
      if (done != null)
        done
      else if (decision != null)
        wDecisionLabel(decision),
      if (unavailable) 'unavailable',
    ].join(', ');

    return Semantics(
      button: true,
      label: label,
      hint: 'Tap to change the mark. Hold to open.',
      onTap: unavailable ? null : onTap,
      onLongPress: onLongPress,
      excludeSemantics: true,
      child: WPressable(
        borderRadius: WRadius.mdAll,
        onTap: unavailable ? null : onTap,
        onLongPress: onLongPress,
        child: AnimatedContainer(
          duration: dur,
          curve: WCurves.standard,
          decoration: BoxDecoration(
            color: discard ? c.discardTint : c.sunken,
            borderRadius: WRadius.mdAll,
            border: Border.all(
              color: focused ? c.ink : Colors.transparent,
              width: 2,
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              AnimatedPadding(
                duration: dur,
                curve: WCurves.standard,
                padding: EdgeInsets.all(discard ? 8 : 0),
                child: AnimatedOpacity(
                  duration: dur,
                  opacity: (discard || unavailable) ? 0.55 : 1,
                  child: ClipRRect(
                    borderRadius: discard ? WRadius.smAll : WRadius.mdAll,
                    child: visual
                        ? FileThumbnail(
                            entry: item.file,
                            gateway: gateway,
                            size: null,
                            borderRadius: 0,
                          )
                        : _DocTile(file: item.file, gateway: gateway),
                  ),
                ),
              ),
              if (visual)
                Positioned(
                  left: 6,
                  bottom: 6,
                  child: _SizePill(bytes: item.file.sizeBytes),
                ),
              if (decision != null && done == null && !unavailable)
                Positioned(
                  top: 6,
                  right: 6,
                  child: WDecisionBadge(
                    decision: decision,
                    destination: item.destinationLabel,
                    compact: true,
                  ),
                ),
              if (unavailable)
                Positioned(
                  top: 6,
                  left: 6,
                  child: _Pill(
                    text: 'Unavailable',
                    color: c.warningTint,
                    onColor: c.warning,
                  ),
                )
              else if (done != null)
                Positioned(
                  top: 6,
                  left: 6,
                  right: 6,
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: _Pill(text: done, color: c.ink, onColor: c.onInk),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DocTile extends StatelessWidget {
  const _DocTile({required this.file, required this.gateway});

  final FileEntry file;
  final StorageGateway gateway;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Container(
      color: c.surface,
      padding: const EdgeInsets.all(WSpace.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FileThumbnail(entry: file, gateway: gateway, size: 32),
          const Spacer(),
          Text(
            file.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: WType.caption.copyWith(color: c.ink),
          ),
          Text(
            formatBytes(file.sizeBytes),
            style: WType.figures(WType.caption).copyWith(color: c.inkMuted),
          ),
        ],
      ),
    );
  }
}

class _SizePill extends StatelessWidget {
  const _SizePill({required this.bytes});

  final int bytes;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return _Pill(text: formatBytes(bytes), color: c.scrim, onColor: c.onScrim);
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.text, required this.color, required this.onColor});

  final String text;
  final Color color;
  final Color onColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(color: color, borderRadius: WRadius.smAll),
      child: Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: WType.figures(WType.caption).copyWith(color: onColor),
      ),
    );
  }
}

class _GridFooter extends StatelessWidget {
  const _GridFooter({required this.controller, required this.onReview});

  final ReviewController controller;
  final VoidCallback onReview;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final marked = controller.markedCount;
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.hairline)),
      ),
      padding: const EdgeInsets.fromLTRB(
        WSpace.gutter,
        WSpace.sm,
        WSpace.gutter,
        WSpace.sm,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              marked == 0 ? 'Nothing marked yet' : '$marked marked',
              style: WType.figures(WType.label).copyWith(color: c.ink),
            ),
          ),
          _ProceedPill(pendingCount: marked, onProceed: onReview),
        ],
      ),
    );
  }
}

class _ProceedPill extends StatelessWidget {
  const _ProceedPill({required this.pendingCount, required this.onProceed});

  final int pendingCount;
  final VoidCallback onProceed;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return WPressable(
      borderRadius: WRadius.pillAll,
      onTap: onProceed,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: WSpace.sm,
          vertical: WSpace.xxs + 2,
        ),
        decoration: BoxDecoration(
          color: c.moveTint,
          borderRadius: WRadius.pillAll,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              pendingCount > 0 ? 'Proceed ($pendingCount)' : 'Proceed',
              style: WType.figures(WType.caption)
                  .copyWith(color: c.move, fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: WSpace.xxs),
            Icon(Symbols.arrow_forward_rounded, size: 16, color: c.move),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- Individual

class _IndividualView extends StatefulWidget {
  const _IndividualView({
    super.key,
    required this.controller,
    required this.covered,
    required this.proceedInTopBar,
    required this.swipeAnimationsEnabled,
    required this.onProceed,
  });

  final ReviewController controller;

  /// Another screen is on top, so the card must not hold a video player.
  final bool covered;
  final bool proceedInTopBar;
  final bool swipeAnimationsEnabled;
  final VoidCallback onProceed;

  @override
  State<_IndividualView> createState() => _IndividualViewState();
}

class _IndividualViewState extends State<_IndividualView>
    with TickerProviderStateMixin {
  final ValueNotifier<Offset> _dragNotifier = ValueNotifier(Offset.zero);
  final ValueNotifier<double> _cardScaleNotifier = ValueNotifier(1.0);
  final ValueNotifier<double> _cardOpacityNotifier = ValueNotifier(1.0);
  late final AnimationController _anim;
  late final AnimationController _hoverAnim;
  Animation<Offset>? _offsetAnim;
  Animation<double>? _scaleAnim;
  Animation<double>? _opacityAnim;
  final ScrollController _filmstripScroll = ScrollController();
  bool _throwing = false;
  bool _showCoach = false;
  bool _quickMoveExpanded = false;
  bool _fullscreenOpen = false;
  double _lastScrolledTo = -1;
  int _lastPrefetchedIndex = -1;

  /// The card flying off after a mark, drawn over the next file's card.
  SessionItem? _outgoing;

  /// One key per card, so a card that flies off keeps its loaded preview.
  final Map<String, GlobalKey> _stageKeys = {};
  GlobalKey _stageKey(String itemId) =>
      _stageKeys.putIfAbsent(itemId, GlobalKey.new);

  ReviewController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController.unbounded(vsync: this)
      ..addListener(_syncCardAnimValues);
    _hoverAnim = AnimationController(
      vsync: this,
      duration: WDurations.page,
      value: 0,
    );
    _checkCoach();
  }

  void _syncCardAnimValues() {
    if (!mounted) return;
    final oa = _offsetAnim;
    if (oa != null) _dragNotifier.value = oa.value;
    final sa = _scaleAnim;
    if (sa != null) _cardScaleNotifier.value = sa.value;
    final opa = _opacityAnim;
    if (opa != null) _cardOpacityNotifier.value = opa.value;
  }

  void _clearCardAnimBindings() {
    _offsetAnim = null;
    _scaleAnim = null;
    _opacityAnim = null;
  }

  void _setQuickMoveExpanded(bool expanded) {
    if (_quickMoveExpanded == expanded) return;
    setState(() => _quickMoveExpanded = expanded);
    final dur = WMotion.duration(context, WDurations.page);
    if (dur <= Duration.zero) {
      _hoverAnim.value = expanded ? 1.0 : 0.0;
    } else {
      _hoverAnim.animateTo(
        expanded ? 1.0 : 0.0,
        duration: dur,
        curve: WCurves.standard,
      );
    }
  }

  Future<void> _checkCoach() async {
    final seen = await c.db.loadSetting('coach_cards_seen');
    if (seen == null && mounted) setState(() => _showCoach = true);
  }

  Future<void> _dismissCoach() async {
    setState(() => _showCoach = false);
    await c.db.saveSetting('coach_cards_seen', 'true');
  }

  @override
  void dispose() {
    _anim.removeListener(_syncCardAnimValues);
    _anim.dispose();
    _hoverAnim.dispose();
    _dragNotifier.dispose();
    _cardScaleNotifier.dispose();
    _cardOpacityNotifier.dispose();
    _filmstripScroll.dispose();
    super.dispose();
  }

  void _syncFilmstrip(int index) {
    const itemExtent = 48.0 + _Filmstrip.gap;
    final start =
        index * itemExtent +
        (c.earlierCount > 0 ? _Filmstrip.earlierWidth + _Filmstrip.gap : 0);
    if (start == _lastScrolledTo) return;
    _lastScrolledTo = start;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_filmstripScroll.hasClients) return;
      final viewport = _filmstripScroll.position.viewportDimension;
      final target = (start - (viewport - itemExtent) / 2).clamp(
        0.0,
        _filmstripScroll.position.maxScrollExtent,
      );
      if (WMotion.reduced(context)) {
        _filmstripScroll.jumpTo(target);
      } else {
        _filmstripScroll.animateTo(
          target,
          duration: WDurations.state,
          curve: WCurves.standard,
        );
      }
    });
  }

  /// Full screen plays its own copy, so the card lets go of its player first:
  /// two decoders on one large video can exhaust the phone's memory.
  Future<void> _openFullscreen(FileEntry file, StorageGateway gateway) async {
    if (_fullscreenOpen) return;
    setState(() => _fullscreenOpen = true);
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => _FullscreenPreviewPage(file: file, gateway: gateway),
      ),
    );
    if (mounted) setState(() => _fullscreenOpen = false);
  }

  void _prefetchNeighbors(int index, StorageGateway gateway) {
    if (index == _lastPrefetchedIndex) return;
    _lastPrefetchedIndex = index;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final items = c.session?.items;
      if (items == null || items.isEmpty) return;
      for (final offset in const [1, 2, -1]) {
        final targetIdx = index + offset;
        if (targetIdx < 0 || targetIdx >= items.length) continue;
        final file = items[targetIdx].file;
        // A video still costs a decoder, so only the next card gets one.
        if (offset != 1 && file.previewCapability == PreviewCapability.video) {
          continue;
        }
        unawaited(PreviewImageCache.prefetch(context, file, gateway));
      }
    });
  }

  Future<void> _decide(
    DecisionType d, {
    QuickMoveFolder? preset,
    double? throwDir,
    bool slideDown = false,
  }) async {
    if (_throwing) return;
    if (_showCoach) _dismissCoach();

    final hasMotionDecision = throwDir != null || slideDown;
    final useSwipeMotion =
        widget.swipeAnimationsEnabled && !WMotion.reduced(context);

    // The next file shows under the card that flies off. On the last file
    // the card flies off first, and then the grid opens.
    final outgoing = hasMotionDecision && !c.atEnd ? c.currentItem : null;
    Future<void>? saved;

    if (hasMotionDecision) {
      _throwing = true;
      _anim.stop();
      _clearCardAnimBindings();
      if (outgoing != null) {
        setState(() => _outgoing = outgoing);
        saved = c.decide(d, preset: preset);
      }
      if (useSwipeMotion) {
        final size = MediaQuery.sizeOf(context);
        final startOffset = _dragNotifier.value;
        if (slideDown) {
          _offsetAnim = Tween<Offset>(
            begin: startOffset,
            end: Offset(startOffset.dx, startOffset.dy + size.height * 0.42),
          ).animate(_anim);
          _scaleAnim = Tween<double>(begin: 1.0, end: 0.72).animate(_anim);
          _opacityAnim = Tween<double>(begin: 1.0, end: 0.0).animate(_anim);
        } else {
          _offsetAnim = Tween<Offset>(
            begin: startOffset,
            end: Offset(throwDir! * size.width * 1.15, startOffset.dy + 24),
          ).animate(_anim);
        }
        _anim.value = 0;
        await _anim.animateTo(
          1,
          duration: const Duration(milliseconds: 180),
          curve: WCurves.standard,
        );
      } else {
        // Reduced motion or Swipe animations OFF: 140ms fade with no travel/scale.
        _opacityAnim = Tween<double>(begin: 1.0, end: 0.0).animate(_anim);
        _anim.value = 0;
        await _anim.animateTo(
          1,
          duration: WDurations.reducedFade,
          curve: WCurves.standard,
        );
      }
      _clearCardAnimBindings();
      _throwing = false;
    }
    if (!mounted) return;

    if (_quickMoveExpanded) _setQuickMoveExpanded(false);
    // The next file shows at once; its card comes back in the same frame.
    saved ??= c.decide(d, preset: preset);
    _dragNotifier.value = Offset.zero;
    _cardScaleNotifier.value = 1.0;
    _cardOpacityNotifier.value = 1.0;
    if (_outgoing != null) {
      setState(() {
        _outgoing = null;
        final keep = c.currentItem?.itemId;
        _stageKeys.removeWhere((id, _) => id != keep);
      });
    }
    await saved;
  }

  void _snapBack(Velocity v) {
    _clearCardAnimBindings();
    final sim = SpringSimulation(
      WhittleSprings.swipeCard,
      0,
      1,
      (v.pixelsPerSecond.dx.abs() / 1200).clamp(0.0, 2.5),
    );
    _offsetAnim = Tween<Offset>(
      begin: _dragNotifier.value,
      end: Offset.zero,
    ).animate(_anim);
    _anim.animateWith(sim);
  }

  Future<void> _addFolder() async {
    final state = WhittleScope.read(context);
    final loc = await state.addLocalFolder();
    if (loc == null || !mounted) return;
    await state.addMovePreset(label: loc.label, location: loc);
    final folder = state.visibleMovePresets
        .where((p) => p.uri == loc.uri)
        .lastOrNull;
    if (folder != null && mounted) {
      await _decide(DecisionType.move, preset: folder, slideDown: true);
    }
  }

  Future<void> _fixBrokenFolder(
    BuildContext context,
    WhittleAppState state,
    QuickMoveFolder folder,
  ) async {
    final canRecreate = folder.uri.startsWith('/');
    final choice = await showWBottomSheet<String>(
      context: context,
      title: 'Folder not found',
      scrollable: false,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            canRecreate
                ? '${folder.displayPath} is unavailable. Recreate it, choose '
                      'a replacement, or remove it from this preset.'
                : '${folder.displayPath} is unavailable. Choose a replacement '
                      'or remove it from this preset.',
            style: WType.body.copyWith(color: WColors.of(ctx).inkMuted),
          ),
          const SizedBox(height: WSpace.md),
          if (canRecreate)
            WListRow(
              leading: const WRowIcon(Symbols.create_new_folder_rounded),
              title: 'Recreate folder',
              subtitle: folder.displayPath,
              onTap: () => Navigator.of(ctx).pop('recreate'),
            ),
          WListRow(
            leading: const WRowIcon(Symbols.folder_open_rounded),
            title: 'Choose a new folder',
            onTap: () => Navigator.of(ctx).pop('pick'),
          ),
          WListRow(
            leading: const WRowIcon(Symbols.delete_rounded),
            title: 'Remove from preset',
            onTap: () => Navigator.of(ctx).pop('remove'),
          ),
        ],
      ),
    );
    if (!context.mounted || choice == null) return;
    if (choice == 'recreate') {
      final res = await state.gateway.recreateFolder(folder.uri);
      if (!context.mounted) return;
      if (res.isSuccess) {
        await state.updateMovePreset(folder.copyWith(isAvailable: true));
        if (context.mounted) {
          showWSnackbar(context, 'Recreated ${folder.label}.');
        }
      } else {
        showWSnackbar(context, res.message ?? 'Could not recreate folder.');
      }
    } else if (choice == 'pick') {
      final picked = await state.addLocalFolder();
      if (picked != null) {
        await state.updateMovePreset(
          folder.copyWith(
            uri: picked.uri,
            displayPath: picked.displayPath,
            isAvailable: true,
          ),
        );
      }
    } else if (choice == 'remove') {
      await state.deleteMovePreset(folder.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = WColors.of(context);
    final state = WhittleScope.of(context);
    final item = c.currentItem;
    if (item == null) {
      return _NothingLeft(controller: c, onReview: widget.onProceed);
    }
    _syncFilmstrip(c.currentIndex);
    _prefetchNeighbors(c.currentIndex, state.gateway);

    final file = item.file;
    final outgoing = _outgoing;
    // Hidden, so a video in it lets go of its player for the next card.
    final outgoingStage = outgoing == null || outgoing.itemId == item.itemId
        ? null
        : RepaintBoundary(
            child: _PreviewStage(
              key: _stageKey(outgoing.itemId),
              item: outgoing,
              gateway: state.gateway,
              isActive: false,
              onFullscreen: () {},
            ),
          );
    final reduced = WMotion.reduced(context);
    final allowCardVerticalSwipe =
        file.previewCapability != PreviewCapability.textExcerpt;
    final activePreset = state.activeQuickMovePreset;
    final allPresets = state.quickMovePresets;
    final pinned = activePreset?.pinnedFolders ?? const <QuickMoveFolder>[];
    final overflow = activePreset?.overflowFolders ?? const <QuickMoveFolder>[];
    final hasPinned = pinned.isNotEmpty;
    final showBottomProceed = !widget.proceedInTopBar;

    // Exact collapsed dock height so action buttons never shift when Quick Move
    // expands and empty presets place the pullbar directly above Proceed.
    final collapsedDockH = switch ((hasPinned, showBottomProceed)) {
      (true, true) => 124.0,
      (true, false) => 74.0,
      (false, true) => 62.0,
      (false, false) => 34.0,
    };
    final actionRowBottom = collapsedDockH + WSpace.xs;
    // Fits the 48dp Undo and Skip circles with their labels at 1.5x text.
    const actionRowHeight = 76.0;
    // Resting preview bottom extends behind the top ~1/3 of the 60dp buttons.
    final restingPreviewBottom = actionRowBottom + actionRowHeight / 2 + 10;

    void handleVerticalDragEnd(DragEndDetails details) {
      final vy = details.primaryVelocity ?? 0;
      if (!_quickMoveExpanded && vy < -220) {
        _setQuickMoveExpanded(true);
      } else if (_quickMoveExpanded && vy > 220) {
        _setQuickMoveExpanded(false);
      }
    }

    Widget buildActionRow() => Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        _DockButton(
          size: 60,
          icon: Symbols.delete_rounded,
          label: 'Discard',
          showLabel: false,
          fg: colors.onDiscard,
          bg: colors.discard,
          outline: colors.border,
          ring: colors.paper,
          onTap: () => _decide(DecisionType.discard, throwDir: -1),
        ),
        _DockButton(
          size: 48,
          icon: Symbols.undo_rounded,
          label: 'Undo',
          showLabel: true,
          fg: c.canUndo ? colors.ink : colors.inkSubtle,
          bg: c.canUndo ? colors.sunken : colors.hairline,
          labelColor: c.canUndo ? colors.inkMuted : colors.inkSubtle,
          outline: colors.border,
          ring: colors.paper,
          onTap: c.canUndo ? c.undo : null,
        ),
        _DockButton(
          size: 48,
          icon: Symbols.skip_next_rounded,
          label: 'Skip',
          showLabel: true,
          fg: colors.ink,
          bg: colors.sunken,
          outline: colors.border,
          ring: colors.paper,
          onTap: () => _decide(DecisionType.unmarked),
        ),
        _DockButton(
          size: 60,
          icon: Symbols.check_rounded,
          label: 'Keep',
          showLabel: false,
          fg: colors.onKeep,
          bg: colors.keep,
          outline: colors.border,
          ring: colors.paper,
          onTap: () => _decide(DecisionType.keep, throwDir: 1),
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final bodyH = constraints.maxHeight;
        // A phone on its side has too little height for the buttons below the
        // preview. They go to its right instead, at the width of a phone.
        final side = constraints.maxWidth > constraints.maxHeight && bodyH < 520
            ? (constraints.maxWidth * 0.45).clamp(320.0, 420.0)
            : 0.0;
        final restingTop = 56.0;
        final previewBottom = side > 0 ? WSpace.sm : restingPreviewBottom;
        final restingHeight = (bodyH - restingTop - previewBottom).clamp(
          160.0,
          bodyH,
        );
        // Estimate expanded Quick Move height so the lifted preview rests
        // cleanly just above the top edge of the expanded drawer.
        final expandedExtra = hasPinned
            ? (overflow.isNotEmpty ? 132.0 : 92.0)
            : 120.0;
        final expandedDockTop = collapsedDockH + expandedExtra;
        final availableAboveDock = (bodyH - 8.0 - expandedDockTop - 12.0).clamp(
          120.0,
          restingHeight,
        );
        final hoverScale = (availableAboveDock / restingHeight).clamp(
          0.66,
          0.92,
        );
        // Beside the dock, the preview does not need to make room for it.
        final liftY = side > 0 ? 0.0 : (restingTop - 8.0).clamp(0.0, 48.0);
        final liftScale = side > 0 ? 1.0 : hoverScale;

        return Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.none,
          children: [
            // 1. Stationary Top Thumbnail Filmstrip
            Positioned(
              left: 0,
              right: side,
              top: 0,
              height: 52,
              child: _Filmstrip(
                items: c.session!.items,
                currentIndex: c.currentIndex,
                gateway: state.gateway,
                scrollController: _filmstripScroll,
                onSelect: c.jumpToIndex,
                earlierCount: c.earlierCount,
                onShowEarlier: c.showEarlier,
              ),
            ),

            // 2. Stationary 4-Button Action Row, behind the scrim while Quick
            // Move is open or opening.
            if (_quickMoveExpanded)
              Positioned(
                left: side > 0
                    ? constraints.maxWidth - side + WSpace.gutter
                    : WSpace.gutter,
                right: WSpace.gutter,
                bottom: actionRowBottom,
                height: actionRowHeight,
                child: buildActionRow(),
              ),

            // 3. Animated Backdrop Scrim (covers Filmstrip & stationary buttons)
            Positioned.fill(
              child: AnimatedBuilder(
                animation: _hoverAnim,
                builder: (context, child) {
                  final t = _hoverAnim.value;
                  if (t <= 0.001) return const SizedBox.shrink();
                  return GestureDetector(
                    onTap: () => _setQuickMoveExpanded(false),
                    onVerticalDragEnd: handleVerticalDragEnd,
                    child: Opacity(opacity: t, child: child),
                  );
                },
                child: ColoredBox(color: colors.scrim),
              ),
            ),

            // 4. Unified Info Strip + Preview Card (above scrim; lifts via GPU transform only)
            Positioned(
              key: const ValueKey('preview_hover_layer'),
              left: WSpace.gutter,
              right: side + WSpace.gutter,
              top: restingTop,
              bottom: previewBottom,
              child: AnimatedBuilder(
                animation: _hoverAnim,
                builder: (context, child) {
                  final t = _hoverAnim.value;
                  final dy = reduced ? 0.0 : -liftY * t;
                  final sc = reduced ? 1.0 : lerpDouble(1.0, liftScale, t)!;
                  return Transform.translate(
                    offset: Offset(0, dy),
                    child: Transform.scale(
                      scale: sc,
                      alignment: Alignment.topCenter,
                      child: child,
                    ),
                  );
                },
                child: Column(
                  children: [
                    // Info strip always accepts vertical swipe-up/down even for scrolling text.
                    GestureDetector(
                      onVerticalDragEnd: handleVerticalDragEnd,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: WSpace.xs),
                        child: _UnifiedInfoStrip(
                          file: file,
                          currentIndex: c.currentIndex,
                          totalCount: c.length,
                          onTap: () => showFileInfoSheet(context, file),
                        ),
                      ),
                    ),
                    Expanded(
                      child: GestureDetector(
                        onHorizontalDragUpdate: (d) {
                          if (_throwing) return;
                          _anim.stop();
                          _clearCardAnimBindings();
                          final cur = _dragNotifier.value;
                          _dragNotifier.value = Offset(
                            cur.dx + d.delta.dx,
                            cur.dy + d.delta.dy * 0.2,
                          );
                        },
                        onHorizontalDragEnd: (d) {
                          if (_throwing) return;
                          final vx = d.velocity.pixelsPerSecond.dx;
                          final dx = _dragNotifier.value.dx;
                          if (dx < -95 || vx < -650) {
                            HapticFeedback.lightImpact();
                            _decide(DecisionType.discard, throwDir: -1);
                          } else if (dx > 95 || vx > 650) {
                            HapticFeedback.lightImpact();
                            _decide(DecisionType.keep, throwDir: 1);
                          } else {
                            _snapBack(d.velocity);
                          }
                        },
                        onVerticalDragEnd: allowCardVerticalSwipe
                            ? handleVerticalDragEnd
                            : null,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            AnimatedBuilder(
                              animation: Listenable.merge([
                                _dragNotifier,
                                _cardScaleNotifier,
                                _cardOpacityNotifier,
                              ]),
                              builder: (context, previewChild) {
                                final drag = _dragNotifier.value;
                                final sc = _cardScaleNotifier.value;
                                final op = _cardOpacityNotifier.value;
                                final progress = (drag.dx / 130).clamp(
                                  -1.0,
                                  1.0,
                                );
                                final suppressTravel =
                                    reduced || !widget.swipeAnimationsEnabled;
                                Widget moved(Widget? card) => Opacity(
                                  opacity: op.clamp(0.0, 1.0),
                                  child: Transform.translate(
                                    offset: suppressTravel ? Offset.zero : drag,
                                    child: Transform.scale(
                                      scale: suppressTravel ? 1.0 : sc,
                                      child: Transform.rotate(
                                        angle: suppressTravel
                                            ? 0
                                            : progress * 0.08,
                                        child: card,
                                      ),
                                    ),
                                  ),
                                );
                                final badge = progress.abs() > 0.1
                                    ? Positioned(
                                        top: WSpace.md,
                                        left: progress > 0 ? WSpace.md : null,
                                        right: progress < 0 ? WSpace.md : null,
                                        child: Opacity(
                                          opacity:
                                              ((progress.abs() - 0.1) / 0.6)
                                                  .clamp(0.0, 1.0),
                                          child: WDecisionBadge(
                                            decision: progress < 0
                                                ? WDecision.discard
                                                : WDecision.keep,
                                          ),
                                        ),
                                      )
                                    : null;
                                return Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    // While a card flies off, the next one
                                    // waits at rest underneath, and the
                                    // label goes with the card it is about.
                                    if (outgoingStage != null) ...[
                                      ?previewChild,
                                      moved(
                                        Stack(
                                          fit: StackFit.expand,
                                          children: [outgoingStage, ?badge],
                                        ),
                                      ),
                                    ] else ...[
                                      moved(previewChild),
                                      ?badge,
                                    ],
                                  ],
                                );
                              },
                              child: RepaintBoundary(
                                child: _PreviewStage(
                                  key: _stageKey(item.itemId),
                                  item: item,
                                  gateway: state.gateway,
                                  isActive: !_fullscreenOpen && !widget.covered,
                                  onFullscreen: () =>
                                      _openFullscreen(file, state.gateway),
                                ),
                              ),
                            ),
                            if (_showCoach)
                              Positioned.fill(
                                child: _CoachMark(onDismiss: _dismissCoach),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // 5. Stationary 4-Button Action Row, in front of the resting
            // preview edge. It comes forward as soon as Quick Move starts to
            // close, so the closing dock uncovers it as it will stay.
            if (!_quickMoveExpanded)
              Positioned(
                left: side > 0
                    ? constraints.maxWidth - side + WSpace.gutter
                    : WSpace.gutter,
                right: WSpace.gutter,
                bottom: actionRowBottom,
                height: actionRowHeight,
                child: buildActionRow(),
              ),

            // 6. Anchored Quick Move Dock (smooth AnimatedSize expand/retract)
            Positioned(
              left: side > 0 ? constraints.maxWidth - side : 0,
              right: 0,
              bottom: 0,
              child: _QuickMoveDock(
                item: item,
                activePreset: activePreset,
                allPresets: allPresets,
                expanded: _quickMoveExpanded,
                proceedInTopBar: widget.proceedInTopBar,
                pendingCount: c.markedCount,
                onToggleExpand: () =>
                    _setQuickMoveExpanded(!_quickMoveExpanded),
                onSelectPreset: state.selectQuickMovePreset,
                onMoveFolder: (f) =>
                    _decide(DecisionType.move, preset: f, slideDown: true),
                onBrokenFolder: (f) => _fixBrokenFolder(context, state, f),
                onAddFolder: _addFolder,
                onManagePresets: () {
                  _setQuickMoveExpanded(false);
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const QuickMoveScreen(),
                    ),
                  );
                },
                onProceed: widget.onProceed,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Filmstrip extends StatelessWidget {
  const _Filmstrip({
    required this.items,
    required this.currentIndex,
    required this.gateway,
    required this.scrollController,
    required this.onSelect,
    required this.earlierCount,
    required this.onShowEarlier,
  });

  static const double gap = 6;

  /// The same for any count, so the strip knows where each file is.
  static const double earlierWidth = 72;

  final List<SessionItem> items;
  final int currentIndex;
  final StorageGateway gateway;
  final ScrollController scrollController;
  final ValueChanged<int> onSelect;

  /// Files reviewed before this visit. The strip starts with the way to them.
  final int earlierCount;
  final VoidCallback onShowEarlier;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final lead = earlierCount > 0 ? 1 : 0;
    return SizedBox(
      height: 52,
      child: ListView.separated(
        controller: scrollController,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(
          horizontal: WSpace.gutter,
          vertical: 2,
        ),
        itemCount: items.length + lead,
        separatorBuilder: (_, _) => const SizedBox(width: gap),
        itemBuilder: (context, position) {
          final i = position - lead;
          if (i < 0) {
            return _EarlierButton(count: earlierCount, onTap: onShowEarlier);
          }
          final item = items[i];
          final active = i == currentIndex;
          final decision = wDecisionOf(item.decision);
          final unavailable =
              !item.applied &&
              item.executionStatus == ExecutionStatus.unavailable;
          return Semantics(
            button: true,
            selected: active,
            label: 'Item ${i + 1} of ${items.length}, ${item.file.name}',
            child: GestureDetector(
              onTap: () => onSelect(i),
              child: Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  borderRadius: WRadius.smAll,
                  border: Border.all(
                    color: active ? c.warning : Colors.transparent,
                    width: 2,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(WRadius.sm - 2),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Opacity(
                        opacity:
                            (item.decision == DecisionType.discard ||
                                unavailable)
                            ? 0.5
                            : 1.0,
                        child: FileThumbnail(
                          entry: item.file,
                          gateway: gateway,
                          size: 48,
                          borderRadius: 0,
                        ),
                      ),
                      if (unavailable)
                        Positioned(
                          top: 2,
                          right: 2,
                          child: _CornerMiniIcon(
                            icon: Symbols.warning_rounded,
                            bg: c.warning,
                            fg: c.onInk,
                          ),
                        )
                      else if (decision != null)
                        Positioned(
                          top: 2,
                          right: 2,
                          child: _CornerMiniIcon(
                            icon: wDecisionIcon(decision),
                            bg: c.decision(decision),
                            fg: c.onDecision(decision),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _EarlierButton extends StatelessWidget {
  const _EarlierButton({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Semantics(
      button: true,
      label: 'Show $count reviewed',
      excludeSemantics: true,
      onTap: onTap,
      child: WPressable(
        borderRadius: WRadius.smAll,
        onTap: onTap,
        child: Container(
          width: _Filmstrip.earlierWidth,
          height: 48,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: WSpace.xs),
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: WRadius.smAll,
            border: Border.all(color: c.hairline),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Symbols.visibility_rounded,
                  size: WSize.iconSmall,
                  color: c.ink,
                ),
                const SizedBox(width: WSpace.xxs),
                Text(
                  formatCount(count),
                  style: WType.figures(WType.label).copyWith(color: c.ink),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CornerMiniIcon extends StatelessWidget {
  const _CornerMiniIcon({
    required this.icon,
    required this.bg,
    required this.fg,
  });

  final IconData icon;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 16,
      height: 16,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Icon(icon, size: 11, color: fg, fill: 1),
    );
  }
}

class _UnifiedInfoStrip extends StatelessWidget {
  const _UnifiedInfoStrip({
    required this.file,
    required this.currentIndex,
    required this.totalCount,
    required this.onTap,
  });

  final FileEntry file;
  final int currentIndex;
  final int totalCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final compactPath = formatReviewStripPath(
      file.parentPath,
      file.name,
      maxChars: 28,
    );
    return Semantics(
      button: true,
      label:
          '${file.name}, ${formatBytes(file.sizeBytes)}, '
          '${file.displayExtension}, ${currentIndex + 1} of $totalCount',
      hint: 'Tap for full file information',
      child: WPressable(
        borderRadius: WRadius.mdAll,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: WSpace.sm,
            vertical: WSpace.xs,
          ),
          decoration: BoxDecoration(
            color: c.sunken,
            borderRadius: WRadius.mdAll,
            border: Border.all(color: c.hairline),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  compactPath,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: WType.caption.copyWith(
                    color: c.ink,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: WSpace.xs),
              Text(
                formatBytes(file.sizeBytes),
                style: WType.figures(WType.caption).copyWith(color: c.inkMuted),
              ),
              const SizedBox(width: WSpace.xs),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: WRadius.smAll,
                  border: Border.all(color: c.hairline),
                ),
                child: Text(
                  file.displayExtension,
                  style: WType.caption.copyWith(
                    color: c.ink,
                    fontWeight: FontWeight.w600,
                    fontSize: 11,
                  ),
                ),
              ),
              const SizedBox(width: WSpace.xs),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: WRadius.smAll,
                  border: Border.all(color: c.hairline),
                ),
                child: Text(
                  '${currentIndex + 1}/$totalCount',
                  style: WType.figures(WType.caption).copyWith(
                    color: c.ink,
                    fontWeight: FontWeight.w600,
                    fontSize: 11,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PreviewStage extends StatelessWidget {
  const _PreviewStage({
    super.key,
    required this.item,
    required this.gateway,
    required this.isActive,
    required this.onFullscreen,
  });

  final SessionItem item;
  final StorageGateway gateway;
  final bool isActive;
  final VoidCallback onFullscreen;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final file = item.file;
    final decision = wDecisionOf(item.decision);
    return Container(
      decoration: BoxDecoration(
        color: c.sunken,
        borderRadius: WRadius.lgAll,
        border: Border.all(color: c.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Bottom padding keeps BoxFit.contain media clear of the 1/3 overlapping
          // circular action buttons while the preview surface extends beneath them.
          FilePreviewSurface(
            file: file,
            gateway: gateway,
            contentPadding: const EdgeInsets.only(bottom: 14),
            isActive: isActive,
            onRequestFullscreen: onFullscreen,
            onOpenWith: () => gateway.openWith(file),
          ),
          if (decision != null)
            Positioned(
              top: WSpace.sm,
              left: WSpace.sm,
              child: WDecisionBadge(
                decision: decision,
                destination: item.destinationLabel,
                applied: item.applied,
              ),
            ),
        ],
      ),
    );
  }
}

class _FullscreenPreviewPage extends StatelessWidget {
  const _FullscreenPreviewPage({required this.file, required this.gateway});

  final FileEntry file;
  final StorageGateway gateway;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            FilePreviewSurface(
              file: file,
              gateway: gateway,
              interactive: true,
              onOpenWith: () => gateway.openWith(file),
            ),
            Positioned(
              top: WSpace.xs,
              left: WSpace.xs,
              child: Material(
                color: Colors.black.withValues(alpha: 0.6),
                shape: const CircleBorder(),
                child: IconButton(
                  tooltip: 'Close full screen',
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Symbols.close_rounded, color: Colors.white),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickMoveDock extends StatelessWidget {
  const _QuickMoveDock({
    required this.item,
    required this.activePreset,
    required this.allPresets,
    required this.expanded,
    required this.proceedInTopBar,
    required this.pendingCount,
    required this.onToggleExpand,
    required this.onSelectPreset,
    required this.onMoveFolder,
    required this.onBrokenFolder,
    required this.onAddFolder,
    required this.onManagePresets,
    required this.onProceed,
  });

  final SessionItem item;
  final QuickMovePreset? activePreset;
  final List<QuickMovePreset> allPresets;
  final bool expanded;
  final bool proceedInTopBar;
  final int pendingCount;
  final VoidCallback onToggleExpand;
  final ValueChanged<String> onSelectPreset;
  final ValueChanged<QuickMoveFolder> onMoveFolder;
  final ValueChanged<QuickMoveFolder> onBrokenFolder;
  final VoidCallback onAddFolder;
  final VoidCallback onManagePresets;
  final VoidCallback onProceed;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final pinned = activePreset?.pinnedFolders ?? const <QuickMoveFolder>[];
    final overflow = activePreset?.overflowFolders ?? const <QuickMoveFolder>[];

    return GestureDetector(
      onVerticalDragEnd: (details) {
        final vy = details.primaryVelocity ?? 0;
        if (!expanded && vy < -180) {
          onToggleExpand();
        } else if (expanded && vy > 180) {
          onToggleExpand();
        }
      },
      child: AnimatedContainer(
        duration: WMotion.duration(context, WDurations.page),
        curve: WCurves.standard,
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: expanded
              ? const BorderRadius.vertical(top: Radius.circular(WRadius.lg))
              : BorderRadius.zero,
          border: Border(top: BorderSide(color: c.hairline)),
        ),
        padding: const EdgeInsets.fromLTRB(
          WSpace.sm,
          WSpace.xs,
          WSpace.sm,
          WSpace.sm,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Pull-up / Collapse handle (sits directly above Proceed when empty)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onToggleExpand,
              child: Padding(
                padding: EdgeInsets.only(
                  bottom: (pinned.isEmpty && !expanded)
                      ? WSpace.xxs
                      : WSpace.xs,
                ),
                child: Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: c.border,
                      borderRadius: WRadius.pillAll,
                    ),
                  ),
                ),
              ),
            ),
            // Animated expand/retract section: Preset switcher + overflow or Add button
            AnimatedSize(
              duration: WMotion.duration(context, WDurations.page),
              curve: WCurves.standard,
              alignment: Alignment.bottomCenter,
              child: AnimatedOpacity(
                duration: WMotion.duration(context, WDurations.state),
                opacity: expanded ? 1.0 : 0.0,
                child: expanded
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: SizedBox(
                                  height: 36,
                                  child: ListView.separated(
                                    scrollDirection: Axis.horizontal,
                                    itemCount: allPresets.length,
                                    separatorBuilder: (_, _) =>
                                        const SizedBox(width: WSpace.xs),
                                    itemBuilder: (_, i) {
                                      final p = allPresets[i];
                                      return WChip(
                                        label: p.name,
                                        selected: p.id == activePreset?.id,
                                        onTap: () => onSelectPreset(p.id),
                                      );
                                    },
                                  ),
                                ),
                              ),
                              const SizedBox(width: WSpace.xs),
                              WButton.text(
                                label: 'Manage',
                                onPressed: onManagePresets,
                              ),
                            ],
                          ),
                          const SizedBox(height: WSpace.xs),
                          if (pinned.isEmpty)
                            WButton.secondary(
                              label: 'Add Quick Move folder',
                              icon: Symbols.create_new_folder_rounded,
                              expand: true,
                              onPressed: onAddFolder,
                            )
                          else if (overflow.isNotEmpty)
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 160),
                              child: GridView.builder(
                                shrinkWrap: true,
                                gridDelegate:
                                    const SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount:
                                          QuickMovePreset.pinnedCount,
                                      crossAxisSpacing: 6,
                                      mainAxisSpacing: 6,
                                      childAspectRatio: 2.2,
                                    ),
                                itemCount: overflow.length,
                                itemBuilder: (_, i) => _FolderTileButton(
                                  folder: overflow[i],
                                  selected:
                                      item.decision == DecisionType.move &&
                                      item.destinationPresetId ==
                                          overflow[i].id,
                                  onTap: overflow[i].isAvailable
                                      ? () => onMoveFolder(overflow[i])
                                      : () => onBrokenFolder(overflow[i]),
                                ),
                              ),
                            )
                          else
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: WSpace.xs,
                              ),
                              child: Text(
                                activePreset == null
                                    ? 'Add Quick Move folders to sort in one tap.'
                                    : 'All folders in ${activePreset!.name} are pinned below.',
                                textAlign: TextAlign.center,
                                style: WType.caption.copyWith(
                                  color: c.inkMuted,
                                ),
                              ),
                            ),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: WSpace.xs,
                            ),
                            child: Container(height: 1, color: c.hairline),
                          ),
                        ],
                      )
                    : const SizedBox(width: double.infinity, height: 0),
              ),
            ),
            // Anchored 4-column Pinned Row (omitted when preset has no folders)
            if (pinned.isNotEmpty) ...[
              Row(
                children: [
                  for (var i = 0; i < QuickMovePreset.pinnedCount; i++) ...[
                    if (i > 0) const SizedBox(width: 6),
                    Expanded(
                      child: i < pinned.length
                          ? _FolderTileButton(
                              folder: pinned[i],
                              selected:
                                  item.decision == DecisionType.move &&
                                  item.destinationPresetId == pinned[i].id,
                              onTap: pinned[i].isAvailable
                                  ? () => onMoveFolder(pinned[i])
                                  : () => onBrokenFolder(pinned[i]),
                            )
                          : (i == pinned.length
                                ? _AddSlotButton(onTap: onAddFolder)
                                : const SizedBox.shrink()),
                    ),
                  ],
                ],
              ),
              if (!proceedInTopBar) ...[
                const SizedBox(height: WSpace.sm),
                Container(height: 1, color: c.hairline),
                const SizedBox(height: WSpace.xs),
              ],
            ],
            // PROCEED footer (when not in top bar; sits right under pullbar if empty)
            if (!proceedInTopBar)
              Row(
                children: [
                  // Takes the free space, so Proceed stays at the end.
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: WPressable(
                        borderRadius: WRadius.smAll,
                        onTap: onToggleExpand,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: WSpace.xs,
                            vertical: WSpace.xxs,
                          ),
                          child: Text(
                            expanded
                                ? 'Collapse'
                                : activePreset == null
                                ? 'Quick Move'
                                : pinned.isEmpty
                                ? activePreset!.name
                                : overflow.isEmpty
                                ? activePreset!.name
                                : '${activePreset!.name} (+${overflow.length})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: WType.caption.copyWith(color: c.inkMuted),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: WSpace.xs),
                  _ProceedPill(
                    pendingCount: pendingCount,
                    onProceed: onProceed,
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _FolderTileButton extends StatelessWidget {
  const _FolderTileButton({
    required this.folder,
    required this.selected,
    required this.onTap,
  });

  final QuickMoveFolder folder;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final broken = !folder.isAvailable;
    final bg = broken
        ? c.warningTint
        : selected
        ? c.moveTint
        : c.sunken;
    final border = broken
        ? c.warning
        : selected
        ? c.move
        : c.hairline;
    final fg = broken
        ? c.warning
        : selected
        ? c.move
        : c.ink;

    return WPressable(
      borderRadius: WRadius.smAll,
      onTap: onTap,
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: WRadius.smAll,
          border: Border.all(color: border),
        ),
        child: Text(
          broken ? '! ${folder.label}' : folder.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: WType.caption.copyWith(
            color: fg,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _AddSlotButton extends StatelessWidget {
  const _AddSlotButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return WPressable(
      borderRadius: WRadius.smAll,
      onTap: onTap,
      child: Container(
        height: 36,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: c.paper,
          borderRadius: WRadius.smAll,
          border: Border.all(color: c.hairline),
        ),
        child: Icon(Symbols.add_rounded, size: 18, color: c.inkMuted),
      ),
    );
  }
}

class _DockButton extends StatelessWidget {
  const _DockButton({
    required this.size,
    required this.icon,
    required this.label,
    required this.showLabel,
    required this.fg,
    required this.bg,
    required this.outline,
    required this.ring,
    this.labelColor,
    required this.onTap,
  });

  final double size;
  final IconData icon;
  final String label;
  final bool showLabel;
  final Color fg;
  final Color bg;
  final Color outline;
  final Color ring;
  final Color? labelColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final circle = Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(color: ring, shape: BoxShape.circle),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: bg,
          shape: BoxShape.circle,
          border: Border.all(color: outline, width: 1.5),
        ),
        child: Icon(icon, color: fg, size: size * 0.44),
      ),
    );
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: WPressable(
        borderRadius: WRadius.pillAll,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: WSize.target,
            minHeight: WSize.target,
          ),
          child: Center(
            child: showLabel
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      circle,
                      const SizedBox(height: 3),
                      Text(
                        label,
                        // The row of buttons has a fixed height.
                        textScaler: MediaQuery.textScalerOf(context)
                            .clamp(maxScaleFactor: 1.5),
                        style: WType.caption.copyWith(
                          height: 1.0,
                          color: labelColor ?? c.inkMuted,
                        ),
                      ),
                    ],
                  )
                : circle,
          ),
        ),
      ),
    );
  }
}

class _CoachMark extends StatelessWidget {
  const _CoachMark({required this.onDismiss});

  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return GestureDetector(
      onTap: onDismiss,
      child: Container(
        decoration: BoxDecoration(color: c.scrim, borderRadius: WRadius.lgAll),
        alignment: Alignment.center,
        padding: const EdgeInsets.all(WSpace.lg),
        child: WCard(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const WDecisionBadge(decision: WDecision.discard),
                  Icon(Symbols.swipe_rounded, color: c.ink),
                  const WDecisionBadge(decision: WDecision.keep),
                ],
              ),
              const SizedBox(height: WSpace.sm),
              Text(
                'Swipe left to discard, right to keep. '
                'Nothing is deleted until you apply.',
                textAlign: TextAlign.center,
                style: WType.body.copyWith(color: c.ink),
              ),
              const SizedBox(height: WSpace.md),
              WButton.primary(label: 'Got it', onPressed: onDismiss),
            ],
          ),
        ),
      ),
    );
  }
}
