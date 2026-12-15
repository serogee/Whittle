import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/storage_gateway.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/features/review/final_review_screen.dart';
import 'package:whittle/state/review_controller.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../../support/scripted_gateway.dart';
import '../../support/temp_dir.dart';
import '../../support/unmount.dart';

/// Ending a session from Final Review when some files could not be changed or
/// were never decided.
void main() {
  late Directory tempDir;
  late WhittleDatabase db;
  late WhittleAppState appState;
  late ScriptedGateway gateway;
  late String sessionId;

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> waitFor(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
      await settle(tester);
    }
    expect(finder, findsWidgets);
  }

  /// Presses a button through its callback: sheet entrances never tick under
  /// the test clock.
  Future<void> press(WidgetTester tester, String label) async {
    final button = find.ancestor(
      of: find.text(label),
      matching: find.byWidgetPredicate((w) => w is WButton),
    );
    await waitFor(tester, button);
    // The last match is the one on top: a sheet repeats the label of the button
    // that opened it.
    tester.widget<WButton>(button.last).onPressed!();
    await settle(tester);
  }

  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: WhittleScope(
          state: appState,
          child: MaterialApp(
            theme: WTheme.light(),
            home: const Scaffold(body: Text('start')),
          ),
        ),
      ),
    );
    tester
        .state<NavigatorState>(find.byType(Navigator))
        .push(
          MaterialPageRoute<void>(
            builder: (_) =>
                FinalReviewScreen(sessionId: sessionId, openedFromReview: true),
          ),
        );
    await waitFor(tester, find.text('Check before applying'));
  }

  /// Opens Final Review with [discards] files marked Discard (all of which
  /// Android refuses when [refuse] is set), one Keep, and the rest undecided.
  Future<void> open(
    WidgetTester tester, {
    required int total,
    required int discards,
    bool refuse = true,
  }) async {
    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('whittle_finish_');
      await tempDir.delete(recursive: true);
      gateway = ScriptedGateway(customRoot: tempDir);
      db = WhittleDatabase(inMemory: true);
      appState = WhittleAppState(database: db, gatewayOverride: gateway);
      await appState.initialize();
      final files = (await gateway.listAllAccessibleFiles())
          .take(total)
          .toList();
      var session = await appState.createSession(
        title: 'Finish',
        subtitle: '',
        files: files,
      );
      for (var i = 0; i <= discards; i++) {
        final discard = i < discards;
        if (discard && refuse) {
          gateway.outcomeOverride[files[i].name] = FileOpOutcome.failed;
        }
        session = await appState.sessionEngine
            .updatePendingDecisionFromFinalReview(
              session: session,
              itemId: session.items[i].itemId,
              newDecision: discard ? DecisionType.discard : DecisionType.keep,
            );
      }
      sessionId = session.id;
    });
    await show(tester);
  }

  Finder button(String label) => find.byWidgetPredicate(
    (w) => w is WButton && w.label == label,
    description: 'button "$label"',
  );

  /// Waits for the result, and agrees to every question on the way.
  Future<void> applied(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      await settle(tester);
      if (find.textContaining('sorted').evaluate().isNotEmpty) return;
      for (final label in ['Discard them too', 'Delete them for good']) {
        if (find.text(label).evaluate().isNotEmpty) await press(tester, label);
      }
    }
    fail('apply did not finish');
  }

  Future<void> apply(WidgetTester tester) async {
    final cta = find.byWidgetPredicate(
      (w) =>
          w is WButton &&
          (w.label.startsWith('Free ') || w.label.startsWith('Apply ')),
    );
    await waitFor(tester, cta);
    tester.widget<WButton>(cta.first).onPressed!();
    await applied(tester);
  }

  /// Runs [action] while the app can go on. In `runAsync` it would wait for
  /// what the app is still saving, and the app for the next frame.
  Future<T> alongside<T>(
    WidgetTester tester,
    Future<T> Function() action,
  ) async {
    late T result;
    var done = false;
    action().then((value) {
      result = value;
      done = true;
    }).ignore();
    for (var i = 0; i < 40 && !done; i++) {
      await settle(tester);
    }
    expect(done, isTrue);
    return result;
  }

  Future<CleanupSession?> stored(WidgetTester tester) =>
      alongside(tester, () => db.loadSession(sessionId));

  Future<void> close(WidgetTester tester) async {
    var settled = false;
    appState.libraryIndex.settled.then((_) => settled = true);
    for (var i = 0; i < 40 && !settled; i++) {
      await settle(tester);
    }
    await unmountApp(tester);
    await tester.runAsync(() async {
      await db.close();
      await deleteTempDir(tempDir);
    });
  }

  testWidgets('skipped files wait for next time, or finish for good', (
    tester,
  ) async {
    await open(tester, total: 3, discards: 2);
    await apply(tester);
    expect(find.text('2 need a look'), findsOneWidget);
    expect(button('Done for now'), findsOneWidget);
    expect(button('Finish session'), findsOneWidget);

    await tester.tap(find.text('2 need a look'));
    await settle(tester);
    await press(tester, 'Skip all');
    await waitFor(tester, find.text('2 skipped files will be here next time.'));
    expect(button('Done for now'), findsOneWidget);
    expect(find.textContaining('Keep reviewing'), findsNothing);

    await press(tester, 'Finish session');
    await waitFor(tester, find.textContaining("2 skipped files won't come"));
    await press(tester, 'Finish session');
    await waitFor(tester, find.text('start'));
    expect(await stored(tester), isNull);
    await close(tester);
  });

  testWidgets('done for now keeps the skipped files, and they come back', (
    tester,
  ) async {
    await open(tester, total: 3, discards: 2);
    await apply(tester);
    await tester.tap(find.text('2 need a look'));
    await settle(tester);
    await press(tester, 'Skip all');
    await press(tester, 'Done for now');
    await waitFor(tester, find.text('start'));

    final session = (await stored(tester))!;
    expect(session.items.where((i) => !i.applied), hasLength(2));
    // The next visit starts with nothing set aside.
    final next = ReviewController(
      sessionId: sessionId,
      db: db,
      engine: appState.sessionEngine,
    );
    await alongside(tester, next.load);
    expect(next.length, 2);
    next.dispose();
    await close(tester);
  });

  testWidgets('failed files can wait without being skipped', (tester) async {
    await open(tester, total: 3, discards: 2);
    await apply(tester);
    await press(tester, 'Done for now');
    await waitFor(tester, find.text('start'));
    final session = (await stored(tester))!;
    expect(session.pendingDiscards, hasLength(2));
    await close(tester);
  });

  testWidgets('applying again leaves the failed files alone', (tester) async {
    await open(tester, total: 4, discards: 2);
    await apply(tester);
    final before = gateway.calls.length;
    expect(before, greaterThan(0));

    // One more choice is ready while two failed ones wait.
    final session = (await stored(tester))!;
    final fourth = session.items[3];
    await tester.runAsync(
      () => appState.sessionEngine.updatePendingDecisionFromFinalReview(
        session: session,
        itemId: fourth.itemId,
        newDecision: DecisionType.keep,
      ),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await show(tester);
    await waitFor(tester, button('Apply 1 change'));
    expect(find.textContaining('Free '), findsNothing);
    await apply(tester);

    final after = (await stored(tester))!;
    expect(after.items.where((i) => i.applied), hasLength(2));
    expect(gateway.calls.length, before);
    await close(tester);
  });

  testWidgets('applying part of a session keeps the undecided files', (
    tester,
  ) async {
    await open(tester, total: 5, discards: 1, refuse: false);
    await apply(tester);
    expect(button('Finish session'), findsOneWidget);
    await press(tester, 'Keep reviewing (3 left)');
    await waitFor(tester, find.text('start'));
    final session = await stored(tester);
    expect(session!.items.where((i) => !i.applied), hasLength(3));
    await close(tester);
  });

  testWidgets('going back from a completed result finishes the session', (
    tester,
  ) async {
    await open(tester, total: 2, discards: 1, refuse: false);
    await apply(tester);
    expect(button('Done'), findsOneWidget);
    expect(button('Finish session'), findsNothing);
    await tester.binding.handlePopRoute();
    await waitFor(tester, find.text('start'));
    expect(await stored(tester), isNull);
    await close(tester);
  });

  /// Another cleanup marks the first [count] files of this one Keep, from
  /// before cleanups shared their marks.
  Future<void> keepElsewhere(WidgetTester tester, int count) =>
      tester.runAsync(() async {
        final session = (await db.loadSession(sessionId))!;
        final other = await appState.createSession(
          title: 'Other',
          subtitle: '',
          files: [for (final i in session.items.take(count)) i.file],
        );
        for (final item in other.items) {
          await appState.sessionEngine.updatePendingDecisionFromFinalReview(
            session: other,
            itemId: item.itemId,
            newDecision: DecisionType.keep,
            onlyHere: true,
          );
        }
      });

  Future<void> pressApply(WidgetTester tester) async {
    final cta = find.byWidgetPredicate(
      (w) =>
          w is WButton &&
          (w.label.startsWith('Free ') || w.label.startsWith('Apply ')),
    );
    await waitFor(tester, cta);
    tester.widget<WButton>(cta.first).onPressed!();
  }

  testWidgets('files another cleanup keeps can be left out', (tester) async {
    await open(tester, total: 5, discards: 3, refuse: false);
    await keepElsewhere(tester, 2);
    await pressApply(tester);
    await waitFor(tester, find.text('2 of these are kept elsewhere'));
    expect(
      find.text('Marked Keep in Other, not applied yet'),
      findsNWidgets(2),
    );
    await press(tester, 'Leave them out');
    await applied(tester);
    final items = (await stored(tester))!.items;
    expect(
      [for (final i in items) i.applied],
      [false, false, true, true, false],
    );
    expect([for (final i in items.take(2)) i.skipped], [true, true]);
    await tester.runAsync(() async {
      for (final i in items.take(2)) {
        expect(await File(i.file.uri).exists(), isTrue);
      }
    });
    await close(tester);
  });

  /// The first [count] files of this cleanup were kept for good after they
  /// were marked here, before cleanups shared their marks.
  Future<void> keepAndFinishElsewhere(WidgetTester tester, int count) =>
      tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        final items = (await db.loadSession(sessionId))!.items;
        await db.markFilesAppliedReviewed([
          for (final i in items.take(count)) i.file,
        ]);
      });

  testWidgets('a file that was kept for good asks before it is discarded', (
    tester,
  ) async {
    await open(tester, total: 3, discards: 2, refuse: false);
    await keepAndFinishElsewhere(tester, 1);
    await pressApply(tester);
    await waitFor(tester, find.text('1 of these is kept elsewhere'));
    expect(find.textContaining('Kept today, '), findsOneWidget);
    await press(tester, 'Leave it out');
    await applied(tester);
    final items = (await stored(tester))!.items;
    expect([for (final i in items) i.applied], [false, true, true]);
    await tester.runAsync(
      () async => expect(await File(items.first.file.uri).exists(), isTrue),
    );
    await close(tester);
  });

  /// Moves the first [count] files of this cleanup the way Files does.
  Future<void> moveInFiles(WidgetTester tester, int count) =>
      tester.runAsync(() async {
        final dest = await Directory('${tempDir.path}/Sorted').create();
        for (final i in (await db.loadSession(sessionId))!.items.take(count)) {
          final res = await gateway.moveEntry(i.file, dest.path);
          await appState.followMoves(
            {i.file: (uri: res.resultUri, name: res.resultName)},
            folder: dest.path,
            movedTo: 'Sorted',
          );
        }
      });

  testWidgets('a file moved after it was marked asks first', (tester) async {
    await open(tester, total: 3, discards: 2, refuse: false);
    await tester.pumpWidget(const SizedBox.shrink());
    await moveInFiles(tester, 1);
    await show(tester);
    await pressApply(tester);
    await waitFor(
      tester,
      find.text('1 of these was moved after you marked it'),
    );
    expect(find.textContaining('Moved to Sorted today, '), findsOneWidget);
    await press(tester, 'Leave it out');
    await applied(tester);
    final items = (await stored(tester))!.items;
    expect([for (final i in items) i.applied], [false, true, true]);
    expect(items.first.file.uri, contains('Sorted'));
    await tester.runAsync(
      () async => expect(await File(items.first.file.uri).exists(), isTrue),
    );
    await close(tester);
  });

  testWidgets('moved and kept files are asked about together', (tester) async {
    await open(tester, total: 4, discards: 3, refuse: false);
    await tester.pumpWidget(const SizedBox.shrink());
    await keepAndFinishElsewhere(tester, 2);
    await moveInFiles(tester, 1);
    await show(tester);
    await pressApply(tester);
    await waitFor(tester, find.text('2 of these were kept or moved elsewhere'));
    await press(tester, 'Discard them too');
    await applied(tester);
    final items = (await stored(tester))!.items;
    expect([for (final i in items) i.applied], [true, true, true, true]);
    await close(tester);
  });

  testWidgets('a discard marked after the file was kept does not ask', (
    tester,
  ) async {
    await open(tester, total: 3, discards: 2, refuse: false);
    await keepAndFinishElsewhere(tester, 1);
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      final session = (await db.loadSession(sessionId))!;
      await appState.sessionEngine.updatePendingDecisionFromFinalReview(
        session: session,
        itemId: session.items.first.itemId,
        newDecision: DecisionType.discard,
      );
    });
    await tester.pumpWidget(const SizedBox.shrink());
    await show(tester);
    await apply(tester);
    final items = (await stored(tester))!.items;
    expect([for (final i in items) i.applied], [true, true, true]);
    await close(tester);
  });

  testWidgets('a file edited after it was kept does not ask', (tester) async {
    await open(tester, total: 3, discards: 2, refuse: false);
    await keepAndFinishElsewhere(tester, 1);
    await tester.runAsync(() async {
      final item = (await db.loadSession(sessionId))!.items.first;
      await db.updateItemExecution(
        itemId: item.itemId,
        status: ExecutionStatus.pending,
        refreshedFile: item.file.copyWith(
          modifiedAt: DateTime.now().add(const Duration(seconds: 2)),
        ),
      );
    });
    final kept = await tester.runAsync(() async {
      final items = (await db.loadSession(sessionId))!.items;
      return db.keptTimes([for (final i in items) i.file]);
    });
    expect(kept, isEmpty);
    await close(tester);
  });

  testWidgets('an edited file is reviewed again, a deleted one is done', (
    tester,
  ) async {
    await open(tester, total: 4, discards: 2, refuse: false);
    await tester.pumpWidget(const SizedBox.shrink());
    final files = (await stored(tester))!.items;
    await tester.runAsync(() async {
      await File(files[0].file.uri).delete();
      await File(files[1].file.uri)
          .writeAsString('more', mode: FileMode.append);
    });
    await show(tester);
    await waitFor(
      tester,
      find.text('1 file was already deleted, so it counts as done'),
    );
    expect(
      find.text(
        'Edited after you marked it. Look at it again before discarding.',
      ),
      findsOneWidget,
    );
    await press(tester, 'Review again');
    await waitFor(tester, find.text('start'));
    final after = (await stored(tester))!.items;
    expect(after[0].applied, isTrue);
    expect(after[1].applied, isFalse);
    expect(after[1].decision, DecisionType.unmarked);
    await close(tester);
  });

  /// Another cleanup called Other marks files of this one by their place.
  Future<CleanupSession> markElsewhere(
    WidgetTester tester,
    Map<int, DecisionType> marks, {
    Map<String, List<FileEntry>> copies = const {},
  }) async {
    return alongside(tester, () async {
      final items = (await db.loadSession(sessionId))!.items;
      var other = await appState.createSession(
        title: 'Other',
        subtitle: '',
        files: [for (final i in marks.keys) items[i].file],
        copies: copies,
      );
      for (final (i, decision) in marks.values.indexed) {
        other = await appState.sessionEngine
            .updatePendingDecisionFromFinalReview(
              session: other,
              itemId: other.items[i].itemId,
              newDecision: decision,
            );
      }
      return other;
    });
  }

  testWidgets('marks from elsewhere are listed apart and can be left out', (
    tester,
  ) async {
    // Tall enough for every section.
    tester.view.physicalSize = const Size(2400, 4800);
    addTearDown(tester.view.reset);
    await open(tester, total: 5, discards: 2, refuse: false);
    await tester.pumpWidget(const SizedBox.shrink());
    final other = await markElsewhere(tester, {
      3: DecisionType.discard,
      4: DecisionType.keep,
    });
    await show(tester);
    await waitFor(tester, find.text('Marked in Other'));
    expect(find.text('3 to discard, 2 to keep'), findsOneWidget);

    final header = find.ancestor(
      of: find.text('Marked in Other'),
      matching: find.byType(WSectionHeader),
    );
    tester.widget<WSectionHeader>(header).onAction!();
    await settle(tester);
    expect(find.text('2 to discard, 1 to keep'), findsOneWidget);
    expect(find.text('Left out this time. They stay marked.'), findsOneWidget);

    await apply(tester);
    final items = (await stored(tester))!.items;
    expect(
      [for (final i in items) i.applied],
      [true, true, true, false, false],
    );
    expect(items[3].decision, DecisionType.discard);
    expect(items[4].decision, DecisionType.keep);
    final there = await alongside(tester, () => db.loadSession(other.id));
    expect(there!.pendingCount, 2);
    await close(tester);
  });

  testWidgets('marks from elsewhere are applied once, and done there too', (
    tester,
  ) async {
    await open(tester, total: 4, discards: 1, refuse: false);
    await tester.pumpWidget(const SizedBox.shrink());
    final other = await markElsewhere(tester, {
      2: DecisionType.discard,
      3: DecisionType.keep,
    });
    await show(tester);
    await waitFor(tester, find.text('Marked in Other'));
    await apply(tester);
    final items = (await stored(tester))!.items;
    expect(items.every((i) => i.applied), isTrue);
    // Nothing is left to do there.
    expect(await alongside(tester, () => db.loadSession(other.id)), isNull);
    expect(appState.lifetimeStats.filesSorted, 4);
    await close(tester);
  });

  testWidgets('a change in another cleanup shows before anything happens', (
    tester,
  ) async {
    await open(tester, total: 3, discards: 2, refuse: false);
    await markElsewhere(tester, {0: DecisionType.keep});
    await pressApply(tester);
    await waitFor(
      tester,
      find.text('Another cleanup changed these. Check them again.'),
    );
    expect(find.text('1 to discard, 2 to keep'), findsOneWidget);
    expect((await stored(tester))!.items.any((i) => i.applied), isFalse);
    await close(tester);
  });

  testWidgets('a duplicate marked elsewhere still keeps its last copy', (
    tester,
  ) async {
    await open(tester, total: 3, discards: 0, refuse: false);
    await tester.pumpWidget(const SizedBox.shrink());
    final files = [for (final i in (await stored(tester))!.items) i.file];
    final gone = files[2].copyWith(id: 'gone', uri: '${files[2].uri}.gone');
    await markElsewhere(
      tester,
      {1: DecisionType.discard},
      copies: {
        files[1].uri: [gone],
      },
    );
    await show(tester);
    await pressApply(tester);
    await waitFor(tester, find.text('No copy would be left'));
    await press(tester, 'Keep this copy');
    await applied(tester);
    expect(File(files[1].uri).existsSync(), isTrue);
    await close(tester);
  });

  testWidgets('one missing file offers its folder too', (tester) async {
    await open(tester, total: 3, discards: 1, refuse: false);
    await tester.pumpWidget(const SizedBox.shrink());
    final first = (await stored(tester))!.items.first;
    gateway.identityOverride[first.file.name] = IdentityState.unavailable;
    await show(tester);
    await waitFor(tester, button('Locate folder'));
    expect(button('Check again'), findsOneWidget);
    await close(tester);
  });

  testWidgets('files deleted here are done in another cleanup too', (
    tester,
  ) async {
    await open(tester, total: 4, discards: 2, refuse: false);
    late String waiting;
    late String finished;
    await tester.runAsync(() async {
      final files = (await db.loadSession(sessionId))!.items;
      Future<String> other(List<FileEntry> files) async {
        final session = await appState.createSession(
          title: 'Other',
          subtitle: '',
          files: files,
        );
        await appState.sessionEngine.updatePendingDecisionFromFinalReview(
          session: session,
          itemId: session.items.first.itemId,
          newDecision: DecisionType.discard,
        );
        return session.id;
      }

      waiting = await other([files[0].file, files[3].file]);
      finished = await other([files[1].file]);
    });
    await apply(tester);
    await tester.runAsync(() async {
      final items = (await db.loadSession(waiting))!.items;
      expect([for (final i in items) i.wasAlreadyDeleted], [true, false]);
      // Nothing was left to do there.
      expect(await db.loadSession(finished), isNull);
    });
    await close(tester);
  });

  /// Opens Final Review with one photo and one file Android has no Trash for,
  /// both marked Discard. Returns them as (photo, noTrash).
  Future<(FileEntry, FileEntry)> openNoTrash(WidgetTester tester) async {
    late FileEntry photo;
    late FileEntry noTrash;
    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('whittle_notrash_');
      await tempDir.delete(recursive: true);
      gateway = ScriptedGateway(customRoot: tempDir);
      db = WhittleDatabase(inMemory: true);
      appState = WhittleAppState(database: db, gatewayOverride: gateway);
      await appState.initialize();
      final files = await gateway.listAllAccessibleFiles();
      photo = files.firstWhere((f) => f.isTrashSupported);
      noTrash = files.firstWhere(
        (f) => !f.isTrashSupported && !f.safetyWarning.requiresExtraWarning,
      );
      var session = await appState.createSession(
        title: 'No Trash',
        subtitle: '',
        files: [photo, noTrash],
      );
      for (final item in session.items) {
        session = await appState.sessionEngine
            .updatePendingDecisionFromFinalReview(
              session: session,
              itemId: item.itemId,
              newDecision: DecisionType.discard,
            );
      }
      sessionId = session.id;
    });
    await show(tester);
    final cta = find.byWidgetPredicate(
      (w) =>
          w is WButton &&
          (w.label.startsWith('Free ') || w.label.startsWith('Apply ')),
    );
    await waitFor(tester, cta);
    tester.widget<WButton>(cta.first).onPressed!();
    await waitFor(tester, find.text('No Trash for 1 file'));
    return (photo, noTrash);
  }

  testWidgets('closing the No Trash question changes nothing', (tester) async {
    final (photo, noTrash) = await openNoTrash(tester);

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    for (var i = 0; i < 5; i++) {
      await settle(tester);
    }

    expect(find.textContaining('sorted'), findsNothing);
    expect(gateway.calls, isEmpty);
    await tester.runAsync(() async {
      expect(await File(photo.uri).exists(), isTrue);
      expect(await File(noTrash.uri).exists(), isTrue);
    });
    await close(tester);
  });

  testWidgets('files left out of a No Trash delete are set aside, not failed', (
    tester,
  ) async {
    final (photo, noTrash) = await openNoTrash(tester);

    await press(tester, 'Leave them out');
    await applied(tester);

    expect(find.textContaining('need a look'), findsNothing);
    expect(gateway.calls, ['trash:${photo.name}']);
    await tester.runAsync(() async {
      expect(await File(noTrash.uri).exists(), isTrue);
    });
    await close(tester);
  });
}
