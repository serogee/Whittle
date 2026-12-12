import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/storage_gateway.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/domain/session_engine.dart';

import '../support/scripted_gateway.dart';

void main() {
  late Directory tempDir;
  late ScriptedGateway gateway;
  late WhittleDatabase db;
  late SessionEngine engine;
  late List<FileEntry> files;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('whittle_apply_test_');
    await tempDir.delete(recursive: true);
    gateway = ScriptedGateway(customRoot: tempDir);
    await gateway.initialize();
    db = WhittleDatabase(inMemory: true);
    engine = SessionEngine(db: db, gateway: gateway);
    files = (await gateway.listAllAccessibleFiles()).take(4).toList();
  });

  tearDown(() async {
    await db.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<CleanupSession> sessionWithDiscards() async {
    var session = await db.createSession(
      id: 's1',
      title: 'Test',
      subtitle: '',
      files: files,
    );
    for (var i = 0; i < files.length; i++) {
      session = await engine.cycleGalleryItem(session, i); // -> discard
    }
    return session;
  }

  test('a thrown platform error on one item does not stop the batch', () async {
    final session = await sessionWithDiscards();
    gateway.throwOn.add(files[1].name);

    final res = await engine.applyChanges(
      session: session,
      deletionPreference: DeletionPreference.permanentlyDelete,
      confirmedPermanentFallbackIds: const {},
    );

    expect(res.summary.outcomes, hasLength(4));
    expect(res.summary.succeededCount, 3);
    expect(res.summary.failedCount, 1);

    final broken = res.session.items.firstWhere(
      (i) => i.file.name == files[1].name,
    );
    // Source is still intact, so it fails cleanly (retryable), never stuck.
    expect(broken.executionStatus, ExecutionStatus.failed);
    expect(broken.applied, isFalse);
    expect(
      res.session.items.where(
        (i) => i.executionStatus == ExecutionStatus.inProgress,
      ),
      isEmpty,
    );
  });

  test(
    'a throw with an unverifiable source is flagged for inspection',
    () async {
      final session = await sessionWithDiscards();
      gateway.throwOn.add(files[0].name);

      // Pre-check passes; after the throw the source can no longer be verified,
      // so the real outcome is uncertain.
      gateway.identitySequence[files[0].name] = [
        IdentityState.verified,
        IdentityState.unavailable,
      ];
      final res = await engine.applyChanges(
        session: session,
        deletionPreference: DeletionPreference.permanentlyDelete,
        confirmedPermanentFallbackIds: const {},
      );

      final item = res.session.items.firstWhere(
        (i) => i.file.name == files[0].name,
      );
      expect(item.executionStatus, ExecutionStatus.needsInspection);
      expect(item.applied, isFalse);
    },
  );

  test(
    'needsInspection survives undo and decision edits, and is not re-applied',
    () async {
      var session = await sessionWithDiscards();
      gateway.outcomeOverride[files[2].name] = FileOpOutcome.needsInspection;

      final first = await engine.applyChanges(
        session: session,
        deletionPreference: DeletionPreference.permanentlyDelete,
        confirmedPermanentFallbackIds: const {},
      );
      session = first.session;
      final idx = session.items.indexWhere((i) => i.file.name == files[2].name);
      expect(
        session.items[idx].executionStatus,
        ExecutionStatus.needsInspection,
      );

      // Editing the decision must not reset it to pending.
      session = await engine.cycleGalleryItem(session, idx); // discard -> keep
      expect(
        session.items[idx].executionStatus,
        ExecutionStatus.needsInspection,
      );

      // Undo must not reset it either.
      session = (await engine.undo(session)).session;
      expect(
        session.items[idx].executionStatus,
        ExecutionStatus.needsInspection,
      );

      // A second apply must leave it alone.
      gateway.calls.clear();
      await engine.applyChanges(
        session: session,
        deletionPreference: DeletionPreference.permanentlyDelete,
        confirmedPermanentFallbackIds: const {},
      );
      expect(gateway.calls.where((c) => c.endsWith(files[2].name)), isEmpty);
    },
  );

  test(
    'access lost on verify reports Reconnect without touching the file',
    () async {
      final session = await sessionWithDiscards();
      gateway.identityOverride[files[3].name] = IdentityState.accessLost;

      final res = await engine.applyChanges(
        session: session,
        deletionPreference: DeletionPreference.permanentlyDelete,
        confirmedPermanentFallbackIds: const {},
      );
      final outcome = res.summary.outcomes.firstWhere(
        (o) => o.fileName == files[3].name,
      );
      expect(outcome.status, ExecutionStatus.failed);
      expect(outcome.nextStepHint, 'Reconnect');
      expect(gateway.calls.where((c) => c.endsWith(files[3].name)), isEmpty);
    },
  );

  test(
    'cancel stops before the next item and leaves the rest pending',
    () async {
      final session = await sessionWithDiscards();
      var count = 0;
      final res = await engine.applyChanges(
        session: session,
        deletionPreference: DeletionPreference.permanentlyDelete,
        confirmedPermanentFallbackIds: const {},
        isCancelled: () => count++ >= 2,
      );
      expect(res.summary.outcomes, hasLength(2));
      expect(
        res.session.items.where(
          (i) => !i.applied && i.decision == DecisionType.discard,
        ),
        hasLength(2),
      );
    },
  );

  test('unavailable discards are excluded from freed bytes and removeItems retires undo', () async {
    var session = await sessionWithDiscards();
    final initialBytes = session.pendingDiscardBytes;
    expect(initialBytes, greaterThan(0));

    gateway.identityOverride[files[0].name] = IdentityState.unavailable;
    gateway.identityOverride[files[1].name] = IdentityState.unavailable;
    session = await engine.reconcileOnResume(session);

    final unavail = session.items
        .where((i) => i.executionStatus == ExecutionStatus.unavailable)
        .toList();
    expect(unavail, hasLength(2));
    // Unavailable files must not count in pendingDiscardBytes.
    expect(
      session.pendingDiscardBytes,
      initialBytes - files[0].sizeBytes - files[1].sizeBytes,
    );

    final afterRemove = await engine.removeItems(
      session,
      unavail.map((i) => i.itemId),
    );
    expect(afterRemove.items, hasLength(2));
    expect(afterRemove.activeUndoCount, 2);
  });

  test('relocateUnavailableInFolder restores moved files matched by name, size, and modified time', () async {
    var session = await sessionWithDiscards();
    final target = files[0];
    gateway.identityOverride[target.name] = IdentityState.unavailable;
    session = await engine.reconcileOnResume(session);
    final unavailItem = session.items.firstWhere(
      (i) => i.file.name == target.name,
    );
    expect(unavailItem.executionStatus, ExecutionStatus.unavailable);

    // An edited copy with the same name and byte size but a different
    // modified timestamp must NOT match.
    final wrongTimeDir = await Directory('${tempDir.path}/WrongTime').create();
    final wrongTimeFile = File('${wrongTimeDir.path}/${target.name}');
    await wrongTimeFile.writeAsBytes(await File(target.uri).readAsBytes());
    await wrongTimeFile.setLastModified(
      target.modifiedAt.add(const Duration(minutes: 5)),
    );
    final wrongMatch = await engine.relocateUnavailableInFolder(
      session: session,
      itemIds: [unavailItem.itemId],
      folderUri: wrongTimeDir.path,
    );
    expect(wrongMatch.foundCount, 0);

    // A moved copy with matching name, byte size, and modified time restores.
    final parentDir = File(target.uri).parent.path;
    final relocated = await engine.relocateUnavailableInFolder(
      session: session,
      itemIds: [unavailItem.itemId],
      folderUri: parentDir,
    );
    expect(relocated.foundCount, 1);
    final restored = relocated.session.items.firstWhere(
      (i) => i.itemId == unavailItem.itemId,
    );
    expect(restored.executionStatus, ExecutionStatus.pending);
  });

  test(
    'missing destination folder is flagged on resume and bulk retargetable',
    () async {
      var session = await db.createSession(
        id: 's_move',
        title: 'Moves',
        subtitle: '',
        files: files.take(2).toList(),
      );
      const missingPreset = QuickMoveFolder(
        id: 'p_missing',
        label: 'Deleted Folder',
        uri: '/nonexistent/folder/path',
        displayPath: 'Deleted Folder',
      );
      for (final item in session.items) {
        session = await engine.updatePendingDecisionFromFinalReview(
          session: session,
          itemId: item.itemId,
          newDecision: DecisionType.move,
          movePreset: missingPreset,
        );
      }

      session = await engine.reconcileOnResume(session);
      expect(
        session.items.every(
          (i) =>
              i.executionStatus == ExecutionStatus.failed &&
              (i.lastError ?? '').toLowerCase().contains('destination'),
        ),
        isTrue,
      );

      final destDir = File(files.last.uri).parent.path;
      final retargeted = await engine.updateDestinationForItems(
        session: session,
        itemIds: session.items.map((i) => i.itemId),
        destinationUri: destDir,
        destinationLabel: 'Restored Dest',
      );
      expect(
        retargeted.items.every(
          (i) =>
              i.executionStatus == ExecutionStatus.pending &&
              i.destinationUri == destDir &&
              i.destinationLabel == 'Restored Dest',
        ),
        isTrue,
      );

      final unmarked = await engine.skipItems(
        retargeted,
        retargeted.items.map((i) => i.itemId),
      );
      expect(
        unmarked.items.every((i) => i.decision == DecisionType.unmarked),
        isTrue,
      );
    },
  );

  group('a marked file that changed outside Whittle', () {
    /// Marks the first file Discard, then [change]s it on disk.
    Future<CleanupSession> discardThen(
      Future<void> Function(File file) change,
    ) async {
      final session = await sessionWithDiscards();
      await change(File(files[0].uri));
      return session;
    }

    Future<void> edit(File file) =>
        file.writeAsString('other contents', mode: FileMode.append);

    SessionItem first(CleanupSession s) => s.items.first;

    test('is flagged when it was edited, and never counts as done', () async {
      var session = await discardThen(edit);
      final id = first(session).itemId;

      session = await engine.reconcileOnResume(session);
      expect(first(session).executionStatus, ExecutionStatus.changed);
      expect(first(session).applied, isFalse);

      session = await engine.recheckItems(session, [id]);
      expect(first(session).executionStatus, ExecutionStatus.changed);
      expect(first(session).applied, isFalse);

      final res = await engine.applyChanges(
        session: session,
        deletionPreference: DeletionPreference.permanentlyDelete,
        confirmedPermanentFallbackIds: const {},
        itemIds: {id},
      );
      expect(first(res.session).applied, isFalse);
      expect(res.summary.succeededCount, 0);
      expect(gateway.calls, isEmpty);
      expect(await File(files[0].uri).exists(), isTrue);
    });

    test('is flagged when its discard was interrupted', () async {
      var session = await discardThen(edit);
      await db.updateItemExecution(
        itemId: first(session).itemId,
        status: ExecutionStatus.inProgress,
      );
      session = (await db.loadSession(session.id))!;
      session = await engine.reconcileOnResume(session);
      expect(first(session).executionStatus, ExecutionStatus.changed);
      expect(first(session).applied, isFalse);
    });

    test('can be reviewed again as it is now', () async {
      var session = await discardThen(edit);
      session = await engine.reconcileOnResume(session);
      final undo = session.activeUndoCount;
      session = await engine.reviewAgain(session, first(session).itemId);
      expect(first(session).decision, DecisionType.unmarked);
      expect(first(session).executionStatus, ExecutionStatus.pending);
      expect(first(session).file.sizeBytes, await File(files[0].uri).length());
      expect(session.activeUndoCount, undo - 1);

      // Marked again, it is an ordinary file.
      session = await engine.updatePendingDecisionFromFinalReview(
        session: session,
        itemId: first(session).itemId,
        newDecision: DecisionType.discard,
      );
      session = await engine.reconcileOnResume(session);
      expect(first(session).executionStatus, ExecutionStatus.pending);
    });

    test('counts as done when it was deleted, without freed space', () async {
      var session = await discardThen((f) => f.delete());
      session = await engine.reconcileOnResume(session);
      expect(first(session).wasAlreadyDeleted, isTrue);
      expect(session.items.where((i) => i.applied), hasLength(1));
      expect((await db.loadLifetimeStats()).filesSorted, 0);
    });

    test('counts as done when it goes right before applying', () async {
      final session = await discardThen((f) => f.delete());
      final res = await engine.applyChanges(
        session: session,
        deletionPreference: DeletionPreference.permanentlyDelete,
        confirmedPermanentFallbackIds: const {},
        itemIds: {first(session).itemId},
      );
      expect(first(res.session).wasAlreadyDeleted, isTrue);
      expect(res.summary.outcomes, isEmpty);
      expect(res.summary.reclaimedBytes, 0);
    });

    test('is not settled while Android can not tell', () async {
      var session = await discardThen((f) => f.delete());
      gateway.noAccess = true;
      session = await engine.reconcileOnResume(session);
      session = await engine.recheckItem(session, first(session).itemId);
      expect(first(session).executionStatus, ExecutionStatus.unavailable);
      expect(first(session).applied, isFalse);
    });

    test('stays kept when a kept file was edited', () async {
      var session = await sessionWithDiscards();
      session = await engine.updatePendingDecisionFromFinalReview(
        session: session,
        itemId: first(session).itemId,
        newDecision: DecisionType.keep,
      );
      await edit(File(files[0].uri));
      session = await engine.reconcileOnResume(session);
      expect(first(session).executionStatus, ExecutionStatus.pending);
      expect(first(session).file.sizeBytes, await File(files[0].uri).length());
    });
  });

  test('a new size is part of what identifies an edited file', () {
    final file = FileEntry.fromJson({
      'id': '1',
      'uri': 'content://media/external/images/media/1',
      'physicalKey': 'primary/dcim/a.jpg:100',
      'name': 'a.jpg',
      'sizeBytes': 100,
      'modifiedAt': 1000,
    });
    final edited = file.edited(
      sizeBytes: 250,
      modifiedAt: DateTime.fromMillisecondsSinceEpoch(5000),
    );
    expect(edited.physicalKey, 'primary/dcim/a.jpg:250');
    expect(edited.uri, file.uri);
  });
}
