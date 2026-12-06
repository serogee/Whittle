import '../data/storage_gateway.dart';
import '../data/whittle_database.dart';
import 'models/cleanup_session.dart';

class ItemApplyOutcome {
  const ItemApplyOutcome({
    required this.itemId,
    required this.fileName,
    required this.lastKnownFolder,
    required this.decision,
    required this.status,
    this.reason,
    this.nextStepHint,
    this.destinationLabel,
  });

  final String itemId;
  final String fileName;
  final String lastKnownFolder;
  final DecisionType decision;
  final ExecutionStatus status;
  final String? reason;
  final String? nextStepHint;
  final String? destinationLabel;
}

class ApplyBatchSummary {
  const ApplyBatchSummary({
    required this.outcomes,
    required this.succeededCount,
    required this.failedCount,
    required this.reclaimedBytes,
  });

  final List<ItemApplyOutcome> outcomes;
  final int succeededCount;
  final int failedCount;
  final int reclaimedBytes;
}

class SessionEngine {
  SessionEngine({
    required this.db,
    required this.gateway,
  });

  final WhittleDatabase db;
  final StorageGateway gateway;

  WhittleDatabase get _db => db;
  StorageGateway get _gateway => gateway;

  /// Gallery View tap cycle:
  /// Unmarked -> Discard -> Keep -> Unmarked.
  /// Tapping a pending Move tile replaces Move with Discard.
  Future<CleanupSession> cycleGalleryItem(
    CleanupSession session,
    int itemIndex,
  ) async {
    final item = session.items[itemIndex];
    if (item.applied) return session;

    final DecisionType next;
    switch (item.decision) {
      case DecisionType.unmarked:
        next = DecisionType.discard;
      case DecisionType.discard:
        next = DecisionType.keep;
      case DecisionType.keep:
        next = DecisionType.unmarked;
      case DecisionType.move:
        next = DecisionType.discard;
    }

    await _db.recordDecisionAtomic(
      sessionId: session.id,
      previousItem: item,
      newDecision: next,
      previousPosition: session.currentIndex,
      newPosition: itemIndex,
      recordUndo: true,
    );

    return (await _db.loadSession(session.id)) ?? session;
  }

  /// Individual Review action: Discard, Keep, Skip, or Move.
  /// Skip clears the current mark and STILL pushes an undo entry even if
  /// already unmarked, then advances to the next item.
  Future<({CleanupSession session, bool reachedEnd})> applyIndividualAction({
    required CleanupSession session,
    required int itemIndex,
    required DecisionType decision,
    MovePreset? movePreset,
  }) async {
    final item = session.items[itemIndex];
    final reachedEnd = itemIndex >= session.items.length - 1;
    final nextPos = reachedEnd ? itemIndex : itemIndex + 1;

    await _db.recordDecisionAtomic(
      sessionId: session.id,
      previousItem: item,
      newDecision: decision,
      destinationPresetId: decision == DecisionType.move ? movePreset?.id : null,
      destinationLabel: decision == DecisionType.move ? movePreset?.label : null,
      destinationUri: decision == DecisionType.move ? movePreset?.uri : null,
      previousPosition: itemIndex,
      newPosition: nextPos,
      recordUndo: true,
    );

    final updated = (await _db.loadSession(session.id)) ?? session;
    return (session: updated, reachedEnd: reachedEnd);
  }

  /// Edits a single item's decision directly from Final Review (without
  /// jumping review cursor or retiring unrelated undo entries).
  Future<CleanupSession> updatePendingDecisionFromFinalReview({
    required CleanupSession session,
    required String itemId,
    required DecisionType newDecision,
    MovePreset? movePreset,
    bool recordUndo = true,
  }) async {
    final idx = session.items.indexWhere((i) => i.itemId == itemId);
    if (idx < 0) return session;
    final item = session.items[idx];
    if (item.applied) return session;

    await _db.recordDecisionAtomic(
      sessionId: session.id,
      previousItem: item,
      newDecision: newDecision,
      destinationPresetId:
          newDecision == DecisionType.move ? movePreset?.id : null,
      destinationLabel:
          newDecision == DecisionType.move ? movePreset?.label : null,
      destinationUri: newDecision == DecisionType.move ? movePreset?.uri : null,
      previousPosition: session.currentIndex,
      newPosition: session.currentIndex,
      recordUndo: recordUndo,
    );
    return (await _db.loadSession(session.id)) ?? session;
  }

