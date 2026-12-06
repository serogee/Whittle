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

    final broken =
        res.session.items.firstWhere((i) => i.file.name == files[1].name);
    // Source is still intact, so it fails cleanly (retryable), never stuck.
    expect(broken.executionStatus, ExecutionStatus.failed);
    expect(broken.applied, isFalse);
    expect(
      res.session.items.where((i) => i.executionStatus == ExecutionStatus.inProgress),
      isEmpty,
    );
  });

  test('a throw with an unverifiable source is flagged for inspection', () async {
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

    final item = res.session.items.firstWhere((i) => i.file.name == files[0].name);
    expect(item.executionStatus, ExecutionStatus.needsInspection);
    expect(item.applied, isFalse);
  });

  test('needsInspection survives undo and decision edits, and is not re-applied',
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
    expect(session.items[idx].executionStatus, ExecutionStatus.needsInspection);

    // Editing the decision must not reset it to pending.
    session = await engine.cycleGalleryItem(session, idx); // discard -> keep
    expect(session.items[idx].executionStatus, ExecutionStatus.needsInspection);

    // Undo must not reset it either.
    session = (await engine.undo(session)).session;
    expect(session.items[idx].executionStatus, ExecutionStatus.needsInspection);

    // A second apply must leave it alone.
    gateway.calls.clear();
    await engine.applyChanges(
      session: session,
      deletionPreference: DeletionPreference.permanentlyDelete,
      confirmedPermanentFallbackIds: const {},
    );
    expect(gateway.calls.where((c) => c.endsWith(files[2].name)), isEmpty);
  });

  test('access lost on verify reports Reconnect without touching the file',
      () async {
    final session = await sessionWithDiscards();
    gateway.identityOverride[files[3].name] = IdentityState.accessLost;

    final res = await engine.applyChanges(
      session: session,
      deletionPreference: DeletionPreference.permanentlyDelete,
      confirmedPermanentFallbackIds: const {},
    );
    final outcome =
        res.summary.outcomes.firstWhere((o) => o.fileName == files[3].name);
    expect(outcome.status, ExecutionStatus.failed);
    expect(outcome.nextStepHint, 'Reconnect');
    expect(gateway.calls.where((c) => c.endsWith(files[3].name)), isEmpty);
  });

  test('cancel stops before the next item and leaves the rest pending', () async {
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
      res.session.items.where((i) => !i.applied && i.decision == DecisionType.discard),
      hasLength(2),
    );
  });
}
