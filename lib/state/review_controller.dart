import 'dart:math' show min;

import 'package:flutter/foundation.dart';

import '../domain/models/cleanup_session.dart';
import '../domain/session_engine.dart';
import '../data/whittle_database.dart';

enum ReviewMode { grid, cards }

/// How many files of a review another cleanup took care of. [markedIn] is its
/// name when it marked all of them and did not apply any yet.
typedef ElsewhereNote = ({int count, String? markedIn});

/// One review session shared by the grid, the cards and the running total.
///
/// Every change goes through a serial queue, so rapid taps never act on a
/// stale copy of the session. Every change is written to SQLite before the
/// screen updates (the session survives the app being killed), except that
/// [decide] moves on to the next file first and saves right after.
class ReviewController extends ChangeNotifier {
  ReviewController({
    required this.sessionId,
    required this.db,
    required this.engine,
    ReviewMode initialMode = ReviewMode.grid,
    Set<String>? setAside,
  }) : mode = initialMode,
       setAside = setAside ?? {};

  final String sessionId;
  final WhittleDatabase db;
  final SessionEngine engine;

  /// Ids of files skipped in Final Review because their change failed. They
  /// stay out of sight for this visit only: the set is never saved, so the
  /// next time the session is opened they are back.
  final Set<String> setAside;

  /// Files marked, kept or moved before this visit. They stay out of the way
  /// until the user asks for them with [showEarlier]. Final Review always
  /// lists the marked ones.
  final Set<String> _earlier = {};

  /// Kept and moved files that are gone since, so there is nothing to show.
  final Set<String> _gone = {};

  /// Files were marked, skipped or removed here.
  bool changed = false;

  /// Every file of the session, which the totals count.
  CleanupSession? _all;

  /// The session as the review shows it: without deleted files, and without
  /// the ones in [setAside] or reviewed earlier.
  CleanupSession? get session => _session;
  CleanupSession? _session;

  void _show(CleanupSession all) {
    _all = all;
    bool canShow(SessionItem i) =>
        !i.applied || (i.canMarkAgain && !_gone.contains(i.itemId));
    // A file that lost its mark needs a choice again, so it shows up again.
    _earlier.retainAll({
      for (final i in all.items)
        if (i.isDecided && canShow(i)) i.itemId,
    });
    bool visible(SessionItem i) =>
        canShow(i) &&
        !setAside.contains(i.itemId) &&
        !_earlier.contains(i.itemId);
    final items = all.items.where(visible).toList();
    _session = items.length == all.items.length
        ? all
        : all.copyWith(items: items);
  }

  /// The same for a review that opens. With nothing left to choose, the marks
  /// are what the user came to see.
  void _open(CleanupSession all) {
    _show(all);
    if (length > 0) return;
    _earlier.removeAll([
      for (final i in all.items)
        if (i.hasPendingDecision) i.itemId,
    ]);
    _show(all);
  }

  bool loading = true;
  ReviewMode mode;

  /// Index the cards view shows, and the grid scrolls to on return.
  int currentIndex = 0;

  /// Index whose tile last changed, for the grid's focus ring.
  int? focusIndex;

  /// Set when the last change failed; the screen shows it once.
  String? error;

  Future<void> _queue = Future.value();

  /// Completes when every change so far is saved.
  Future<void> get saved => _queue;
  bool _disposed = false;

  /// Marks shown already and not saved yet.
  int _unsaved = 0;

  int get length => session?.items.length ?? 0;
  bool get canUndo => _unsaved > 0 || (session?.activeUndoCount ?? 0) > 0;
  bool get atEnd => length == 0 || currentIndex >= length - 1;

  SessionItem? get currentItem {
    final s = session;
    if (s == null || s.items.isEmpty) return null;
    return s.items[currentIndex.clamp(0, s.items.length - 1)];
  }

  // Totals of the whole session, whatever the review shows right now.
  int get totalCount => _all?.items.length ?? 0;
  int get decidedCount => _all?.decidedCount ?? 0;
  int get skippedCount => _all?.skippedCount ?? 0;
  int get discardCount => _all?.pendingDiscards.length ?? 0;
  int get discardBytes => _all?.pendingDiscardBytes ?? 0;
  int get markedCount => _all?.pendingCount ?? 0;

  /// Files reviewed before this visit that are hidden now.
  int get earlierCount => _earlier.length;

  List<SessionItem> get unavailableItems =>
      _all?.items
          .where(
            (i) =>
                !i.applied && i.executionStatus == ExecutionStatus.unavailable,
          )
          .toList() ??
      const [];

  int get unavailableCount => unavailableItems.length;

  /// Opens on the file [startAt] when it is there.
  Future<void> load({String? startAt}) => _run(() async {
    var loaded = await db.loadSession(sessionId);
    if (loaded != null) {
      loaded = await engine.reconcileOnResume(loaded);
      _earlier.addAll([
        for (final i in loaded.items)
          if (i.isDecided) i.itemId,
      ]);
      _open(loaded);
      currentIndex = _firstToReview;
      _goTo(startAt);
    }
    loading = false;
  });