  /// Reverses the latest unretired action across both Gallery and Individual
  /// Review, returning the affected item index so Gallery can scroll it into view.
  Future<({CleanupSession session, int? affectedIndex})> undo(
    CleanupSession session,
  ) async {
    final entry = await _db.popUndoAtomic(session.id);
    if (entry == null) return (session: session, affectedIndex: null);
    final updated = (await _db.loadSession(session.id)) ?? session;
    final affectedIdx =
        updated.items.indexWhere((i) => i.itemId == entry.itemId);
    return (
      session: updated,
      affectedIndex: affectedIdx >= 0 ? affectedIdx : updated.currentIndex,
    );
  }

  Future<CleanupSession> setCurrentIndex(
    CleanupSession session,
    int index,
  ) async {
    if (session.items.isEmpty) return session;
    final clamped = index.clamp(0, session.items.length - 1);
    await _db.updateSessionPosition(session.id, clamped);
    return session.copyWith(currentIndex: clamped);
  }

  /// On session resume, reconciles any items left `inProgress` by a crash or
  /// interruption and rechecks saved references for pending actions.
  Future<CleanupSession> reconcileOnResume(CleanupSession session) async {
    bool changed = false;
    for (final item in session.items) {
      if (item.applied) continue;

      if (item.executionStatus == ExecutionStatus.inProgress) {
        final identity = await _gateway.verifyFileIdentity(item.file);
        if (identity.state == IdentityState.verified) {
          // Source still untouched — safe to mark pending for retry.
          await _db.updateItemExecution(
            itemId: item.itemId,
            status: ExecutionStatus.pending,
            lastError: 'Interrupted before completion; safe to retry.',
          );
        } else {
          // Outcome uncertain after interruption: flag for manual inspection.
          await _db.updateItemExecution(
            itemId: item.itemId,
            status: ExecutionStatus.needsInspection,
            lastError:
                'Interrupted mid-action. Check source and destination before retrying.',
          );
        }
        changed = true;
      } else if (item.hasPendingDecision) {
        final identity = await _gateway.verifyFileIdentity(item.file);
        if (identity.state == IdentityState.relocated &&
            identity.refreshedFile != null) {
          await _db.updateItemExecution(
            itemId: item.itemId,
            status: ExecutionStatus.pending,
            refreshedFile: identity.refreshedFile,
          );
          changed = true;
        } else if (identity.state == IdentityState.unavailable) {
          await _db.updateItemExecution(
            itemId: item.itemId,
            status: ExecutionStatus.unavailable,
            lastError: identity.reason ?? 'File unavailable.',
          );
          changed = true;
        }
      }
    }
    if (!changed) return session;
    return (await _db.loadSession(session.id)) ?? session;
  }

  Future<CleanupSession> removeItem(
    CleanupSession session,
    String itemId,
  ) async {
    await _db.removeItemFromSession(session.id, itemId);
    return (await _db.loadSession(session.id)) ?? session;
  }

  Future<CleanupSession> resolveConflictOrDestination({
    required CleanupSession session,
    required String itemId,
    String? newDestinationUri,
    String? newDestinationLabel,
    String? conflictResolution,
  }) async {
    await _db.updateItemExecution(
      itemId: itemId,
      status: ExecutionStatus.pending,
      lastError: null,
      newDestinationUri: newDestinationUri,
      newDestinationLabel: newDestinationLabel,
      conflictResolution: conflictResolution,
    );
    return (await _db.loadSession(session.id)) ?? session;
  }

