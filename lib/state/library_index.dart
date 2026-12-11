import 'dart:math' show max;

import 'package:flutter/foundation.dart';

import '../data/storage_gateway.dart';
import '../data/whittle_database.dart';
import '../domain/models/file_entry.dart';
import '../domain/suggestion_rules.dart';

enum LibraryStatus {
  /// Nothing indexed yet.
  empty,

  /// First scan running; there is nothing cached to show.
  scanning,

  /// Cached results are on screen (a refresh may be running behind them).
  ready,

  /// The last scan failed and there is nothing cached.
  failed,
}

enum LibraryScanStage {
  idle(''),
  scanningStorage('Looking through your files…'),
  computingSuggestions('Refreshing suggestions…');

  const LibraryScanStage(this.label);
  final String label;
}

/// Keeps a cached index of every accessible file and the Home suggestions
/// computed from it. Cached numbers show instantly; a rescan runs when the
/// cache is stale, access changes, or the user pulls to refresh.
class LibraryIndex extends ChangeNotifier {
  LibraryIndex({
    required this.db,
    required this.gateway,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final WhittleDatabase db;

  final StorageGateway Function() gateway;
  final DateTime Function() _clock;

  static const Duration staleAfter = Duration(minutes: 10);

  /// How often a first scan shows what it found so far.
  static const Duration _partialEvery = Duration(seconds: 1);

  LibraryStatus status = LibraryStatus.empty;
  bool refreshing = false;
  LibraryScanStage stage = LibraryScanStage.idle;
  int scannedFileCount = 0;
  DateTime? indexedAt;
  int totalCount = 0;
  int totalBytes = 0;
  List<Suggestion> suggestions = const [];
  String? lastError;

  /// Goes up whenever the indexed files changed, so a screen that shows them
  /// knows when to read them again.
  int revision = 0;

  /// Goes up whenever files were marked, kept or skipped, which changes what
  /// is left to review but not which files there are.
  int reviewRevision = 0;

  /// A first scan is running and [totalCount] files can already be used.
  bool get isPartial => status == LibraryStatus.scanning && totalCount > 0;

  /// Uris Whittle deleted or moved while the current scan runs. The scan may
  /// have listed them before that, so it must not add them back.
  final Set<String> _removedDuringScan = {};

  Future<void>? _inFlight;
  bool _disposed = false;

  /// Loads cached numbers, then rescans if they are missing or stale.
  Future<void> load() => _loading = _load();

  Future<void>? _loading;

  Future<void> _load() async {
    await _readCache();
    final at = indexedAt;
    if (at == null || _clock().difference(at) > staleAfter) {
      await refresh();
    }
  }

  /// Rescans storage. Concurrent calls share one scan.
  Future<void> refresh() {
    return _inFlight ??= _scan().whenComplete(() => _inFlight = null);
  }

  /// Clears the cached library index and notifies listeners.
  Future<void> reset() async {
    await _inFlight;
    await db.clearLibrary();
    indexedAt = null;
    totalCount = 0;
    totalBytes = 0;
    suggestions = const [];
    status = LibraryStatus.empty;
    _notify();
  }

  /// Applied changes: removed or moved files leave the index right away so
  /// Home never offers them again.
  ///
  /// Runs unawaited after an apply, so it never throws.
  Future<void> removeFiles(Iterable<FileEntry> files) {
    final list = files.toList();
    _leaveOutOfScan(list);
    return _pendingUpdate = _pendingUpdate.then((_) async {
      try {
        await db.removeLibraryFiles(list);
        await _filesChanged();
      } catch (e) {
        debugPrint('LibraryIndex.removeFiles: $e');
      }
    });
  }

  /// A running scan can still list [files] the way they were.
  void _leaveOutOfScan(List<FileEntry> files) {
    if (_inFlight == null) return;
    for (final f in files) {
      _removedDuringScan.addAll({f.uri, ?f.pathKey});
    }
  }

  /// Files were renamed or moved with Whittle, so they keep their place.
  ///
  /// Runs unawaited, so it never throws.
  Future<void> followFiles(List<MovedFile> moves) {
    _leaveOutOfScan([for (final m in moves) m.from]);
    return _pendingUpdate = _pendingUpdate.then((_) async {
      try {
        await db.followLibraryFiles(
          moves,
          storageRoot: gateway().internalStorageRoot,
        );
        await _filesChanged();
      } catch (e) {
        debugPrint('LibraryIndex.followFiles: $e');
      }
    });
  }

  /// Marks or kept files changed, so the suggestions are counted again.
  ///
  /// Runs unawaited, so it never throws.
  Future<void> reviewsChanged() {
    return _pendingUpdate = _pendingUpdate.then((_) async {
      if (_disposed) return;
      try {
        await _computeSuggestions();
        reviewRevision++;
        _notify();
      } catch (e) {
        debugPrint('LibraryIndex.reviewsChanged: $e');
      }
    });
  }

  Future<void> _pendingUpdate = Future.value();

  /// Completes once the files Whittle removed have left the index. It does
  /// not wait for a scan, so saved files can be shown right away.
  Future<void> get saved => _pendingUpdate;

  /// Completes once every update started so far has finished, including a
  /// running scan. Screens use [saved] instead, so a long scan never blocks
  /// them.
  Future<void> get settled async {
    await _loading;
    await _pendingUpdate;
    await _inFlight;
  }

  /// Every file a suggestion covers, also kept ones, in its review order.
  Future<List<FileEntry>> filesFor(SuggestionRule rule) {
    final now = _clock();
    return db.libraryFiles(
      where: rule.where(now),
      args: rule.whereArgs(now),
      orderBy: rule.orderBy,
    );
  }

  /// Every indexed file, newest first (the custom cleanup sheet filters it).
  Future<List<FileEntry>> allFiles() => db.libraryFiles();

  Future<void> _scan() async {
    refreshing = true;
    stage = LibraryScanStage.scanningStorage;
    scannedFileCount = 0;
    lastError = null;
    _removedDuringScan.clear();
    if (status != LibraryStatus.ready) status = LibraryStatus.scanning;
    _notify();
    final clock = Stopwatch()..start();
    final saving = Stopwatch();
    Duration? firstShown;
    Duration? lastShown;
    try {
      final gw = gateway();
      final scanId = await db.nextLibraryScanId();
      await for (final page in gw.scanFiles(savedFiles: db.libraryFilesByUri)) {
        saving.start();
        await db.saveLibraryPage(
          page,
          scanId: scanId,
          storageRoot: gw.internalStorageRoot,
          isRemoved: (f) =>
              _removedDuringScan.contains(f.uri) ||
              _removedDuringScan.contains(f.pathKey),
        );
        saving.stop();
        scannedFileCount += page.length;
        // Saved results stay as they are until the scan is complete. With
        // none yet, show what was found so far.
        if (status == LibraryStatus.scanning &&
            (lastShown == null || clock.elapsed - lastShown > _partialEvery)) {
          await _filesChanged();
          firstShown ??= clock.elapsed;
          lastShown = clock.elapsed;
        } else {
          _notify();
        }
      }
      final listed = clock.elapsed;
      final now = _clock();
      await db.finishLibraryScan(scanId, now);
      indexedAt = now;
      stage = LibraryScanStage.computingSuggestions;
      status = LibraryStatus.ready;
      await _filesChanged();
      if (kDebugMode) {
        debugPrint(
          'Library scan: $scannedFileCount files, '
          'first shown after ${firstShown?.inMilliseconds ?? '-'} ms, '
          'listed and saved in ${listed.inMilliseconds} ms '
          '(${saving.elapsedMilliseconds} ms saving), '
          'done in ${clock.elapsedMilliseconds} ms',
        );
      }
    } catch (e) {
      lastError = '$e';
      if (status != LibraryStatus.ready) status = LibraryStatus.failed;
    } finally {
      refreshing = false;
      stage = LibraryScanStage.idle;
      _notify();
    }
  }

  Future<void> _readCache() async {
    indexedAt = await db.libraryIndexedAt();
    if (indexedAt != null) status = LibraryStatus.ready;
    // Also counts what a first scan saved before the app was closed.
    await _filesChanged();
  }

  /// Reads the totals again after files were added or removed.
  Future<void> _filesChanged() async {
    await _computeSuggestions();
    revision++;
    _notify();
  }

  int _computing = 0;

  Future<void> _computeSuggestions() async {
    final run = ++_computing;
    final now = _clock();
    final all = await db.libraryAggregate('1 = 1', const []);
    final marked = await db.libraryFilesByKeys(await db.markedFileKeys());
    final out = <Suggestion>[];
    for (final rule in SuggestionRules.all) {
      final agg = await db.libraryAggregate(
        '(${rule.where(now)}) AND ${WhittleDatabase.notKept}',
        rule.whereArgs(now),
      );
      var count = agg.count;
      var bytes = agg.bytes;
      for (final f in marked.where((f) => rule.matches(f, now))) {
        count--;
        bytes -= max(f.sizeBytes, 0);
      }
      if (count > 0) {
        out.add(Suggestion(rule: rule, count: count, bytes: bytes));
      }
    }
    // A later change is already being counted, and its numbers are newer.
    if (run != _computing) return;
    totalCount = all.count;
    totalBytes = all.bytes;
    suggestions = out;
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
