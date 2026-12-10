import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import '../support/local_storage_gateway.dart';

import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/session_engine.dart';
import 'package:whittle/state/review_controller.dart';

void main() {
  late Directory tempDir;
  late WhittleDatabase db;
  late ReviewController controller;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('whittle_rc_test_');
    await tempDir.delete(recursive: true);
    final gateway = LocalTestStorageGateway(customRoot: tempDir);
    await gateway.initialize();
    db = WhittleDatabase(inMemory: true);
    final files = (await gateway.listAllAccessibleFiles()).take(6).toList();
    await db.createSession(id: 's', title: 'T', subtitle: '', files: files);
    controller = ReviewController(
      sessionId: 's',
      db: db,
      engine: SessionEngine(db: db, gateway: gateway),
    );
    await controller.load();
  });

  tearDown(() async {
    controller.dispose();
    await db.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  List<DecisionType> decisions(CleanupSession s) =>
      s.items.map((i) => i.decision).toList();

  test('rapid unawaited taps apply in order and match the database', () async {
    final rng = Random(3);
    final pending = <Future<void>>[];
    for (var i = 0; i < 40; i++) {
      final roll = rng.nextInt(10);
      if (roll < 6) {
        pending.add(controller.cycle(rng.nextInt(6)));
      } else if (roll < 8) {
        pending.add(controller.undo());
      } else {
        pending.add(controller.openCardsAt(rng.nextInt(6)));
        pending.add(controller.decide(DecisionType.values[rng.nextInt(3)]));
      }
    }
    await Future.wait(pending);

    final stored = (await db.loadSession('s'))!;
    expect(decisions(controller.session!), decisions(stored));
    expect(controller.error, isNull);
  });

  test('deciding on the last card returns to the grid', () async {
    await controller.openCardsAt(5);
    expect(controller.mode, ReviewMode.cards);
    await controller.decide(DecisionType.keep);
    expect(controller.mode, ReviewMode.grid);
    expect(controller.focusIndex, 5);
    expect(controller.session!.items[5].decision, DecisionType.keep);
  });

  test('running total follows discards', () async {
    await controller.cycle(0);
    await controller.cycle(1);
    expect(controller.discardCount, 2);
    expect(
      controller.discardBytes,
      controller.session!.items
          .take(2)
          .fold<int>(0, (s, i) => s + i.file.sizeBytes),
    );
    await controller.undo();
    expect(controller.discardCount, 1);
  });

  group('files already applied', () {
    Future<List<String>> applyFirstTwo() async {
      final ids = controller.session!.items.map((i) => i.itemId).toList();
      for (final id in ids.take(2)) {
        await db.updateItemExecution(
          itemId: id,
          status: ExecutionStatus.succeeded,
          applied: true,
          retireUndo: true,
        );
      }
      return ids;
    }

    test('leave the review and it continues at the first undecided', () async {
      await controller.openCardsAt(0);
      await controller.decide(DecisionType.keep);
      await controller.decide(DecisionType.keep);
      await controller.decide(DecisionType.discard);
      final ids = await applyFirstTwo();
      await controller.reload();

      expect(controller.session!.items.map((i) => i.itemId), ids.skip(2));
      expect(controller.currentItem!.itemId, ids[3]);
      expect(controller.reviewedCount, 1);

      final reopened = ReviewController(
        sessionId: 's',
        db: db,
        engine: controller.engine,
      );
      await reopened.load();
      expect(reopened.length, 4);
      expect(reopened.currentItem!.itemId, ids[3]);
      reopened.dispose();
    });

    test('decisions and undo still hit the right file', () async {
      final ids = await applyFirstTwo();
      await controller.reload();
      await controller.openCardsAt(1);
      await controller.decide(DecisionType.discard);
      var stored = (await db.loadSession('s'))!;
      expect(stored.items[3].decision, DecisionType.discard);

      await controller.undo();
      stored = (await db.loadSession('s'))!;
      expect(stored.items[3].decision, DecisionType.unmarked);
      expect(controller.currentItem!.itemId, ids[3]);
    });

    test('files set aside are hidden for this visit only', () async {
      await controller.openCardsAt(1);
      await controller.decide(DecisionType.discard);
      final ids = controller.session!.items.map((i) => i.itemId).toList();
      await controller.engine.unmarkItems(controller.session!, [ids[1]]);
      controller.setAside.add(ids[1]);
      await controller.reload();
      expect(
        controller.session!.items.map((i) => i.itemId),
        isNot(contains(ids[1])),
      );

      final nextVisit = ReviewController(
        sessionId: 's',
        db: db,
        engine: controller.engine,
      );
      await nextVisit.load();
      expect(nextVisit.length, ids.length);
      nextVisit.dispose();

      // Undo reaches the hidden file, so it has to come back into view.
      await controller.undo();
      expect(controller.length, ids.length);
      expect(controller.currentItem!.itemId, ids[1]);
      expect(controller.setAside, isEmpty);
    });

    test('the engine refuses to re-decide one', () async {
      await applyFirstTwo();
      final full = (await db.loadSession('s'))!;
      await controller.engine.applyIndividualAction(
        session: full,
        itemIndex: 0,
        decision: DecisionType.discard,
      );
      final stored = (await db.loadSession('s'))!;
      expect(stored.items[0].decision, DecisionType.unmarked);
      expect(stored.activeUndoCount, 0);
    });
  });
}