  /// Executes all confirmed pending Moves, Discards, and Keeps.
  /// Continues independent items if one fails, records per-item outcomes in
  /// SQLite, and retires undo entries only for applied items.
  Future<({CleanupSession session, ApplyBatchSummary summary})> applyChanges({
    required CleanupSession session,
    required DeletionPreference deletionPreference,
    required Set<String> confirmedPermanentFallbackIds,
    bool Function()? isCancelled,
    void Function(int done, int total, String currentFile)? onProgress,
  }) async {
    final pending = session.items
        .where(
          (i) =>
              !i.applied &&
              i.decision != DecisionType.unmarked &&
              i.executionStatus != ExecutionStatus.needsInspection,
        )
        .toList();

    final outcomes = <ItemApplyOutcome>[];
    int succeeded = 0;
    int failed = 0;
    int reclaimedBytes = 0;

    for (int idx = 0; idx < pending.length; idx++) {
      if (isCancelled?.call() == true) break;
      final item = pending[idx];
      onProgress?.call(idx, pending.length, item.file.name);

      ItemApplyOutcome outcome;
      try {
        outcome = await _applyOne(
          item: item,
          deletionPreference: deletionPreference,
          confirmedPermanentFallbackIds: confirmedPermanentFallbackIds,
        );
      } catch (e) {
        // One item's platform or IO error must never abort the batch or leave
        // the item stuck inProgress.
        outcome = await _recoverFromException(item, e);
      }
      outcomes.add(outcome);
      if (outcome.status == ExecutionStatus.succeeded) {
        succeeded++;
        if (item.decision == DecisionType.discard && item.file.sizeBytes > 0) {
          reclaimedBytes += item.file.sizeBytes;
        }
      } else {
        failed++;
      }
    }

    onProgress?.call(pending.length, pending.length, '');
    final refreshed = (await _db.loadSession(session.id)) ?? session;
    return (
      session: refreshed,
      summary: ApplyBatchSummary(
        outcomes: outcomes,
        succeededCount: succeeded,
        failedCount: failed,
        reclaimedBytes: reclaimedBytes,
      ),
    );
  }

