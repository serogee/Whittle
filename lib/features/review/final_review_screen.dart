import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../domain/session_engine.dart';
import '../../state/whittle_app_state.dart';
import '../../theme/whittle_tokens.dart';
import '../../widgets/whittle_primitives.dart';
import '../../widgets/whittle_rive_art.dart';

class FinalReviewScreen extends StatefulWidget {
  const FinalReviewScreen({
    super.key,
    required this.sessionId,
  });

  final String sessionId;

  @override
  State<FinalReviewScreen> createState() => _FinalReviewScreenState();
}

class _FinalReviewScreenState extends State<FinalReviewScreen> {
  CleanupSession? _session;
  bool _loading = true;
  bool _applying = false;
  bool _cancelled = false;
  int _applyDone = 0;
  int _applyTotal = 0;
  String _applyCurrentFile = '';
  ApplyBatchSummary? _summary;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_session == null && _loading) {
      _load();
    }
  }

  Future<void> _load() async {
    final state = WhittleScope.of(context);
    var loaded = await state.db.loadSession(widget.sessionId);
    if (loaded != null) {
      loaded = await state.sessionEngine.reconcileOnResume(loaded);
    }
    if (!mounted) return;
    setState(() {
      _session = loaded;
      _loading = false;
    });
  }

  Future<void> _applyChanges(WhittleAppState state) async {
    final session = _session;
    if (session == null || _applying) return;

    final pref = state.settings.deletionPreference;
    final discards = session.pendingDiscards;
    final confirmedPermanentIds = <String>{};

    // 1. Deletion safety warning for important files (databases, backups, app packages)
    final importantDiscards = discards
        .where((i) => i.file.safetyWarning.requiresExtraWarning)
        .toList();
    if (importantDiscards.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Important files queued for deletion'),
          content: Text(
            '${importantDiscards.length} file(s) include databases, backups, or app files:\n\n'
            '${importantDiscards.take(4).map((e) => '• ${e.file.name}').join('\n')}\n\n'
            'Are you sure you want to delete them?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Review again'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Yes, include them'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }

    // 2. If Trash is preferred but some discards cannot use Trash, ask separately.
    if (pref == DeletionPreference.trashWhenAvailable) {
      final nonTrashable =
          discards.where((i) => !i.file.isTrashSupported).toList();
      if (nonTrashable.isNotEmpty) {
        final allowPerm = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Trash unavailable for some files'),
            content: Text(
              '${nonTrashable.length} file(s) cannot be moved to Trash on Android and will be permanently deleted instead. Proceed with permanent deletion for these files?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Skip permanent deletes'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Permanently delete them'),
              ),
            ],
          ),
        );
        if (!mounted) return;
        if (allowPerm == true) {
          confirmedPermanentIds.addAll(nonTrashable.map((e) => e.itemId));
        }
      }
    }

    setState(() {
      _applying = true;
      _cancelled = false;
      _applyDone = 0;
      _applyTotal = session.pendingCount;
      _applyCurrentFile = '';
    });

    final result = await state.sessionEngine.applyChanges(
      session: session,
      deletionPreference: pref,
      confirmedPermanentFallbackIds: confirmedPermanentIds,
      isCancelled: () => _cancelled,
      onProgress: (done, total, currentName) {
        if (mounted) {
          setState(() {
            _applyDone = done;
            _applyTotal = total;
            _applyCurrentFile = currentName == SessionEngine.waitingForConsent
                ? 'Waiting for your OK in the Android dialog'
                : currentName;
          });
        }
      },
    );

    await state.afterApply(result.session);
    if (!mounted) return;
    setState(() {
      _session = result.session;
      _summary = result.summary;
      _applying = false;
    });
  }

  Future<void> _editDecision(WhittleAppState state, SessionItem item) async {
    final p = context.whittle;
    final action = await showWhittleModalSheet<String>(
      context: context,
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(item.file.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: WhittleTextStyles.sectionTitle(p)),
              Text(item.file.parentPath, style: WhittleTextStyles.meta(p)),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  WhittlePillButton(
                    label: 'Keep',
                    compact: true,
                    variant: WhittleButtonVariant.secondary,
                    onTap: () => Navigator.of(ctx).pop('keep'),
                  ),
                  WhittlePillButton(
                    label: 'Discard',
                    compact: true,
                    variant: WhittleButtonVariant.destructive,
                    onTap: () => Navigator.of(ctx).pop('discard'),
                  ),
                  WhittlePillButton(
                    label: 'Unmark',
                    compact: true,
                    variant: WhittleButtonVariant.secondary,
                    onTap: () => Navigator.of(ctx).pop('unmarked'),
                  ),
                ],
              ),
              if (state.movePresets.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text('MOVE TO PRESET', style: WhittleTextStyles.caption(p)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final preset in state.movePresets)
                      ActionChip(
                        label: Text(preset.label),
                        onPressed: () =>
                            Navigator.of(ctx).pop('move:${preset.id}'),
                      ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );

    if (action == null || _session == null) return;
    CleanupSession updated = _session!;
    if (action == 'keep') {
      updated = await state.sessionEngine.updatePendingDecisionFromFinalReview(
        session: updated,
        itemId: item.itemId,
        newDecision: DecisionType.keep,
      );
    } else if (action == 'discard') {
      updated = await state.sessionEngine.updatePendingDecisionFromFinalReview(
        session: updated,
        itemId: item.itemId,
        newDecision: DecisionType.discard,
      );
    } else if (action == 'unmarked') {
      updated = await state.sessionEngine.updatePendingDecisionFromFinalReview(
        session: updated,
        itemId: item.itemId,
        newDecision: DecisionType.unmarked,
      );
    } else if (action.startsWith('move:')) {
      final presetId = action.substring(5);
      final preset = state.movePresets.firstWhere((e) => e.id == presetId);
      updated = await state.sessionEngine.updatePendingDecisionFromFinalReview(
        session: updated,
        itemId: item.itemId,
        newDecision: DecisionType.move,
        movePreset: preset,
      );
    }
    if (mounted) setState(() => _session = updated);
  }

  Future<void> _resolveFailure(WhittleAppState state, SessionItem item) async {
    final session = _session;
    if (session == null) return;
    switch (item.executionStatus) {
      case ExecutionStatus.conflict:
        final res = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Resolve name conflict'),
            content: Text(
              '"${item.file.name}" already exists in ${item.destinationLabel ?? 'destination'}. Choose how to proceed in Final Review.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop('skip'),
                child: const Text('Skip move'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop('keepBoth'),
                child: const Text('Keep both'),
              ),
            ],
          ),
        );
        if (res == null) return;
        final updated = res == 'skip'
            ? await state.sessionEngine.updatePendingDecisionFromFinalReview(
                session: session,
                itemId: item.itemId,
                newDecision: DecisionType.unmarked,
              )
            : await state.sessionEngine.resolveConflictOrDestination(
                session: session,
                itemId: item.itemId,
                conflictResolution: 'keepBoth',
              );
        if (mounted) setState(() => _session = updated);

      case ExecutionStatus.unavailable:
        final choice = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('File unavailable'),
            content: Text(
              '${item.file.name}\nLast known folder: ${item.file.parentPath}\n\n${item.lastError ?? 'File is missing or changed.'}',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop('remove'),
                child: const Text('Remove from session'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop('retry'),
                child: const Text('Retry check'),
              ),
            ],
          ),
        );
        if (choice == 'remove') {
          final updated =
              await state.sessionEngine.removeItem(session, item.itemId);
          if (mounted) setState(() => _session = updated);
        } else if (choice == 'retry') {
          final updated = await state.sessionEngine.reconcileOnResume(session);
          if (mounted) setState(() => _session = updated);
        }

      default:
        final picked = await state.addLocalFolder();
        if (picked != null) {
          final updated = await state.sessionEngine.resolveConflictOrDestination(
            session: session,
            itemId: item.itemId,
            newDestinationUri: picked.uri,
            newDestinationLabel: picked.label,
          );
          if (mounted) setState(() => _session = updated);
        }
    }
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
        appBar: AppBar(title: const Text('Final Review')),
        body: const Center(child: Text('Session not found.')),
      );
    }

    final moves = session.pendingMoves;
    final discards = session.pendingDiscards;
    final keeps = session.pendingKeeps;
    final pref = state.settings.deletionPreference;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(CupertinoIcons.back),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('Final Review'),
      ),
      body: _applying
          ? _buildApplyingProgress(p)
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
              children: [
                if (_summary != null) ...[
                  _buildOutcomeSummaryCard(p, _summary!),
                  const SizedBox(height: 16),
                ],

                // Summary header card
                WhittleGroupedCard(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        session.pendingCount == 0
                            ? 'No pending changes'
                            : '${session.pendingCount} pending changes',
                        style: WhittleTextStyles.sectionTitle(p),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        discards.isEmpty
                            ? 'Leaving this screen keeps your saved decisions for later.'
                            : 'Combined known size of discards: ${formatBytes(session.pendingDiscardBytes)} · ${pref.label}',
                        style: WhittleTextStyles.meta(p),
                      ),
                    ],
                  ),
                ),

                if (moves.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  _sectionHeader(p, 'MOVE (${moves.length})', p.move),
                  const SizedBox(height: 8),
                  WhittleGroupedCard(
                    child: Column(
                      children: [
                        for (int i = 0; i < moves.length; i++) ...[
                          if (i > 0) Divider(height: 1, color: p.hairline),
                          _buildItemRow(
                            p: p,
                            state: state,
                            item: moves[i],
                            subtitle:
                                '${moves[i].file.parentPath} → ${moves[i].destinationLabel ?? 'Folder'}',
                            accent: p.move,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],

                if (discards.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  _sectionHeader(
                    p,
                    'DISCARD (${discards.length} · ${formatBytes(session.pendingDiscardBytes)})',
                    p.discard,
                  ),
                  const SizedBox(height: 8),
                  WhittleGroupedCard(
                    child: Column(
                      children: [
                        for (int i = 0; i < discards.length; i++) ...[
                          if (i > 0) Divider(height: 1, color: p.hairline),
                          _buildItemRow(
                            p: p,
                            state: state,
                            item: discards[i],
                            subtitle:
                                '${discards[i].file.parentPath} · ${formatBytes(discards[i].file.sizeBytes)} · '
                                '${(pref == DeletionPreference.trashWhenAvailable && discards[i].file.isTrashSupported) ? 'Move to Trash' : 'Permanent delete'}',
                            accent: p.discard,
                            showSafetyTag:
                                discards[i].file.safetyWarning.requiresExtraWarning,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],

                if (keeps.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  _sectionHeader(p, 'KEEP (${keeps.length})', p.keep),
                  const SizedBox(height: 8),
                  WhittleGroupedCard(
                    child: Column(
                      children: [
                        for (int i = 0; i < keeps.length; i++) ...[
                          if (i > 0) Divider(height: 1, color: p.hairline),
                          _buildItemRow(
                            p: p,
                            state: state,
                            item: keeps[i],
                            subtitle: '${keeps[i].file.parentPath} · Stay in place',
                            accent: p.keep,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
      bottomNavigationBar: _applying
          ? null
          : SafeArea(
              top: false,
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
                decoration: BoxDecoration(
                  color: p.surfaceGlass,
                  border: Border(top: BorderSide(color: p.hairline)),
                ),
                child: session.pendingCount > 0
                    ? WhittlePillButton(
                        label: 'Apply changes (${session.pendingCount})',
                        icon: CupertinoIcons.checkmark_alt,
                        expanded: true,
                        onTap: () => _applyChanges(state),
                      )
                    : WhittlePillButton(
                        label: 'Finish session',
                        variant: WhittleButtonVariant.secondary,
                        expanded: true,
                        onTap: () async {
                          await state.finishSession(session.id);
                          if (context.mounted) {
                            Navigator.of(context).popUntil((r) => r.isFirst);
                          }
                        },
                      ),
              ),
            ),
    );
  }

  Widget _sectionHeader(WhittlePalette p, String label, Color color) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        label,
        style: WhittleTextStyles.caption(p).copyWith(color: color),
      ),
    );
  }

  Widget _buildItemRow({
    required WhittlePalette p,
    required WhittleAppState state,
    required SessionItem item,
    required String subtitle,
    required Color accent,
    bool showSafetyTag = false,
  }) {
    final hasError = item.executionStatus != ExecutionStatus.pending &&
        item.executionStatus != ExecutionStatus.succeeded;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              WhittleFileTypeIcon(entry: item.file, size: 38),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.file.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: WhittleTextStyles.bodyStrong(p),
                    ),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: WhittleTextStyles.meta(p).copyWith(fontSize: 12),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: Icon(CupertinoIcons.slider_horizontal_3,
                    size: 18, color: p.inkSecondary),
                tooltip: 'Change decision',
                onPressed: () => _editDecision(state, item),
              ),
            ],
          ),
          if (showSafetyTag) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: p.warningSoft,
                borderRadius: BorderRadius.circular(WhittleRadii.sm),
              ),
              child: Text(
                item.file.safetyWarning.warningTitle ?? 'Important file',
                style: WhittleTextStyles.caption(p).copyWith(color: p.warning),
              ),
            ),
          ],
          if (hasError) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: p.discardSoft,
                borderRadius: BorderRadius.circular(WhittleRadii.sm),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      item.lastError ?? 'Action could not complete.',
                      style: WhittleTextStyles.caption(p)
                          .copyWith(color: p.discard),
                    ),
                  ),
                  const SizedBox(width: 8),
                  WhittlePillButton(
                    label: switch (item.executionStatus) {
                      ExecutionStatus.conflict => 'Resolve',
                      ExecutionStatus.unavailable => 'Fix',
                      _ => 'Reconnect',
                    },
                    compact: true,
                    variant: WhittleButtonVariant.secondary,
                    onTap: () => _resolveFailure(state, item),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildApplyingProgress(WhittlePalette p) {
    final frac = _applyTotal == 0 ? 0.0 : _applyDone / _applyTotal;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const WhittleBirdMascot(
              mood: WhittleBirdMood.peck,
              size: 124,
              caption: 'Whittling away…',
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: 220,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: frac > 0 ? frac : null,
                  minHeight: 6,
                  backgroundColor: p.surfaceSecondary,
                  color: p.move,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Applying changes ($_applyDone / $_applyTotal)',
              style: WhittleTextStyles.sectionTitle(p),
            ),
            const SizedBox(height: 6),
            Text(
              _applyCurrentFile,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: WhittleTextStyles.meta(p),
            ),
            const SizedBox(height: 20),
            WhittlePillButton(
              label: 'Cancel remaining',
              variant: WhittleButtonVariant.secondary,
              compact: true,
              onTap: () => setState(() => _cancelled = true),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOutcomeSummaryCard(
    WhittlePalette p,
    ApplyBatchSummary summary,
  ) {
    final allOk = summary.failedCount == 0;
    return WhittleGroupedCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          WhittleBirdMascot(
            mood: allOk ? WhittleBirdMood.happy : WhittleBirdMood.surprised,
            size: 108,
            caption: allOk
                ? (summary.reclaimedBytes > 0
                    ? '${formatBytes(summary.reclaimedBytes)} lighter!'
                    : 'All tidy!')
                : 'A few items need a quick look.',
          ),
          const SizedBox(height: 8),
          Text(
            allOk
                ? 'Applied ${summary.succeededCount} changes'
                : '${summary.succeededCount} succeeded · ${summary.failedCount} need attention',
            style: WhittleTextStyles.sectionTitle(p),
          ),
          if (summary.reclaimedBytes > 0) ...[
            const SizedBox(height: 4),
            Text(
              '${formatBytes(summary.reclaimedBytes)} freed',
              style: WhittleTextStyles.meta(p).copyWith(color: p.keep),
            ),
          ],
        ],
      ),
    );
  }
}
