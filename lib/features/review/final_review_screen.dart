import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../design/design.dart';
import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../domain/session_engine.dart';
import '../../state/whittle_app_state.dart';
import '../../widgets/file_thumbnail.dart';
import '../../widgets/whittle_rive_art.dart';

enum _Phase { review, applying, done }

/// The last look before anything changes on disk: what will be freed, what
/// moves where, and one button that says exactly what happens. Then it
/// applies, shows progress, and ends on a clear result with a fix for every
/// file that needs one.
class FinalReviewScreen extends StatefulWidget {
  const FinalReviewScreen({super.key, required this.sessionId});

  final String sessionId;

  @override
  State<FinalReviewScreen> createState() => _FinalReviewScreenState();
}

class _FinalReviewScreenState extends State<FinalReviewScreen> {
  CleanupSession? _session;
  bool _loading = true;
  _Phase _phase = _Phase.review;
  bool _cancelled = false;
  int _done = 0;
  int _total = 0;
  String _current = '';
  ApplyBatchSummary? _summary;
  bool _showKeeps = false;
  bool _expandUnavailable = false;
  final Set<String> _expandedMissingDestKeys = {};

  /// Files the user agreed may be deleted for good when Trash is missing.
  final Set<String> _permanentOk = {};

  WhittleAppState get _state => WhittleScope.read(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loading && _session == null) _load();
  }

  Future<void> _load() async {
    var loaded = await _state.db.loadSession(widget.sessionId);
    if (loaded != null) {
      loaded = await _state.sessionEngine.reconcileOnResume(loaded);
    }
    if (!mounted) return;
    setState(() {
      _session = loaded;
      _loading = false;
    });
  }

  Future<void> _change(
    Future<CleanupSession> Function(CleanupSession s) op,
  ) async {
    final s = _session;
    if (s == null) return;
    try {
      final updated = await op(s);
      if (mounted) setState(() => _session = updated);
    } catch (_) {
      if (mounted) showWSnackbar(context, 'That change could not be saved.');
    }
  }

  // ------------------------------------------------------------ apply

  Future<void> _apply() async {
    final session = _session;
    if (session == null || _phase == _Phase.applying) return;
    final state = _state;
    final pref = state.settings.deletionPreference;
    final discards = session.pendingDiscards;

    final important = discards
        .where((i) => i.file.safetyWarning.requiresExtraWarning)
        .toList();
    if (important.isNotEmpty) {
      final ok = await _confirm(
        title: 'Some of these may matter',
        body:
            '${important.length} '
            '${important.length == 1 ? 'file is' : 'files are'} a database, '
            'backup or app file:\n'
            '${important.take(4).map((e) => '- ${e.file.name}').join('\n')}',
        confirm: 'Discard them too',
        destructive: true,
      );
      if (ok != true || !mounted) return;
    }

    if (pref == DeletionPreference.trashWhenAvailable) {
      final noTrash = discards
          .where(
            (i) => !i.file.isTrashSupported && !_permanentOk.contains(i.itemId),
          )
          .toList();
      if (noTrash.isNotEmpty) {
        final ok = await _confirm(
          title:
              'No Trash for ${noTrash.length} '
              '${noTrash.length == 1 ? 'file' : 'files'}',
          body:
              'Android has no Trash for files in folders you added. '
              'They would be deleted for good. Leave them out to keep them.',
          confirm: 'Delete them for good',
          cancel: 'Leave them out',
          destructive: true,
        );
        if (!mounted) return;
        if (ok == true) _permanentOk.addAll(noTrash.map((e) => e.itemId));
      }
    }

    setState(() {
      _phase = _Phase.applying;
      _cancelled = false;
      _done = 0;
      _total = session.pendingCount;
      _current = '';
    });

    final result = await state.sessionEngine.applyChanges(
      session: session,
      deletionPreference: pref,
      confirmedPermanentFallbackIds: _permanentOk,
      isCancelled: () => _cancelled,
      onProgress: (done, total, name) {
        if (!mounted) return;
        setState(() {
          _done = done;
          _total = total;
          _current = name == SessionEngine.waitingForConsent
              ? 'Waiting for your OK in the Android dialog'
              : name;
        });
      },
    );
    await state.afterApply(result.session);
    if (!mounted) return;
    setState(() {
      _session = result.session;
      _summary = result.summary;
      _phase = _Phase.done;
    });
  }

  Future<bool?> _confirm({
    required String title,
    required String body,
    required String confirm,
    String cancel = 'Go back',
    bool destructive = false,
  }) {
    return showWBottomSheet<bool>(
      context: context,
      title: title,
      scrollable: false,
      builder: (ctx) => Text(
        body,
        style: WType.body.copyWith(color: WColors.of(ctx).inkMuted),
      ),
      footer: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          destructive
              ? WButton.destructive(
                  label: confirm,
                  expand: true,
                  onPressed: () => Navigator.of(ctx).pop(true),
                )
              : WButton.primary(
                  label: confirm,
                  expand: true,
                  onPressed: () => Navigator.of(ctx).pop(true),
                ),
          const SizedBox(height: WSpace.xs),
          WButton.text(
            label: cancel,
            expand: true,
            onPressed: () => Navigator.of(ctx).pop(false),
          ),
        ],
      ),
    );
  }

  Future<void> _finishWithoutApplying() async {
    final s = _session;
    if (s == null) return;
    final ok = await _confirm(
      title: 'Finish without applying?',
      body: 'Your marks are cleared and no files change.',
      confirm: 'Finish session',
    );
    if (ok != true || !mounted) return;
    final closedReviewTab =
        _state.settings.appWideTabs && _state.hasOpenReviewTab(s.id);
    await _state.finishSession(s.id);
    if (mounted && !closedReviewTab) {
      Navigator.of(context).popUntil((r) => r.isFirst);
    }
  }

  Future<void> _finishAndLeave() async {
    final s = _session;
    var closedReviewTab = false;
    if (s != null &&
        s.items.every((i) => i.applied || !i.hasPendingDecision) &&
        _issues(s).isEmpty) {
      closedReviewTab =
          _state.settings.appWideTabs && _state.hasOpenReviewTab(s.id);
      await _state.finishSession(s.id);
    }
    if (mounted && !closedReviewTab) {
      Navigator.of(context).popUntil((r) => r.isFirst);
    }
  }

  // ------------------------------------------------------------ edits

  Future<void> _editDecision(SessionItem item) async {
    final state = _state;
    final c = WColors.of(context);
    final choice = await showWBottomSheet<String>(
      context: context,
      title: item.file.name,
      scrollable: false,
      builder: (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            item.file.parentPath,
            style: WType.caption.copyWith(color: c.inkMuted),
          ),
          const SizedBox(height: WSpace.md),
          Wrap(
            spacing: WSpace.xs,
            runSpacing: WSpace.xs,
            children: [
              WChip(
                label: 'Discard',
                icon: Symbols.delete_rounded,
                selected: item.decision == DecisionType.discard,
                onTap: () => Navigator.of(ctx).pop('discard'),
              ),
              WChip(
                label: 'Keep',
                icon: Symbols.check_rounded,
                selected: item.decision == DecisionType.keep,
                onTap: () => Navigator.of(ctx).pop('keep'),
              ),
              WChip(
                label: 'Unmark',
                onTap: () => Navigator.of(ctx).pop('unmarked'),
              ),
              for (final p in state.movePresets.where((p) => p.isAvailable))
                WChip(
                  label: p.label,
                  icon: Symbols.drive_file_move_rounded,
                  selected:
                      item.decision == DecisionType.move &&
                      item.destinationPresetId == p.id,
                  onTap: () => Navigator.of(ctx).pop('move:${p.id}'),
                ),
            ],
          ),
        ],
      ),
    );
    if (choice == null) return;
    MovePreset? preset;
    final decision = switch (choice) {
      'discard' => DecisionType.discard,
      'keep' => DecisionType.keep,
      'unmarked' => DecisionType.unmarked,
      _ => DecisionType.move,
    };
    if (decision == DecisionType.move) {
      preset = state.movePresets.firstWhere((p) => 'move:${p.id}' == choice);
    }
    await _change(
      (s) => state.sessionEngine.updatePendingDecisionFromFinalReview(
        session: s,
        itemId: item.itemId,
        newDecision: decision,
        movePreset: preset,
      ),
    );
  }

  static List<SessionItem> _issues(CleanupSession s) => s.items
      .where(
        (i) =>
            !i.applied &&
            i.decision != DecisionType.unmarked &&
            i.executionStatus != ExecutionStatus.pending &&
            i.executionStatus != ExecutionStatus.succeeded &&
            i.executionStatus != ExecutionStatus.inProgress,
      )
      .toList();

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    WhittleScope.of(context); // rebuild on preset/setting changes
    final session = _session;
    Widget body;
    if (_loading) {
      body = const SizedBox.shrink();
    } else if (session == null) {
      body = const WEmptyState(message: 'This session no longer exists.');
    } else {
      body = switch (_phase) {
        _Phase.applying => _ApplyingView(
          done: _done,
          total: _total,
          current: _current,
          onStop: _cancelled ? null : () => setState(() => _cancelled = true),
        ),
        _Phase.done => _DoneView(
          summary: _summary!,
          issueCount: _issues(session).length,
          onShowIssues: () => setState(() => _phase = _Phase.review),
          onDone: _finishAndLeave,
        ),
        _Phase.review => _buildReview(session),
      };
    }
    return PopScope(
      canPop: _phase != _Phase.applying,
      child: Scaffold(
        backgroundColor: c.paper,
        body: SafeArea(
          child: AnimatedSwitcher(
            duration: WMotion.duration(context, WDurations.page),
            switchInCurve: WCurves.standard,
            child: KeyedSubtree(key: ValueKey(_phase), child: body),
          ),
        ),
      ),
    );
  }

  Widget _buildReview(CleanupSession session) {
    final c = WColors.of(context);
    final state = _state;
    final discards = session.pendingDiscards;
    final moves = session.pendingMoves;
    final keeps = session.pendingKeeps;
    final issues = _issues(session);
    final issueIds = issues.map((i) => i.itemId).toSet();
    final unavailableIssues = issues
        .where((i) => i.executionStatus == ExecutionStatus.unavailable)
        .toList();
    final missingDestByKey = <String, List<SessionItem>>{};
    final otherIssues = <SessionItem>[];
    for (final issue in issues) {
      if (issue.executionStatus == ExecutionStatus.unavailable) continue;
      final err = (issue.lastError ?? '').toLowerCase();
      if (issue.decision == DecisionType.move && err.contains('destination')) {
        final key = issue.destinationUri ?? issue.destinationLabel ?? 'missing';
        missingDestByKey.putIfAbsent(key, () => []).add(issue);
      } else {
        otherIssues.add(issue);
      }
    }
    final activeDiscards = discards
        .where((d) => !issueIds.contains(d.itemId))
        .toList();
    final bytes = session.pendingDiscardBytes;
    final toTrash =
        state.settings.deletionPreference ==
        DeletionPreference.trashWhenAvailable;
    final pending = session.pendingCount;

    // Moves grouped by destination.
    final byDest = <String, List<SessionItem>>{};
    for (final m in moves.where((m) => !issueIds.contains(m.itemId))) {
      byDest.putIfAbsent(m.destinationLabel ?? 'Folder', () => []).add(m);
    }

    final rows = <Widget>[
      _ReviewHeader(
        onBack: () => Navigator.of(context).maybePop(),
        onMenu: _finishWithoutApplying,
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
        child: _TotalHero(
          bytes: bytes,
          discards: activeDiscards.length,
          moves: moves.where((m) => !issueIds.contains(m.itemId)).length,
          keeps: keeps.length,
          toTrash: toTrash,
        ),
      ),
      if (issues.isNotEmpty) ...[
        WSectionHeader(title: 'Needs a look', value: '${issues.length}'),
        if (unavailableIssues.length > 1)
          _BulkUnavailableCard(
            items: unavailableIssues,
            expanded: _expandUnavailable,
            onToggleExpand: () =>
                setState(() => _expandUnavailable = !_expandUnavailable),
            onRetryAll: () => _retryAllUnavailable(unavailableIssues),
            onLocateFolder: () => _locateUnavailableFolder(unavailableIssues),
            onRemoveAll: () => _removeAllUnavailable(unavailableIssues),
          ),
        for (final entry in missingDestByKey.entries)
          if (entry.value.length > 1)
            _BulkMissingDestCard(
              folderLabel: entry.value.first.destinationLabel ?? 'Folder',
              items: entry.value,
              canRecreate:
                  (entry.value.first.destinationUri != null &&
                  !entry.value.first.destinationUri!.startsWith('content://')),
              expanded: _expandedMissingDestKeys.contains(entry.key),
              onToggleExpand: () => setState(() {
                if (!_expandedMissingDestKeys.remove(entry.key)) {
                  _expandedMissingDestKeys.add(entry.key);
                }
              }),
              onRecreate: () => _recreateMissingDestGroup(entry.value),
              onPickFolder: () => _retargetMissingDestGroup(entry.value),
              onUnmarkAll: () => _unmarkGroup(entry.value),
            ),
        _Group(
          children: [
            if (unavailableIssues.length == 1)
              _IssueRow(
                item: unavailableIssues.first,
                gateway: state,
                onAction: (a) => _resolve(unavailableIssues.first, a),
              ),
            for (final entry in missingDestByKey.entries)
              if (entry.value.length == 1)
                _IssueRow(
                  item: entry.value.first,
                  gateway: state,
                  onAction: (a) => _resolve(entry.value.first, a),
                ),
            for (final i in otherIssues)
              _IssueRow(
                item: i,
                gateway: state,
                onAction: (a) => _resolve(i, a),
              ),
          ],
        ),
      ],
      if (activeDiscards.isNotEmpty) ...[
        WSectionHeader(
          title: 'Discard',
          value: '${activeDiscards.length}, ${formatBytes(bytes)}',
        ),
        _Group(
          children: [
            for (final i in activeDiscards)
              _FileRow(
                item: i,
                state: state,
                trailing: formatBytes(i.file.sizeBytes),
                badgeLabel: (toTrash && i.file.isTrashSupported)
                    ? 'Trash'
                    : 'Permanent',
                badgeWarning: !(toTrash && i.file.isTrashSupported),
                onTap: () => _editDecision(i),
              ),
          ],
        ),
      ],
      for (final entry in byDest.entries) ...[
        WSectionHeader(
          title: 'Move to ${entry.key}',
          value: '${entry.value.length}',
        ),
        _Group(
          children: [
            for (final i in entry.value)
              _FileRow(
                item: i,
                state: state,
                trailing: formatBytes(i.file.sizeBytes),
                onTap: () => _editDecision(i),
              ),
          ],
        ),
      ],
      if (keeps.isNotEmpty) ...[
        WSectionHeader(
          title: 'Keep',
          value: '${keeps.length}',
          actionLabel: _showKeeps ? 'Hide' : 'Show',
          onAction: () => setState(() => _showKeeps = !_showKeeps),
        ),
        if (_showKeeps)
          _Group(
            children: [
              for (final i in keeps)
                _FileRow(item: i, state: state, onTap: () => _editDecision(i)),
            ],
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
            child: Text(
              '${keeps.length} ${keeps.length == 1 ? 'file stays' : 'files stay'} '
              'where ${keeps.length == 1 ? 'it is' : 'they are'}.',
              style: WType.caption.copyWith(color: c.inkMuted),
            ),
          ),
      ],
      if (pending == 0)
        const Padding(
          padding: EdgeInsets.only(top: WSpace.xl),
          child: WEmptyState(
            message: 'Nothing is marked yet. Go back and mark some files.',
          ),
        ),
      const SizedBox(height: WSpace.lg),
    ];

    return Column(
      children: [
        Expanded(child: ListView(children: rows)),
        _ApplyBar(
          pending: pending,
          bytes: bytes,
          onApply: pending == 0 ? null : _apply,
          onKeepReviewing: () => Navigator.of(context).maybePop(),
        ),
      ],
    );
  }

  Future<void> _resolve(SessionItem item, _Fix fix) async {
    final engine = _state.sessionEngine;
    switch (fix) {
      case _Fix.retry:
        await _change(
          (s) => engine.resolveConflictOrDestination(
            session: s,
            itemId: item.itemId,
          ),
        );
      case _Fix.keepBoth:
        await _change(
          (s) => engine.resolveConflictOrDestination(
            session: s,
            itemId: item.itemId,
            conflictResolution: 'keepBoth',
          ),
        );
      case _Fix.skip:
        await _change(
          (s) => engine.updatePendingDecisionFromFinalReview(
            session: s,
            itemId: item.itemId,
            newDecision: DecisionType.unmarked,
          ),
        );
      case _Fix.remove:
        await _change((s) => engine.removeItem(s, item.itemId));
      case _Fix.checkAgain:
        await _change((s) => engine.recheckItem(s, item.itemId));
      case _Fix.markDone:
        await _change((s) => engine.markDone(s, item.itemId));
      case _Fix.deleteForGood:
        _permanentOk.add(item.itemId);
        await _change(
          (s) => engine.resolveConflictOrDestination(
            session: s,
            itemId: item.itemId,
          ),
        );
      case _Fix.keepInstead:
        await _change(
          (s) => engine.updatePendingDecisionFromFinalReview(
            session: s,
            itemId: item.itemId,
            newDecision: DecisionType.keep,
          ),
        );
      case _Fix.chooseFolder:
      case _Fix.reconnect:
        final picked = await _state.addLocalFolder();
        if (picked == null) return;
        await _change(
          (s) => engine.resolveConflictOrDestination(
            session: s,
            itemId: item.itemId,
            newDestinationUri: fix == _Fix.chooseFolder ? picked.uri : null,
            newDestinationLabel: fix == _Fix.chooseFolder ? picked.label : null,
          ),
        );
    }
  }

  Future<void> _retryAllUnavailable(List<SessionItem> items) async {
    final ids = items.map((i) => i.itemId).toList();
    await _change((s) => _state.sessionEngine.recheckItems(s, ids));
  }

  Future<void> _locateUnavailableFolder(List<SessionItem> items) async {
    final picked = await _state.addLocalFolder();
    if (picked == null || !mounted) return;
    final s = _session;
    if (s == null) return;
    try {
      final result = await _state.sessionEngine.relocateUnavailableInFolder(
        session: s,
        itemIds: items.map((i) => i.itemId),
        folderUri: picked.uri,
      );
      if (!mounted) return;
      setState(() => _session = result.session);
      showWSnackbar(
        context,
        result.foundCount > 0
            ? 'Found ${result.foundCount} of ${items.length} files in ${picked.label}.'
            : 'None of those files were found in ${picked.label}.',
      );
    } catch (_) {
      if (mounted) showWSnackbar(context, 'Could not scan that folder.');
    }
  }

  Future<void> _removeAllUnavailable(List<SessionItem> items) async {
    final ids = items.map((i) => i.itemId).toList();
    await _change((s) => _state.sessionEngine.removeItems(s, ids));
  }

  Future<void> _recreateMissingDestGroup(List<SessionItem> items) async {
    final destUri = items.first.destinationUri;
    final label = items.first.destinationLabel ?? 'Folder';
    if (destUri == null) return;
    final res = await _state.gateway.recreateFolder(destUri);
    if (!mounted) return;
    if (!res.isSuccess) {
      showWSnackbar(context, res.message ?? 'Could not recreate folder.');
      return;
    }
    final ids = items.map((i) => i.itemId).toList();
    await _change(
      (s) => _state.sessionEngine.updateDestinationForItems(
        session: s,
        itemIds: ids,
        destinationUri: res.resultUri ?? destUri,
        destinationLabel: label,
      ),
    );
  }

  Future<void> _retargetMissingDestGroup(List<SessionItem> items) async {
    final picked = await _state.addLocalFolder();
    if (picked == null || !mounted) return;
    final ids = items.map((i) => i.itemId).toList();
    await _change(
      (s) => _state.sessionEngine.updateDestinationForItems(
        session: s,
        itemIds: ids,
        destinationUri: picked.uri,
        destinationLabel: picked.label,
      ),
    );
  }

  Future<void> _unmarkGroup(List<SessionItem> items) async {
    final ids = items.map((i) => i.itemId).toList();
    await _change((s) => _state.sessionEngine.unmarkItems(s, ids));
  }
}

