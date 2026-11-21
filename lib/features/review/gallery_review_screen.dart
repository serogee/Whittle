import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../state/whittle_app_state.dart';
import '../../theme/whittle_motion.dart';
import '../../theme/whittle_tokens.dart';
import '../../widgets/file_thumbnail.dart';
import '../../widgets/whittle_primitives.dart';
import 'final_review_screen.dart';
import 'individual_review_screen.dart';

class GalleryReviewScreen extends StatefulWidget {
  const GalleryReviewScreen({
    super.key,
    required this.sessionId,
  });

  final String sessionId;

  @override
  State<GalleryReviewScreen> createState() => _GalleryReviewScreenState();
}

class _GalleryReviewScreenState extends State<GalleryReviewScreen> {
  final ScrollController _scrollController = ScrollController();
  CleanupSession? _session;
  bool _loading = true;
  int? _highlightedIndex;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_session == null && _loading) {
      _loadSession(reconcile: true);
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadSession({bool reconcile = false}) async {
    final state = WhittleScope.of(context);
    var loaded = await state.db.loadSession(widget.sessionId);
    if (loaded != null && reconcile) {
      loaded = await state.sessionEngine.reconcileOnResume(loaded);
    }
    if (!mounted) return;
    setState(() {
      _session = loaded;
      _loading = false;
    });
    if (loaded != null && loaded.currentIndex > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollIndexIntoView(loaded!.currentIndex, animated: false);
      });
    }
  }

  void _scrollIndexIntoView(int index, {bool animated = true}) {
    if (!mounted || !_scrollController.hasClients) return;
    final cols = WhittleScope.of(context).settings.galleryDensity.columns;
    final screenW = MediaQuery.sizeOf(context).width;
    final tileExtent = ((screenW - 32 - (cols - 1) * 8) / cols) + 8;
    final row = index ~/ cols;
    final target = (row * tileExtent - 40)
        .clamp(0.0, _scrollController.position.maxScrollExtent);

    if (animated && !WhittleMotion.reduceMotionOf(context)) {
      _scrollController.animateTo(
        target,
        duration: WhittleDurations.standard,
        curve: WhittleCurves.easeOut,
      );
    } else {
      _scrollController.jumpTo(target);
    }
  }

  Future<void> _onTapTile(int index) async {
    final session = _session;
    if (session == null) return;
    final state = WhittleScope.of(context);
    final updated = await state.sessionEngine.cycleGalleryItem(session, index);
    if (!mounted) return;
    setState(() {
      _session = updated;
      _highlightedIndex = index;
    });
  }

  Future<void> _onLongPressTile(int index) async {
    final session = _session;
    if (session == null) return;
    final state = WhittleScope.of(context);
    final positioned = await state.sessionEngine.setCurrentIndex(session, index);
    if (!mounted) return;
    setState(() => _session = positioned);

    final returnedIndex = await Navigator.of(context).push<int>(
      MaterialPageRoute<int>(
        builder: (_) => IndividualReviewScreen(
          sessionId: session.id,
          initialIndex: index,
        ),
      ),
    );
    await _loadSession();
    final focusIdx = returnedIndex ?? _session?.currentIndex;
    if (focusIdx != null) {
      setState(() => _highlightedIndex = focusIdx);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollIndexIntoView(focusIdx);
      });
    }
  }

  Future<void> _onUndo() async {
    final session = _session;
    if (session == null || session.activeUndoCount == 0) return;
    final state = WhittleScope.of(context);
    final res = await state.sessionEngine.undo(session);
    if (!mounted) return;
    setState(() {
      _session = res.session;
      _highlightedIndex = res.affectedIndex;
    });
    if (res.affectedIndex != null) {
      _scrollIndexIntoView(res.affectedIndex!);
    }
  }

  Future<void> _openFinalReview() async {
    final session = _session;
    if (session == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FinalReviewScreen(sessionId: session.id),
      ),
    );
    await _loadSession();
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
    if (session == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Session')),
        body: Center(
          child: Text('Session no longer exists.', style: WhittleTextStyles.meta(p)),
        ),
      );
    }

    final cols = state.settings.galleryDensity.columns;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Save & exit',
          icon: const Icon(CupertinoIcons.back),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              session.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: WhittleTextStyles.sectionTitle(p),
            ),
            Text(
              'Tap to mark · Hold to inspect',
              style: WhittleTextStyles.caption(p),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: WhittleCircleIconButton(
              icon: CupertinoIcons.arrow_uturn_left,
              size: 36,
              tooltip: 'Undo',
              badgeCount: session.activeUndoCount > 0
                  ? session.activeUndoCount
                  : null,
              onTap: session.activeUndoCount > 0 ? _onUndo : null,
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          // Subtle instruction & quick inspect bar
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Row(
              children: [
                Text(
                  '${session.items.length} items',
                  style: WhittleTextStyles.meta(p),
                ),
                const SizedBox(width: 10),
                if (session.pendingDiscards.isNotEmpty)
                  Text(
                    '· ${formatBytes(session.pendingDiscardBytes)} queued to discard',
                    style: WhittleTextStyles.meta(p).copyWith(color: p.discard),
                  ),
                const Spacer(),
                WhittlePressable(
                  onTap: session.items.isEmpty
                      ? null
                      : () => _onLongPressTile(session.currentIndex),
                  child: Text(
                    'One-file view',
                    style: WhittleTextStyles.caption(p)
                        .copyWith(color: p.move, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: GridView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
                childAspectRatio: 0.92,
              ),
              itemCount: session.items.length,
              itemBuilder: (context, index) {
                final item = session.items[index];
                final highlighted = _highlightedIndex == index;
                return _GalleryTile(
                  item: item,
                  gateway: state.gateway,
                  highlighted: highlighted,
                  onTap: () => _onTapTile(index),
                  onLongPress: () => _onLongPressTile(index),
                );
              },
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          decoration: BoxDecoration(
            color: p.surfaceGlass,
            border: Border(top: BorderSide(color: p.hairline)),
          ),
          child: WhittlePillButton(
            label: session.pendingCount > 0
                ? 'Review changes (${session.pendingCount})'
                : 'Review changes',
            icon: CupertinoIcons.checkmark_shield,
            expanded: true,
            onTap: _openFinalReview,
          ),
        ),
      ),
    );
  }
}

class _GalleryTile extends StatelessWidget {
  const _GalleryTile({
    required this.item,
    required this.gateway,
    required this.highlighted,
    required this.onTap,
    required this.onLongPress,
  });

  final SessionItem item;
  final dynamic gateway;
  final bool highlighted;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final p = context.whittle;
    final borderColor = switch (item.decision) {
      DecisionType.discard => p.discard,
      DecisionType.keep => p.keep,
      DecisionType.move => p.move,
      DecisionType.unmarked =>
        highlighted ? p.inkPrimary.withValues(alpha: 0.45) : p.hairline,
    };

    return WhittlePressable(
      pressedScale: 0.96,
      onTap: item.applied ? null : onTap,
      onLongPress: onLongPress,
      child: AnimatedContainer(
        duration: WhittleDurations.badge,
        curve: WhittleCurves.easeOut,
        decoration: BoxDecoration(
          color: p.surface,
          borderRadius: BorderRadius.circular(WhittleRadii.md),
          border: Border.all(
            color: borderColor,
            width: item.decision != DecisionType.unmarked || highlighted ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: FileThumbnail(
                    entry: item.file,
                    gateway: gateway,
                    size: null,
                    borderRadius: 0,
                  ),
                ),
                Container(
                  color: p.surface,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                  child: Text(
                    item.file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: WhittleTextStyles.caption(p)
                        .copyWith(color: p.inkPrimary, fontSize: 11),
                  ),
                ),
              ],
            ),

            // Subtle semantic scrim for decided tiles
            if (item.decision != DecisionType.unmarked)
              IgnorePointer(
                child: Container(
                  color: switch (item.decision) {
                    DecisionType.discard => p.discard.withValues(alpha: 0.14),
                    DecisionType.keep => p.keep.withValues(alpha: 0.10),
                    DecisionType.move => p.move.withValues(alpha: 0.12),
                    DecisionType.unmarked => Colors.transparent,
                  },
                ),
              ),

            // Decision badge top-right
            Positioned(
              top: 6,
              right: 6,
              child: WhittleDecisionBadge(
                decision: item.decision,
                destinationLabel: item.destinationLabel,
                compact: true,
              ),
            ),

            if (item.applied)
              Positioned(
                left: 6,
                top: 6,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(WhittleRadii.pill),
                  ),
                  child: const Text(
                    'Done',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
