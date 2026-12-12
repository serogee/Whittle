import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/scripted_gateway.dart';

import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/session_engine.dart';
import 'package:whittle/state/review_controller.dart';

/// Holds every save until [release], or fails it when [fail] is set.
class _SlowEngine extends SessionEngine {
  _SlowEngine({required super.db, required super.gateway});

  Completer<void> gate = Completer<void>()..complete();
  bool fail = false;

  void hold() => gate = Completer<void>();
  void release() => gate.complete();

  @override
  Future<({CleanupSession session, bool reachedEnd, List<SessionItem> changed})>
  applyIndividualAction({
    required CleanupSession session,
    required int itemIndex,
    required DecisionType decision,
    MovePreset? movePreset,
  }) async {
    await gate.future;
    if (fail) throw StateError('disk full');
    return super.applyIndividualAction(
      session: session,
      itemIndex: itemIndex,
      decision: decision,
      movePreset: movePreset,
    );
  }
}

/// A mark moves the review on at once, and is saved right after.
void main() {
  late Directory tempDir;
  late WhittleDatabase db;
  late ReviewController controller;
  late _SlowEngine engine;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('whittle_advance_');
    await tempDir.delete(recursive: true);
    final gateway = ScriptedGateway(customRoot: tempDir);
    await gateway.initialize();
    db = WhittleDatabase(inMemory: true);
    final files = (await gateway.listAllAccessibleFiles()).take(6).toList();
    await db.createSession(id: 's', title: 'T', subtitle: '', files: files);
    engine = _SlowEngine(db: db, gateway: gateway);
    controller = ReviewController(sessionId: 's', db: db, engine: engine);
    await controller.load();
    await controller.openCardsAt(0);
  });

  tearDown(() async {
    controller.dispose();
    await db.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<List<DecisionType>> stored() async =>
      (await db.loadSession('s'))!.items.map((i) => i.decision).toList();

  test('the next file shows before the mark is saved', () async {
    engine.hold();
    var notified = 0;
    controller.addListener(() => notified++);
    final saved = controller.decide(DecisionType.keep);

    expect(controller.currentIndex, 1);
    expect(notified, 1);
    expect(controller.canUndo, isTrue);
    expect((await stored()).first, DecisionType.unmarked);

    engine.release();
    await saved;
    expect((await stored()).first, DecisionType.keep);
    expect(controller.session!.items.first.decision, DecisionType.keep);
    expect(controller.decidedCount, 1);
    expect(controller.currentIndex, 1);
  });

  test('fast marks are saved in order, and undo takes them back', () async {
    engine.hold();
    final pending = [
      controller.decide(DecisionType.keep),
      controller.decide(DecisionType.discard),
      controller.decide(DecisionType.unmarked),
    ];
    expect(controller.currentIndex, 3);
    engine.release();
    await Future.wait(pending);
    expect((await stored()).take(3), [
      DecisionType.keep,
      DecisionType.discard,
      DecisionType.unmarked,
    ]);

    await Future.wait([controller.undo(), controller.undo()]);
    expect(controller.currentIndex, 1);
    expect((await stored()).take(2), [
      DecisionType.keep,
      DecisionType.unmarked,
    ]);
    await controller.undo();
    expect(controller.currentIndex, 0);
    expect(await stored(), everyElement(DecisionType.unmarked));
    expect(controller.canUndo, isFalse);
  });

  test('a mark that cannot be saved brings its file back', () async {
    engine.fail = true;
    await controller.decide(DecisionType.discard);

    expect(controller.currentIndex, 0);
    expect(controller.mode, ReviewMode.cards);
    expect(controller.takeError(), isNotNull);
    expect(controller.session!.items.first.decision, DecisionType.unmarked);
    expect(controller.canUndo, isFalse);
    expect(await stored(), everyElement(DecisionType.unmarked));
  });

  test('a mark on the last file opens the grid at once', () async {
    await controller.openCardsAt(5);
    engine.hold();
    final saved = controller.decide(DecisionType.keep);
    expect(controller.mode, ReviewMode.grid);
    expect(controller.focusIndex, 5);
    engine.release();
    await saved;
    expect((await stored()).last, DecisionType.keep);
  });
}