  Future<ItemApplyOutcome> _applyOne({
    required SessionItem item,
    required DeletionPreference deletionPreference,
    required Set<String> confirmedPermanentFallbackIds,
  }) async {
    // Keep requires no filesystem mutation; confirm and retire its undo entries.
    if (item.decision == DecisionType.keep) {
      await _db.updateItemExecution(
        itemId: item.itemId,
        status: ExecutionStatus.succeeded,
        applied: true,
        retireUndo: true,
      );
      return _outcome(item, ExecutionStatus.succeeded);
    }

    // 1. Verify file identity before performing any Move or Discard.
    final idCheck = await _gateway.verifyFileIdentity(item.file);
    var workingFile = item.file;
    if (idCheck.state == IdentityState.relocated &&
        idCheck.refreshedFile != null) {
      workingFile = idCheck.refreshedFile!;
    } else if (idCheck.state == IdentityState.accessLost) {
      final reason = idCheck.reason ?? 'Folder access was lost.';
      await _db.updateItemExecution(
        itemId: item.itemId,
        status: ExecutionStatus.failed,
        lastError: reason,
      );
      return _outcome(item, ExecutionStatus.failed,
          reason: reason, nextStepHint: 'Reconnect');
    } else if (idCheck.state == IdentityState.unavailable) {
      await _db.updateItemExecution(
        itemId: item.itemId,
        status: ExecutionStatus.unavailable,
        lastError: idCheck.reason ?? 'File unavailable.',
      );
      return _outcome(item, ExecutionStatus.unavailable,
          reason: idCheck.reason ?? 'File is missing or changed externally.',
          nextStepHint: 'Retry or Remove from session');
    }

    if (item.decision == DecisionType.move) {
      final destUri = item.destinationUri;
      if (destUri == null ||
          !(await _gateway.checkDestinationAvailable(destUri))) {
        await _db.updateItemExecution(
          itemId: item.itemId,
          status: ExecutionStatus.failed,
          lastError: 'Destination folder is unavailable.',
        );
        return _outcome(item, ExecutionStatus.failed,
            reason: 'Destination folder is unavailable.',
            nextStepHint: 'Choose folder');
      }

      // 2. Mark inProgress in SQLite before mutating storage.
      await _db.updateItemExecution(
        itemId: item.itemId,
        status: ExecutionStatus.inProgress,
        refreshedFile: workingFile,
      );

      final strategy = switch (item.conflictResolution) {
        'keepBoth' => ConflictStrategy.keepBoth,
        'skip' => ConflictStrategy.skip,
        _ => ConflictStrategy.ask,
      };
      final op = await _gateway.moveEntry(
        workingFile,
        destUri,
        conflict: strategy,
      );
      return _recordOperationResult(item: item, op: op, reclaimOnSuccess: false);
    }

    // Discard.
    await _db.updateItemExecution(
      itemId: item.itemId,
      status: ExecutionStatus.inProgress,
      refreshedFile: workingFile,
    );
    final allowPermanentFallback =
        deletionPreference == DeletionPreference.permanentlyDelete ||
            confirmedPermanentFallbackIds.contains(item.itemId);

    FileOperationResult op;
    if (deletionPreference == DeletionPreference.trashWhenAvailable &&
        !confirmedPermanentFallbackIds.contains(item.itemId)) {
      op = await _gateway.trashEntry(workingFile);
      if (op.outcome == FileOpOutcome.trashUnavailable &&
          allowPermanentFallback) {
        op = await _gateway.deleteEntryPermanently(workingFile);
      }
    } else {
      op = await _gateway.deleteEntryPermanently(workingFile);
    }
    return _recordOperationResult(item: item, op: op, reclaimOnSuccess: true);
  }

  /// Settles an item whose operation threw. If the source is provably intact
  /// the item fails cleanly and can be retried; otherwise the outcome is
  /// uncertain and the item is flagged for inspection (never auto-retried).
  Future<ItemApplyOutcome> _recoverFromException(
    SessionItem item,
    Object error,
  ) async {
    var sourceIntact = false;
    try {
      final check = await _gateway.verifyFileIdentity(item.file);
      sourceIntact = check.state == IdentityState.verified;
    } catch (_) {
      sourceIntact = false;
    }
    final status =
        sourceIntact ? ExecutionStatus.failed : ExecutionStatus.needsInspection;
    final reason = sourceIntact
        ? 'Android refused this change. The file was not touched.'
        : 'Whittle could not confirm what happened to this file.';
    try {
      await _db.updateItemExecution(
        itemId: item.itemId,
        status: status,
        lastError: '$reason ($error)',
      );
    } catch (_) {
      // The DB itself failed; the outcome below still reaches the UI.
    }
    return _outcome(item, status,
        reason: reason,
        nextStepHint: status == ExecutionStatus.failed ? 'Retry' : 'Check again');
  }

  ItemApplyOutcome _outcome(
    SessionItem item,
    ExecutionStatus status, {
    String? reason,
    String? nextStepHint,
  }) {
    return ItemApplyOutcome(
      itemId: item.itemId,
      fileName: item.file.name,
      lastKnownFolder: item.file.parentPath,
      decision: item.decision,
      destinationLabel: item.destinationLabel,
      status: status,
      reason: reason,
      nextStepHint: nextStepHint,
    );
  }