  /// Shows one file in the cards, if the review has it.
  void _goTo(String? itemId) {
    final index = session!.items.indexWhere((i) => i.itemId == itemId);
    if (index < 0) return;
    currentIndex = index;
    focusIndex = index;
    mode = ReviewMode.cards;
  }

  /// The first file not seen yet, then the first skipped one.
  int get _firstToReview {
    final items = session?.items ?? const [];
    final unseen = items.indexWhere((i) => !i.isDecided && !i.skipped);
    if (unseen >= 0) return unseen;
    final skipped = items.indexWhere((i) => !i.isDecided);
    return skipped < 0 ? 0 : skipped;
  }

  /// Shows the files reviewed before this visit, staying on the same file.
  Future<void> showEarlier() => _run(() async {
    final all = _all;
    if (all == null) return;
    final itemId = currentItem?.itemId;
    _earlier.clear();
    _show(all);
    final index = session!.items.indexWhere((i) => i.itemId == itemId);
    currentIndex = index < 0 ? 0 : index;
    focusIndex = null;
  });

  /// Re-reads the session (after Final Review changed it). When files were
  /// applied or removed there, review continues at the first file left, or at
  /// [goTo].
  Future<void> reload({String? goTo}) => _run(() async {
    final before = length;
    final applied = {
      for (final i in _all?.items ?? const <SessionItem>[])
        if (i.applied) i.itemId,
    };
    final loaded = await db.loadSession(sessionId);
    if (loaded == null) return;
    _earlier.addAll([
      for (final i in loaded.items)
        if (i.applied && !applied.contains(i.itemId)) i.itemId,
    ]);
    _open(loaded);
    if (length == 0) {
      currentIndex = 0;
      focusIndex = null;
    } else if (length != before) {
      currentIndex = _firstToReview;
      focusIndex = null;
    } else {
      currentIndex = currentIndex.clamp(0, length - 1);
    }
    _goTo(goTo);
  });

  void setMode(ReviewMode next) {
    if (mode == next) return;
    mode = next;
    // The cards open on the file you last touched in the grid.
    final focus = focusIndex;
    if (next == ReviewMode.cards && focus != null && focus < length) {
      currentIndex = focus;
    }
    _notify();
  }

  /// Grid tap: Unmarked → Discard → Keep → Unmarked.
  Future<void> cycle(int index) => _run(() async {
    final s = session;
    if (s == null || index >= s.items.length) return;
    _show(await engine.cycleGalleryItem(s, index));
    changed = true;
    focusIndex = index;
  });

  /// Opens Individual Review at [index].
  Future<void> openCardsAt(int index) => _run(() async {
    final s = session;
    if (s == null || s.items.isEmpty) return;
    final clamped = index.clamp(0, s.items.length - 1);
    await engine.setCurrentIndex(s, clamped);
    currentIndex = clamped;
    focusIndex = clamped;
    mode = ReviewMode.cards;
  });

  /// Jumps directly to [index] inside Individual Review (e.g., filmstrip tap)
  /// without adding an undo entry.
  Future<void> jumpToIndex(int index) => _run(() async {
    final s = session;
    if (s == null || s.items.isEmpty) return;
    final clamped = index.clamp(0, s.items.length - 1);
    await engine.setCurrentIndex(s, clamped);
    currentIndex = clamped;
    focusIndex = clamped;
  });

  /// Removes all items marked unavailable from the session and retires their
  /// undo steps cleanly.
  Future<void> removeUnavailableItems() => _run(() async {
    final s = _all;
    if (s == null) return;
    final targets = s.items
        .where(
          (i) => !i.applied && i.executionStatus == ExecutionStatus.unavailable,
        )
        .map((i) => i.itemId)
        .toList();
    _showInPlace(await engine.removeItems(s, targets));
    changed = true;
  });

  /// Shows [all] without leaving the current file. If that file is gone, the
  /// one after it takes its place.
  void _showInPlace(CleanupSession all) {
    final itemId = currentItem?.itemId;
    _show(all);
    final index = session!.items.indexWhere((i) => i.itemId == itemId);
    currentIndex = index >= 0
        ? index
        : (length == 0 ? 0 : currentIndex.clamp(0, length - 1));
    focusIndex = null;
  }

  /// Takes over what other cleanups changed while this one was in the
  /// background.
  Future<void> refresh() => _run(() async {
    final loaded = await db.loadSession(sessionId);
    if (loaded == null) return;
    final wasDone = decidedCount == totalCount;
    _noteElsewhere(loaded);
    _showInPlace(loaded);
    // Files were added to a cleanup that had every file marked.
    if (wasDone && decidedCount < totalCount) currentIndex = _firstToReview;
  });

  ElsewhereNote? _elsewhere;

  /// Returns and clears what was just done with files of this review in
  /// another cleanup.
  ElsewhereNote? takeElsewhere() {
    final note = _elsewhere;
    _elsewhere = null;
    return note;
  }

