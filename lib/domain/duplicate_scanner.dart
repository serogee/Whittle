import '../data/storage_gateway.dart';
import 'models/cleanup_session.dart';
import 'models/file_entry.dart';

class DuplicateScanProgress {
  const DuplicateScanProgress({
    required this.stage,
    required this.processed,
    required this.total,
    required this.groupsFound,
  });

  final String stage;
  final int processed;
  final int total;
  final int groupsFound;

  double get fraction => total <= 0 ? 0.0 : (processed / total).clamp(0.0, 1.0);
}

class DuplicateScanToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
}

/// Where hashes from earlier scans are kept (the database in the app).
abstract interface class FileHashCache {
  Future<Map<String, String>> loadFileHashes(List<FileEntry> files);
  Future<void> saveFileHashes(Map<FileEntry, String> hashes);
}

class DuplicateScanner {
  DuplicateScanner(this._gateway, {FileHashCache? cache}) : _cache = cache; // ignore: prefer_initializing_formals

  final StorageGateway _gateway;
  final FileHashCache? _cache;

  /// Finds images that are exact copies of each other:
  /// 1. Counts each physical file once (`physicalKey`), so one file seen
  ///    through two access paths is never its own copy.
  /// 2. Groups by exact size; only same-size files can match.
  /// 3. Hashes those (SHA-256, natively on Android, cached between scans).
  /// 4. Confirms every hash match byte for byte.
  Future<List<DuplicateGroup>> scan({
    required List<FileEntry> candidates,
    required DuplicateScanToken cancelToken,
    void Function(DuplicateScanProgress progress)? onProgress,
  }) async {
    void report(String stage, int done, int total, int groups) => onProgress
        ?.call(DuplicateScanProgress(
          stage: stage,
          processed: done,
          total: total,
          groupsFound: groups,
        ));

    report('Collecting photos', 0, 1, 0);

    // 1. One entry per physical file.
    final unique = <String, FileEntry>{};
    for (final file in candidates) {
      if (file.isDirectory || !file.isAccessible || file.isProtectedOrHighRisk) {
        continue;
      }
      final isImage = file.category == FileCategory.images ||
          file.category == FileCategory.animatedImages;
      if (!isImage || file.sizeBytes <= 0) continue;
      unique.putIfAbsent(file.physicalKey, () => file);
    }

    // 2. Same size only.
    final bySize = <int, List<FileEntry>>{};
    for (final file in unique.values) {
      bySize.putIfAbsent(file.sizeBytes, () => []).add(file);
    }
    final sameSize = bySize.values.where((g) => g.length > 1).toList();
    final toHash = [for (final g in sameSize) ...g];
    if (toHash.isEmpty) {
      report('Done', 1, 1, 0);
      return const [];
    }

    // 3. Hash, reusing earlier results.
    final cached = await _cache?.loadFileHashes(toHash) ?? const {};
    final fresh = <FileEntry, String>{};
    final hashOf = <FileEntry, String>{};
    var done = 0;
    for (final file in toHash) {
      if (cancelToken.isCancelled) break;
      final hash = cached[file.uri] ?? await _gateway.sha256Of(file);
      done++;
      report(file.name, done, toHash.length, 0);
      if (hash == null) continue;
      hashOf[file] = hash;
      if (!cached.containsKey(file.uri)) fresh[file] = hash;
    }
    // Keep what was hashed even if the scan stopped early.
    if (fresh.isNotEmpty) await _cache?.saveFileHashes(fresh);
    if (cancelToken.isCancelled) return const [];

    // 4. Confirm byte for byte.
    final byHash = <String, List<FileEntry>>{};
    hashOf.forEach((f, h) => byHash.putIfAbsent(h, () => []).add(f));
    final groups = <DuplicateGroup>[];
    for (final entry in byHash.entries) {
      if (entry.value.length < 2) continue;
      final buckets = <List<FileEntry>>[];
      for (final file in entry.value) {
        if (cancelToken.isCancelled) return const [];
        List<FileEntry>? home;
        for (final bucket in buckets) {
          if (await _gateway.sameBytes(bucket.first, file)) {
            home = bucket;
            break;
          }
        }
        home == null ? buckets.add([file]) : home.add(file);
      }
      for (final bucket in buckets) {
        if (bucket.length < 2) continue;
        // Oldest first: it's usually the original.
        bucket.sort((a, b) => a.modifiedAt.compareTo(b.modifiedAt));
        groups.add(DuplicateGroup(
          hash: entry.key,
          sizeBytes: bucket.first.sizeBytes,
          files: bucket,
        ));
      }
    }

    // Most space back first.
    groups.sort((a, b) => (b.sizeBytes * (b.files.length - 1))
        .compareTo(a.sizeBytes * (a.files.length - 1)));
    report('Done', toHash.length, toHash.length, groups.length);
    return groups;
  }
}
