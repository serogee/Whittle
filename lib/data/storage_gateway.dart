import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../domain/models/file_entry.dart';

class AccessStatus {
  const AccessStatus({
    required this.hasMediaAccess,
    required this.locations,
    this.hasAllFilesAccess = false,
  });

  final bool hasMediaAccess;
  final List<StorageLocation> locations;
  final bool hasAllFilesAccess;

  bool get hasAnyAccess =>
      hasMediaAccess || hasAllFilesAccess || locations.isNotEmpty;
}

class TextExcerptPage {
  const TextExcerptPage({
    required this.text,
    required this.nextOffset,
    required this.hasMore,
    required this.totalBytes,
  });

  final String text;
  final int nextOffset;
  final bool hasMore;
  final int totalBytes;
}

enum IdentityState {
  verified,
  relocated,

  /// Still there, but edited: the size or the date is not the same.
  changed,

  /// Not found. Only [StorageGateway.missingFiles] says it is gone for sure.
  unavailable,
  accessLost,
}

class IdentityCheckResult {
  const IdentityCheckResult({
    required this.state,
    this.refreshedFile,
    this.reason,
  });

  final IdentityState state;
  final FileEntry? refreshedFile;
  final String? reason;
}

enum FileOpOutcome {
  succeeded,
  failed,
  accessLost,
  destinationUnavailable,
  nameConflict,
  trashUnavailable,
  needsInspection,

  /// A move copied and verified the file, but removing the original needs the
  /// user's consent (Android 11+ media), which the batch step asks for.
  copiedPendingSourceRemoval,
}

enum MediaBatchOp { trash, delete }

/// Result of one system consent request covering many media files.
class MediaBatchResult {
  const MediaBatchResult({required this.consentGiven, required this.outcomes});

  final bool consentGiven;

  /// Per-URI outcome after the request, checked against MediaStore.
  final Map<String, FileOperationResult> outcomes;
}

enum ConflictStrategy { ask, keepBoth, replace, skip }

class FileMetadata {
  const FileMetadata({this.durationMs, this.extraMeta});

  final int? durationMs;
  final Map<String, String>? extraMeta;
}

class FileOperationResult {
  const FileOperationResult({
    required this.outcome,
    this.message,
    this.resultUri,
    this.resultName,
  });

  final FileOpOutcome outcome;
  final String? message;
  final String? resultUri;
  final String? resultName;

  bool get isSuccess => outcome == FileOpOutcome.succeeded;
}

abstract class StorageGateway {
  /// Android API level (`Build.VERSION.SDK_INT`), or 33 on host tests.
  int get sdkInt => 33;

  /// Root storage path for full Internal Storage browsing when available.
  String get internalStorageRoot => '/storage/emulated/0';

  /// Whether [file] is removed through one batched system consent request
  /// (Android 11+ MediaStore items) instead of a per-file call.
  bool usesMediaBatch(FileEntry file) => false;

  /// Trashes or deletes many media files behind one system consent dialog.
  Future<MediaBatchResult> mediaBatch(
    MediaBatchOp op,
    List<String> uris,
  ) async {
    return MediaBatchResult(
      consentGiven: false,
      outcomes: {
        for (final u in uris)
          u: const FileOperationResult(
            outcome: FileOpOutcome.failed,
            message: 'Batch removal is not available here.',
          ),
      },
    );
  }

  Future<void> initialize();

  Future<AccessStatus> getAccessStatus();

  Future<bool> requestMediaPermissions();

  /// Requests full storage access: on Android 11+ opens All Files Access
  /// settings; on Android 7-10 shows the runtime WRITE_EXTERNAL_STORAGE dialog.
  Future<bool> requestAllFilesAccess() async => false;

  /// Recreates a missing directory path on direct storage when supported.
  Future<FileOperationResult> recreateFolder(String pathOrUri) async {
    return const FileOperationResult(
      outcome: FileOpOutcome.failed,
      message: 'Recreating this folder is not supported.',
    );
  }

  /// Lazily measures recursive byte size and file count for direct-storage
  /// folders using stat-only traversal (no file reads or metadata parsing).
  Future<Map<String, ({int totalBytes, int itemCount})>> measureFolderSizes(
    List<String> folderPaths,
  ) async => const {};

  /// Cancels any in-flight native recursive folder size walk (e.g. when the
  /// user navigates away from a folder or leaves Detailed view).
  Future<void> cancelFolderSizeMeasurement() async {}

  Future<StorageLocation?> pickFolderTree();

  Future<void> releaseFolderTree(String uri);

  Future<List<StorageLocation>> listAccessibleLocations();

  Future<List<FileEntry>> listDirectory(
    String directoryUri, {
    bool recursive = false,
    bool excludeProtected = true,
  });

