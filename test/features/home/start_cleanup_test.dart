import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/domain/models/cleanup_history.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/features/home/start_session.dart';
import 'package:whittle/features/review/review_screen.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../../support/local_storage_gateway.dart';
import '../../support/temp_dir.dart';

/// Starting a cleanup that overlaps with earlier work.
void main() {
  late Directory tempDir;
  late WhittleDatabase db;
  late WhittleAppState appState;
  late List<FileEntry> files;

  const source = CleanupSource(
    kind: CleanupSourceKind.groupCleanup,
    key: 'folder:DCIM/Camera',
    filter: 'Videos, over 50 MB',
  );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> start(
    WidgetTester tester, {
    Future<void> Function()? before,
    int? limit,
  }) async {
    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('whittle_start_');
      await tempDir.delete(recursive: true);
      final gateway = LocalTestStorageGateway(customRoot: tempDir);
      db = WhittleDatabase(inMemory: true);
      appState = WhittleAppState(database: db, gatewayOverride: gateway);
      await appState.initialize();
      await appState.libraryIndex.settled;
      files = (await db.libraryFiles()).take(10).toList();
      await before?.call();
    });
    late BuildContext context;
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(400, 900),
          disableAnimations: true,
        ),
        child: WhittleScope(
          state: appState,
          child: MaterialApp(
            theme: WTheme.light(),
            home: Scaffold(
              body: Builder(
                builder: (c) {
                  context = c;
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        ),
      ),
    );
    chooseCleanup(
      context,
      title: 'Camera',
      files: files,
      source: source,
      limit: limit,
    ).ignore();
    await settle(tester);
  }

  Future<void> press(WidgetTester tester, String label) async {
    tester
        .widget<WButton>(
          find.byWidgetPredicate((w) => w is WButton && w.label == label),
        )
        .onPressed!();
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await db.close();
      await deleteTempDir(tempDir);
    });
  }

  /// A cleanup of [some] with its first [marked] files marked.
  Future<void> session(
    List<FileEntry> some, {
    required int marked,
    String? key,
    String? filter,
  }) async {
    final s = await appState.createSession(
      title: 'Earlier',
      subtitle: '',
      files: some,
      sourceKey: key,
      sourceFilter: filter,
    );
    for (final item in s.items.take(marked)) {
      await db.recordDecisionAtomic(
        sessionId: s.id,
        previousItem: item,
        newDecision: DecisionType.keep,
        previousPosition: 0,
        newPosition: 0,
      );
    }
  }

  Set<String> uris(Iterable<FileEntry> list) => {for (final f in list) f.uri};

  /// The files of the cleanup that was started last.
  Future<Set<String>> started(WidgetTester tester) async {
    final review = tester.widget<ReviewScreen>(find.byType(ReviewScreen));
    final s = await tester.runAsync(() => db.loadSession(review.sessionId));
    return uris(s!.items.map((i) => i.file));
  }

  testWidgets('with no earlier work it starts right away', (tester) async {
    await start(tester, limit: 4);
    expect(await started(tester), uris(files.take(4)));
    expect(appState.sessions.single.sourceKey, source.key);
    expect(appState.sessions.single.sourceFilter, source.filter);
    await close(tester);
  });

  testWidgets('kept files are left out, or reviewed again on request', (
    tester,
  ) async {
    Future<void> before() async {
      await db.markFilesAppliedReviewed(files.take(3));
      await session([files[3]], marked: 1);
    }

    await start(tester, before: before);
    expect(find.text('1 is waiting in another cleanup'), findsOneWidget);
    await press(tester, 'Review 6 new files');
    expect(await started(tester), uris(files.skip(4)));
    await close(tester);

    await start(tester, before: before);
    await press(tester, 'Review all 9 again');
    expect(await started(tester), uris([...files.take(3), ...files.skip(4)]));
    await close(tester);
  });

  testWidgets('a fully kept group only offers to review again', (tester) async {
    await start(tester, before: () => db.markFilesAppliedReviewed(files));
    expect(find.byType(WButton), findsOneWidget);
    await press(tester, 'Review again');
    expect(await started(tester), uris(files));
    await close(tester);
  });

  testWidgets('an unfinished cleanup of the same group can be resumed', (
    tester,
  ) async {
    Future<void> before() => session(
      files.take(5).toList(),
      marked: 2,
      key: source.key,
      filter: 'Images',
    );

    await start(tester, before: before);
    expect(find.text('In progress, 40% (Images)'), findsOneWidget);
    await press(tester, 'Resume (40% done)');
    expect(await started(tester), uris(files.take(5)));
    expect(appState.sessions, hasLength(1));
    await close(tester);

    // A new one takes only files the unfinished one does not have.
    await start(tester, before: before);
    await press(tester, 'Start new');
    expect(await started(tester), uris(files.skip(5)));
    expect(appState.sessions, hasLength(2));
    await close(tester);
  });

  testWidgets('with nothing new, the unfinished cleanup simply opens', (
    tester,
  ) async {
    await start(
      tester,
      before: () => session(files, marked: 2, key: source.key),
    );
    expect(await started(tester), uris(files));
    expect(appState.sessions, hasLength(1));
    await close(tester);
  });

  testWidgets('several unfinished cleanups are listed', (tester) async {
    await start(
      tester,
      before: () async {
        await session(files.sublist(0, 2), marked: 1, key: source.key);
        await session(files.sublist(2, 6), marked: 1, key: source.key);
      },
    );
    expect(find.text('In progress, 50%'), findsOneWidget);
    expect(find.text('In progress, 25%'), findsOneWidget);
    await press(tester, 'Start new');
    expect(await started(tester), uris(files.skip(6)));
    await close(tester);
  });

  testWidgets('when everything is marked elsewhere it says so', (tester) async {
    await start(tester, before: () => session(files, marked: files.length));
    expect(
      find.text('These files are already marked in another cleanup.'),
      findsOneWidget,
    );
    expect(find.byType(ReviewScreen), findsNothing);
    await close(tester);
  });
}
