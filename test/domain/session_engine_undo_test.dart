import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/local_storage_gateway.dart';

import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/session_engine.dart';

void main() {
  late Directory tempDir;
  late LocalTestStorageGateway gateway;
  late WhittleDatabase db;
  late SessionEngine engine;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('whittle_session_test_');
    // Delete tempDir so LocalTestStorageGateway seeds fresh sample files into it
    await tempDir.delete(recursive: true);
    gateway = LocalTestStorageGateway(customRoot: tempDir);
    await gateway.initialize();
    db = WhittleDatabase(inMemory: true);
    engine = SessionEngine(db: db, gateway: gateway);
  });

  tearDown(() async {
    await db.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test(
    'Gallery tap cycle, Skip undo, Move preset restore, and Apply retire undo',
    () async {
      final files = (await gateway.listAllAccessibleFiles()).take(3).toList();
      final presets = await gateway.defaultPresetCandidates();
      final receiptPreset = MovePreset(
        id: 'p1',
        label: presets.first.label,
        uri: presets.first.uri,
        displayPath: presets.first.displayPath,
      );

      var session = await db.createSession(
        id: 's1',
        title: 'Test Session',
        subtitle: '3 files',
        files: files,
      );

      // 1. Gallery cycle: Unmarked -> Discard -> Keep -> Unmarked
      session = await engine.cycleGalleryItem(session, 0);
      expect(session.items[0].decision, DecisionType.discard);
      session = await engine.cycleGalleryItem(session, 0);
      expect(session.items[0].decision, DecisionType.keep);
      session = await engine.cycleGalleryItem(session, 0);
      expect(session.items[0].decision, DecisionType.unmarked);
      expect(session.activeUndoCount, 3);

      // 2. Individual Review: Move item 0 with preset -> advances to index 1
      final moveRes = await engine.applyIndividualAction(
        session: session,
        itemIndex: 0,
        decision: DecisionType.move,
        movePreset: receiptPreset,
      );
      session = moveRes.session;
      expect(session.items[0].decision, DecisionType.move);
      expect(session.items[0].destinationLabel, receiptPreset.label);
      expect(session.currentIndex, 1);

      // 3. Tapping a Move tile in Gallery replaces Move with Discard
      session = await engine.cycleGalleryItem(session, 0);
      expect(session.items[0].decision, DecisionType.discard);

      // 4. Undo restores Move AND its destination preset!
      final undo1 = await engine.undo(session);
      session = undo1.session;
      expect(session.items[0].decision, DecisionType.move);
      expect(session.items[0].destinationLabel, receiptPreset.label);
      expect(undo1.affectedIndex, 0);

      // 5. Skip on already unmarked item 1 STILL records an undo step and advances
      final undoBeforeSkip = session.activeUndoCount;
      final skipRes = await engine.applyIndividualAction(
        session: session,
        itemIndex: 1,
        decision: DecisionType.unmarked,
      );
      session = skipRes.session;
      expect(session.activeUndoCount, undoBeforeSkip + 1);
      expect(session.currentIndex, 2);

      // Undo Skip restores position 1
      final undoSkip = await engine.undo(session);
      session = undoSkip.session;
      expect(session.currentIndex, 1);

      // 6. Apply changes executes item 0 Move and retires its undo entries
      final applyRes = await engine.applyChanges(
        session: session,
        deletionPreference: DeletionPreference.trashWhenAvailable,
        confirmedPermanentFallbackIds: const {},
      );
      expect(applyRes.summary.succeededCount, 1);
      expect(applyRes.summary.failedCount, 0);
      expect(applyRes.session.items[0].applied, isTrue);
      expect(applyRes.session.activeUndoCount, 0);
    },
  );
}
