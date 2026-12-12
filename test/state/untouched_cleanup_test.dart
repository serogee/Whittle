import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/features/review/review_screen.dart';
import 'package:whittle/state/review_controller.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../support/local_storage_gateway.dart';
import '../support/temp_dir.dart';

/// A cleanup with nothing in it to come back to does not stay in the list.
void main() {
  late Directory tempDir;
  late WhittleDatabase db;
  late WhittleAppState appState;
  late List<FileEntry> files;

  Future<void> setUpState() async {
    tempDir = await Directory.systemTemp.createTemp('whittle_untouched_');
    await tempDir.delete(recursive: true);
    final gateway = LocalTestStorageGateway(customRoot: tempDir);
    db = WhittleDatabase(inMemory: true);
    appState = WhittleAppState(database: db, gatewayOverride: gateway);
    await appState.initialize();
    files = (await gateway.listAllAccessibleFiles()).take(3).toList();
  }

  Future<void> tearDownState() async {
    await appState.libraryIndex.settled;
    await db.close();
    await deleteTempDir(tempDir);
  }

  Future<CleanupSession> start({String? key = 'folder:DCIM'}) =>
      appState.createSession(
        title: 'Camera',
        subtitle: '',
        files: files,
        sourceKey: key,
      );

  Future<void> mark(
    CleanupSession s,
    DecisionType decision, {
    bool skipped = false,
  }) => db.recordDecisionAtomic(
    sessionId: s.id,
    itemId: s.items.first.itemId,
    newDecision: decision,
    previousPosition: 0,
    newPosition: 0,
    skipped: skipped,
  );

  group('leaving a cleanup', () {
    setUp(setUpState);
    tearDown(tearDownState);

    Future<bool> staysAfterLeaving(CleanupSession s) async {
      await appState.leftCleanup(s.id, fromReview: true);
      return appState.sessions.any((x) => x.id == s.id);
    }

    test('removes it when no file was marked or skipped', () async {
      expect(await staysAfterLeaving(await start()), isFalse);
    });

    test('keeps it with a mark, or with a skipped file', () async {
      final marked = await start();
      await mark(marked, DecisionType.keep);
      expect(await staysAfterLeaving(marked), isTrue);

      final skipped = await start();
      await mark(skipped, DecisionType.unmarked, skipped: true);
      expect(await staysAfterLeaving(skipped), isTrue);
    });

    test('keeps files picked by hand', () async {
      expect(await staysAfterLeaving(await start(key: null)), isTrue);
    });

    test('keeps it while a tab shows it', () async {
      final s = await start();
      appState.openWorkspaceTab(
        WorkspaceTabKind.review,
        title: s.title,
        sessionId: s.id,
      );
      expect(await staysAfterLeaving(s), isTrue);
    });

    test('keeps it when only its final check was left', () async {
      final s = await start();
      await appState.leftCleanup(s.id, fromReview: false);
      expect(appState.sessions, hasLength(1));
    });
  });

  testWidgets('closing the review does the same, after the last mark', (
    tester,
  ) async {
    await tester.runAsync(setUpState);

    Future<void> openAndLeave({required bool marking}) async {
      final s = (await tester.runAsync(start))!;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: WhittleScope(
            state: appState,
            child: MaterialApp(
              theme: WTheme.light(),
              home: ReviewScreen(sessionId: s.id, initialMode: ReviewMode.grid),
            ),
          ),
        ),
      );
      Future<void> settle() async {
        for (var i = 0; i < 8; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await settle();
      if (marking) {
        await tester.tap(
          find.bySemanticsLabel(RegExp('^${RegExp.escape(files[0].name)}, ')),
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await settle();
    }

    await openAndLeave(marking: false);
    expect(appState.sessions, isEmpty);
    await openAndLeave(marking: true);
    expect(appState.sessions, hasLength(1));
    var settled = false;
    appState.libraryIndex.settled.then((_) => settled = true);
    for (var i = 0; i < 80 && !settled; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.runAsync(() async {
      await db.close();
      await deleteTempDir(tempDir);
    });
  });

  test('the next start removes the ones from before', () async {
    await setUpState();
    await start();
    final marked = await start();
    await mark(marked, DecisionType.discard);
    final next = WhittleAppState(
      database: db,
      gatewayOverride: LocalTestStorageGateway(customRoot: tempDir),
    );
    await next.initialize();
    expect([for (final s in next.sessions) s.id], [marked.id]);
    await next.libraryIndex.settled;
    await tearDownState();
  });
}
