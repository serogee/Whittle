import '../data/storage_gateway.dart';
import '../data/whittle_database.dart';
import 'models/cleanup_history.dart';
import 'models/cleanup_session.dart';
import 'models/file_entry.dart';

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
    this.actualDeletionMode,
    this.movedTo,
  });

  final String itemId;
  final String fileName;
  final String lastKnownFolder;
  final DecisionType decision;
  final ExecutionStatus status;
  final String? reason;
  final String? nextStepHint;
  final String? destinationLabel;
  final DeletionMode? actualDeletionMode;

  /// The new uri and name of a moved file.
  final ({String? uri, String? name})? movedTo;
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
  SessionEngine({required this.db, required this.gateway});

  final WhittleDatabase db;
  final StorageGateway gateway;

  WhittleDatabase get _db => db;
  StorageGateway get _gateway => gateway;

  /// Gallery View tap cycle:
  /// Unmarked -> Discard -> Keep -> Unmarked.
  /// Tapping a pending Move tile replaces Move with Discard. A kept or moved
  /// file goes to Discard and back.
  Future<CleanupSession> cycleGalleryItem(
    CleanupSession session,
    int itemIndex,
  ) async {
    final item = session.items[itemIndex];
    if (item.applied && !item.canMarkAgain) return session;

    final DecisionType next;
    switch (item.applied ? DecisionType.unmarked : item.decision) {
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
      itemId: item.itemId,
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
  /// Saves a mark and moves on. [changed] holds the rows of the session that
  /// the mark changed, so a caller can update its own copy without reading
  /// the whole session again.
  Future<({CleanupSession session, bool reachedEnd, List<SessionItem> changed})>
  applyIndividualAction({
    required CleanupSession session,
    required int itemIndex,
    required DecisionType decision,
    MovePreset? movePreset,
  }) async {
    final item = session.items[itemIndex];
    final reachedEnd = itemIndex >= session.items.length - 1;
    final nextPos = reachedEnd ? itemIndex : itemIndex + 1;
    // Already deleted: there is nothing left to decide.
    if (item.applied && !item.canMarkAgain) {
      return (
        session: await setCurrentIndex(session, nextPos),
        reachedEnd: reachedEnd,
        changed: const <SessionItem>[],
      );
    }

    await _db.recordDecisionAtomic(
      sessionId: session.id,
      itemId: item.itemId,
      newDecision: decision,
      destinationPresetId: decision == DecisionType.move
          ? movePreset?.id
          : null,
      destinationLabel: decision == DecisionType.move
          ? movePreset?.label
          : null,
      destinationUri: decision == DecisionType.move ? movePreset?.uri : null,
      previousPosition: itemIndex,
      newPosition: nextPos,
      recordUndo: true,
      skipped: decision == DecisionType.unmarked,
    );

    final rows = await _db.loadFileRows(session.id, item.itemId);
    return (
      session: session
          .patched(rows.items, undoCount: rows.undoCount)
          .copyWith(currentIndex: nextPos),
      reachedEnd: reachedEnd,
      changed: rows.items,
    );
  }

  /// Edits a single item's decision directly from Final Review (without
  /// jumping review cursor or retiring unrelated undo entries). [onlyHere]
  /// leaves the mark the file has in other cleanups alone.
  Future<CleanupSession> updatePendingDecisionFromFinalReview({
    required CleanupSession session,
    required String itemId,
    required DecisionType newDecision,
    MovePreset? movePreset,
    bool recordUndo = true,
    bool skipped = false,
    bool onlyHere = false,
  }) async {
    final idx = session.items.indexWhere((i) => i.itemId == itemId);
    if (idx < 0) return session;
    final item = session.items[idx];
    if (item.applied && !item.canMarkAgain) return session;

    await _db.recordDecisionAtomic(
      sessionId: session.id,
      itemId: item.itemId,
      newDecision: newDecision,
      destinationPresetId: newDecision == DecisionType.move
          ? movePreset?.id
          : null,
      destinationLabel: newDecision == DecisionType.move
          ? movePreset?.label
          : null,
      destinationUri: newDecision == DecisionType.move ? movePreset?.uri : null,
      previousPosition: session.currentIndex,
      newPosition: session.currentIndex,
      recordUndo: recordUndo,
      skipped: skipped,
      onlyHere: onlyHere,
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
    final affectedIdx = updated.items.indexWhere(
      (i) => i.itemId == entry.itemId,
    );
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
        final isMove = item.decision == DecisionType.move;
        if (!isMove &&
            identity.state == IdentityState.unavailable &&
            await _isGone(item.file)) {
          // An interrupted discard whose file is gone did go through.
          await _db.updateItemExecution(
            itemId: item.itemId,
            status: ExecutionStatus.succeeded,
            applied: true,
            retireUndo: true,
          );
        } else if (isMove && identity.state == IdentityState.verified) {
          // The original is still here, but a finished copy may already be
          // in the destination; retrying blindly could duplicate it.
          await _db.updateItemExecution(
            itemId: item.itemId,
            status: ExecutionStatus.needsInspection,
            lastError:
                'Interrupted while moving. A copy may already be in '
                '${item.destinationLabel ?? 'the destination folder'}.',
          );
        } else if (identity.state == IdentityState.verified) {
          // Source still untouched — safe to mark pending for retry.
          await _db.updateItemExecution(
            itemId: item.itemId,
            status: ExecutionStatus.pending,
            lastError: 'Interrupted before completion; safe to retry.',
          );
        } else if (!isMove && identity.state == IdentityState.changed) {
          await _flagChanged(item);
        } else {
          // Outcome uncertain after interruption: flag for manual inspection.
          await _db.updateItemExecution(
            itemId: item.itemId,
            status: ExecutionStatus.needsInspection,
            lastError: 'Interrupted mid-action. Check source and destination before retrying.',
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
        } else if (identity.state == IdentityState.changed &&
            item.decision == DecisionType.keep) {
          // Nothing happens to a kept file, whatever is in it now.
          await _db.updateItemExecution(
            itemId: item.itemId,
            status: ExecutionStatus.pending,
            refreshedFile: identity.refreshedFile,
          );
          changed = true;
        } else if (identity.state == IdentityState.changed) {
          await _flagChanged(item);
          changed = true;
        } else if (identity.state == IdentityState.unavailable) {
          if (!await _settleIfGone(item)) {
            await _db.updateItemExecution(
              itemId: item.itemId,
              status: ExecutionStatus.unavailable,
              lastError: identity.reason ?? 'File unavailable.',
            );
          }
          changed = true;
        } else if (item.decision == DecisionType.move) {
          final destUri = item.destinationUri;
          if (destUri == null ||
              !(await _gateway.checkDestinationAvailable(destUri))) {
            await _db.updateItemExecution(
              itemId: item.itemId,
              status: ExecutionStatus.failed,
              lastError: 'Destination folder is unavailable.',
            );
            changed = true;
          }
        }
      }
    }
    if (!changed) return session;
    return (await _db.loadSession(session.id)) ?? session;
  }

  /// Whether a file is certainly deleted. When there is any doubt, such as
  /// lost access or a card that was taken out, it is not.
  Future<bool> _isGone(FileEntry file) async {
    try {
      return (await _gateway.missingFiles([file])).contains(file.uri);
    } catch (_) {
      return false;
    }
  }

  /// A Discard has nothing left to do once its file is deleted. It frees no
  /// space here, so it is not in the history either.
  Future<bool> _settleIfGone(SessionItem item) async {
    if (item.decision != DecisionType.discard || !await _isGone(item.file)) {
      return false;
    }
    await _db.updateItemExecution(
      itemId: item.itemId,
      status: ExecutionStatus.succeeded,
      lastError: SessionItem.alreadyDeleted,
      applied: true,
      retireUndo: true,
    );
    return true;
  }

  static String _changedReason(SessionItem item) =>
      'Edited after you marked it. Look at it again before '
      '${item.decision == DecisionType.move ? 'moving' : 'discarding'}.';

  Future<void> _flagChanged(SessionItem item) => _db.updateItemExecution(
    itemId: item.itemId,
    status: ExecutionStatus.changed,
    lastError: _changedReason(item),
  );

  /// Clears the mark of a file that was edited, and takes over its new size
  /// and date, so it can be reviewed as it is now.
  Future<CleanupSession> reviewAgain(
    CleanupSession session,
    String itemId,
  ) async {
    final item = session.items.where((i) => i.itemId == itemId).firstOrNull;
    if (item == null || item.applied) return session;
    final check = await _gateway.verifyFileIdentity(item.file);
    if (check.state == IdentityState.unavailable && await _settleIfGone(item)) {
      return (await _db.loadSession(session.id)) ?? session;
    }
    await _db.updateItemExecution(
      itemId: itemId,
      status: ExecutionStatus.pending,
      refreshedFile: check.refreshedFile,
      // Undo would bring back a mark made for the old contents.
      retireUndo: true,
    );
    return updatePendingDecisionFromFinalReview(
      session: session,
      itemId: itemId,
      newDecision: DecisionType.unmarked,
      recordUndo: false,
    );
  }

  Future<CleanupSession> removeItem(
    CleanupSession session,
    String itemId,
  ) async {
    await _db.removeItemFromSession(session.id, itemId);
    return (await _db.loadSession(session.id)) ?? session;
  }

  /// Removes multiple items from the session, retiring their undo entries.
  Future<CleanupSession> removeItems(
    CleanupSession session,
    Iterable<String> itemIds,
  ) async {
    await _db.removeItemsFromSession(session.id, itemIds.toList());
    return (await _db.loadSession(session.id)) ?? session;
  }

  /// Re-verifies multiple items against storage.
  Future<CleanupSession> recheckItems(
    CleanupSession session,
    Iterable<String> itemIds,
  ) async {
    var current = session;
    for (final id in itemIds) {
      current = await recheckItem(current, id);
    }
    return current;
  }

  /// Searches [folderUri] for unavailable items matching by exact filename,
  /// byte size, and modified time (within 2 s filesystem granularity),
  /// refreshing their file reference back to `pending` when found.
  Future<({CleanupSession session, int foundCount})>
  relocateUnavailableInFolder({
    required CleanupSession session,
    required Iterable<String> itemIds,
    required String folderUri,
  }) async {
    final targetIds = itemIds.toSet();
    final candidates = await _gateway.listDirectory(
      folderUri,
      recursive: false,
      excludeProtected: false,
    );
    final byKey = <String, List<FileEntry>>{};
    for (final entry in candidates) {
      if (entry.isDirectory) continue;
      final key = '${entry.name}\u0000${entry.sizeBytes}';
      byKey.putIfAbsent(key, () => []).add(entry);
    }

    var found = 0;
    for (final item in session.items) {
      if (!targetIds.contains(item.itemId) || item.applied) continue;
      final key = '${item.file.name}\u0000${item.file.sizeBytes}';
      final expectedModMs = item.file.modifiedAt.millisecondsSinceEpoch;
      final matches = (byKey[key] ?? const <FileEntry>[])
          .where(
            (c) =>
                (c.modifiedAt.millisecondsSinceEpoch - expectedModMs).abs() <=
                2000,
          )
          .toList();
      if (matches.length == 1) {
        await _db.updateItemExecution(
          itemId: item.itemId,
          status: ExecutionStatus.pending,
          lastError: null,
          refreshedFile: matches.first,
        );
        found++;
      }
    }
    final refreshed = (await _db.loadSession(session.id)) ?? session;
    return (session: refreshed, foundCount: found);
  }

  /// Updates the move destination for a group of items targeting a missing folder.
  Future<CleanupSession> updateDestinationForItems({
    required CleanupSession session,
    required Iterable<String> itemIds,
    required String destinationUri,
    required String destinationLabel,
  }) async {
    for (final id in itemIds) {
      await _db.updateItemExecution(
        itemId: id,
        status: ExecutionStatus.pending,
        lastError: null,
        newDestinationUri: destinationUri,
        newDestinationLabel: destinationLabel,
      );
    }
    return (await _db.loadSession(session.id)) ?? session;
  }

  /// Clears the marks of [itemIds] and leaves the files for later, without
  /// recording undo entries.
  Future<CleanupSession> skipItems(
    CleanupSession session,
    Iterable<String> itemIds,
  ) async {
    var current = session;
    for (final id in itemIds) {
      current = await updatePendingDecisionFromFinalReview(
        session: current,
        itemId: id,
        newDecision: DecisionType.unmarked,
        recordUndo: false,
        skipped: true,
      );
    }
    return current;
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

  /// Looks at a file whose last action was uncertain or failed and settles
  /// it: still in place → ready to retry; a discarded file that is gone for
  /// sure → done; anything else stays flagged with an up-to-date reason.
  Future<CleanupSession> recheckItem(
    CleanupSession session,
    String itemId,
  ) async {
    final item = session.items.where((i) => i.itemId == itemId).firstOrNull;
    if (item == null || item.applied) return session;
    final check = await _gateway.verifyFileIdentity(item.file);
    switch (check.state) {
      case IdentityState.verified:
      case IdentityState.relocated:
        await _db.updateItemExecution(
          itemId: itemId,
          status: ExecutionStatus.pending,
          lastError: null,
          refreshedFile: check.refreshedFile,
        );
      case IdentityState.changed:
        await _flagChanged(item);
      case IdentityState.unavailable:
        if (await _settleIfGone(item)) break;
        if (item.decision != DecisionType.move ||
            item.executionStatus == ExecutionStatus.unavailable) {
          await _db.updateItemExecution(
            itemId: itemId,
            status: ExecutionStatus.unavailable,
            lastError: check.reason ?? 'File unavailable.',
          );
        } else {
          await _db.updateItemExecution(
            itemId: itemId,
            status: ExecutionStatus.needsInspection,
            lastError:
                'The file is no longer where it was. If it reached '
                '${item.destinationLabel ?? 'its folder'}, mark it done.',
          );
        }
      case IdentityState.accessLost:
        await _db.updateItemExecution(
          itemId: itemId,
          status: ExecutionStatus.failed,
          lastError: check.reason ?? 'Whittle lost access to this folder.',
        );
    }
    return (await _db.loadSession(session.id)) ?? session;
  }

  /// The user checked a file themselves and says its action is complete.
  Future<CleanupSession> markDone(CleanupSession session, String itemId) async {
    await _db.updateItemExecution(
      itemId: itemId,
      status: ExecutionStatus.succeeded,
      applied: true,
      retireUndo: true,
    );
    return (await _db.loadSession(session.id)) ?? session;
  }

  /// Executes all confirmed pending Moves, Discards, and Keeps.
  /// Continues independent items if one fails, records per-item outcomes in
  /// SQLite, and retires undo entries only for applied items. With [itemIds],
  /// only those files are touched.
  Future<({CleanupSession session, ApplyBatchSummary summary})> applyChanges({
    required CleanupSession session,
    required DeletionPreference deletionPreference,
    required Set<String> confirmedPermanentFallbackIds,
    Set<String>? itemIds,
    bool Function()? isCancelled,
    void Function(int done, int total, String currentFile)? onProgress,
  }) async {
    final pending = session.items
        .where(
          (i) =>
              !i.applied &&
              i.decision != DecisionType.unmarked &&
              i.executionStatus != ExecutionStatus.needsInspection &&
              (itemIds == null || itemIds.contains(i.itemId)),
        )
        .toList();

    final outcomes = <ItemApplyOutcome>[];
    final itemsById = {for (final i in pending) i.itemId: i};
    final deferred = _Deferred();
    var cancelled = false;

    for (int idx = 0; idx < pending.length; idx++) {
      if (isCancelled?.call() == true) {
        cancelled = true;
        break;
      }
      final item = pending[idx];
      onProgress?.call(idx, pending.length, item.file.name);

      ItemApplyOutcome? outcome;
      try {
        outcome = await _applyOne(
          item: item,
          deletionPreference: deletionPreference,
          confirmedPermanentFallbackIds: confirmedPermanentFallbackIds,
          deferred: deferred,
        );
      } catch (e) {
        // One item's platform or IO error must never abort the batch or leave
        // the item stuck inProgress.
        outcome = await _recoverFromException(item, e);
      }
      if (outcome != null) outcomes.add(outcome);
    }

    if (deferred.isNotEmpty) {
      if (cancelled) {
        await _rollBackDeferred(deferred);
      } else {
        // Shared media needs the user's OK: one system dialog per batch
        // instead of one per file.
        onProgress?.call(pending.length, pending.length, waitingForConsent);
        outcomes.addAll(
          await _settleMediaDiscards(
            deferred.discards,
            deletionPreference: deletionPreference,
            confirmedPermanentFallbackIds: confirmedPermanentFallbackIds,
          ),
        );
        outcomes.addAll(await _settleMovedOriginals(deferred.moves));
      }
    }

    int succeeded = 0;
    int failed = 0;
    int reclaimedBytes = 0;
    int discardedCount = 0;
    int trashCount = 0;
    int permanentCount = 0;
    int movedCount = 0;
    int movedBytes = 0;
    int keptCount = 0;

    final appliedAt = DateTime.now();
    final batchId = 'hist_${appliedAt.microsecondsSinceEpoch}';
    final historyItems = <HistoryItem>[];

    // Look up saved Quick Move folder display paths so History can reopen
    // SAF/direct move destinations with human-readable breadcrumbs.
    final presetDisplayPaths = <String, String>{};
    if (outcomes.any((o) => o.decision == DecisionType.move)) {
      try {
        final folders = await _db.loadMovePresets();
        for (final f in folders) {
          if (f.displayPath.isNotEmpty) {
            presetDisplayPaths[f.uri] = f.displayPath;
          }
        }
      } catch (_) {}
    }

    for (var idx = 0; idx < outcomes.length; idx++) {
      final outcome = outcomes[idx];
      final item = itemsById[outcome.itemId];
      final sizeBytes = (item != null && item.file.sizeBytes > 0)
          ? item.file.sizeBytes
          : 0;
      final isSuccess = outcome.status == ExecutionStatus.succeeded;
      if (isSuccess) {
        succeeded++;
        switch (outcome.decision) {
          case DecisionType.discard:
            discardedCount++;
            reclaimedBytes += sizeBytes;
            if (outcome.actualDeletionMode == DeletionMode.trash) {
              trashCount++;
            } else {
              permanentCount++;
            }
          case DecisionType.move:
            movedCount++;
            movedBytes += sizeBytes;
          case DecisionType.keep:
            keptCount++;
          case DecisionType.unmarked:
            break;
        }
      } else {
        failed++;
      }

      if (item != null) {
        final destUri = item.destinationUri;
        final destDisplayPath = (destUri != null && destUri.isNotEmpty)
            ? (presetDisplayPaths[destUri] ??
                  formatFolderDisplayPath(
                    destUri,
                    fallbackLabel: item.destinationLabel,
                    storageRoot: _gateway.internalStorageRoot,
                  ))
            : null;
        historyItems.add(
          HistoryItem(
            id: '${batchId}_$idx',
            batchId: batchId,
            fileName: item.file.name,
            category: statsCategoryKeyForFile(item.file),
            sizeBytes: sizeBytes,
            parentFolder: item.file.parentPath,
            decision: outcome.decision,
            deletionMode: isSuccess && outcome.decision == DecisionType.discard
                ? (outcome.actualDeletionMode ?? DeletionMode.permanent)
                : null,
            destinationLabel: item.destinationLabel,
            destinationUri: destUri,
            destinationDisplayPath: destDisplayPath,
            succeeded: isSuccess,
            errorMessage: isSuccess ? null : outcome.reason,
          ),
        );
      }
    }

    var refreshed = (await _db.loadSession(session.id)) ?? session;
    if (historyItems.isNotEmpty) {
      final sourceKind = CleanupSourceKind.fromName(refreshed.sourceKind);
      final sourceLabel =
          (refreshed.sourceLabel != null && refreshed.sourceLabel!.isNotEmpty)
          ? refreshed.sourceLabel!
          : sourceKind.defaultLabel;
      final deltaReviewMs =
          (refreshed.activeReviewMs - refreshed.appliedReviewMs).clamp(
            0,
            refreshed.activeReviewMs,
          );
      final finishedNow =
          !refreshed.completedCounted &&
          succeeded > 0 &&
          refreshed.items.isNotEmpty &&
          refreshed.items.every((i) => i.applied);
      final batch = HistoryBatch(
        id: batchId,
        sessionId: refreshed.id,
        title: refreshed.title,
        sourceKind: sourceKind,
        sourceLabel: sourceLabel,
        appliedAt: appliedAt,
        reviewDurationMs: deltaReviewMs,
        discardedCount: discardedCount,
        trashCount: trashCount,
        permanentCount: permanentCount,
        movedCount: movedCount,
        keptCount: keptCount,
        failedCount: failed,
        freedBytes: reclaimedBytes,
        movedBytes: movedBytes,
        isDuplicateBatch: sourceKind == CleanupSourceKind.duplicates,
        sessionCompleted: finishedNow,
        items: historyItems,
      );
      try {
        await _db.recordAppliedBatchAtomic(
          batch,
          historyItems,
          appliedReviewMsMark: refreshed.activeReviewMs,
        );
        refreshed = refreshed.copyWith(
          appliedReviewMs: refreshed.activeReviewMs,
          completedCounted: refreshed.completedCounted || finishedNow,
        );
      } catch (_) {
        // History logging must never break an already-applied session.
      }
    }

    onProgress?.call(pending.length, pending.length, '');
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

  /// Progress label shown while the system consent dialog is open.
  static const String waitingForConsent = '\u0000consent';

  /// Most URIs Android accepts comfortably in one consent request.
  static const int _batchChunk = 400;

  Future<List<ItemApplyOutcome>> _settleMediaDiscards(
    List<_DeferredDiscard> discards, {
    required DeletionPreference deletionPreference,
    required Set<String> confirmedPermanentFallbackIds,
  }) async {
    if (discards.isEmpty) return const [];
    final outcomes = <ItemApplyOutcome>[];
    final toTrash = <_DeferredDiscard>[];
    final toDelete = <_DeferredDiscard>[];
    for (final d in discards) {
      final useTrash =
          deletionPreference == DeletionPreference.trashWhenAvailable &&
          !confirmedPermanentFallbackIds.contains(d.item.itemId);
      (useTrash ? toTrash : toDelete).add(d);
    }

    for (final chunk in _chunks(toTrash)) {
      final results = await _runBatch(MediaBatchOp.trash, chunk);
      for (final d in chunk) {
        final op = results[d];
        if (op == null) {
          outcomes.add(await _recoverFromException(d.item, 'batch error'));
          continue;
        }
        final allowFallback =
            deletionPreference == DeletionPreference.permanentlyDelete ||
            confirmedPermanentFallbackIds.contains(d.item.itemId);
        if (op.outcome == FileOpOutcome.trashUnavailable && allowFallback) {
          toDelete.add(d);
        } else {
          outcomes.add(
            await _recordOperationResult(
              item: d.item,
              op: op,
              reclaimOnSuccess: true,
              deletionMode: DeletionMode.trash,
            ),
          );
        }
      }
    }

    for (final chunk in _chunks(toDelete)) {
      final results = await _runBatch(MediaBatchOp.delete, chunk);
      for (final d in chunk) {
        final op = results[d];
        outcomes.add(
          op == null
              ? await _recoverFromException(d.item, 'batch error')
              : await _recordOperationResult(
                  item: d.item,
                  op: op,
                  reclaimOnSuccess: true,
                  deletionMode: DeletionMode.permanent,
                ),
        );
      }
    }
    return outcomes;
  }

  /// Removes the originals of moves whose copy is already safely in place.
  /// If Android refuses, the copy is removed again so nothing is duplicated.
  Future<List<ItemApplyOutcome>> _settleMovedOriginals(
    List<_DeferredMove> moves,
  ) async {
    if (moves.isEmpty) return const [];
    final outcomes = <ItemApplyOutcome>[];
    for (final chunk in _chunks(moves)) {
      final results = await _runBatch(MediaBatchOp.delete, chunk);
      for (final m in chunk) {
        final op = results[m];
        if (op != null && op.outcome == FileOpOutcome.succeeded) {
          await _db.updateItemExecution(
            itemId: m.item.itemId,
            status: ExecutionStatus.succeeded,
            applied: true,
            retireUndo: true,
          );
          outcomes.add(
            _outcome(
              m.item,
              ExecutionStatus.succeeded,
              movedTo: (uri: m.copyUri, name: m.copyName),
            ),
          );
        } else {
          outcomes.add(await _undoCopy(m));
        }
      }
    }
    return outcomes;
  }

  Future<ItemApplyOutcome> _undoCopy(_DeferredMove m) async {
    var copyRemoved = false;
    try {
      final copy = m.file.copyWith(
        uri: m.copyUri,
        name: m.copyName ?? m.file.name,
      );
      final res = await _gateway.deleteEntryPermanently(copy);
      copyRemoved = res.outcome == FileOpOutcome.succeeded;
    } catch (_) {
      copyRemoved = false;
    }
    if (copyRemoved) {
      const reason =
          "Android didn't allow moving the original. Nothing changed.";
      await _db.updateItemExecution(
        itemId: m.item.itemId,
        status: ExecutionStatus.failed,
        lastError: reason,
      );
      return _outcome(
        m.item,
        ExecutionStatus.failed,
        reason: reason,
        nextStepHint: 'Retry',
      );
    }
    final reason =
        'The original stayed put and a copy is in '
        '${m.item.destinationLabel ?? 'the destination folder'}.';
    await _db.updateItemExecution(
      itemId: m.item.itemId,
      status: ExecutionStatus.needsInspection,
      lastError: reason,
    );
    return _outcome(
      m.item,
      ExecutionStatus.needsInspection,
      reason: reason,
      nextStepHint: 'Check again',
    );
  }

  /// Cancelled before consent was asked: deferred items go back to pending,
  /// and copies made for deferred moves are removed.
  Future<void> _rollBackDeferred(_Deferred deferred) async {
    for (final d in deferred.discards) {
      await _db.updateItemExecution(
        itemId: d.item.itemId,
        status: ExecutionStatus.pending,
      );
    }
    for (final m in deferred.moves) {
      var copyRemoved = false;
      try {
        final res = await _gateway.deleteEntryPermanently(
          m.file.copyWith(uri: m.copyUri, name: m.copyName ?? m.file.name),
        );
        copyRemoved = res.outcome == FileOpOutcome.succeeded;
      } catch (_) {
        copyRemoved = false;
      }
      await _db.updateItemExecution(
        itemId: m.item.itemId,
        status: copyRemoved
            ? ExecutionStatus.pending
            : ExecutionStatus.needsInspection,
        lastError: copyRemoved
            ? null
            : 'Cancelled mid-move. A copy may be in '
                  '${m.item.destinationLabel ?? 'the destination folder'}.',
      );
    }
  }

  /// Runs one consent batch. Returns null per entry when the call threw, so
  /// the caller can settle those items individually.
  Future<Map<T, FileOperationResult?>> _runBatch<T extends _HasUri>(
    MediaBatchOp op,
    List<T> entries,
  ) async {
    try {
      final res = await _gateway.mediaBatch(op, [
        for (final e in entries) e.uri,
      ]);
      return {
        for (final e in entries)
          e:
              res.outcomes[e.uri] ??
              const FileOperationResult(
                outcome: FileOpOutcome.failed,
                message: 'Android did not report on this file.',
              ),
      };
    } catch (_) {
      return {for (final e in entries) e: null};
    }
  }

  Iterable<List<T>> _chunks<T>(List<T> list) sync* {
    for (var i = 0; i < list.length; i += _batchChunk) {
      yield list.sublist(
        i,
        i + _batchChunk > list.length ? list.length : i + _batchChunk,
      );
    }
  }

  /// Applies one item. Returns null when the item was deferred to a consent
  /// batch and will be settled after the loop, or when its file was deleted
  /// before, so there was nothing to do.
  Future<ItemApplyOutcome?> _applyOne({
    required SessionItem item,
    required DeletionPreference deletionPreference,
    required Set<String> confirmedPermanentFallbackIds,
    required _Deferred deferred,
  }) async {
    // Keep requires no filesystem mutation; confirm and retire its undo entries,
    // and record the file as applied-reviewed so Group Cleanup progress persists
    // even after the session finishes and is deleted.
    if (item.decision == DecisionType.keep) {
      await _db.updateItemExecution(
        itemId: item.itemId,
        status: ExecutionStatus.succeeded,
        applied: true,
        retireUndo: true,
      );
      await _db.markFilesAppliedReviewed([item.file]);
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
      return _outcome(
        item,
        ExecutionStatus.failed,
        reason: reason,
        nextStepHint: 'Reconnect',
      );
    } else if (idCheck.state == IdentityState.changed) {
      await _flagChanged(item);
      return _outcome(
        item,
        ExecutionStatus.changed,
        reason: _changedReason(item),
        nextStepHint: 'Review again',
      );
    } else if (idCheck.state == IdentityState.unavailable) {
      if (await _settleIfGone(item)) return null;
      await _db.updateItemExecution(
        itemId: item.itemId,
        status: ExecutionStatus.unavailable,
        lastError: idCheck.reason ?? 'File unavailable.',
      );
      return _outcome(
        item,
        ExecutionStatus.unavailable,
        reason: idCheck.reason ?? 'File is missing or changed externally.',
        nextStepHint: 'Retry or Remove from session',
      );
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
        return _outcome(
          item,
          ExecutionStatus.failed,
          reason: 'Destination folder is unavailable.',
          nextStepHint: 'Choose folder',
        );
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
      if (op.outcome == FileOpOutcome.copiedPendingSourceRemoval &&
          op.resultUri != null) {
        deferred.moves.add(
          _DeferredMove(
            item: item,
            file: workingFile,
            copyUri: op.resultUri!,
            copyName: op.resultName,
          ),
        );
        return null;
      }
      return _recordOperationResult(
        item: item,
        op: op,
        reclaimOnSuccess: false,
      );
    }

    // Discard.
    await _db.updateItemExecution(
      itemId: item.itemId,
      status: ExecutionStatus.inProgress,
      refreshedFile: workingFile,
    );
    if (_gateway.usesMediaBatch(workingFile)) {
      deferred.discards.add(_DeferredDiscard(item: item, file: workingFile));
      return null;
    }
    final allowPermanentFallback =
        deletionPreference == DeletionPreference.permanentlyDelete ||
        confirmedPermanentFallbackIds.contains(item.itemId);

    FileOperationResult op;
    var usedMode = DeletionMode.permanent;
    if (deletionPreference == DeletionPreference.trashWhenAvailable &&
        !confirmedPermanentFallbackIds.contains(item.itemId)) {
      usedMode = DeletionMode.trash;
      op = await _gateway.trashEntry(workingFile);
      if (op.outcome == FileOpOutcome.trashUnavailable &&
          allowPermanentFallback) {
        usedMode = DeletionMode.permanent;
        op = await _gateway.deleteEntryPermanently(workingFile);
      }
    } else {
      usedMode = DeletionMode.permanent;
      op = await _gateway.deleteEntryPermanently(workingFile);
    }
    return _recordOperationResult(
      item: item,
      op: op,
      reclaimOnSuccess: true,
      deletionMode: usedMode,
    );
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
    final status = sourceIntact
        ? ExecutionStatus.failed
        : ExecutionStatus.needsInspection;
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
    return _outcome(
      item,
      status,
      reason: reason,
      nextStepHint: status == ExecutionStatus.failed ? 'Retry' : 'Check again',
    );
  }

  ItemApplyOutcome _outcome(
    SessionItem item,
    ExecutionStatus status, {
    String? reason,
    String? nextStepHint,
    ({String? uri, String? name})? movedTo,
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
      movedTo: movedTo,
    );
  }

  Future<ItemApplyOutcome> _recordOperationResult({
    required SessionItem item,
    required FileOperationResult op,
    required bool reclaimOnSuccess,
    DeletionMode? deletionMode,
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
          actualDeletionMode: deletionMode,
          // A skipped move also succeeds, and names the file in its way.
          movedTo:
              item.decision == DecisionType.move &&
                  item.conflictResolution != 'skip'
              ? (uri: op.resultUri, name: op.resultName)
              : null,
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
      case FileOpOutcome.copiedPendingSourceRemoval:
        // The latter only reaches here if a copy exists but its original
        // could not be settled; treat it as uncertain.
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

abstract class _HasUri {
  String get uri;
}

class _DeferredDiscard implements _HasUri {
  _DeferredDiscard({required this.item, required this.file});
  final SessionItem item;
  final FileEntry file;
  @override
  String get uri => file.uri;
}

class _DeferredMove implements _HasUri {
  _DeferredMove({
    required this.item,
    required this.file,
    required this.copyUri,
    this.copyName,
  });
  final SessionItem item;

  /// The original, still in place until the batch removes it.
  final FileEntry file;
  final String copyUri;
  final String? copyName;
  @override
  String get uri => file.uri;
}

/// Items held back from the per-file loop so shared media can be settled
/// behind one system consent dialog.
class _Deferred {
  final List<_DeferredDiscard> discards = [];
  final List<_DeferredMove> moves = [];
  bool get isNotEmpty => discards.isNotEmpty || moves.isNotEmpty;
}
