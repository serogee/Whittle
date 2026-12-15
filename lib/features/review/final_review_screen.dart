import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../design/design.dart';
import '../../domain/duplicate_scanner.dart';
import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../domain/session_engine.dart';
import '../../state/whittle_app_state.dart';
import '../../widgets/file_thumbnail.dart';
import '../../widgets/whittle_rive_art.dart';
import 'finish_cleanup.dart';
import 'review_screen.dart';

enum _Phase { review, applying, done }

/// A file in a question, and what the user should know about it.
typedef _NotedFile = ({SessionItem item, String note, bool moved});

/// What a session still holds, which decides the buttons offered.
class _Left {
  _Left.of(
    CleanupSession s,
    Set<String> setAside, [
    Set<String> heldOut = const {},
  ]) : ready = s.items
           .where((i) => _isReady(i) && !_isHeld(i, heldOut))
           .toList(),
       held = s.items.where((i) => _isReady(i) && _isHeld(i, heldOut)).toList(),
       issues = s.items.where(_isIssue).toList(),
       applied = s.items.where((i) => i.applied).length,
       alreadyDeleted = s.items.where((i) => i.wasAlreadyDeleted).length,
       undecided = s.items
           .where((i) => !i.isDecided && !_isSkipped(i, setAside))
           .length,
       skipped = s.items
           .where((i) => !i.isDecided && _isSkipped(i, setAside))
           .length;

  /// Marked, and nothing stands in the way of applying it.
  final List<SessionItem> ready;

  /// The same, but marked in another cleanup and left out this time.
  final List<SessionItem> held;

  /// Marked, but the last try did not go through. Never retried on its own.
  final List<SessionItem> issues;
  final int applied;

  /// Files marked Discard that were deleted somewhere else first. They count
  /// as applied.
  final int alreadyDeleted;

  /// Files with no choice that were not skipped either.
  final int undecided;

  /// Files skipped here or while reviewing; they wait for the next visit.
  final int skipped;

  int get readyDiscardBytes => ready
      .where((i) => i.decision == DecisionType.discard)
      .fold(0, (s, i) => s + (i.file.sizeBytes > 0 ? i.file.sizeBytes : 0));

  /// Every file is applied, so the session has nothing more to offer.
  bool get nothing =>
      ready.isEmpty &&
      held.isEmpty &&
      issues.isEmpty &&
      undecided == 0 &&
      skipped == 0;

  static bool _isReady(SessionItem i) => i.hasPendingDecision && !_isIssue(i);

  static bool _isHeld(SessionItem i, Set<String> heldOut) =>
      i.markedElsewhere && heldOut.contains(i.markSessionId);

  static bool _isSkipped(SessionItem i, Set<String> setAside) =>
      i.skipped || setAside.contains(i.itemId);

  static bool _isIssue(SessionItem i) =>
      i.hasPendingDecision &&
      i.executionStatus != ExecutionStatus.pending &&
      i.executionStatus != ExecutionStatus.succeeded &&
      i.executionStatus != ExecutionStatus.inProgress;
}

/// The last look before anything changes on disk: what will be freed, what
/// moves where, and one button that says exactly what happens. Then it
/// applies, shows progress, and ends on a clear result with a fix for every
/// file that needs one.
class FinalReviewScreen extends StatefulWidget {
  const FinalReviewScreen({
    super.key,
    required this.sessionId,
    this.openedFromReview = false,
    this.setAside,
  });

  final String sessionId;

  /// The review is the screen underneath, so going back returns to it.
  final bool openedFromReview;

  /// Files skipped here during this visit. Shared with the review, which
  /// leaves them out.
  final Set<String>? setAside;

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

  late final Set<String> _setAside = widget.setAside ?? {};

  /// Other cleanups whose marks are left out this time.
  final Set<String> _heldOut = {};

  _Left _leftOf(CleanupSession session) =>
      _Left.of(session, _setAside, _heldOut);

