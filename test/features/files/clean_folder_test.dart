import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/domain/models/cleanup_history.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/features/files/files_screen.dart';
import 'package:whittle/features/review/review_screen.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../../support/local_storage_gateway.dart';
import '../../support/temp_dir.dart';
import '../../support/unmount.dart';

/// Cleaning a whole folder from Files, after earlier work in it.
void main() {
  late Directory tempDir;
  late WhittleDatabase db;
  late WhittleAppState appState;
  late String folder;
  late List<FileEntry> files;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> start(WidgetTester tester) async {
    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('whittle_folder_');
      await tempDir.delete(recursive: true);
      final gateway = LocalTestStorageGateway(customRoot: tempDir);
      db = WhittleDatabase(inMemory: true);
      appState = WhittleAppState(database: db, gatewayOverride: gateway);
      await appState.initialize();
      await appState.libraryIndex.settled;
      folder = p.join(tempDir.path, 'Trip');
      await Directory(p.join(folder, 'Day 1')).create(recursive: true);
      for (final name in [
        'a.txt',
        'b.txt',
        'c.txt',
        p.join('Day 1', 'd.txt'),
      ]) {
        await File(p.join(folder, name)).writeAsString(name);
      }
      files = (await gateway.listDirectory(
        folder,
        recursive: false,
        excludeProtected: true,
      )).where((f) => !f.isDirectory).toList();
      appState.openNewFolderTab(
        uri: folder,
        title: 'Trip',
        displayPath: 'Trip',
      );
    });
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(400, 900),
          disableAnimations: true,
        ),
        child: WhittleScope(
          state: appState,
          child: MaterialApp(theme: WTheme.light(), home: const FilesScreen()),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> clean(WidgetTester tester, String scope) async {
    await tester.tap(find.byTooltip('Clean this folder'));
    await settle(tester);
    // Through its callback: sheet entrances never tick under the test clock.
    tester
        .widget<WListRow>(
          find.byWidgetPredicate((w) => w is WListRow && w.title == scope),
        )
        .onTap!();
    bool done() =>
        find.byType(WButton).evaluate().isNotEmpty ||
        find.text('1/3').evaluate().isNotEmpty;
    for (var i = 0; i < 8 && !done(); i++) {
      await settle(tester);
    }
  }

  Future<void> press(WidgetTester tester, String label) async {
    tester
        .widget<WButton>(
          find.byWidgetPredicate((w) => w is WButton && w.label == label),
        )
        .onPressed!();
    await settle(tester);
  }

  Future<CleanupSession> shown(WidgetTester tester) async {
    final review = tester.widget<ReviewScreen>(find.byType(ReviewScreen));
    return (await tester.runAsync(() => db.loadSession(review.sessionId)))!;
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byType(ReviewScreen), findsNothing);
  }

  Future<void> close(WidgetTester tester) async {
    var settled = false;
    appState.libraryIndex.settled.then((_) => settled = true);
    for (var i = 0; i < 10 && !settled; i++) {
      await settle(tester);
    }
    await unmountApp(tester);
    await tester.runAsync(() async {
      await db.close();
      await deleteTempDir(tempDir);
    });
  }

  testWidgets('kept files are left out, and the folder shows again', (
    tester,
  ) async {
    await start(tester);
    await tester.runAsync(() => db.markFilesAppliedReviewed([files.first]));
    final tab = appState.folderTabs[appState.activeTabIndex].id;

    await clean(tester, 'This folder only');
    expect(find.text('Review all 3 again'), findsOneWidget);
    await press(tester, 'Review 2 new files');
    final session = await shown(tester);
    expect(
      {for (final i in session.items) i.file.uri},
      {for (final f in files.skip(1)) f.uri},
    );
    expect(session.sourceKind, CleanupSourceKind.files.name);
    expect(session.sourceLabel, 'Files browser');
    expect(session.originTabId, tab);

    await leave(tester);
    expect(appState.folderTabs[appState.activeTabIndex].id, tab);
    expect(find.text('a.txt'), findsOneWidget);
    await close(tester);
  });

  testWidgets('an unfinished one can be resumed, for each scope', (
    tester,
  ) async {
    await start(tester);
    await clean(tester, 'This folder only');
    final first = await shown(tester);
    expect(first.items, hasLength(3));
    await tester.runAsync(
      () => appState.sessionEngine.updatePendingDecisionFromFinalReview(
        session: first,
        itemId: first.items.first.itemId,
        newDecision: DecisionType.discard,
      ),
    );
    await leave(tester);

    // Nothing is new, so it opens again.
    await clean(tester, 'This folder only');
    expect((await shown(tester)).id, first.id);
    await leave(tester);

    await clean(tester, 'Include subfolders');
    expect(find.text('1 already marked in Trip'), findsOneWidget);
    await press(tester, 'Review 3 files');
    final all = await shown(tester);
    expect(all.id, isNot(first.id));
    expect(all.recursive, isTrue);
    expect(all.items, hasLength(3), reason: 'one is marked in the other');
    await close(tester);
  });

  testWidgets('picked files are selected again when nothing was done', (
    tester,
  ) async {
    await start(tester);
    final index = appState.activeTabIndex;
    final tab = appState.folderTabs[index];
    final picked = {for (final f in files.take(2)) f.uri};
    Future<void> cleanPicked() async {
      for (final uri in picked.difference(tab.selectedUris)) {
        appState.toggleTabSelection(index, uri);
      }
      await settle(tester);
      await tester.tap(find.text('Clean 2'));
      for (var i = 0; i < 4; i++) {
        await settle(tester);
      }
    }

    await cleanPicked();
    final untouched = await shown(tester);
    expect(tab.selectedUris, isEmpty);
    await leave(tester);
    expect(tab.selectedUris, picked);
    expect(await tester.runAsync(() => db.loadSession(untouched.id)), isNull);

    // With a mark there is something to come back to.
    await cleanPicked();
    final marked = await shown(tester);
    expect(marked.items, hasLength(2));
    await tester.runAsync(
      () => appState.sessionEngine.cycleGalleryItem(marked, 0),
    );
    await leave(tester);
    expect(tab.selectedUris, isEmpty);
    expect(appState.sessions.single.id, marked.id);
    await close(tester);
  });
}
