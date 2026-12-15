import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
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
  late Directory dest;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('whittle_batch_test_');
    await tempDir.delete(recursive: true);
    gateway = ScriptedGateway(customRoot: tempDir)..mediaBatchMode = true;
    await gateway.initialize();
    db = WhittleDatabase(inMemory: true);
    engine = SessionEngine(db: db, gateway: gateway);
    dest = await Directory(p.join(tempDir.path, 'BatchDest')).create();
    files = (await gateway.listAllAccessibleFiles())
        .where((f) => !f.uri.startsWith(dest.path))
        .take(4)
        .toList();
  });

  tearDown(() async {
    await db.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  /// Files 0-1 discarded, files 2-3 moved to [dest].
  Future<CleanupSession> mixedSession() async {
    var session = await db.createSession(
      id: 's1',
      title: 'Batch',
      subtitle: '',
      files: files,
    );
    session = await engine.cycleGalleryItem(session, 0);
    session = await engine.cycleGalleryItem(session, 1);
    final preset = MovePreset(
      id: 'dest',
      label: 'BatchDest',
      uri: dest.path,
      displayPath: dest.path,
    );
    for (final i in [2, 3]) {
      session = await engine.updatePendingDecisionFromFinalReview(
        session: session,
        itemId: session.items[i].itemId,
        newDecision: DecisionType.move,
        movePreset: preset,
      );
    }
    return session;
  }

  Future<({CleanupSession session, ApplyBatchSummary summary})> apply(
    CleanupSession session, {
    bool Function()? isCancelled,
  }) => engine.applyChanges(
    session: session,
    deletionPreference: DeletionPreference.permanentlyDelete,
    confirmedPermanentFallbackIds: const {},
    isCancelled: isCancelled,
  );

  SessionItem itemFor(CleanupSession s, FileEntry f) =>
      s.items.firstWhere((i) => i.file.name == f.name);

  test(
    'consent given: one dialog for discards, one for moved originals',
    () async {
      final res = await apply(await mixedSession());

      expect(gateway.batchCalls, ['delete:2', 'delete:2']);
      expect(res.summary.succeededCount, 4);
      expect(res.summary.failedCount, 0);
      expect(
        res.summary.reclaimedBytes,
        files[0].sizeBytes + files[1].sizeBytes,
      );
      for (final f in files) {
        expect(await File(f.uri).exists(), isFalse, reason: f.name);
        expect(itemFor(res.session, f).applied, isTrue);
      }
      for (final f in files.sublist(2)) {
        expect(await File(p.join(dest.path, f.name)).exists(), isTrue);
      }
    },
  );

  test(
    'consent denied: nothing removed, copies rolled back, all retryable',
    () async {
      gateway.consentGiven = false;
      final res = await apply(await mixedSession());

      expect(res.summary.succeededCount, 0);
      expect(res.summary.failedCount, 4);
      for (final f in files) {
        expect(await File(f.uri).exists(), isTrue, reason: f.name);
        final item = itemFor(res.session, f);
        expect(item.applied, isFalse);
        expect(item.executionStatus, ExecutionStatus.failed);
      }
      // No duplicate left behind in the destination.
      expect(await dest.list().toList(), isEmpty);
    },
  );

  test('partial consent: refused files settle individually', () async {
    gateway.batchRefuses.addAll([files[1].name, files[3].name]);
    final res = await apply(await mixedSession());

    expect(res.summary.succeededCount, 2);
    expect(itemFor(res.session, files[0]).applied, isTrue);
    expect(
      itemFor(res.session, files[1]).executionStatus,
      ExecutionStatus.failed,
    );
    expect(itemFor(res.session, files[2]).applied, isTrue);
    expect(
      itemFor(res.session, files[3]).executionStatus,
      ExecutionStatus.failed,
    );
    expect(await File(files[3].uri).exists(), isTrue);
    expect(await File(p.join(dest.path, files[3].name)).exists(), isFalse);
    expect(res.summary.reclaimedBytes, files[0].sizeBytes);
  });

  test('cancel mid-run rolls back items already deferred', () async {
    final session = await mixedSession();
    var checks = 0;
    // Items 0-2 run (two discards and one copy are deferred), then cancel.
    final res = await apply(session, isCancelled: () => checks++ >= 3);

    expect(gateway.batchCalls, isEmpty);
    expect(res.summary.outcomes, isEmpty);
    for (final f in files) {
      expect(await File(f.uri).exists(), isTrue, reason: f.name);
      final item = itemFor(res.session, f);
      expect(item.applied, isFalse);
      expect(item.executionStatus, ExecutionStatus.pending, reason: f.name);
    }
    expect(await dest.list().toList(), isEmpty);
  });

  test('resume: interrupted discard with file gone counts as done', () async {
    final session = await mixedSession();
    final item = itemFor(session, files[0]);
    await db.updateItemExecution(
      itemId: item.itemId,
      status: ExecutionStatus.inProgress,
    );
    await File(files[0].uri).delete();

    final reconciled = await engine.reconcileOnResume(
      (await db.loadSession(session.id))!,
    );
    final after = itemFor(reconciled, files[0]);
    expect(after.applied, isTrue);
    expect(after.executionStatus, ExecutionStatus.succeeded);
  });

  test(
    'resume: interrupted move with original intact needs inspection',
    () async {
      final session = await mixedSession();
      final item = itemFor(session, files[2]);
      await db.updateItemExecution(
        itemId: item.itemId,
        status: ExecutionStatus.inProgress,
      );

      final reconciled = await engine.reconcileOnResume(
        (await db.loadSession(session.id))!,
      );
      expect(
        itemFor(reconciled, files[2]).executionStatus,
        ExecutionStatus.needsInspection,
      );
    },
  );
}