  late final WhittleAppState _state = WhittleScope.read(context);

  @override
  void dispose() {
    // Under it the review is still open, and that one closes the cleanup.
    if (!widget.openedFromReview && !_loading) {
      unawaited(
        _state
            .leftCleanup(widget.sessionId, fromReview: false)
            .catchError((_) => false), // The next start does this.
      );
    }
    super.dispose();
  }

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

  /// A tap on the button is being handled, so a second one does nothing.
  bool _starting = false;

  Future<void> _apply() async {
    if (_starting) return;
    _starting = true;
    try {
      await _checkAndApply();
    } finally {
      _starting = false;
    }
  }

  Future<void> _checkAndApply() async {
    final shown = _session;
    if (shown == null || _phase == _Phase.applying) return;
    final state = _state;
    final pref = state.settings.deletionPreference;
    // Another cleanup can have changed a mark or applied it meanwhile.
    final session = await state.db.loadSession(widget.sessionId);
    if (!mounted) return;
    if (session == null || !_sameChanges(shown, session)) {
      setState(() => _session = session);
      showWSnackbar(
        context,
        'Another cleanup changed these. Check them again.',
      );
      return;
    }
    final ready = _leftOf(session).ready;
    final elsewhere = await _changedElsewhere(ready);
    if (!mounted) return;
    if (elsewhere.isNotEmpty) {
      final n = elsewhere.length;
      final moved = elsewhere.where((k) => k.moved).length;
      final onlyDiscards = elsewhere.every(
        (k) => k.item.decision == DecisionType.discard,
      );
      final leaveOut = await _confirm(
        title: moved == 0
            ? '$n of these ${n == 1 ? 'is' : 'are'} kept elsewhere'
            : moved < n
            ? '$n of these were kept or moved elsewhere'
            : n == 1
            ? '1 of these was moved after you marked it'
            : '$n of these were moved after you marked them',
        body: n > 4 ? 'And ${n - 4} more' : null,
        files: elsewhere.take(4).toList(),
        confirm: 'Leave ${n == 1 ? 'it' : 'them'} out',
        cancel:
            '${onlyDiscards ? 'Discard' : 'Change'} '
            '${n == 1 ? 'it' : 'them'} too',
      );
      if (leaveOut == null || !mounted) return;
      if (leaveOut) {
        await _skip([for (final k in elsewhere) k.item]);
        final left = {for (final k in elsewhere) k.item.itemId};
        ready.removeWhere((i) => left.contains(i.itemId));
        if (ready.isEmpty || !mounted) return;
      }
    }
    final lastCopies = await _lastCopies(ready);
    if (!mounted) return;
    if (lastCopies.isNotEmpty) {
      final n = lastCopies.length;
      final keep = await _confirm(
        title: 'No copy would be left',
        body: n == 1
            ? '${lastCopies.single.first.file.name} has no other copy on this '
                  'phone. If you discard it, the file is gone.'
            : '$n files have no other copy on this phone. If you discard '
                  'them, the files are gone.',
        confirm: n == 1 ? 'Keep this copy' : 'Keep one of each',
        cancel: n == 1 ? 'Discard it anyway' : 'Discard them all',
      );
      if (keep == null || !mounted) return;
      if (keep) {
        final kept = [for (final copies in lastCopies) copies.first];
        await _skip(kept);
        final left = {for (final i in kept) i.itemId};
        ready.removeWhere((i) => left.contains(i.itemId));
        if (ready.isEmpty || !mounted) return;
      }
    }
    final discards = ready
        .where((i) => i.decision == DecisionType.discard)
        .toList();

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
              'Android has no Trash for '
              '${noTrash.length == 1 ? 'this file' : 'these files'}, so '
              '${noTrash.length == 1 ? 'it' : 'they'} would be deleted for '
              'good. Leave ${noTrash.length == 1 ? 'it' : 'them'} out to keep '
              '${noTrash.length == 1 ? 'it' : 'them'}.',
          confirm: 'Delete them for good',
          cancel: 'Leave them out',
          destructive: true,
        );
        // Closing the sheet means not now, like the other questions here.
        if (ok == null || !mounted) return;
        if (ok) {
          _permanentOk.addAll(noTrash.map((e) => e.itemId));
        } else {
          await _skip(noTrash);
          final left = {for (final i in noTrash) i.itemId};
          ready.removeWhere((i) => left.contains(i.itemId));
          if (ready.isEmpty || !mounted) return;
        }
      }
    }

    setState(() {
      _phase = _Phase.applying;
      _cancelled = false;
      _done = 0;
      _total = ready.length;
      _current = '';
    });

    final result = await state.sessionEngine.applyChanges(
      session: _session!,
      deletionPreference: pref,
      confirmedPermanentFallbackIds: _permanentOk,
      itemIds: {for (final i in ready) i.itemId},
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
    await state.afterApply(result.session, outcomes: result.summary.outcomes);
    if (!mounted) return;
    setState(() {
      _session = result.session;
      _summary = result.summary;
      _phase = _Phase.done;
    });
  }

  /// Whether both have the same changes waiting.
  static bool _sameChanges(CleanupSession a, CleanupSession b) {
    Set<(String, DecisionType, String?)> of(CleanupSession s) => {
      for (final i in s.items)
        if (i.hasPendingDecision) (i.itemId, i.decision, i.destinationUri),
    };
    return setEquals(of(a), of(b));
  }

  /// Files about to be deleted or moved that were kept in another cleanup, or
  /// moved, since they were marked, with what is known about that. A file
  /// marked after it is left alone: the mark is the latest choice.
  Future<List<_NotedFile>> _changedElsewhere(List<SessionItem> ready) async {
    final changes = [
      for (final i in ready)
        if (i.decision != DecisionType.keep) i,
    ];
    if (changes.isEmpty) return const [];
    final db = _state.db;
    final waiting = await db.waitingKeepsOutside(widget.sessionId);
    final kept = await db.keptTimes([for (final i in changes) i.file]);

    String day(DateTime at) {
      final date = formatShortDate(at);
      return date.startsWith('Today') ? 't${date.substring(1)}' : 'on $date';
    }

    _NotedFile? noted(SessionItem i) {
      for (final key in i.file.reviewKeys) {
        final title = waiting[key];
        if (title == null) continue;
        return (
          item: i,
          note: 'Marked Keep in $title, not applied yet',
          moved: false,
        );
      }
      if (i.movedAt case final at?) {
        return (item: i, note: 'Moved to ${i.movedTo} ${day(at)}', moved: true);
      }
      final at = kept[i.file.uri];
      final decided = i.decidedAt;
      if (at == null || (decided != null && decided.isAfter(at))) return null;
      return (item: i, note: 'Kept ${day(at)}', moved: false);
    }

    return changes.map(noted).nonNulls.toList();
  }

  /// Duplicates about to be deleted with no copy left afterwards: the others
  /// went meanwhile, or are marked Discard too. One list for each file, with
  /// the copy to keep first.
  Future<List<List<SessionItem>>> _lastCopies(List<SessionItem> ready) async {
    final groups = <String, List<SessionItem>>{};
    final state = _state;
    // A Discard can come from a duplicate scan that is another cleanup.
    final found = await state.db.savedCopies([
      for (final i in ready)
        if (i.decision == DecisionType.discard && i.copies.isEmpty) i.file,
    ]);
    for (var i in ready) {
      if (i.decision != DecisionType.discard) continue;
      if (found[i.file.uri] case final copies?) i = i.copyWith(copies: copies);
      if (i.copies.isEmpty) continue;
      final ids = [i.file.id, for (final f in i.copies) f.id]..sort();
      groups.putIfAbsent(ids.join('\n'), () => []).add(i);
    }
    if (groups.isEmpty) return const [];
    final atRisk = await DuplicateScanner.groupsLosingLastCopy(
      gateway: state.gateway,
      groups: [
        for (final MapEntry(:key, value: items) in groups.entries)
          DuplicateGroup(
            hash: key,
            sizeBytes: items.first.file.sizeBytes,
            files: [items.first.file, ...items.first.copies],
          ),
      ],
      selectedIds: {
        for (final items in groups.values) ...items.map((i) => i.file.id),
      },
      discardKeys: await state.db.discardFileKeys(),
    );
    return [for (final g in atRisk) groups[g.hash]!];
  }

  Future<bool?> _confirm({
    required String title,
    required String confirm,
    String? body,
    List<_NotedFile> files = const [],
    String cancel = 'Go back',
    bool destructive = false,
  }) {
    return showWBottomSheet<bool>(
      context: context,
      title: title,
      scrollable: files.isNotEmpty,
      builder: (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final f in files)
            WListRow(
              leading: WRowThumbnail(
                child: FileThumbnail(
                  entry: f.item.file,
                  gateway: _state.gateway,
                  size: WSize.leading,
                  borderRadius: 0,
                ),
              ),
              title: f.item.file.name,
              subtitle: f.note,
            ),
          if (body != null)
            Text(
              body,
              style: WType.body.copyWith(color: WColors.of(ctx).inkMuted),
            ),
        ],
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

  /// Ends the session for good. Asks first when choices would be dropped,
  /// when skipped files are waiting, or when nothing was applied at all.
  Future<void> _finish() async {
    if (_starting) return;
    _starting = true;
    try {
      final closed = await finishCleanup(context, widget.sessionId);
      if (!mounted) return;
      if (closed) return _leave();
      // Some Keeps may be saved by now.
      final now = await _state.db.loadSession(widget.sessionId);
      if (mounted && now != null) setState(() => _session = now);
    } finally {
      _starting = false;
    }
  }

  /// Saves the session for another day. Its review closes too, so opening it
  /// again starts a new visit with the skipped files back.
  Future<void> _doneForNow() async {
    final state = _state;
    state.closeWorkspaceTabsForSession(widget.sessionId);
    _leave();
    await state.refreshSessions();
  }

  /// Back to where the cleanup started.
  void _leave() => Navigator.of(context).popUntil((r) => r.isFirst);

  /// An edited file needs a new choice, so its mark goes and the review opens
  /// on it.
  Future<void> _reviewAgain(SessionItem item) async {
    await _change((s) => _state.sessionEngine.reviewAgain(s, item.itemId));
    final now = _session?.items
        .where((i) => i.itemId == item.itemId)
        .firstOrNull;
    // It can be gone by now, which settles it.
    if (!mounted || now == null || now.isDecided) return;
    _setAside.remove(item.itemId);
    await _keepReviewing(startAt: item.itemId);
  }

  /// Back to the review, at the file [startAt] when given.
  Future<void> _keepReviewing({String? startAt}) async {
    final nav = Navigator.of(context);
    if (widget.openedFromReview) {
      nav.pop(startAt);
      return;
    }
    final state = _state;
    await nav.pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => ReviewScreen(
          sessionId: widget.sessionId,
          setAside: _setAside,
          startAt: startAt,
        ),
      ),
    );
    await state.refreshSessions();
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
          left: _leftOf(session),
          onShowReview: () => setState(() => _phase = _Phase.review),
          onKeepReviewing: _keepReviewing,
          onDoneForNow: _doneForNow,
          onFinish: _finish,
        ),
        _Phase.review => _buildReview(session),
      };
    }
    // Going back from a completed result finishes it, the same as Done, so an
    // empty session is never left behind.
    final completed =
        _phase == _Phase.done &&
        session != null &&
        session.items.every((i) => i.applied);
    return PopScope(
      canPop: _phase != _Phase.applying && !completed,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && completed) _finish();
      },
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
    final left = _leftOf(session);
    List<SessionItem> own(DecisionType decision) => [
      for (final i in left.ready)
        if (i.decision == decision && !i.markedElsewhere) i,
    ];
    int count(DecisionType decision) =>
        left.ready.where((i) => i.decision == decision).length;
    final discards = own(DecisionType.discard);
    final moves = own(DecisionType.move);
    final keeps = own(DecisionType.keep);
    final elsewhere = <String, List<SessionItem>>{};
    for (final i in session.items) {
      if (!i.markedElsewhere || !_Left._isReady(i)) continue;
      elsewhere.putIfAbsent(i.markSessionId!, () => []).add(i);
    }
    final issues = left.issues;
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
    final toTrash =
        state.settings.deletionPreference ==
        DeletionPreference.trashWhenAvailable;
    final skippable = issues
        .where((i) => i.executionStatus != ExecutionStatus.unavailable)
        .toList();

    // Moves grouped by destination.
    final byDest = <String, List<SessionItem>>{};
    for (final m in moves) {
      byDest.putIfAbsent(m.destinationLabel ?? 'Folder', () => []).add(m);
    }

    final rows = <Widget>[
      _ReviewHeader(
        onBack: () => Navigator.of(context).maybePop(),
        onMenu: _finish,
        menuLabel: left.applied == 0
            ? 'Finish without applying'
            : 'Finish session',
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
        child: _TotalHero(
          bytes: left.readyDiscardBytes,
          discards: count(DecisionType.discard),
          moves: count(DecisionType.move),
          keeps: count(DecisionType.keep),
          alreadyDeleted: left.alreadyDeleted,
          toTrash: toTrash,
        ),
      ),
      if (issues.isNotEmpty) ...[
        WSectionHeader(
          title: 'Needs a look',
          value: '${issues.length}',
          actionLabel: skippable.length > 1 ? 'Skip all' : null,
          onAction: () => _skip(skippable),
        ),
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
              onSkipAll: () => _skip(entry.value),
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
      if (discards.isNotEmpty) ...[
        WSectionHeader(
          title: 'Discard',
          value:
              '${discards.length}, '
              '${formatBytes(discards.fold(0, (s, i) => s + max(i.file.sizeBytes, 0)))}',
        ),
        _Group(
          children: [
            for (final i in discards)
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
      for (final MapEntry(key: id, value: items) in elsewhere.entries) ...[
        WSectionHeader(
          title: 'Marked in ${items.first.markedIn ?? 'another cleanup'}',
          value: '${items.length}',
          actionLabel: _heldOut.contains(id) ? 'Put back' : 'Leave out',
          onAction: () => setState(() {
            if (!_heldOut.remove(id)) _heldOut.add(id);
          }),
        ),
        if (_heldOut.contains(id))
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
            child: Text(
              'Left out this time. ${items.length == 1 ? 'It stays' : 'They stay'} '
              'marked.',
              style: WType.caption.copyWith(color: c.inkMuted),
            ),
          )
        else
          _Group(
            children: [
              for (final i in items)
                _FileRow(
                  item: i,
                  state: state,
                  trailing: formatBytes(i.file.sizeBytes),
                  badgeLabel: switch (i.decision) {
                    DecisionType.move =>
                      'Move to ${i.destinationLabel ?? 'folder'}',
                    DecisionType.keep => 'Keep',
                    _ when toTrash && i.file.isTrashSupported => 'Discard',
                    _ => 'Discard for good',
                  },
                  badgeWarning:
                      i.decision == DecisionType.discard &&
                      !(toTrash && i.file.isTrashSupported),
                  onTap: () => _editDecision(i),
                ),
            ],
          ),
      ],
      if (left.ready.isEmpty && left.held.isEmpty && issues.isEmpty)
        Padding(
          padding: const EdgeInsets.only(top: WSpace.xl),
          child: WEmptyState(message: _nothingReady(left)),
        ),
      const SizedBox(height: WSpace.lg),
    ];

    return Column(
      children: [
        Expanded(child: ListView(children: rows)),
        _ApplyBar(
          left: left,
          onApply: _apply,
          onKeepReviewing: _keepReviewing,
          onDoneForNow: _doneForNow,
          onFinish: _finish,
        ),
      ],
    );
  }

  static String _nothingReady(_Left left) {
    final n = left.undecided;
    if (n == 0) {
      return left.nothing
          ? 'Everything here is applied.'
          : 'Nothing left to apply.';
    }
    if (left.applied == 0) {
      return 'Nothing is marked. Keep reviewing to mark some files, or '
          'finish and leave them all as they are.';
    }
    return '${left.applied} applied. $n '
        '${n == 1 ? 'file has' : 'files have'} no choice '
        'and will stay where ${n == 1 ? 'it is' : 'they are'}.';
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
        await _skip([item]);
      case _Fix.reviewAgain:
        await _reviewAgain(item);
      case _Fix.locate:
        await _locateUnavailableFolder([item]);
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
            ? items.length == 1
                  ? 'Found it in ${picked.label}.'
                  : 'Found ${result.foundCount} of ${items.length} files in '
                        '${picked.label}.'
            : items.length == 1
            ? 'That file was not found in ${picked.label}.'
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

  /// Clears the marks and keeps the files out of sight until the session is
  /// opened again.
  Future<void> _skip(List<SessionItem> items) async {
    final ids = items.map((i) => i.itemId).toList();
    await _change((s) async {
      final updated = await _state.sessionEngine.skipItems(s, ids);
      _setAside.addAll(ids);
      return updated;
    });
  }
}

// ------------------------------------------------------------ pieces

class _ReviewHeader extends StatelessWidget {
  const _ReviewHeader({
    required this.onBack,
    required this.onMenu,
    required this.menuLabel,
  });

  final VoidCallback onBack;
  final VoidCallback onMenu;
  final String menuLabel;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Padding(
      padding: const EdgeInsets.all(WSpace.xxs),
      child: Row(
        children: [
          WIconButton(
            icon: Symbols.arrow_back_rounded,
            tooltip: 'Back',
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
            itemBuilder: (_) => [
              PopupMenuItem(value: 0, child: Text(menuLabel)),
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
    required this.alreadyDeleted,
    required this.toTrash,
  });

  final int bytes;
  final int discards;
  final int moves;
  final int keeps;
  final int alreadyDeleted;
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
              parts.isNotEmpty
                  ? 'Nothing will be deleted'
                  : alreadyDeleted > 0
                  ? 'Nothing left to apply'
                  : 'No changes yet',
              style: WType.title.copyWith(color: c.ink),
            ),
          if (parts.isNotEmpty) ...[
            const SizedBox(height: WSpace.sm),
            Text(
              parts.join(', '),
              style: WType.figures(WType.caption).copyWith(color: c.inkMuted),
            ),
          ],
          if (alreadyDeleted > 0) ...[
            const SizedBox(height: WSpace.xxs),
            Text(
              alreadyDeleted == 1
                  ? '1 file was already deleted, so it counts as done'
                  : '$alreadyDeleted files were already deleted, so they '
                        'count as done',
              style: WType.caption.copyWith(color: c.inkMuted),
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
    required this.onSkipAll,
  });

  final String folderLabel;
  final List<SessionItem> items;
  final bool canRecreate;
  final bool expanded;
  final VoidCallback onToggleExpand;
  final VoidCallback onRecreate;
  final VoidCallback onPickFolder;
  final VoidCallback onSkipAll;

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
                WButton.text(label: 'Skip these', onPressed: onSkipAll),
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
  reviewAgain('Review again'),
  locate('Locate folder'),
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
    ExecutionStatus.changed => [_Fix.reviewAgain, _Fix.skip],
    ExecutionStatus.unavailable => [_Fix.checkAgain, _Fix.locate, _Fix.remove],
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

/// The way out when nothing is ready to apply: back to the files still
/// waiting for a choice, away until the next visit, or the end of the session.
class _WayOut extends StatelessWidget {
  const _WayOut({
    required this.left,
    required this.onKeepReviewing,
    required this.onDoneForNow,
    required this.onFinish,
  });

  final _Left left;
  final VoidCallback onKeepReviewing;
  final VoidCallback onDoneForNow;
  final VoidCallback onFinish;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    if (left.nothing) {
      return WButton.primary(label: 'Done', expand: true, onPressed: onFinish);
    }
    final undecided = left.undecided;
    final skipped = left.skipped;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (undecided > 0)
          WButton.primary(
            label: 'Keep reviewing ($undecided left)',
            expand: true,
            onPressed: onKeepReviewing,
          )
        else ...[
          if (skipped > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: WSpace.xs),
              child: Text(
                '$skipped skipped ${skipped == 1 ? 'file' : 'files'} will be '
                'here next time.',
                textAlign: TextAlign.center,
                style: WType.caption.copyWith(color: c.inkMuted),
              ),
            ),
          WButton.primary(
            label: 'Done for now',
            expand: true,
            onPressed: onDoneForNow,
          ),
        ],
        WButton.text(
          label: 'Finish session',
          expand: true,
          onPressed: onFinish,
        ),
      ],
    );
  }
}

class _ApplyBar extends StatelessWidget {
  const _ApplyBar({
    required this.left,
    required this.onApply,
    required this.onKeepReviewing,
    required this.onDoneForNow,
    required this.onFinish,
  });

  final _Left left;
  final VoidCallback onApply;
  final VoidCallback onKeepReviewing;
  final VoidCallback onDoneForNow;
  final VoidCallback onFinish;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final ready = left.ready.length;
    final bytes = left.readyDiscardBytes;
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
          if (ready == 0)
            _WayOut(
              left: left,
              onKeepReviewing: onKeepReviewing,
              onDoneForNow: onDoneForNow,
              onFinish: onFinish,
            )
          else ...[
            if (bytes > 0)
              WButton.destructive(
                label: 'Free ${formatBytes(bytes)}',
                icon: Symbols.delete_sweep_rounded,
                expand: true,
                onPressed: onApply,
              )
            else
              WButton.primary(
                label: 'Apply $ready ${ready == 1 ? 'change' : 'changes'}',
                expand: true,
                onPressed: onApply,
              ),
            WButton.text(
              label: 'Keep reviewing',
              expand: true,
              onPressed: onKeepReviewing,
            ),
          ],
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
    required this.left,
    required this.onShowReview,
    required this.onKeepReviewing,
    required this.onDoneForNow,
    required this.onFinish,
  });

  final ApplyBatchSummary summary;
  final _Left left;
  final VoidCallback onShowReview;
  final VoidCallback onKeepReviewing;
  final VoidCallback onDoneForNow;
  final VoidCallback onFinish;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final issueCount = left.issues.length;
    // Only there when the user stopped partway.
    final ready = left.ready.length;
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
              freed > 0
                  ? 'You freed ${formatBytes(freed)}'
                  : sorted == 0 && issueCount > 0
                  ? 'Nothing changed yet'
                  : !left.nothing
                  ? 'Changes applied'
                  : 'All done',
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
                onTap: onShowReview,
              ),
            ),
          ],
          const Spacer(),
          if (ready > 0)
            WButton.primary(
              label: 'See $ready not applied yet',
              expand: true,
              onPressed: onShowReview,
            )
          else
            _WayOut(
              left: left,
              onKeepReviewing: onKeepReviewing,
              onDoneForNow: onDoneForNow,
              onFinish: onFinish,
            ),
        ],
      ),
    );
  }
}