  /// Only these [files] of the folder [folderUri], each with the uri or the
  /// name it has there. Faster than listing the folder, which also counts what
  /// is in every subfolder.
  Future<List<FileEntry>> entriesIn(
    String folderUri,
    Iterable<({String? uri, String? name})> files,
  ) async {
    final uris = {for (final f in files) ?f.uri};
    final names = {for (final f in files) ?f.name};
    final all = await listDirectory(folderUri, excludeProtected: false);
    return [
      for (final f in all)
        if (uris.contains(f.uri) || names.contains(f.name)) f,
    ];
  }

  Future<List<FileEntry>> listAllAccessibleFiles({
    bool excludeProtected = true,
  });

  /// Lists every accessible file in pages, photos and videos first, so the
  /// first ones can be used while the rest are still being found. Ends only
  /// when everything was listed; a failure is thrown.
  ///
  /// [savedFiles] returns what is already known about some uris, which saves
  /// opening a file again when it has not changed.
  Stream<List<FileEntry>> scanFiles({
    Future<Map<String, FileEntry>> Function(List<String> uris)? savedFiles,
  }) async* {
    const pageSize = 500;
    final files = await listAllAccessibleFiles();
    for (var i = 0; i < files.length; i += pageSize) {
      yield files.skip(i).take(pageSize).toList();
    }
  }

  Future<Uint8List?> getThumbnail(
    FileEntry file, {
    int maxWidth = 360,
    int maxHeight = 360,
  });

  /// Lazily loads extended file details (media duration, APK package/version)
  /// on demand instead of parsing every video or APK during directory listing.
  Future<FileMetadata> loadFileMetadata(FileEntry file) async =>
      FileMetadata(durationMs: file.durationMs, extraMeta: file.extraMeta);

  Future<Uint8List?> readImageBytes(FileEntry file);

  Future<TextExcerptPage> readTextExcerpt(
    FileEntry file, {
    int offset = 0,
    int maxBytes = 24576,
  });

  Future<Uint8List?> readByteRange(
    FileEntry file, {
    required int offset,
    required int length,
  });

  /// SHA-256 of the whole file as lowercase hex, or null if it can't be
  /// read. The default streams [readByteRange]; platforms hash natively.
  Future<String?> sha256Of(FileEntry file) async {
    final controller = StreamController<List<int>>();
    final digest = sha256.bind(controller.stream).first;
    var offset = 0;
    try {
      while (offset < file.sizeBytes) {
        final chunk = await readByteRange(
          file,
          offset: offset,
          length: _defaultChunk,
        );
        if (chunk == null || chunk.isEmpty) break;
        controller.add(chunk);
        offset += chunk.length;
      }
      await controller.close();
      if (offset != file.sizeBytes) return null;
      return (await digest).toString();
    } catch (_) {
      if (!controller.isClosed) await controller.close();
      return null;
    }
  }

  /// True only if both files read in full and match byte for byte.
  Future<bool> sameBytes(FileEntry a, FileEntry b) async {
    if (a.sizeBytes != b.sizeBytes) return false;
    var offset = 0;
    while (offset < a.sizeBytes) {
      final x = await readByteRange(a, offset: offset, length: _defaultChunk);
      final y = await readByteRange(b, offset: offset, length: _defaultChunk);
      if (x == null || y == null || x.length != y.length || x.isEmpty) {
        return false;
      }
      for (var i = 0; i < x.length; i++) {
        if (x[i] != y[i]) return false;
      }
      offset += x.length;
    }
    return true;
  }

  static const int _defaultChunk = 256 * 1024;

  Future<IdentityCheckResult> verifyFileIdentity(FileEntry file);

  /// The uris of [files] that are certainly gone. Files that changed, or that
  /// cannot be seen right now, are never in here.
  Future<Set<String>> missingFiles(List<FileEntry> files) async => const {};

  Future<bool> checkDestinationAvailable(String destinationUri);

  Future<FileOperationResult> createFolder(String parentUri, String folderName);

  Future<FileOperationResult> renameEntry(FileEntry entry, String newName);

  Future<FileOperationResult> copyEntry(
    FileEntry source,
    String destinationFolderUri, {
    ConflictStrategy conflict = ConflictStrategy.ask,
  });

  Future<FileOperationResult> moveEntry(
    FileEntry source,
    String destinationFolderUri, {
    ConflictStrategy conflict = ConflictStrategy.ask,
  });

  Future<FileOperationResult> trashEntry(FileEntry entry);

  Future<FileOperationResult> deleteEntryPermanently(FileEntry entry);

  Future<bool> openWith(FileEntry entry);
}
