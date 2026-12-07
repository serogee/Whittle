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
  }) : mode = initialMode;

  final String sessionId;
  final WhittleDatabase db;
  final SessionEngine engine;

  CleanupSession? session;
  bool loading = true;
  ReviewMode mode;

  /// Index the cards view shows, and the grid scrolls to on return.
  int currentIndex = 0;

  /// Index whose tile last changed, for the grid's focus ring.
  int? focusIndex;

  /// Set when the last change failed; the screen shows it once.
  String? error;

  Future<void> _queue = Future.value();
  bool _disposed = false;

  int get length => session?.items.length ?? 0;
  bool get canUndo => (session?.activeUndoCount ?? 0) > 0;
  bool get atEnd => length == 0 || currentIndex >= length - 1;

  SessionItem? get currentItem {
    final s = session;
    if (s == null || s.items.isEmpty) return null;
    return s.items[currentIndex.clamp(0, s.items.length - 1)];
  }

  int get discardCount => session?.pendingDiscards.length ?? 0;
  int get discardBytes => session?.pendingDiscardBytes ?? 0;
  int get markedCount => session?.pendingCount ?? 0;

  int get reviewedCount =>
      session?.items.where((i) => i.decision != DecisionType.unmarked).length ??
      0;

  List<SessionItem> get unavailableItems =>
      session?.items
          .where(
            (i) =>
                !i.applied && i.executionStatus == ExecutionStatus.unavailable,
          )
          .toList() ??
      const [];

  int get unavailableCount => unavailableItems.length;

  Future<void> load() => _run(() async {
    var loaded = await db.loadSession(sessionId);
    if (loaded != null) loaded = await engine.reconcileOnResume(loaded);
    session = loaded;
    if (loaded != null && loaded.items.isNotEmpty) {
      currentIndex = loaded.currentIndex.clamp(0, loaded.items.length - 1);
    }
    loading = false;
  });

  /// Re-reads the session (after Final Review changed it).
  Future<void> reload() => _run(() async {
    final loaded = await db.loadSession(sessionId);
    if (loaded != null) {
      session = loaded;
      if (loaded.items.isNotEmpty) {
        currentIndex = currentIndex.clamp(0, loaded.items.length - 1);
      }
    }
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
    session = await engine.cycleGalleryItem(s, index);
    focusIndex = index;
  });

  /// Opens Individual Review at [index].
  Future<void> openCardsAt(int index) => _run(() async {
    final s = session;
    if (s == null || s.items.isEmpty) return;
    final clamped = index.clamp(0, s.items.length - 1);
    session = await engine.setCurrentIndex(s, clamped);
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
    session = await engine.setCurrentIndex(s, clamped);
    currentIndex = clamped;
    focusIndex = clamped;
  });

  /// Removes all items marked unavailable from the session and retires their
  /// undo steps cleanly.
  Future<void> removeUnavailableItems() => _run(() async {
    var s = session;
    if (s == null) return;
    final targets = s.items
        .where(
          (i) => !i.applied && i.executionStatus == ExecutionStatus.unavailable,
        )
        .map((i) => i.itemId)
        .toList();
    for (final id in targets) {
      s = await engine.removeItem(s!, id);
    }
    session = s;
    if (s != null && s.items.isNotEmpty) {
      currentIndex = currentIndex.clamp(0, s.items.length - 1);
    } else {
      currentIndex = 0;
    }
  });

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
        session = res.session;
        focusIndex = index;
        if (res.reachedEnd) {
          mode = ReviewMode.grid;
        } else {
          currentIndex = res.session.currentIndex;
        }
      });

  /// Undoes the last decision; returns the index it touched.
  Future<void> undo() => _run(() async {
    final s = session;
    if (s == null || s.activeUndoCount == 0) return;
    final res = await engine.undo(s);
    session = res.session;
    final idx = res.affectedIndex;
    if (idx != null) {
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