  Future<ItemApplyOutcome> _recordOperationResult({
    required SessionItem item,
    required FileOperationResult op,
    required bool reclaimOnSuccess,
  }) async {
    switch (op.outcome) {
      case FileOpOutcome.succeeded:
        await _db.updateItemExecution(
          itemId: item.itemId,
          status: ExecutionStatus.succeeded,
          applied: true,
          retireUndo: true,
        );
        return ItemApplyOutcome(
          itemId: item.itemId,
          fileName: item.file.name,
          lastKnownFolder: item.file.parentPath,
          decision: item.decision,
          destinationLabel: item.destinationLabel,
          status: ExecutionStatus.succeeded,
        );
      case FileOpOutcome.accessLost:
        await _db.updateItemExecution(
          itemId: item.itemId,
          status: ExecutionStatus.failed,
          lastError: op.message ?? 'Access lost.',
        );
        return ItemApplyOutcome(
          itemId: item.itemId,
          fileName: item.file.name,
          lastKnownFolder: item.file.parentPath,
          decision: item.decision,
          destinationLabel: item.destinationLabel,
          status: ExecutionStatus.failed,
          reason: op.message ?? 'Storage permission was lost.',
          nextStepHint: 'Reconnect',
        );
      case FileOpOutcome.destinationUnavailable:
        await _db.updateItemExecution(
          itemId: item.itemId,
          status: ExecutionStatus.failed,
          lastError: op.message ?? 'Destination unavailable.',
        );
        return ItemApplyOutcome(
          itemId: item.itemId,
          fileName: item.file.name,
          lastKnownFolder: item.file.parentPath,
          decision: item.decision,
          destinationLabel: item.destinationLabel,
          status: ExecutionStatus.failed,
          reason: op.message ?? 'Destination folder is unavailable.',
          nextStepHint: 'Choose folder',
        );
      case FileOpOutcome.nameConflict:
        await _db.updateItemExecution(
          itemId: item.itemId,
          status: ExecutionStatus.conflict,
          lastError: op.message ?? 'A file with this name already exists.',
        );
        return ItemApplyOutcome(
          itemId: item.itemId,
          fileName: item.file.name,
          lastKnownFolder: item.file.parentPath,
          decision: item.decision,
          destinationLabel: item.destinationLabel,
          status: ExecutionStatus.conflict,
          reason: op.message ?? 'Name conflict at destination.',
          nextStepHint: 'Keep both or Skip',
        );
      case FileOpOutcome.trashUnavailable:
        await _db.updateItemExecution(
          itemId: item.itemId,
          status: ExecutionStatus.trashUnavailable,
          lastError:
              op.message ?? 'Trash is unavailable; permanent delete required.',
        );
        return ItemApplyOutcome(
          itemId: item.itemId,
          fileName: item.file.name,
          lastKnownFolder: item.file.parentPath,
          decision: item.decision,
          status: ExecutionStatus.trashUnavailable,
          reason: op.message ?? 'Trash is unavailable for this location.',
          nextStepHint: 'Confirm permanent delete',
        );
      case FileOpOutcome.needsInspection:
        await _db.updateItemExecution(
          itemId: item.itemId,
          status: ExecutionStatus.needsInspection,
          lastError: op.message ?? 'Verify file state before retrying.',
        );
        return ItemApplyOutcome(
          itemId: item.itemId,
          fileName: item.file.name,
          lastKnownFolder: item.file.parentPath,
          decision: item.decision,
          destinationLabel: item.destinationLabel,
          status: ExecutionStatus.needsInspection,
          reason: op.message ?? 'Verify source and destination.',
          nextStepHint: 'Inspect manually',
        );
      case FileOpOutcome.failed:
        await _db.updateItemExecution(
          itemId: item.itemId,
          status: ExecutionStatus.failed,
          lastError: op.message ?? 'File operation failed.',
        );
        return ItemApplyOutcome(
          itemId: item.itemId,
          fileName: item.file.name,
          lastKnownFolder: item.file.parentPath,
          decision: item.decision,
          destinationLabel: item.destinationLabel,
          status: ExecutionStatus.failed,
          reason: op.message ?? 'Operation failed.',
          nextStepHint: 'Retry',
        );
    }
  }
}
