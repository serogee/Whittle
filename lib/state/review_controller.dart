import 'dart:math' show min;

import 'package:flutter/foundation.dart';

import '../domain/models/cleanup_session.dart';
import '../domain/session_engine.dart';
import '../data/whittle_database.dart';

enum ReviewMode { grid, cards }

/// One review session shared by the grid, the cards and the running total.
///
/// Every change goes through a serial queue, so rapid taps never act on a
/// stale copy of the session, and every change is written to SQLite before
/// the screen updates (the session survives the app being killed).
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

  /// Files marked before this visit. They stay out of the way until the user
  /// asks for them with [showEarlier]; Final Review always lists them.
  final Set<String> _earlier = {};

  /// Files were marked, skipped or removed here.
  bool changed = false;

  /// Every file of the session, which the totals count.
  CleanupSession? _all;

  /// The session as the review shows it: without files whose change was
  /// already applied, so a finished file never comes back for another
  /// decision, and without the ones in [setAside] or marked earlier.
  CleanupSession? get session => _session;
  CleanupSession? _session;

  void _show(CleanupSession all) {
    _all = all;
    // A file that lost its mark needs a choice again, so it shows up again.
    _earlier.retainAll({
      for (final i in all.items)
        if (i.hasPendingDecision) i.itemId,
    });
    bool visible(SessionItem i) =>
        !i.applied &&
        !setAside.contains(i.itemId) &&
        !_earlier.contains(i.itemId);
    var items = all.items.where(visible).toList();
    if (items.isEmpty && _earlier.isNotEmpty) {
      _earlier.clear();
      items = all.items.where(visible).toList();
    }
    _session = items.length == all.items.length
        ? all
        : all.copyWith(items: items);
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

  int get length => session?.items.length ?? 0;
  bool get canUndo => (session?.activeUndoCount ?? 0) > 0;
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

  /// Files marked before this visit that are hidden now.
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
      loaded = await engine.reconcileOnResume(await _withoutKept(loaded));
      _earlier.addAll([
        for (final i in loaded.items)
          if (i.hasPendingDecision) i.itemId,
      ]);
      _show(loaded);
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

  /// Brings back the files marked before this visit, staying on the same file.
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
    final loaded = await db.loadSession(sessionId);
    if (loaded == null) return;
    _show(loaded);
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
    if (s == null || index >= s.items.length || s.items[index].applied) {
      return;
    }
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
    final now = await _withoutKept(loaded);
    _hideMarkedElsewhere(now);
    _showInPlace(now);
    // Files were added to a cleanup that had every file marked.
    if (wasDone && decidedCount < totalCount) currentIndex = _firstToReview;
  });

  ({int count, String? title})? _markedElsewhere;

  /// Returns and clears how many files were just marked in another cleanup,
  /// with its name when that is one cleanup.
  ({int count, String? title})? takeMarkedElsewhere() {
    final marked = _markedElsewhere;
    _markedElsewhere = null;
    return marked;
  }

  /// Files that got their mark in another cleanup need no choice here, so they
  /// wait with the ones marked earlier.
  void _hideMarkedElsewhere(CleanupSession now) {
    final open = {
      for (final i in _all?.items ?? const <SessionItem>[])
        if (!i.isDecided) i.itemId,
    };
    final marked = [
      for (final i in now.items)
        if (i.markedElsewhere && open.contains(i.itemId)) i,
    ];
    if (marked.isEmpty) return;
    _earlier.addAll([for (final i in marked) i.itemId]);
    final titles = {for (final i in marked) i.markedIn};
    _markedElsewhere = (
      count: marked.length,
      title: titles.length == 1 ? titles.single : null,
    );
  }

  List<SessionItem> _leftOut = const [];

  /// Returns and clears the files that were just left out because another
  /// cleanup kept them.
  List<SessionItem> takeLeftOut() {
    final items = _leftOut;
    _leftOut = const [];
    return items;
  }

  /// Takes out files with no choice that another cleanup kept since they were
  /// listed here. A Keep from before that does not count: the user chose to
  /// look at those again.
  Future<CleanupSession> _withoutKept(CleanupSession all) async {
    final open = [
      for (final i in all.items)
        if (!i.isDecided) i,
    ];
    final kept = await db.keptTimes([for (final i in open) i.file]);
    final elsewhere = [
      for (final i in open)
        if (kept[i.file.uri]?.isAfter(i.addedAt ?? all.createdAt) ?? false) i,
    ];
    if (elsewhere.isEmpty) return all;
    _leftOut = elsewhere;
    changed = true;
    return engine.removeItems(all, [for (final i in elsewhere) i.itemId]);
  }

  /// Brings back files from [takeLeftOut], for good. They are saved even when
  /// the review closed meanwhile.
  Future<void> putBack(List<SessionItem> items) async {
    await db.restoreItems(sessionId, items);
    await _run(() async {
      changed = true;
      final loaded = await db.loadSession(sessionId);
      if (loaded != null) _showInPlace(loaded);
    });
  }

  static const int _missingBatch = 50;

  Future<void>? _checking;

  /// Drops files that were deleted outside Whittle, a few at a time while the
  /// review is in use. Marked files stay and say what happened. Asking again
  /// while a check runs does nothing.
  Future<void> dropMissing() =>
      _checking ??= _dropMissing().whenComplete(() => _checking = null);

  Future<void> _dropMissing() async {
    final files = [
      for (final i in _all?.items ?? const <SessionItem>[])
        if (!i.isDecided) i.file,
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
            if (!i.isDecided && missing.contains(i.file.uri)) i.itemId,
        ];
        if (gone.isEmpty) return;
        _showInPlace(await engine.removeItems(all, gone));
        changed = true;
      });
    }
  }

  /// Cards decision on the current file, then advance. At the last file the
  /// view returns to the grid with that file in focus.
  Future<void> decide(DecisionType decision, {MovePreset? preset}) =>
      _run(() async {
        final s = session;
        if (s == null || s.items.isEmpty) return;
        final index = currentIndex.clamp(0, s.items.length - 1);
        final res = await engine.applyIndividualAction(
          session: s,
          itemIndex: index,
          decision: decision,
          movePreset: preset,
        );
        _show(res.session);
        changed = true;
        focusIndex = index;
        if (res.reachedEnd) {
          mode = ReviewMode.grid;
        } else {
          currentIndex = res.session.currentIndex;
        }
      });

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
