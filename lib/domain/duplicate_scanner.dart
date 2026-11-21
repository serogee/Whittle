import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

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

class DuplicateScanner {
  DuplicateScanner(this._gateway);

  final StorageGateway _gateway;
  static const int _chunkSize = 65536;

  /// Scans accessible image files for exact byte-identical duplicates:
  /// 1. Deduplicates physical files across access paths using `physicalKey`.
  /// 2. Groups images by exact byte size.
  /// 3. Streams same-size candidates through SHA-256 (`crypto`).
  /// 4. Compares hash-matching candidates byte-for-byte before confirming.
  Future<List<DuplicateGroup>> scan({
    required List<FileEntry> candidates,
    required DuplicateScanToken cancelToken,
    void Function(DuplicateScanProgress progress)? onProgress,
  }) async {
    onProgress?.call(
      const DuplicateScanProgress(
        stage: 'Collecting accessible images',
        processed: 0,
        total: 1,
        groupsFound: 0,
      ),
    );

    // 1. Keep accessible images and count each physical file once.
    final uniqueByPhysicalKey = <String, FileEntry>{};
    for (final file in candidates) {
      if (cancelToken.isCancelled) return const [];
      if (file.isDirectory || !file.isAccessible || file.isProtectedOrHighRisk) {
        continue;
      }
      final isImage = file.category == FileCategory.images ||
          file.category == FileCategory.animatedImages;
      if (!isImage || file.sizeBytes <= 0) continue;
      uniqueByPhysicalKey.putIfAbsent(file.physicalKey, () => file);
    }

    // 2. Group by exact byte size.
    final bySize = <int, List<FileEntry>>{};
    for (final file in uniqueByPhysicalKey.values) {
      bySize.putIfAbsent(file.sizeBytes, () => []).add(file);
    }

    final sizeCandidateGroups =
        bySize.values.where((group) => group.length > 1).toList();
    final totalToHash =
        sizeCandidateGroups.fold<int>(0, (sum, g) => sum + g.length);

    if (totalToHash == 0) {
      onProgress?.call(
        const DuplicateScanProgress(
          stage: 'Scan complete',
          processed: 1,
          total: 1,
          groupsFound: 0,
        ),
      );
      return const [];
    }

    // 3. Stream same-size candidates through SHA-256.
    int hashedCount = 0;
    final confirmedGroups = <DuplicateGroup>[];

    for (final sizeGroup in sizeCandidateGroups) {
      if (cancelToken.isCancelled) return const [];
      final byHash = <String, List<FileEntry>>{};

      for (final file in sizeGroup) {
        if (cancelToken.isCancelled) return const [];
        final hash = await _streamSha256(file, cancelToken);
        hashedCount++;
        onProgress?.call(
          DuplicateScanProgress(
            stage: 'Hashing ${file.name}',
            processed: hashedCount,
            total: totalToHash,
            groupsFound: confirmedGroups.length,
          ),
        );
        if (hash != null) {
          byHash.putIfAbsent(hash, () => []).add(file);
        }
      }

      // 4. Byte-for-byte verification of every SHA-256 bucket.
      for (final entry in byHash.entries) {
        if (cancelToken.isCancelled) return const [];
        if (entry.value.length < 2) continue;

        final verifiedBuckets = await _verifyByteForByte(
          entry.value,
          cancelToken,
        );
        for (final bucket in verifiedBuckets) {
          if (bucket.length >= 2) {
            confirmedGroups.add(
              DuplicateGroup(
                hash: entry.key,
                sizeBytes: bucket.first.sizeBytes,
                files: bucket,
              ),
            );
          }
        }
      }
    }

    // Sort largest reclaimable groups first.
    confirmedGroups.sort((a, b) {
      final aTotal = a.sizeBytes * (a.files.length - 1);
      final bTotal = b.sizeBytes * (b.files.length - 1);
      return bTotal.compareTo(aTotal);
    });

    onProgress?.call(
      DuplicateScanProgress(
        stage: 'Scan complete',
        processed: totalToHash,
        total: totalToHash,
        groupsFound: confirmedGroups.length,
      ),
    );
    return confirmedGroups;
  }

  Future<String?> _streamSha256(
    FileEntry file,
    DuplicateScanToken cancelToken,
  ) async {
    final controller = StreamController<List<int>>();
    final digestFuture = sha256.bind(controller.stream).first;
    int offset = 0;
    try {
      while (offset < file.sizeBytes) {
        if (cancelToken.isCancelled) {
          await controller.close();
          return null;
        }
        final remaining = file.sizeBytes - offset;
        final toRead = remaining < _chunkSize ? remaining : _chunkSize;
        final chunk = await _gateway.readByteRange(
          file,
          offset: offset,
          length: toRead,
        );
        if (chunk == null || chunk.isEmpty) {
          break;
        }
        controller.add(chunk);
        offset += chunk.length;
      }
      await controller.close();
      final digest = await digestFuture;
      return digest.toString();
    } catch (_) {
      if (!controller.isClosed) {
        await controller.close();
      }
      return null;
    }
  }

  Future<List<List<FileEntry>>> _verifyByteForByte(
    List<FileEntry> candidates,
    DuplicateScanToken cancelToken,
  ) async {
    final buckets = <List<FileEntry>>[];
    for (final file in candidates) {
      if (cancelToken.isCancelled) return const [];
      bool placed = false;
      for (final bucket in buckets) {
        if (await _areByteIdentical(bucket.first, file, cancelToken)) {
          bucket.add(file);
          placed = true;
          break;
        }
      }
      if (!placed) {
        buckets.add([file]);
      }
    }
    return buckets;
  }

  Future<bool> _areByteIdentical(
    FileEntry a,
    FileEntry b,
    DuplicateScanToken cancelToken,
  ) async {
    if (a.sizeBytes != b.sizeBytes) return false;
    int offset = 0;
    while (offset < a.sizeBytes) {
      if (cancelToken.isCancelled) return false;
      final remaining = a.sizeBytes - offset;
      final toRead = remaining < _chunkSize ? remaining : _chunkSize;
      final chunkA = await _gateway.readByteRange(
        a,
        offset: offset,
        length: toRead,
      );
      final chunkB = await _gateway.readByteRange(
        b,
        offset: offset,
        length: toRead,
      );
      if (chunkA == null || chunkB == null || chunkA.length != chunkB.length) {
        return false;
      }
      if (!_bytesEqual(chunkA, chunkB)) return false;
      if (chunkA.isEmpty) break;
      offset += chunkA.length;
    }
    return true;
  }

  bool _bytesEqual(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
