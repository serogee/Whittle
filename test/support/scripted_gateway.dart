import 'package:flutter/services.dart';
import 'package:whittle/data/storage_gateway.dart';
import 'package:whittle/domain/models/file_entry.dart';

import 'local_storage_gateway.dart';

/// A local test gateway whose file operations can be scripted per file name,
/// so tests can reproduce Android failures (thrown platform errors, refusals,
/// lost access) without a device.
class ScriptedGateway extends LocalTestStorageGateway {
  ScriptedGateway({super.customRoot});

  /// File names whose move/trash/delete call throws a PlatformException.
  final Set<String> throwOn = {};

  /// File names whose identity check reports a given state.
  final Map<String, IdentityState> identityOverride = {};

  /// Per-name identity results returned in order, one per check; once
  /// exhausted, [identityOverride] or the real check applies.
  final Map<String, List<IdentityState>> identitySequence = {};

  /// File names reported as certainly gone, next to the ones that are.
  final Set<String> missing = {};

  /// Access is lost, so no file can be said to be gone.
  bool noAccess = false;

  @override
  Future<Set<String>> missingFiles(List<FileEntry> files) async => {
    if (!noAccess) ...await super.missingFiles(files),
    for (final f in files)
      if (missing.contains(f.name)) f.uri,
  };

  /// File names whose move/trash/delete returns this outcome instead of running.
  final Map<String, FileOpOutcome> outcomeOverride = {};

  final List<String> calls = [];

  /// When true, every file behaves like Android 11+ shared media: discards
  /// go through [mediaBatch] and moves stop at [FileOpOutcome.copiedPendingSourceRemoval].
  bool mediaBatchMode = false;

  /// What the user answers in the system consent dialog.
  bool consentGiven = true;

  /// File names that stay in place even when consent is given.
  final Set<String> batchRefuses = {};

  /// One entry per [mediaBatch] call: "op:count".
  final List<String> batchCalls = [];

  @override
  bool usesMediaBatch(FileEntry file) => mediaBatchMode;

  @override
  Future<MediaBatchResult> mediaBatch(
    MediaBatchOp op,
    List<String> uris,
  ) async {
    batchCalls.add('${op.name}:${uris.length}');
    final files = await listAllAccessibleFiles(excludeProtected: false);
    final byUri = {for (final f in files) f.uri: f};
    final outcomes = <String, FileOperationResult>{};
    for (final uri in uris) {
      final file = byUri[uri];
      if (!consentGiven || file == null || batchRefuses.contains(file.name)) {
        outcomes[uri] = const FileOperationResult(
          outcome: FileOpOutcome.failed,
          message: 'Not removed.',
        );
        continue;
      }
      calls.add('batch-${op.name}:${file.name}');
      outcomes[uri] = op == MediaBatchOp.trash
          ? await super.trashEntry(file)
          : await super.deleteEntryPermanently(file);
    }
    return MediaBatchResult(consentGiven: consentGiven, outcomes: outcomes);
  }

  Future<FileOperationResult> _scripted(
    String op,
    FileEntry entry,
    Future<FileOperationResult> Function() real,
  ) async {
    calls.add('$op:${entry.name}');
    if (throwOn.contains(entry.name)) {
      throw PlatformException(
        code: 'WHITTLE_IO',
        message: 'RecoverableSecurityException: no write access',
      );
    }
    final forced = outcomeOverride[entry.name];
    if (forced != null) {
      return FileOperationResult(outcome: forced, message: 'scripted $forced');
    }
    return real();
  }

  @override
  Future<IdentityCheckResult> verifyFileIdentity(FileEntry file) async {
    final seq = identitySequence[file.name];
    if (seq != null && seq.isNotEmpty) {
      return IdentityCheckResult(state: seq.removeAt(0));
    }
    final forced = identityOverride[file.name];
    if (forced != null) return IdentityCheckResult(state: forced);
    return super.verifyFileIdentity(file);
  }

  @override
  Future<FileOperationResult> moveEntry(
    FileEntry source,
    String destinationFolderUri, {
    ConflictStrategy conflict = ConflictStrategy.ask,
  }) => _scripted('move', source, () async {
    if (!mediaBatchMode) {
      return super.moveEntry(source, destinationFolderUri, conflict: conflict);
    }
    // Copy only; the original waits for the consent batch.
    final copy = await copyEntry(
      source,
      destinationFolderUri,
      conflict: conflict,
    );
    if (copy.outcome != FileOpOutcome.succeeded) return copy;
    return FileOperationResult(
      outcome: FileOpOutcome.copiedPendingSourceRemoval,
      resultUri: copy.resultUri,
      resultName: copy.resultName,
    );
  });

  @override
  Future<FileOperationResult> trashEntry(FileEntry entry) =>
      _scripted('trash', entry, () => super.trashEntry(entry));

  @override
  Future<FileOperationResult> deleteEntryPermanently(FileEntry entry) =>
      _scripted('delete', entry, () => super.deleteEntryPermanently(entry));
}
