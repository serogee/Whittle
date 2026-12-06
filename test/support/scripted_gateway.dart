import 'package:flutter/services.dart';
import 'package:whittle/data/demo_storage_gateway.dart';
import 'package:whittle/data/storage_gateway.dart';
import 'package:whittle/domain/models/file_entry.dart';

/// A demo gateway whose file operations can be scripted per file name, so
/// tests can reproduce Android failures (thrown platform errors, refusals,
/// lost access) without a device.
class ScriptedGateway extends DemoStorageGateway {
  ScriptedGateway({super.customRoot});

  /// File names whose move/trash/delete call throws a PlatformException.
  final Set<String> throwOn = {};

  /// File names whose identity check reports a given state.
  final Map<String, IdentityState> identityOverride = {};

  /// Per-name identity results returned in order, one per check; once
  /// exhausted, [identityOverride] or the real check applies.
  final Map<String, List<IdentityState>> identitySequence = {};

  /// File names whose move/trash/delete returns this outcome instead of running.
  final Map<String, FileOpOutcome> outcomeOverride = {};

  final List<String> calls = [];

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
  }) =>
      _scripted('move', source,
          () => super.moveEntry(source, destinationFolderUri, conflict: conflict));

  @override
  Future<FileOperationResult> trashEntry(FileEntry entry) =>
      _scripted('trash', entry, () => super.trashEntry(entry));

  @override
  Future<FileOperationResult> deleteEntryPermanently(FileEntry entry) =>
      _scripted('delete', entry, () => super.deleteEntryPermanently(entry));
}