  /// Files that another cleanup marked or applied need no choice here, so they
  /// wait with the ones reviewed earlier.
  void _noteElsewhere(CleanupSession now) {
    final open = {
      for (final i in _all?.items ?? const <SessionItem>[])
        if (!i.isDecided) i.itemId,
    };
    final done = [
      for (final i in now.items)
        if (i.isDecided && open.contains(i.itemId)) i,
    ];
    if (done.isEmpty) return;
    _earlier.addAll([for (final i in done) i.itemId]);
    final titles = {
      for (final i in done) i.markedElsewhere ? i.markedIn : null,
    };
    _elsewhere = (
      count: done.length,
      markedIn: titles.length == 1 ? titles.single : null,
    );
  }

  static const int _missingBatch = 50;

  Future<void>? _checking;

  /// Drops files that were deleted outside Whittle, a few at a time while the
  /// review is in use. Marked files stay and say what happened. Kept and moved
  /// ones still count, but are not shown. Asking again while a check runs does
  /// nothing.
  Future<void> dropMissing() =>
      _checking ??= _dropMissing().whenComplete(() => _checking = null);

  Future<void> _dropMissing() async {
    final files = [
      for (final i in _all?.items ?? const <SessionItem>[])
        if (!i.isDecided || i.canMarkAgain) i.file,
    ];
    for (var i = 0; i < files.length && !_disposed; i += _missingBatch) {
      final Set<String> missing;
      try {
        missing = await engine.gateway.missingFiles(
          files.sublist(i, min(i + _missingBatch, files.length)),
        );
      } catch (_) {
        return;
      }
      if (missing.isEmpty || _disposed) continue;
      await _run(() async {
        final all = _all!;
        final gone = [
          for (final i in all.items)
            if (missing.contains(i.file.uri)) i,
        ];
        _gone.addAll([
          for (final i in gone)
            if (i.canMarkAgain) i.itemId,
        ]);
        final open = [
          for (final i in gone)
            if (!i.isDecided) i.itemId,
        ];
        _showInPlace(open.isEmpty ? all : await engine.removeItems(all, open));
        if (open.isNotEmpty) changed = true;
      });
    }
  }

  /// Cards decision on the current file, then advance. At the last file the
  /// view returns to the grid with that file in focus.
  /// Marks the current file and moves on to the next one at once; the mark
  /// is saved right after, in order with every other change. If saving fails,
  /// the review goes back to that file.
  Future<void> decide(DecisionType decision, {MovePreset? preset}) {
    final shown = session;
    if (shown == null || shown.items.isEmpty) return _run(() async {});
    final index = currentIndex.clamp(0, shown.items.length - 1);
    final itemId = shown.items[index].itemId;
    focusIndex = index;
    if (index >= shown.items.length - 1) {
      mode = ReviewMode.grid;
    } else {
      currentIndex = index + 1;
    }
    _unsaved++;
    _notify();
    return _run(() async {
      try {
        final s = session;
        final at = s?.items.indexWhere((i) => i.itemId == itemId) ?? -1;
        // Another cleanup took the file meanwhile.
        if (s == null || at < 0) return;
        final res = await engine.applyIndividualAction(
          session: s,
          itemIndex: at,
          decision: decision,
          movePreset: preset,
        );
        // Only the marked file changed: no need to read every file again.
        _show(
          _all!.patched(res.changed, undoCount: res.session.activeUndoCount),
        );
        changed = true;
      } catch (_) {
        await _backTo(itemId);
        rethrow;
      } finally {
        _unsaved--;
      }
    });
  }

  /// Shows the saved session again, at [itemId].
  Future<void> _backTo(String itemId) async {
    try {
      final loaded = await db.loadSession(sessionId);
      if (loaded != null) _show(loaded);
    } catch (_) {}
    final at = session?.items.indexWhere((i) => i.itemId == itemId) ?? -1;
    if (at >= 0) {
      currentIndex = at;
      focusIndex = at;
      mode = ReviewMode.cards;
    }
  }

  /// Undoes the last decision; returns the index it touched.
  Future<void> undo() => _run(() async {
    final s = _all;
    if (s == null || s.activeUndoCount == 0) return;
    final res = await engine.undo(s);
    // The engine's index counts every file; the review's only visible ones.
    final full = res.affectedIndex;
    final itemId = full != null && full < res.session.items.length
        ? res.session.items[full].itemId
        : null;
    // Undo never changes a file that can't be seen.
    setAside.remove(itemId);
    _earlier.remove(itemId);
    _show(res.session);
    changed = true;
    final idx = session!.items.indexWhere((i) => i.itemId == itemId);
    if (idx >= 0) {
      focusIndex = idx;
      currentIndex = idx;
    }
  });

  Future<void> _run(Future<void> Function() op) {
    final next = _queue.then((_) async {
      if (_disposed) return;
      try {
        await op();
      } catch (e) {
        error = 'That change could not be saved. Try again.';
        debugPrint('ReviewController: $e');
      }
      _notify();
    });
    _queue = next;
    return next;
  }

  /// Returns and clears the pending error message.
  String? takeError() {
    final e = error;
    error = null;
    return e;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
