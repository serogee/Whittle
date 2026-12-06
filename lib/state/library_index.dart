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

  /// Read on every scan: the gateway changes when sample mode is toggled.
  final StorageGateway Function() gateway;
  final DateTime Function() _clock;

  static const Duration staleAfter = Duration(minutes: 10);

  LibraryStatus status = LibraryStatus.empty;
  bool refreshing = false;
  DateTime? indexedAt;
  int totalCount = 0;
  int totalBytes = 0;
  List<Suggestion> suggestions = const [];
  String? lastError;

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

  /// Drops everything (e.g. when switching between sample and real files).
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
  Future<void> removeUris(Iterable<String> uris) {
    final list = uris.toList();
    return _pendingUpdate = _pendingUpdate.then((_) async {
      try {
        await db.removeLibraryUris(list);
        await _computeSuggestions();
        _notify();
      } catch (e) {
        debugPrint('LibraryIndex.removeUris: $e');
      }
    });
  }

  Future<void> _pendingUpdate = Future.value();

  /// Completes once every update started so far has finished.
  Future<void> get settled async {
    await _loading;
    await _pendingUpdate;
    await _inFlight;
  }

  /// Files for a suggestion, in its review order.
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
    lastError = null;
    if (status != LibraryStatus.ready) status = LibraryStatus.scanning;
    _notify();
    try {
      final files = await gateway().listAllAccessibleFiles();
      final now = _clock();
      await db.replaceLibrary(files, now);
      indexedAt = now;
      await _computeSuggestions();
      status = LibraryStatus.ready;
    } catch (e) {
      lastError = '$e';
      if (status != LibraryStatus.ready) status = LibraryStatus.failed;
    } finally {
      refreshing = false;
      _notify();
    }
  }

  Future<void> _readCache() async {
    indexedAt = await db.libraryIndexedAt();
    if (indexedAt == null) {
      status = LibraryStatus.empty;
    } else {
      await _computeSuggestions();
      status = LibraryStatus.ready;
    }
    _notify();
  }

  Future<void> _computeSuggestions() async {
    final now = _clock();
    final all = await db.libraryAggregate('1 = 1', const []);
    totalCount = all.count;
    totalBytes = all.bytes;
    final out = <Suggestion>[];
    for (final rule in SuggestionRules.all) {
      final agg = await db.libraryAggregate(rule.where(now), rule.whereArgs(now));
      if (agg.count > 0) {
        out.add(Suggestion(rule: rule, count: agg.count, bytes: agg.bytes));
      }
    }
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