// ------------------------------------------------------------ pieces

class _ReviewHeader extends StatelessWidget {
  const _ReviewHeader({required this.onBack, required this.onMenu});

  final VoidCallback onBack;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Padding(
      padding: const EdgeInsets.all(WSpace.xxs),
      child: Row(
        children: [
          WIconButton(
            icon: Symbols.arrow_back_rounded,
            tooltip: 'Keep reviewing',
            onPressed: onBack,
          ),
          const SizedBox(width: WSpace.xxs),
          Expanded(
            child: Text(
              'Check before applying',
              style: WType.title.copyWith(color: c.ink),
            ),
          ),
          PopupMenuButton<int>(
            tooltip: 'More',
            icon: Icon(Symbols.more_vert_rounded, color: c.ink),
            onSelected: (_) => onMenu(),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 0, child: Text('Finish without applying')),
            ],
          ),
        ],
      ),
    );
  }
}

class _TotalHero extends StatelessWidget {
  const _TotalHero({
    required this.bytes,
    required this.discards,
    required this.moves,
    required this.keeps,
    required this.toTrash,
  });

  final int bytes;
  final int discards;
  final int moves;
  final int keeps;
  final bool toTrash;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final parts = [
      if (discards > 0) '$discards to discard',
      if (moves > 0) '$moves to move',
      if (keeps > 0) '$keeps to keep',
    ];
    return WCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (discards > 0) ...[
            Text(
              formatBytes(bytes),
              style: WType.figures(WType.display).copyWith(color: c.ink),
            ),
            Text(
              'will be freed',
              style: WType.body.copyWith(color: c.inkMuted),
            ),
          ] else
            Text(
              parts.isEmpty ? 'No changes yet' : 'Nothing will be deleted',
              style: WType.title.copyWith(color: c.ink),
            ),
          if (parts.isNotEmpty) ...[
            const SizedBox(height: WSpace.sm),
            Text(
              parts.join(', '),
              style: WType.figures(WType.caption).copyWith(color: c.inkMuted),
            ),
          ],
          if (discards > 0) ...[
            const SizedBox(height: WSpace.xxs),
            Row(
              children: [
                Icon(
                  toTrash
                      ? Symbols.restore_from_trash_rounded
                      : Symbols.warning_rounded,
                  size: WSize.iconSmall,
                  color: toTrash ? c.inkMuted : c.warning,
                ),
                const SizedBox(width: WSpace.xxs),
                Expanded(
                  child: Text(
                    toTrash
                        ? 'Discards go to Trash, where you can restore them.'
                        : 'Discards are deleted for good.',
                    style: WType.caption.copyWith(
                      color: toTrash ? c.inkMuted : c.warning,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
      child: WCard(
        padding: EdgeInsets.zero,
        child: Column(children: children),
      ),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({
    required this.item,
    required this.state,
    required this.onTap,
    this.trailing,
    this.badgeLabel,
    this.badgeWarning = false,
  });

  final SessionItem item;
  final WhittleAppState state;
  final VoidCallback onTap;
  final String? trailing;
  final String? badgeLabel;
  final bool badgeWarning;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final warn = item.file.safetyWarning.requiresExtraWarning
        ? (item.file.safetyWarning.warningTitle ?? 'Important file')
        : null;
    final badge = badgeLabel == null
        ? null
        : Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: badgeWarning ? c.warningTint : c.sunken,
              borderRadius: WRadius.smAll,
              border: Border.all(
                color: badgeWarning
                    ? c.warning.withValues(alpha: 0.35)
                    : c.hairline,
              ),
            ),
            child: Text(
              badgeLabel!,
              style: WType.caption.copyWith(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: badgeWarning ? c.warning : c.inkMuted,
              ),
            ),
          );
    return WListRow(
      leading: WRowThumbnail(
        child: FileThumbnail(
          entry: item.file,
          gateway: state.gateway,
          size: WSize.leading,
          borderRadius: 0,
        ),
      ),
      title: item.file.name,
      subtitle: warn ?? item.file.parentPath,
      trailing: badge == null
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (trailing != null)
                  Text(
                    trailing!,
                    style: WType.figures(WType.caption)
                        .copyWith(color: c.inkMuted),
                  ),
                const SizedBox(height: 2),
                badge,
              ],
            ),
      value: badge == null ? trailing : null,
      onTap: onTap,
    );
  }
}

class _BulkUnavailableCard extends StatelessWidget {
  const _BulkUnavailableCard({
    required this.items,
    required this.expanded,
    required this.onToggleExpand,
    required this.onRetryAll,
    required this.onLocateFolder,
    required this.onRemoveAll,
  });

