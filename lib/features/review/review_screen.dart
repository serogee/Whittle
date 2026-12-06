import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../data/storage_gateway.dart';
import '../../design/design.dart';
import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../state/review_controller.dart';
import '../../state/whittle_app_state.dart';
import '../../theme/whittle_motion.dart';
import '../../widgets/file_preview_surface.dart';
import '../../widgets/file_thumbnail.dart';
import '../files/file_preview_screen.dart';
import 'final_review_screen.dart';

WDecision? wDecisionOf(DecisionType d) => switch (d) {
  DecisionType.discard => WDecision.discard,
  DecisionType.keep => WDecision.keep,
  DecisionType.move => WDecision.move,
  DecisionType.unmarked => null,
};

/// Reviewing one session: a grid to mark many files fast, and cards to look
/// at one file at a time. Both share one controller, so switching views
/// never loses a decision.
class ReviewScreen extends StatefulWidget {
  const ReviewScreen({
    super.key,
    required this.sessionId,
    this.initialMode = ReviewMode.grid,
  });

  final String sessionId;
  final ReviewMode initialMode;

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  ReviewController? _controller;
  final ScrollController _gridScroll = ScrollController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) return;
    final state = WhittleScope.read(context);
    _controller = ReviewController(
      sessionId: widget.sessionId,
      db: state.db,
      engine: state.sessionEngine,
      initialMode: widget.initialMode,
    )..addListener(_onChange);
    _controller!.load();
  }

  @override
  void dispose() {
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
    // Coming back from the cards, bring the file you were on into view.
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
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FinalReviewScreen(sessionId: c.sessionId),
      ),
    );
    await c.reload();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller!;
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
        final inCards = controller.mode == ReviewMode.cards;
        return PopScope(
          // Back from the cards returns to the grid, not out of the session.
          canPop: !inCards,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && inCards) controller.setMode(ReviewMode.grid);
          },
          child: Scaffold(
            backgroundColor: colors.paper,
            body: SafeArea(
              child: Column(
                children: [
                  _TopBar(controller: controller, session: session),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      WSpace.gutter,
                      WSpace.xxs,
                      WSpace.gutter,
                      0,
                    ),
                    child: WSegmented<ReviewMode>(
                      expand: true,
                      segments: const [
                        WSegment(
                          value: ReviewMode.grid,
                          label: 'Grid',
                          icon: Symbols.grid_view_rounded,
                        ),
                        WSegment(
                          value: ReviewMode.cards,
                          label: 'One by one',
                          icon: Symbols.view_carousel_rounded,
                        ),
                      ],
                      selected: controller.mode,
                      onChanged: controller.setMode,
                    ),
                  ),
                  _RunningTotal(controller: controller),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: WMotion.duration(context, WDurations.state),
                      switchInCurve: WCurves.standard,
                      switchOutCurve: WCurves.standard,
                      child: inCards
                          ? _CardsView(
                              key: const ValueKey('cards'),
                              controller: controller,
                            )
                          : _GridView(
                              key: const ValueKey('grid'),
                              controller: controller,
                              scroll: _gridScroll,
                            ),
                    ),
                  ),
                  if (!inCards)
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
  const _TopBar({required this.controller, required this.session});

  final ReviewController controller;
  final CleanupSession session;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final undoCount = session.activeUndoCount;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WSpace.xxs,
        WSpace.xxs,
        WSpace.xxs,
        WSpace.xxs,
      ),
      child: Row(
        children: [
          WIconButton(
            icon: Symbols.arrow_back_rounded,
            tooltip: controller.mode == ReviewMode.cards
                ? 'Back to grid'
                : 'Save and exit',
            onPressed: () => Navigator.of(context).maybePop(),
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
                  controller.mode == ReviewMode.cards
                      ? '${controller.currentIndex + 1} of ${controller.length}'
                      : '${controller.reviewedCount} of '
                            '${controller.length} reviewed',
                  style: WType.figures(WType.caption)
                      .copyWith(color: c.inkMuted),
                ),
              ],
            ),
          ),
          WIconButton(
            icon: Symbols.undo_rounded,
            tooltip: undoCount > 0 ? 'Undo ($undoCount)' : 'Nothing to undo',
            badge: undoCount > 0 ? undoCount : null,
            onPressed: undoCount > 0 ? controller.undo : null,
          ),
        ],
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
        : 'Freeing ${formatBytes(controller.discardBytes)} · '
              '$n to discard';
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

// ---------------------------------------------------------------- Grid

class _GridView extends StatelessWidget {
  const _GridView({super.key, required this.controller, required this.scroll});

  final ReviewController controller;
  final ScrollController scroll;

