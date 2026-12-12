import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:whittle/data/storage_gateway.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/domain/session_engine.dart';
import 'package:whittle/state/review_controller.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../support/scripted_gateway.dart';
import '../support/temp_dir.dart';

/// A file can be in several cleanups, and all of them share its mark.
void main() {
  late Directory tempDir;
  late WhittleDatabase db;
  late WhittleAppState appState;
  late ScriptedGateway gateway;
  late SessionEngine engine;
  late List<FileEntry> files;
  late CleanupSession a;
  late CleanupSession b;

  const discard = DecisionType.discard;
  const keep = DecisionType.keep;
  const unmarked = DecisionType.unmarked;

  Future<CleanupSession> cleanup(
    String title,
    List<FileEntry> files, {
    String? sourceKey,
  }) => appState.createSession(
    title: title,
    subtitle: '',
    files: files,
    sourceKey: sourceKey,
  );

  Future<CleanupSession> stored(CleanupSession s) async =>
      (await db.loadSession(s.id))!;

  Future<CleanupSession> mark(
    CleanupSession s,
    int item,
    DecisionType decision, {
    bool skipped = false,
    bool onlyHere = false,
  }) async => engine.updatePendingDecisionFromFinalReview(
    session: await stored(s),
    itemId: s.items[item].itemId,
    newDecision: decision,
    skipped: skipped,
    onlyHere: onlyHere,
  );

  Future<List<DecisionType>> marks(CleanupSession s) async => [
    for (final i in (await stored(s)).items) i.decision,
  ];

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('whittle_shared_');
    await tempDir.delete(recursive: true);
    gateway = ScriptedGateway(customRoot: tempDir);
    db = WhittleDatabase(inMemory: true);
    appState = WhittleAppState(database: db, gatewayOverride: gateway);
    await appState.initialize();
    await appState.libraryIndex.settled;
    engine = appState.sessionEngine;
    files = (await gateway.listAllAccessibleFiles())
        .where((f) => p.dirname(f.uri) != tempDir.path)
        .toList();
    // Both have files 1 and 2.
    a = await cleanup('Screenshots', files.sublist(0, 3));
    b = await cleanup('Camera', files.sublist(1, 4));
  });

  tearDown(() async {
    await appState.libraryIndex.settled;
    await db.close();
    await deleteTempDir(tempDir);
  });

  test('a mark shows in every cleanup that has the file', () async {
    await mark(a, 1, discard);
    expect(await marks(b), [discard, unmarked, unmarked]);
    final item = (await stored(b)).items.first;
    expect(item.markedElsewhere, isTrue);
    expect(item.markedIn, 'Screenshots');
    expect((await stored(a)).items[1].markedElsewhere, isFalse);

    // The latest choice counts, and belongs to where it was made.
    await mark(b, 0, keep);
    expect(await marks(a), [unmarked, keep, unmarked]);
    expect((await stored(a)).items[1].markedIn, 'Camera');
    expect((await stored(b)).items.first.markedElsewhere, isFalse);

    await mark(a, 1, unmarked);
    expect(await marks(b), [unmarked, unmarked, unmarked]);

    final counts = {for (final s in appState.sessions) s.title: s};
    expect(counts.keys, containsAll(['Screenshots', 'Camera']));
  });

  test('a file is the same one in the media library and in a folder', () async {
    final inLibrary = files[1].copyWith(
      id: 'content://media/external/images/media/7',
      uri: 'content://media/external/images/media/7',
      sourceType: FileSourceType.mediaStore,
    );
    final c = await cleanup('Library', [inLibrary]);
    await mark(c, 0, discard);
    expect(await marks(a), [unmarked, discard, unmarked]);
    expect(await marks(b), [discard, unmarked, unmarked]);
  });

  test('skipping clears the mark everywhere, and is for one cleanup', () async {
    await mark(a, 1, discard);
    await mark(b, 0, unmarked, skipped: true);
    expect(await marks(a), [unmarked, unmarked, unmarked]);
    expect((await stored(a)).items[1].skipped, isFalse);
    expect((await stored(b)).items[0].skipped, isTrue);
    // Marking it in one counts in the other, skipped or not.
    await mark(a, 1, keep);
    expect((await stored(b)).items[0].skipped, isFalse);
    expect(await marks(b), [keep, unmarked, unmarked]);
  });

  test('undo brings the mark before it back everywhere', () async {
    await mark(a, 1, discard);
    await mark(a, 1, keep);
    await engine.undo(await stored(a));
    expect(await marks(b), [discard, unmarked, unmarked]);
    expect((await stored(b)).items.first.markedIn, 'Screenshots');
    await engine.undo(await stored(a));
    expect(await marks(b), [unmarked, unmarked, unmarked]);
  });

  test('an older undo never cancels a newer mark', () async {
    await mark(a, 1, discard);
    await mark(b, 0, keep);
    final left = await stored(a);
    expect(left.activeUndoCount, 0);
    await engine.undo(left);
    expect(await marks(a), [unmarked, keep, unmarked]);
    // Undoing the newer one brings the older one back, with its place.
    await engine.undo(await stored(b));
    expect(await marks(a), [unmarked, discard, unmarked]);
    expect((await stored(b)).items.first.markedIn, 'Screenshots');
  });

  test('files join with the mark they have', () async {
    await mark(a, 0, discard);
    await mark(a, 1, keep);
    final c = await cleanup('New', files.sublist(0, 3));
    expect([for (final i in c.items) i.decision], [discard, keep, unmarked]);
    expect(c.items.first.markedIn, 'Screenshots');
    expect((await stored(c)).activeUndoCount, 0);

    await db.addFilesToSession(b.id, [files[0]]);
    expect((await marks(b)).last, discard);
  });

  test('ending a cleanup clears its own marks only', () async {
    await mark(a, 1, discard);
    await mark(b, 1, keep);
    await appState.finishSession(b.id);
    expect(await marks(a), [unmarked, discard, unmarked]);
  });

  test('ending the cleanup of a mark clears it in the others', () async {
    await mark(a, 1, discard);
    await mark(a, 2, keep);
    // Set again here, so it is no longer a mark of the other one.
    await mark(b, 1, keep);
    await appState.finishSession(a.id);
    expect(await marks(b), [unmarked, keep, unmarked]);
    await engine.undo(await stored(b));
    expect(await marks(b), [unmarked, unmarked, unmarked]);
  });

  test('a mark stays when its file is taken out of one cleanup', () async {
    await mark(a, 1, discard);
    await engine.removeItem(await stored(a), a.items[1].itemId);
    expect(await marks(b), [discard, unmarked, unmarked]);
    expect((await stored(b)).items.first.markedElsewhere, isFalse);
    await appState.finishSession(a.id);
    expect(await marks(b), [discard, unmarked, unmarked]);
  });

  test('marks from elsewhere do not keep an untouched cleanup', () async {
    final c = await cleanup('Group', [files[1]], sourceKey: 'folder:x');
    await mark(a, 1, discard);
    await appState.leftCleanup(c.id, fromReview: true);
    expect(await db.loadSession(c.id), isNull);
    expect(await marks(a), [unmarked, discard, unmarked]);
  });

  test('different marks stay apart until a new one is set', () async {
    await mark(a, 1, keep);
    await mark(b, 0, discard, onlyHere: true);
    expect(await marks(a), [unmarked, keep, unmarked]);
    expect((await db.waitingKeepsOutside(b.id)).values, ['Screenshots']);
    // Taking one of them back says nothing about the other.
    await mark(b, 0, unmarked, skipped: true);
    expect(await marks(a), [unmarked, keep, unmarked]);

    await mark(b, 0, discard, onlyHere: true);
    final c = await cleanup('New', [files[1]]);
    expect(c.items.single.decision, unmarked);
    await mark(c, 0, discard);
    expect(await marks(a), [unmarked, discard, unmarked]);
    expect(await marks(b), [discard, unmarked, unmarked]);
  });

  test('a problem with a mark shows in every cleanup', () async {
    await mark(a, 1, discard);
    gateway.outcomeOverride[files[1].name] = FileOpOutcome.failed;
    await engine.applyChanges(
      session: await stored(a),
      deletionPreference: DeletionPreference.trashWhenAvailable,
      confirmedPermanentFallbackIds: const {},
    );
    for (final (s, i) in [(a, 1), (b, 0)]) {
      final item = (await stored(s)).items[i];
      expect(item.applied, isFalse);
      expect(item.executionStatus, ExecutionStatus.failed);
      expect(item.lastError, isNotNull);
    }
  });

  test('an uncertain result is never tried again from another one', () async {
    await mark(a, 1, discard);
    await db.updateItemExecution(
      itemId: a.items[1].itemId,
      status: ExecutionStatus.needsInspection,
      lastError: 'Check it',
    );
    final result = await engine.applyChanges(
      session: await stored(b),
      deletionPreference: DeletionPreference.trashWhenAvailable,
      confirmedPermanentFallbackIds: const {},
    );
    expect(result.summary.outcomes, isEmpty);
    expect(await File(files[1].uri).exists(), isTrue);
    expect(
      (await cleanup('New', [files[1]])).items.single.executionStatus,
      ExecutionStatus.needsInspection,
    );
  });

  test('a file that was edited is up to date in every cleanup', () async {
    await mark(a, 1, discard);
    await File(files[1].uri).writeAsString('edited in another app');
    await File(files[1].uri)
        .setLastModified(DateTime.now().add(const Duration(minutes: 1)));
    await engine.reconcileOnResume(await stored(a));
    expect(
      (await stored(b)).items.first.executionStatus,
      ExecutionStatus.changed,
    );
    await engine.reviewAgain(await stored(a), a.items[1].itemId);
    await mark(b, 0, discard);
    for (final s in [a, b]) {
      final checked = await engine.reconcileOnResume(await stored(s));
      expect(
        checked.items.every(
          (i) => i.executionStatus == ExecutionStatus.pending,
        ),
        isTrue,
      );
    }
  });

  test('an open review takes over marks from another cleanup', () async {
    final review = ReviewController(sessionId: b.id, db: db, engine: engine);
    addTearDown(review.dispose);
    await review.load();
    expect(review.length, 3);

    await mark(a, 1, discard);
    await mark(a, 2, keep);
    await review.refresh();
    expect(review.takeElsewhere(), (count: 2, markedIn: 'Screenshots'));
    expect(review.takeElsewhere(), isNull, reason: 'it tells once');
    expect(review.length, 1);
    expect(review.earlierCount, 2);
    expect(review.decidedCount, 2);
    expect(review.currentItem!.file.uri, files[3].uri);

    await review.showEarlier();
    expect(review.length, 3);
  });

  Future<void> applyAll(CleanupSession s) async {
    final result = await engine.applyChanges(
      session: await stored(s),
      deletionPreference: DeletionPreference.trashWhenAvailable,
      confirmedPermanentFallbackIds: const {},
    );
    await appState.afterApply(
      result.session,
      outcomes: result.summary.outcomes,
    );
  }

  test('an applied file is done in every cleanup', () async {
    await mark(b, 0, discard);
    await mark(b, 1, keep);
    await applyAll(a);
    final items = (await stored(b)).items;
    expect([for (final i in items) i.applied], [true, true, false]);
    expect([for (final i in items) i.decision], [discard, keep, unmarked]);
    expect(items.first.wasAlreadyDeleted, isTrue);
    expect((await stored(b)).activeUndoCount, 0);
    expect(appState.historyBatchCount, 1);
    expect(appState.lifetimeStats.filesSorted, 2);

    final summary = appState.sessions.firstWhere((s) => s.id == b.id);
    expect(summary.reviewedCount, 2);
    // The next apply there has nothing to do with them.
    await mark(b, 2, keep);
    await applyAll(b);
    expect(appState.lifetimeStats.filesSorted, 3);
  });

  test('an apply ends other cleanups with nothing left', () async {
    final c = await cleanup('Small', [files[1]]);
    await mark(a, 1, keep);
    await applyAll(a);
    expect(await db.loadSession(c.id), isNull);
    expect(await db.loadSession(b.id), isNotNull);
  });

  test('a different mark elsewhere is done too', () async {
    await mark(a, 1, keep);
    await mark(b, 0, discard, onlyHere: true);
    await applyAll(a);
    final item = (await stored(b)).items.first;
    expect(item.applied, isTrue);
    expect(item.decision, keep);
    expect(await File(files[1].uri).exists(), isTrue);
  });

  test('a kept file can be marked again in every cleanup', () async {
    await mark(a, 1, keep);
    await applyAll(a);
    expect((await stored(b)).items.first.canMarkAgain, isTrue);

    await mark(a, 1, discard);
    for (final (s, i) in [(a, 1), (b, 0)]) {
      final item = (await stored(s)).items[i];
      expect(item.applied, isFalse);
      expect(item.decision, discard);
    }
    // Taking it back in the other one keeps it in both.
    await mark(b, 0, unmarked);
    for (final (s, i) in [(a, 1), (b, 0)]) {
      final item = (await stored(s)).items[i];
      expect(item.applied, isTrue);
      expect(item.decision, keep);
    }

    await mark(b, 0, discard);
    await applyAll(b);
    expect(await File(files[1].uri).exists(), isFalse);
    final gone = (await stored(a)).items[1];
    expect(gone.wasAlreadyDeleted, isTrue);
    expect(gone.canMarkAgain, isFalse);
  });

  test('a cleanup with nothing left ends when a mark elsewhere does', () async {
    Future<List<String>> listed() async {
      await appState.refreshSessions();
      return [for (final s in appState.sessions) s.title];
    }

    final x = await cleanup('Kept', [files[4], files[5]]);
    await mark(x, 0, keep);
    await applyAll(x);
    final y = await cleanup('Again', [files[4]]);
    await mark(y, 0, discard);
    // The file marked in the other cleanup is left out of this apply.
    await mark(x, 1, keep);
    final result = await engine.applyChanges(
      session: await stored(x),
      deletionPreference: DeletionPreference.trashWhenAvailable,
      confirmedPermanentFallbackIds: const {},
      itemIds: {x.items[1].itemId},
    );
    await appState.afterApply(
      result.session,
      outcomes: result.summary.outcomes,
    );
    await appState.leftCleanup(x.id, fromReview: false);
    expect(await listed(), contains('Kept'));

    // Ending the other one keeps the file kept, so nothing is left here.
    await appState.finishSession(y.id);
    expect(await listed(), isNot(contains('Kept')));
    expect(await db.loadSession(x.id), isNull);
  });

  test('ending a cleanup leaves its kept files kept', () async {
    await mark(a, 1, keep);
    await applyAll(a);
    await mark(a, 1, discard);
    await appState.finishSession(a.id);
    final item = (await stored(b)).items.first;
    expect(item.applied, isTrue);
    expect(item.decision, keep);
  });

  test('an open review says what was applied elsewhere', () async {
    final review = ReviewController(sessionId: b.id, db: db, engine: engine);
    addTearDown(review.dispose);
    await review.load();
    await mark(a, 1, keep);
    await applyAll(a);
    await mark(a, 2, keep);
    await review.refresh();
    expect(review.takeElsewhere(), (count: 2, markedIn: null));
    expect(review.length, 1);
    expect(review.decidedCount, 2);
  });

  test('the copies of a duplicate are known in every cleanup', () async {
    await appState.createSession(
      title: 'Duplicates',
      subtitle: '',
      files: [files[1]],
      copies: {
        files[1].uri: [files[5]],
      },
    );
    final copies = await db.savedCopies([files[0], files[1]]);
    expect(copies.keys, [files[1].uri]);
    expect(copies.values.single.single.uri, files[5].uri);
  });

  test('marking stays quick with many large cleanups', () async {
    final many = [
      for (var i = 0; i < 10000; i++)
        files[0].copyWith(
          id: 'x$i',
          uri: '/x/$i.jpg',
          physicalKey: 'primary/x/$i.jpg:1',
        ),
    ];
    final large = [
      for (final title in ['One', 'Two', 'Three']) await cleanup(title, many),
    ];
    final clock = Stopwatch()..start();
    for (var i = 0; i < 50; i++) {
      await db.recordDecisionAtomic(
        sessionId: large.first.id,
        itemId: large.first.items[i].itemId,
        newDecision: discard,
        previousPosition: 0,
        newPosition: 0,
      );
    }
    final perMark = clock.elapsedMilliseconds / 50;
    // ignore: avoid_print
    print('one mark in 3 cleanups of 10,000 files: $perMark ms');
    expect(perMark, lessThan(200));
    expect(
      (await marks(large.last)).take(51).where((d) => d == discard).length,
      50,
    );
  });
}