  final List<SessionItem> items;
  final bool expanded;
  final VoidCallback onToggleExpand;
  final VoidCallback onRetryAll;
  final VoidCallback onLocateFolder;
  final VoidCallback onRemoveAll;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WSpace.gutter,
        0,
        WSpace.gutter,
        WSpace.xs,
      ),
      child: WCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Symbols.warning_rounded,
                  size: WSize.iconSmall,
                  color: c.warning,
                ),
                const SizedBox(width: WSpace.xs),
                Expanded(
                  child: Text(
                    'Unavailable files (${items.length})',
                    style: WType.label.copyWith(color: c.ink),
                  ),
                ),
                WButton.text(
                  label: expanded ? 'Hide' : 'Show all',
                  onPressed: onToggleExpand,
                ),
              ],
            ),
            const SizedBox(height: WSpace.xxs),
            Text(
              'These files were moved, renamed, or deleted outside Whittle. '
              'They are not counted toward freed space.',
              style: WType.caption.copyWith(color: c.inkMuted),
            ),
            if (expanded) ...[
              const SizedBox(height: WSpace.xs),
              for (final item in items)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    item.file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: WType.caption.copyWith(color: c.ink),
                  ),
                ),
            ],
            const SizedBox(height: WSpace.sm),
            Wrap(
              spacing: WSpace.xs,
              runSpacing: WSpace.xs,
              children: [
                WButton.secondary(label: 'Retry all', onPressed: onRetryAll),
                WButton.secondary(
                  label: 'Locate folder',
                  onPressed: onLocateFolder,
                ),
                WButton.text(
                  label: 'Remove all ${items.length}',
                  onPressed: onRemoveAll,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _BulkMissingDestCard extends StatelessWidget {
  const _BulkMissingDestCard({
    required this.folderLabel,
    required this.items,
    required this.canRecreate,
    required this.expanded,
    required this.onToggleExpand,
    required this.onRecreate,
    required this.onPickFolder,
    required this.onUnmarkAll,
  });

  final String folderLabel;
  final List<SessionItem> items;
  final bool canRecreate;
  final bool expanded;
  final VoidCallback onToggleExpand;
  final VoidCallback onRecreate;
  final VoidCallback onPickFolder;
  final VoidCallback onUnmarkAll;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WSpace.gutter,
        0,
        WSpace.gutter,
        WSpace.xs,
      ),
      child: WCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Symbols.folder_off_rounded,
                  size: WSize.iconSmall,
                  color: c.warning,
                ),
                const SizedBox(width: WSpace.xs),
                Expanded(
                  child: Text(
                    'Missing folder: $folderLabel (${items.length})',
                    style: WType.label.copyWith(color: c.ink),
                  ),
                ),
                WButton.text(
                  label: expanded ? 'Hide' : 'Show all',
                  onPressed: onToggleExpand,
                ),
              ],
            ),
            const SizedBox(height: WSpace.xxs),
            Text(
              'The destination folder is no longer available for these '
              '${items.length} files.',
              style: WType.caption.copyWith(color: c.inkMuted),
            ),
            if (expanded) ...[
              const SizedBox(height: WSpace.xs),
              for (final item in items)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(
                    item.file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: WType.caption.copyWith(color: c.ink),
                  ),
                ),
            ],
            const SizedBox(height: WSpace.sm),
            Wrap(
              spacing: WSpace.xs,
              runSpacing: WSpace.xs,
              children: [
                if (canRecreate)
                  WButton.secondary(
                    label: 'Recreate folder',
                    onPressed: onRecreate,
                  ),
                WButton.secondary(
                  label: 'Pick folder for all ${items.length}',
                  onPressed: onPickFolder,
                ),
                WButton.text(label: 'Unmark all', onPressed: onUnmarkAll),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

enum _Fix {
  retry('Retry'),
  keepBoth('Keep both'),
  skip('Skip'),
  remove('Remove'),
  checkAgain('Check again'),
  markDone('Mark done'),
  deleteForGood('Delete for good'),
  keepInstead('Keep instead'),
  chooseFolder('Choose folder'),
  reconnect('Reconnect');

  const _Fix(this.label);
  final String label;
}

List<_Fix> _fixesFor(SessionItem item) {
  final err = (item.lastError ?? '').toLowerCase();
  return switch (item.executionStatus) {
    ExecutionStatus.conflict => [_Fix.keepBoth, _Fix.skip],
    ExecutionStatus.unavailable => [_Fix.checkAgain, _Fix.remove],
    ExecutionStatus.trashUnavailable => [_Fix.deleteForGood, _Fix.keepInstead],
    ExecutionStatus.needsInspection => [_Fix.checkAgain, _Fix.markDone],
    _ when err.contains('destination') => [_Fix.chooseFolder, _Fix.skip],
    _ when err.contains('access') || err.contains('permission') => [
      _Fix.reconnect,
      _Fix.skip,
    ],
    _ => [_Fix.retry, _Fix.skip],
  };
}

class _IssueRow extends StatelessWidget {
  const _IssueRow({
    required this.item,
    required this.gateway,
    required this.onAction,
  });

  final SessionItem item;
  final WhittleAppState gateway;
  final ValueChanged<_Fix> onAction;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final fixes = _fixesFor(item);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WSpace.md,
        WSpace.sm,
        WSpace.md,
        WSpace.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Symbols.error_rounded,
                size: WSize.iconSmall,
                color: c.warning,
              ),
              const SizedBox(width: WSpace.xs),
              Expanded(
                child: Text(
                  item.file.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: WType.label.copyWith(color: c.ink),
                ),
              ),
            ],
          ),
          const SizedBox(height: WSpace.xxs),
          Text(
            item.lastError ?? 'This change did not go through.',
            style: WType.caption.copyWith(color: c.inkMuted),
          ),
          const SizedBox(height: WSpace.xs),
          Wrap(
            spacing: WSpace.xs,
            children: [
              WButton.secondary(
                label: fixes.first.label,
                onPressed: () => onAction(fixes.first),
              ),
              for (final f in fixes.skip(1))
                WButton.text(label: f.label, onPressed: () => onAction(f)),
            ],
          ),
        ],
      ),
    );
  }
}

