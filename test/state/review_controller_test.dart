import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_gateway.dart';

import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/session_engine.dart';
import 'package:whittle/state/review_controller.dart';

void main() {
  late Directory tempDir;
  late WhittleDatabase db;
  late ReviewController controller;
  late ScriptedGateway gateway;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('whittle_rc_test_');
    await tempDir.delete(recursive: true);
    gateway = ScriptedGateway(customRoot: tempDir);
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

  group('opening a session again', () {
    late List<String> ids;

    Future<ReviewController> reopen() async {
      final next = ReviewController(
        sessionId: 's',
        db: db,
        engine: controller.engine,
      );
      addTearDown(next.dispose);
      await next.load();
      return next;
    }

    List<String> shown(ReviewController c) =>
        c.session!.items.map((i) => i.itemId).toList();

    setUp(() => ids = shown(controller));

    /// Keep, skip and discard the first three of six files.
    Future<void> reviewThree() async {
      await controller.openCardsAt(0);
      await controller.decide(DecisionType.keep);
      await controller.decide(DecisionType.unmarked);
      await controller.decide(DecisionType.discard);
    }

    test('files marked in this visit stay, earlier ones are hidden', () async {
      await reviewThree();
      expect(shown(controller), ids);

      final next = await reopen();
      expect(shown(next), [ids[1], ids[3], ids[4], ids[5]]);
      expect(next.earlierCount, 2);
      // The totals still count the whole session.
      expect(next.totalCount, 6);
      expect(next.decidedCount, 2);
      expect(next.skippedCount, 1);
      expect(next.markedCount, 2);
      expect(next.discardCount, 1);

      await next.decide(DecisionType.keep);
      expect(shown(next), [ids[1], ids[3], ids[4], ids[5]]);
    });

    test('it opens on the first file not seen, then on skipped ones', () async {
      await reviewThree();
      expect((await reopen()).currentItem!.itemId, ids[3]);

      await controller.openCardsAt(3);
      for (var i = 0; i < 3; i++) {
        await controller.decide(DecisionType.keep);
      }
      expect((await reopen()).currentItem!.itemId, ids[1]);
    });

    test('hidden files come back on request, on the same file', () async {
      await reviewThree();
      final next = await reopen();
      await next.jumpToIndex(2);
      expect(next.currentItem!.itemId, ids[4]);
      await next.showEarlier();
      expect(shown(next), ids);
      expect(next.currentItem!.itemId, ids[4]);
      expect(next.earlierCount, 0);
    });

    test('undo brings back the file it changes', () async {
      await reviewThree();
      final next = await reopen();
      await next.undo();
      expect(next.currentItem!.itemId, ids[2]);
      expect(next.currentItem!.decision, DecisionType.unmarked);
      expect(next.earlierCount, 1);
    });

    test('undo to another mark also brings the file back', () async {
      await controller.cycle(0);
      await controller.cycle(0);
      final next = await reopen();
      expect(shown(next), isNot(contains(ids[0])));
      await next.undo();
      expect(next.currentItem!.itemId, ids[0]);
      expect(next.currentItem!.decision, DecisionType.discard);
    });

    test('with every file marked earlier, all of them are shown', () async {
      await controller.openCardsAt(0);
      for (var i = 0; i < 6; i++) {
        await controller.decide(DecisionType.discard);
      }
      final next = await reopen();
      expect(shown(next), ids);
      expect(next.earlierCount, 0);
    });

    test('marking or undoing a skipped file clears the skip', () async {
      await controller.openCardsAt(0);
      await controller.decide(DecisionType.unmarked);
      expect(controller.skippedCount, 1);
      await controller.undo();
      expect(controller.skippedCount, 0);

      await controller.decide(DecisionType.unmarked);
      await controller.cycle(0);
      expect(controller.skippedCount, 0);
      expect((await db.loadSession('s'))!.items[0].skipped, isFalse);
    });
  });

  group('files that disappear while a review is open', () {
    test('undecided ones are dropped, marked ones stay', () async {
      final items = controller.session!.items;
      await controller.cycle(0);
      await controller.openCardsAt(3);
      gateway.missing.addAll([for (final i in items.take(3)) i.file.name]);

      await controller.dropMissing();
      expect(controller.session!.items.map((i) => i.itemId), [
        items[0].itemId,
        items[3].itemId,
        items[4].itemId,
        items[5].itemId,
      ]);
      expect(controller.currentItem!.itemId, items[3].itemId);
      expect(controller.totalCount, 4);
      expect((await db.loadSession('s'))!.items, hasLength(4));
    });

    test('asking again while a check runs waits for that one', () async {
      final first = controller.dropMissing();
      expect(controller.dropMissing(), same(first));
      await first;
      gateway.missing.add(controller.session!.items[1].file.name);
      await controller.dropMissing();
      expect(controller.totalCount, 5);
    });

    test('the next file takes the place of a missing current one', () async {
      final items = controller.session!.items;
      await controller.openCardsAt(2);
      gateway.missing.add(items[2].file.name);
      await controller.dropMissing();
      expect(controller.currentItem!.itemId, items[3].itemId);
    });

    test('a file dropped by another cleanup takes no more marks', () async {
      final items = controller.session!.items;
      await db.removeItemFromSession('s', items[1].itemId);
      await controller.cycle(1);
      expect(controller.length, 5);
      expect(controller.session!.activeUndoCount, 0);

      await db.removeItemFromSession('s', items[2].itemId);
      await controller.refresh();
      expect(controller.length, 4);
    });
  });

  group('files another cleanup kept', () {
    List<String> shown() =>
        controller.session!.items.map((i) => i.itemId).toList();

    test('are left out, and can be put back for good', () async {
      final items = controller.session!.items;
      final ids = shown();
      final kept = [items[0], items[2]];
      await db.markFilesAppliedReviewed([for (final i in kept) i.file]);

      await controller.refresh();
      expect(shown(), [ids[1], ids[3], ids[4], ids[5]]);
      expect(controller.totalCount, 4);
      final leftOut = controller.takeLeftOut();
      expect([for (final i in leftOut) i.itemId], [ids[0], ids[2]]);
      expect(controller.takeLeftOut(), isEmpty, reason: 'it tells once');

      await controller.putBack(leftOut);
      expect(shown(), ids);
      await controller.refresh();
      expect(shown(), ids);
      expect(controller.takeLeftOut(), isEmpty);
    });

    test('stay when they are marked here', () async {
      await controller.cycle(0);
      await db.markFilesAppliedReviewed([controller.session!.items[0].file]);
      await controller.refresh();
      expect(controller.totalCount, 6);
      expect(controller.takeLeftOut(), isEmpty);
    });

    test('stay when they were kept before this cleanup', () async {
      final files = [for (final i in controller.session!.items) i.file];
      await db.markFilesAppliedReviewed(files);
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await db.createSession(id: 'r', title: '', subtitle: '', files: files);
      final again = ReviewController(
        sessionId: 'r',
        db: db,
        engine: controller.engine,
      );
      addTearDown(again.dispose);
      await again.load();
      expect(again.totalCount, 6);
      expect(again.takeLeftOut(), isEmpty);
    });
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
      expect(controller.decidedCount, 3, reason: 'two applied, one marked');

      final reopened = ReviewController(
        sessionId: 's',
        db: db,
        engine: controller.engine,
      );
      await reopened.load();
      expect(reopened.length, 3, reason: 'the earlier mark is tucked away');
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
      await controller.engine.skipItems(controller.session!, [ids[1]]);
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
