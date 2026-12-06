import 'dart:typed_data';

import '../domain/models/file_entry.dart';

class AccessStatus {
  const AccessStatus({
    required this.hasMediaAccess,
    required this.locations,
    required this.isDemoMode,
  });

  final bool hasMediaAccess;
  final List<StorageLocation> locations;
  final bool isDemoMode;

  bool get hasAnyAccess => hasMediaAccess || locations.isNotEmpty || isDemoMode;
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

enum ConflictStrategy {
  ask,
  keepBoth,
  replace,
  skip,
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
  bool get isDemoMode;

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

  Future<StorageLocation?> pickFolderTree();

  Future<void> releaseFolderTree(String uri);

  Future<List<StorageLocation>> listAccessibleLocations();

  Future<List<FileEntry>> listDirectory(
    String directoryUri, {
    bool recursive = false,
    bool excludeProtected = true,
  });

  Future<List<FileEntry>> listAllAccessibleFiles({
    bool excludeProtected = true,
  });

  Future<Uint8List?> getThumbnail(
    FileEntry file, {
    int maxWidth = 360,
    int maxHeight = 360,
  });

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

  Future<IdentityCheckResult> verifyFileIdentity(FileEntry file);

  Future<bool> checkDestinationAvailable(String destinationUri);

  Future<FileOperationResult> createFolder(
    String parentUri,
    String folderName,
  );

  Future<FileOperationResult> renameEntry(
    FileEntry entry,
    String newName,
  );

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

  Future<List<FileEntry>> listTrashItems();

  Future<bool> restoreFromTrash(FileEntry entry);

  /// Optional writable default folders used to seed presets in Demo mode.
  Future<List<StorageLocation>> defaultPresetCandidates();
}