class _ApplyBar extends StatelessWidget {
  const _ApplyBar({
    required this.pending,
    required this.bytes,
    required this.onApply,
    required this.onKeepReviewing,
  });

  final int pending;
  final int bytes;
  final VoidCallback? onApply;
  final VoidCallback onKeepReviewing;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.hairline)),
      ),
      padding: const EdgeInsets.fromLTRB(
        WSpace.gutter,
        WSpace.sm,
        WSpace.gutter,
        WSpace.xs,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (bytes > 0)
            WButton.destructive(
              label: 'Free ${formatBytes(bytes)}',
              icon: Symbols.delete_sweep_rounded,
              expand: true,
              onPressed: onApply,
            )
          else
            WButton.primary(
              label: pending == 0
                  ? 'Nothing to apply'
                  : 'Apply $pending ${pending == 1 ? 'change' : 'changes'}',
              expand: true,
              onPressed: onApply,
            ),
          WButton.text(
            label: 'Keep reviewing',
            expand: true,
            onPressed: onKeepReviewing,
          ),
        ],
      ),
    );
  }
}

class _ApplyingView extends StatelessWidget {
  const _ApplyingView({
    required this.done,
    required this.total,
    required this.current,
    required this.onStop,
  });

  final int done;
  final int total;
  final String current;
  final VoidCallback? onStop;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final value = total == 0 ? null : done / total;
    return Padding(
      padding: const EdgeInsets.all(WSpace.lg),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const WhittleBirdMascot(mood: WhittleBirdMood.peck, size: 140),
          const SizedBox(height: WSpace.lg),
          Text('Cleaning up…', style: WType.title.copyWith(color: c.ink)),
          const SizedBox(height: WSpace.md),
          WProgressBar(
            value: value,
            semanticLabel: 'Applying changes',
            semanticValue: '$done of $total',
          ),
          const SizedBox(height: WSpace.xs),
          Text(
            '$done of $total',
            style: WType.figures(WType.label).copyWith(color: c.ink),
          ),
          const SizedBox(height: WSpace.xxs),
          Text(
            current,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: WType.caption.copyWith(color: c.inkMuted),
          ),
          const SizedBox(height: WSpace.lg),
          Text(
            'Keep Whittle open until this finishes.',
            style: WType.caption.copyWith(color: c.inkMuted),
          ),
          const SizedBox(height: WSpace.xs),
          WButton.text(
            label: onStop == null ? 'Stopping…' : 'Stop after this file',
            onPressed: onStop,
          ),
        ],
      ),
    );
  }
}

