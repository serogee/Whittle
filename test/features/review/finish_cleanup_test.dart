import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/domain/models/cleanup_history.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/features/sessions/sessions_screen.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../../support/scripted_gateway.dart';
import '../../support/temp_dir.dart';

/// Finishing a cleanup that is not applied, from the list of cleanups.
void main() {
  late Directory tempDir;
  late WhittleDatabase db;
  late WhittleAppState appState;
  late ScriptedGateway gateway;
  late List<FileEntry> files;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Finder button(String label) =>
      find.byWidgetPredicate((w) => w is WButton && w.label == label);

  /// Answers the question, and waits until that is carried out.
  Future<void> press(WidgetTester tester, String label) async {
    tester.widget<WButton>(button(label)).onPressed!();
    await settle(tester);
    for (var i = 0; i < 10 && find.text('Go back').evaluate().isNotEmpty; i++) {
      await settle(tester);
    }
    await settle(tester);
  }

  /// One cleanup with a file for each of [marks] and one without, up to the
  /// question before it ends. The file at [uncertain] still has to be checked
  /// after an interrupted apply. With [inOther] the marks are set in another
  /// cleanup of the same files.
  Future<void> finish(
    WidgetTester tester,
    List<DecisionType> marks, {
    int? uncertain,
    bool inOther = false,
    bool picked = false,
  }) async {
    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('whittle_end_');
      await tempDir.delete(recursive: true);
      gateway = ScriptedGateway(customRoot: tempDir);
      db = WhittleDatabase(inMemory: true);
      appState = WhittleAppState(database: db, gatewayOverride: gateway);
      await appState.initialize();
      files = (await gateway.listAllAccessibleFiles())
          .take(marks.length + 1)
          .toList();
      Future<CleanupSession> create(String title) => appState.createSession(
        title: title,
        subtitle: '',
        files: files,
        sourceKind: picked ? CleanupSourceKind.files : null,
      );
      var s = await create('Camera');
      if (inOther) s = await create('Other');
      for (final (i, mark) in marks.indexed) {
        await appState.sessionEngine.updatePendingDecisionFromFinalReview(
          session: s,
          itemId: s.items[i].itemId,
          newDecision: mark,
        );
      }
      if (uncertain != null) {
        await db.updateItemExecution(
          itemId: s.items[uncertain].itemId,
          status: ExecutionStatus.needsInspection,
        );
      }
      await appState.refreshSessions();
    });
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: WhittleScope(
          state: appState,
          child: MaterialApp(
            theme: WTheme.light(),
            home: const SessionsScreen(),
          ),
        ),
      ),
    );
    await settle(tester);
    await tester.tap(find.byTooltip('More for Camera'));
    await settle(tester);
    // Through its callback: sheet entrances never tick under the test clock.
    tester
        .widget<WListRow>(
          find.byWidgetPredicate(
            (w) => w is WListRow && w.title == 'Finish without applying',
          ),
        )
        .onTap!();
    await settle(tester);
  }

  Future<Set<String>> kept(WidgetTester tester) async =>
      (await tester.runAsync(() => db.keptTimes(files)))!.keys.toSet();

  Future<void> close(WidgetTester tester) async {
    var settled = false;
    appState.libraryIndex.settled.then((_) => settled = true);
    for (var i = 0; i < 10 && !settled; i++) {
      await settle(tester);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await db.close();
      await deleteTempDir(tempDir);
    });
  }

  const discard = DecisionType.discard;
  const keep = DecisionType.keep;

  testWidgets('marks from another cleanup stay there', (tester) async {
    await finish(tester, [discard, keep], inOther: true);
    expect(find.text('Finish without applying?'), findsNothing);
    final left = appState.sessions.single;
    expect(left.title, 'Other');
    expect(left.pendingCount, 2);
    await close(tester);
  });

  testWidgets('it says when picked files were not reviewed', (tester) async {
    await finish(tester, [], picked: true);
    expect(find.text('1 file you picked was not reviewed'), findsOneWidget);
    expect(find.text('It stays where it is.'), findsOneWidget);
    await press(tester, 'Keep reviewing');
    expect(appState.sessions, hasLength(1));
    await close(tester);

    await finish(tester, [discard], picked: true);
    expect(
      find.text(
        'It stays where it is. Your marks are cleared and no files change.',
      ),
      findsOneWidget,
    );
    await press(tester, 'Finish anyway');
    expect(appState.sessions, isEmpty);
    await close(tester);

    await finish(tester, [keep], picked: true);
    await press(tester, 'Save 1 keep and finish');
    expect(appState.sessions, isEmpty);
    expect(await kept(tester), {files.first.uri});
    await close(tester);
  });

  testWidgets('Keeps can be saved on the way out', (tester) async {
    await finish(tester, [discard, discard, keep, keep, keep]);
    expect(find.text('Finish without applying?'), findsOneWidget);
    expect(
      find.text('You marked 2 files Discard and 3 Keep. No files change.'),
      findsOneWidget,
    );
    await press(tester, 'Save 3 keeps and finish');
    expect(appState.sessions, isEmpty);
    expect(await kept(tester), {for (final f in files.sublist(2, 5)) f.uri});
    expect(gateway.calls, isEmpty);
    expect(appState.lifetimeStats.filesSorted, 3);
    await close(tester);
  });

  testWidgets('or everything can be dropped', (tester) async {
    await finish(tester, [discard, keep]);
    expect(
      find.text('You marked 1 file Discard and 1 Keep. No files change.'),
      findsOneWidget,
    );
    await press(tester, 'Finish without saving');
    expect(appState.sessions, isEmpty);
    expect(await kept(tester), isEmpty);
    await close(tester);
  });

  testWidgets('a Keep that fails leaves the cleanup open', (tester) async {
    await finish(tester, [discard, keep, keep], uncertain: 1);
    await press(tester, 'Save 2 keeps and finish');
    expect(
      find.text('1 Keep could not be saved, so the cleanup is still open.'),
      findsOneWidget,
    );
    expect(appState.sessions.single.pendingCount, 2);
    expect(await kept(tester), {files[2].uri});
    await close(tester);
  });

  testWidgets('without Keeps there is one way to finish', (tester) async {
    await finish(tester, [discard]);
    expect(
      find.text('Your marks are cleared and no files change.'),
      findsOneWidget,
    );
    expect(button('Finish without saving'), findsNothing);
    await press(tester, 'Go back');
    expect(appState.sessions, hasLength(1));
    await close(tester);
  });

  testWidgets('with nothing to lose it ends right away', (tester) async {
    await finish(tester, []);
    expect(find.text('Finish without applying?'), findsNothing);
    expect(appState.sessions, isEmpty);
    await close(tester);
  });
}
