import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/domain/models/cleanup_history.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/features/home/start_session.dart';
import 'package:whittle/features/review/final_review_screen.dart';
import 'package:whittle/features/review/review_screen.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../../support/local_storage_gateway.dart';
import '../../support/temp_dir.dart';
import '../../support/unmount.dart';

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
    filterKey: 'types=videos:mp4;size=mb50',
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
    int? matching,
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
      matching: matching == null
          ? null
          : (files: files.take(matching).toList(), query: ' Beach  day'),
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
    await unmountApp(tester);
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
    String? filterKey,
  }) async {
    final s = await appState.createSession(
      title: 'Earlier',
      subtitle: '',
      files: some,
      sourceKey: key,
      sourceFilter: filter,
      filterKey: filterKey,
    );
    for (final item in s.items.take(marked)) {
      await db.recordDecisionAtomic(
        sessionId: s.id,
        itemId: item.itemId,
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
    expect(appState.sessions.single.hasFilter(source.filterKey), isTrue);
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
    expect(find.text('1 already marked in Earlier'), findsOneWidget);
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
    expect(find.textContaining('Add '), findsNothing);
    await press(tester, 'Start new with 5 files');
    expect(await started(tester), uris(files.skip(5)));
    expect(appState.sessions, hasLength(2));
    await close(tester);
  });

  testWidgets('with nothing new, the unfinished cleanup simply opens', (
    tester,
  ) async {
    await start(
      tester,
      before: () => session(
        files,
        marked: 2,
        key: source.key,
        filter: source.filter,
        filterKey: source.filterKey,
      ),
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
    await press(tester, 'Start new with 4 files');
    expect(await started(tester), uris(files.skip(6)));
    await close(tester);
  });

  /// An unfinished cleanup with the same filter as now.
  Future<void> sameFilter(List<FileEntry> some, {required int marked}) =>
      session(
        some,
        marked: marked,
        key: source.key,
        filter: source.filter,
        filterKey: source.filterKey,
      );

  testWidgets('new files can join the cleanup with the same filter', (
    tester,
  ) async {
    Future<void> before() => sameFilter(files.take(5).toList(), marked: 5);
    await start(tester, before: before);
    expect(find.text('5 new files since you started'), findsOneWidget);
    await press(tester, 'Add 5 new files and resume');
    expect(await started(tester), uris(files));
    expect(appState.sessions.single.totalCount, 10);
    expect(appState.sessions.single.reviewedCount, 5);
    await close(tester);

    // With a limit, the next files are older ones.
    await start(tester, before: before, limit: 3);
    expect(find.textContaining('Add '), findsNothing);
    await press(tester, 'Start new with 3 files');
    expect(await started(tester), uris(files.sublist(5, 8)));
    await close(tester);
  });

  testWidgets('of several cleanups, it names the one new files join', (
    tester,
  ) async {
    await start(
      tester,
      before: () async {
        await sameFilter(files.sublist(0, 2), marked: 1);
        await session(
          files.sublist(2, 6),
          marked: 1,
          key: source.key,
          filter: 'Images',
          filterKey: 'types=images:jpg',
        );
      },
    );
    expect(
      find.text(
        '4 new files. They join the Videos, over 50 MB cleanup, '
        'the same filter as now.',
      ),
      findsOneWidget,
    );
    await press(tester, 'Add 4 new files and resume');
    expect(await started(tester), uris([...files.take(2), ...files.skip(6)]));
    await close(tester);
  });

  testWidgets('a search can narrow the cleanup, or not', (tester) async {
    await start(tester, matching: 3);
    expect(find.text('3 matching'), findsOneWidget);
    expect(find.text('All 10'), findsOneWidget);
    await press(tester, 'Review 3 files');
    expect(await started(tester), uris(files.take(3)));
    final session = appState.sessions.single;
    expect(session.sourceFilter, 'Videos, over 50 MB, matching "Beach day"');
    expect(session.hasFilter(source.filterKey), isFalse);
    expect(
      session.hasFilter(source.searchedFor('beach day').filterKey),
      isTrue,
    );
    await close(tester);

    await start(tester, matching: 3);
    await tester.tap(find.text('All 10'));
    await settle(tester);
    await press(tester, 'Review 10 files');
    expect(await started(tester), uris(files));
    expect(appState.sessions.single.hasFilter(source.filterKey), isTrue);
    await close(tester);
  });

  testWidgets('files a search found can all be taken already', (tester) async {
    await start(
      tester,
      matching: 2,
      before: () => session(files.take(2).toList(), marked: 2),
    );
    expect(find.text('2 already marked in Earlier'), findsOneWidget);
    expect(find.byType(WButton), findsNothing);
    await tester.tap(find.text('All 10'));
    await settle(tester);
    expect(find.text('2 already marked in Earlier'), findsOneWidget);
    await press(tester, 'Review 8 files');
    expect(await started(tester), uris(files.skip(2)));
    await close(tester);
  });

  testWidgets('a cleanup with another filter never opens unasked', (
    tester,
  ) async {
    Future<void> before() async {
      await session(
        files.take(2).toList(),
        marked: 1,
        key: source.key,
        filter: 'Images',
        filterKey: 'types=images:jpg',
      );
      files = files.sublist(2);
      await db.markFilesAppliedReviewed(files);
    }

    await start(tester, before: before);
    expect(find.byType(ReviewScreen), findsNothing);
    expect(
      find.text('You already reviewed everything that matches your filter now'),
      findsOneWidget,
    );
    await press(tester, 'Review 8 again');
    expect(await started(tester), uris(files));
    await close(tester);
  });

  /// Opens the cleanup in the row that says [text].
  Future<void> openRow(WidgetTester tester, String text) async {
    tester
        .widget<WListRow>(
          find.ancestor(of: find.text(text), matching: find.byType(WListRow)),
        )
        .onTap!();
    await settle(tester);
  }

  testWidgets('files marked elsewhere are left out, and it says where', (
    tester,
  ) async {
    late String earlier;
    await start(
      tester,
      before: () async {
        await session(files.take(4).toList(), marked: 2);
        earlier = appState.sessions.single.id;
        // The same files with their marks, so these are not marks of its own.
        await appState.createSession(
          title: 'Later',
          subtitle: '',
          files: files.take(3).toList(),
        );
      },
    );
    expect(find.byType(ReviewScreen), findsNothing);
    expect(find.text('2 already marked in Earlier'), findsOneWidget);
    expect(find.textContaining('marked in Later'), findsNothing);
    expect(find.text('Review 8 files'), findsOneWidget);
    await openRow(tester, '2 already marked in Earlier');
    expect(
      tester.widget<ReviewScreen>(find.byType(ReviewScreen)).sessionId,
      earlier,
    );
    expect(appState.sessions, hasLength(2));
    await close(tester);
  });

  testWidgets('when everything is marked elsewhere it opens from here', (
    tester,
  ) async {
    await start(tester, before: () => session(files, marked: files.length));
    expect(find.byType(WButton), findsNothing);
    await openRow(tester, '10 already marked in Earlier');
    expect(find.byType(FinalReviewScreen), findsOneWidget);
    await close(tester);
  });
}