class _DoneView extends StatelessWidget {
  const _DoneView({
    required this.summary,
    required this.issueCount,
    required this.onShowIssues,
    required this.onDone,
  });

  final ApplyBatchSummary summary;
  final int issueCount;
  final VoidCallback onShowIssues;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final ok = summary.outcomes.where(
      (o) => o.status == ExecutionStatus.succeeded,
    );
    final moved = ok.where((o) => o.decision == DecisionType.move).length;
    final sorted = summary.succeededCount;
    final freed = summary.reclaimedBytes;
    return Padding(
      padding: const EdgeInsets.all(WSpace.lg),
      child: Column(
        children: [
          const Spacer(),
          WhittleBirdMascot(
            mood: issueCount == 0
                ? WhittleBirdMood.happy
                : WhittleBirdMood.surprised,
            size: 150,
          ),
          const SizedBox(height: WSpace.lg),
          Semantics(
            liveRegion: true,
            child: Text(
              freed > 0 ? 'You freed ${formatBytes(freed)}' : 'All done',
              textAlign: TextAlign.center,
              style: WType.display.copyWith(color: c.ink),
            ),
          ),
          const SizedBox(height: WSpace.xs),
          Text(
            [
              '$sorted ${sorted == 1 ? 'file' : 'files'} sorted',
              if (moved > 0) '$moved moved',
            ].join(', '),
            style: WType.figures(WType.body).copyWith(color: c.inkMuted),
          ),
          if (issueCount > 0) ...[
            const SizedBox(height: WSpace.lg),
            WCard(
              padding: EdgeInsets.zero,
              child: WListRow(
                leading: WRowIcon(
                  Symbols.error_rounded,
                  color: c.warning,
                  background: c.warningTint,
                ),
                title:
                    '$issueCount ${issueCount == 1 ? 'needs' : 'need'} a look',
                subtitle: 'Nothing was lost. See what to do.',
                chevron: true,
                onTap: onShowIssues,
              ),
            ),
          ],
          const Spacer(),
          WButton.primary(label: 'Done', expand: true, onPressed: onDone),
        ],
      ),
    );
  }
}