  @override
  Widget build(BuildContext context) {
    final state = WhittleScope.of(context);
    final items = controller.session!.items;
    final cols = state.settings.galleryDensity.columns;
    if (items.isEmpty) {
      return const WEmptyState(message: 'No files in this session.');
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
    final dur = WMotion.duration(context, WDurations.state);
    final visual = _isVisual(item.file);
    final label = [
      item.file.name,
      formatBytes(item.file.sizeBytes),
      if (decision != null) wDecisionLabel(decision),
      if (item.applied) 'done',
    ].join(', ');

    return Semantics(
      button: true,
      label: label,
      hint: 'Tap to change the mark. Hold to open.',
      onTap: item.applied ? null : onTap,
      onLongPress: onLongPress,
      excludeSemantics: true,
      child: WPressable(
        borderRadius: WRadius.mdAll,
        onTap: item.applied ? null : onTap,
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
              // A discarded file shrinks into its tinted cell and dims.
              AnimatedPadding(
                duration: dur,
                curve: WCurves.standard,
                padding: EdgeInsets.all(discard ? 8 : 0),
                child: AnimatedOpacity(
                  duration: dur,
                  opacity: discard ? 0.6 : 1,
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
              if (decision != null)
                Positioned(
                  top: 6,
                  right: 6,
                  child: WDecisionBadge(
                    decision: decision,
                    destination: item.destinationLabel,
                    compact: true,
                  ),
                ),
              if (item.applied)
                Positioned(
                  top: 6,
                  left: 6,
                  child: _Pill(text: 'Done', color: c.ink, onColor: c.onInk),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Non-visual files: the name matters more than a picture.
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
    return _Pill(text: formatBytes(bytes), color: c.scrim, onColor: c.onInk);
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
          WButton.primary(
            label: 'Review',
            icon: Symbols.checklist_rounded,
            onPressed: onReview,
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- Cards

class _CardsView extends StatefulWidget {
  const _CardsView({super.key, required this.controller});

  final ReviewController controller;

  @override
  State<_CardsView> createState() => _CardsViewState();
}

class _CardsViewState extends State<_CardsView>
    with SingleTickerProviderStateMixin {
  Offset _drag = Offset.zero;
  late final AnimationController _anim;
  Animation<Offset>? _offsetAnim;
  bool _throwing = false;
  bool _showCoach = false;

  ReviewController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController.unbounded(vsync: this)
      ..addListener(() {
        final a = _offsetAnim;
        if (a != null && mounted) setState(() => _drag = a.value);
      });
    _checkCoach();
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
    _anim.dispose();
    super.dispose();
  }

  Future<void> _decide(
    DecisionType d, {
    MovePreset? preset,
    double? throwDir,
  }) async {
    if (_throwing) return;
    if (_showCoach) _dismissCoach();
    if (throwDir != null && !WMotion.reduced(context)) {
      _throwing = true;
      final width = MediaQuery.sizeOf(context).width;
      _offsetAnim = Tween<Offset>(
        begin: _drag,
        end: Offset(throwDir * width * 1.2, _drag.dy + 24),
      ).animate(_anim);
      _anim.value = 0;
      await _anim.animateTo(
        1,
        duration: const Duration(milliseconds: 180),
        curve: WCurves.standard,
      );
      _throwing = false;
    }
    await c.decide(d, preset: preset);
    if (mounted) setState(() => _drag = Offset.zero);
  }

  void _snapBack(Velocity v) {
    final sim = SpringSimulation(
      WhittleSprings.swipeCard,
      0,
      1,
      (v.pixelsPerSecond.dx.abs() / 1200).clamp(0.0, 2.5),
    );
    _offsetAnim = Tween<Offset>(begin: _drag, end: Offset.zero).animate(_anim);
    _anim.animateWith(sim);
  }

  Future<void> _addFolder() async {
    final state = WhittleScope.read(context);
    final loc = await state.addLocalFolder();
    if (loc == null || !mounted) return;
    await state.addMovePreset(label: loc.label, location: loc);
    final preset = state.movePresets.where((p) => p.uri == loc.uri).lastOrNull;
    if (preset != null && mounted) {
      await _decide(DecisionType.move, preset: preset);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = WColors.of(context);
    final state = WhittleScope.of(context);
    final item = c.currentItem;
    if (item == null) {
      return const WEmptyState(message: 'No files in this session.');
    }
    final file = item.file;
    final reduced = WMotion.reduced(context);
    final progress = (_drag.dx / 130).clamp(-1.0, 1.0);
    final presets = state.visibleMovePresets;

    return Column(
      children: [
        // The card.
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              WSpace.gutter,
              0,
              WSpace.gutter,
              WSpace.sm,
            ),
            child: GestureDetector(
              onHorizontalDragUpdate: (d) {
                if (_throwing) return;
                _anim.stop();
                setState(() => _drag += Offset(d.delta.dx, d.delta.dy * 0.2));
              },
              onHorizontalDragEnd: (d) {
                if (_throwing) return;
                final vx = d.velocity.pixelsPerSecond.dx;
                if (_drag.dx < -95 || vx < -650) {
                  HapticFeedback.lightImpact();
                  _decide(DecisionType.discard, throwDir: -1);
                } else if (_drag.dx > 95 || vx > 650) {
                  HapticFeedback.lightImpact();
                  _decide(DecisionType.keep, throwDir: 1);
                } else {
                  _snapBack(d.velocity);
                }
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Transform.translate(
                    offset: reduced ? Offset.zero : _drag,
                    child: Transform.rotate(
                      angle: reduced ? 0 : progress * 0.09,
                      child: _Card(
                        item: item,
                        gateway: state.gateway,
                        onFullscreen: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => FilePreviewScreen(file: file),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Edge badges grow clearer the further you drag.
                  if (progress.abs() > 0.1)
                    Positioned(
                      top: WSpace.md,
                      left: progress > 0 ? WSpace.md : null,
                      right: progress < 0 ? WSpace.md : null,
                      child: Opacity(
                        opacity: ((progress.abs() - 0.1) / 0.6).clamp(0.0, 1.0),
                        child: WDecisionBadge(
                          decision: progress < 0
                              ? WDecision.discard
                              : WDecision.keep,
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
        ),
        // The dock: Discard and Keep lead, Skip is quieter, Undo lives above.
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _DockButton(
                size: 64,
                icon: Symbols.delete_rounded,
                label: 'Discard',
                fg: colors.discard,
                bg: colors.discardTint,
                onTap: () => _decide(DecisionType.discard, throwDir: -1),
              ),
              _DockButton(
                size: 48,
                icon: Symbols.skip_next_rounded,
                label: 'Skip',
                fg: colors.inkMuted,
                bg: colors.sunken,
                onTap: () => _decide(DecisionType.unmarked),
              ),
              _DockButton(
                size: 64,
                icon: Symbols.check_rounded,
                label: 'Keep',
                fg: colors.keep,
                bg: colors.keepTint,
                onTap: () => _decide(DecisionType.keep, throwDir: 1),
              ),
            ],
          ),
        ),
        // Quick Move folders, or one way to add the first.
        SizedBox(
          height: WSize.target + WSpace.sm,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(
              WSpace.gutter,
              WSpace.xs,
              WSpace.gutter,
              0,
            ),
            children: [
              for (final p in presets) ...[
                WChip(
                  label: p.label,
                  icon: Symbols.drive_file_move_rounded,
                  selected:
                      item.decision == DecisionType.move &&
                      item.destinationPresetId == p.id,
                  onTap: p.isAvailable
                      ? () => _decide(DecisionType.move, preset: p)
                      : null,
                ),
                const SizedBox(width: WSpace.xs),
              ],
              WChip(
                label: presets.isEmpty ? 'Move to a folder…' : 'Add folder',
                icon: Symbols.create_new_folder_rounded,
                onTap: _addFolder,
              ),
            ],
          ),
        ),
        const SizedBox(height: WSpace.xs),
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.item,
    required this.gateway,
    required this.onFullscreen,
  });

  final SessionItem item;
  final StorageGateway gateway;
  final VoidCallback onFullscreen;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final file = item.file;
    final decision = wDecisionOf(item.decision);
    final date = MaterialLocalizations.of(context)
        .formatMediumDate(file.modifiedAt);
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: WRadius.lgAll,
        border: Border.all(color: c.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Expanded(
            child: FilePreviewSurface(
              file: file,
              gateway: gateway,
              onRequestFullscreen: onFullscreen,
              onOpenWith: () => gateway.openWith(file),
            ),
          ),
          WPressable(
            scale: false,
            borderRadius: BorderRadius.zero,
            onTap: () => showFileInfoSheet(context, file),
            child: Container(
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: c.hairline)),
              ),
              padding: const EdgeInsets.fromLTRB(
                WSpace.md,
                WSpace.sm,
                WSpace.sm,
                WSpace.sm,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          file.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: WType.label.copyWith(color: c.ink),
                        ),
                        Text(
                          '${formatBytes(file.sizeBytes)} · $date',
                          style: WType.figures(WType.caption)
                              .copyWith(color: c.inkMuted),
                        ),
                      ],
                    ),
                  ),
                  if (decision != null) ...[
                    const SizedBox(width: WSpace.xs),
                    WDecisionBadge(
                      decision: decision,
                      destination: item.destinationLabel,
                    ),
                  ],
                  const SizedBox(width: WSpace.xxs),
                  Icon(
                    Symbols.info_rounded,
                    size: WSize.iconSmall,
                    color: c.inkSubtle,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DockButton extends StatelessWidget {
  const _DockButton({
    required this.size,
    required this.icon,
    required this.label,
    required this.fg,
    required this.bg,
    required this.onTap,
  });

  final double size;
  final IconData icon;
  final String label;
  final Color fg;
  final Color bg;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Semantics(
      button: true,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: WPressable(
        borderRadius: WRadius.pillAll,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(WSpace.xxs),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: size,
                height: size,
                decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
                child: Icon(icon, color: fg, size: size * 0.42),
              ),
              const SizedBox(height: WSpace.xxs),
              Text(label, style: WType.caption.copyWith(color: c.inkMuted)),
            ],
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
