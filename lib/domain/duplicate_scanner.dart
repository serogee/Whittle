import 'package:crypto/crypto.dart';

import '../data/storage_gateway.dart';
import 'models/cleanup_session.dart';
import 'models/file_entry.dart';

enum DuplicateTypeFilter {
  photos('Photos', 'photos'),
  videos('Videos', 'videos'),
  documents('Documents', 'documents'),
  archives('Archives', 'archives'),
  allFiles('All files', 'files');

  const DuplicateTypeFilter(this.label, this.noun);

  final String label;
  final String noun;

  bool matches(FileEntry file) {
    if (file.isDirectory ||
        !file.isAccessible ||
        file.isProtectedOrHighRisk ||
        file.sizeBytes <= 0) {
      return false;
    }
    return switch (this) {
      DuplicateTypeFilter.photos =>
        file.category == FileCategory.images ||
            file.category == FileCategory.animatedImages,
      DuplicateTypeFilter.videos => file.category == FileCategory.videos,
      DuplicateTypeFilter.documents => file.category == FileCategory.documents,
      DuplicateTypeFilter.archives => file.category == FileCategory.archives,
      DuplicateTypeFilter.allFiles => true,
    };
  }
}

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
  DuplicateScanner(this._gateway, {FileHashCache? cache})
    : _cache = cache; // ignore: prefer_initializing_formals

  static const int preHashThresholdBytes = 256 * 1024;
  static const int preHashChunkBytes = 64 * 1024;

  final StorageGateway _gateway;
  final FileHashCache? _cache;

  /// Finds files that are exact copies of each other:
  /// 1. Counts each physical file once (`physicalKey`), so one file seen
  ///    through two access paths is never its own copy.
  /// 2. Groups by exact size; only same-size files can match.
  /// 3. For large files (> 256 KB), hashes the first and last 64 KB first to
  ///    rule out non-matches before reading multi-GB files in full.
  /// 4. Hashes remaining candidates (SHA-256, natively on Android, cached).
  /// 5. Confirms every hash match byte for byte.
  Future<List<DuplicateGroup>> scan({
    required List<FileEntry> candidates,
    required DuplicateScanToken cancelToken,
    DuplicateTypeFilter typeFilter = DuplicateTypeFilter.photos,
    void Function(DuplicateScanProgress progress)? onProgress,
  }) async {
    void report(String stage, int done, int total, int groups) =>
        onProgress?.call(
          DuplicateScanProgress(
            stage: stage,
            processed: done,
            total: total,
            groupsFound: groups,
          ),
        );

    report('Collecting ${typeFilter.noun}', 0, 1, 0);

    // 1. One entry per physical file matching the active filter.
    final unique = <String, FileEntry>{};
    for (final file in candidates) {
      if (!typeFilter.matches(file)) continue;
      unique.putIfAbsent(file.physicalKey, () => file);
    }

    // 2. Same size only.
    final bySize = <int, List<FileEntry>>{};
    for (final file in unique.values) {
      bySize.putIfAbsent(file.sizeBytes, () => []).add(file);
    }
    final sameSizeGroups = bySize.values.where((g) => g.length > 1).toList();
    if (sameSizeGroups.isEmpty) {
      report('Done', 1, 1, 0);
      return const [];
    }

    // 3. Head + tail 64 KB quick pre-hash for large files (> 256 KB).
    final toHash = <FileEntry>[];
    final largeCandidates = [
      for (final g in sameSizeGroups)
        if (g.first.sizeBytes > preHashThresholdBytes) ...g,
    ];
    var preDone = 0;
    for (final group in sameSizeGroups) {
      if (cancelToken.isCancelled) return const [];
      if (group.first.sizeBytes <= preHashThresholdBytes) {
        toHash.addAll(group);
        continue;
      }
      final byQuick = <String, List<FileEntry>>{};
      final fallback = <FileEntry>[];
      for (final file in group) {
        if (cancelToken.isCancelled) return const [];
        final quick = await _headTailFingerprint(file);
        preDone++;
        report('Quick check: ${file.name}', preDone, largeCandidates.length, 0);
        if (quick == null) {
          fallback.add(file);
        } else {
          byQuick.putIfAbsent(quick, () => []).add(file);
        }
      }
      for (final bucket in byQuick.values) {
        if (bucket.length > 1) {
          toHash.addAll(bucket);
        }
      }
      if (fallback.length > 1 || (fallback.isNotEmpty && byQuick.isNotEmpty)) {
        toHash.addAll(fallback);
      }
    }

    if (cancelToken.isCancelled) return const [];
    if (toHash.isEmpty) {
      report('Done', 1, 1, 0);
      return const [];
    }

    // 4. Full SHA-256 hash, reusing earlier cached results.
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

    // 5. Confirm byte for byte.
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
        groups.add(
          DuplicateGroup(
            hash: entry.key,
            sizeBytes: bucket.first.sizeBytes,
            files: bucket,
          ),
        );
      }
    }

    // Most space back first.
    groups.sort(
      (a, b) => (b.sizeBytes * (b.files.length - 1)).compareTo(
        a.sizeBytes * (a.files.length - 1),
      ),
    );
    report('Done', toHash.length, toHash.length, groups.length);
    return groups;
  }

  Future<String?> _headTailFingerprint(FileEntry file) async {
    try {
      final head = await _gateway.readByteRange(
        file,
        offset: 0,
        length: preHashChunkBytes,
      );
      final tailOffset = file.sizeBytes - preHashChunkBytes;
      final tail = await _gateway.readByteRange(
        file,
        offset: tailOffset,
        length: preHashChunkBytes,
      );
      if (head == null || tail == null || head.isEmpty || tail.isEmpty) {
        return null;
      }
      final combined = <int>[...head, ...tail];
      return sha256.convert(combined).toString();
    } catch (_) {
      return null;
    }
  }

  /// Checks every duplicate group with selected deletions and returns groups
  /// where deleting [selectedIds] would leave zero surviving copies on disk
  /// (either because every copy is selected, or because all unselected copies
  /// were externally deleted since the scan). Files with a key in
  /// [discardKeys] are about to be deleted elsewhere, so they do not count.
  static Future<List<DuplicateGroup>> groupsLosingLastCopy({
    required StorageGateway gateway,
    required List<DuplicateGroup> groups,
    required Set<String> selectedIds,
    Set<String> discardKeys = const {},
  }) async {
    final atRisk = <DuplicateGroup>[];
    for (final group in groups) {
      final selectedInGroup = group.files
          .where((f) => selectedIds.contains(f.id))
          .toList();
      if (selectedInGroup.isEmpty) continue;
      final unselected = group.files
          .where(
            (f) =>
                !selectedIds.contains(f.id) &&
                !f.reviewKeys.any(discardKeys.contains),
          )
          .toList();
      if (unselected.isEmpty) {
        atRisk.add(group);
        continue;
      }
      var anySurviving = false;
      for (final copy in unselected) {
        final identity = await gateway.verifyFileIdentity(copy);
        if (identity.state == IdentityState.verified ||
            identity.state == IdentityState.relocated) {
          anySurviving = true;
          break;
        }
      }
      if (!anySurviving) {
        atRisk.add(group);
      }
    }
    return atRisk;
  }
}
