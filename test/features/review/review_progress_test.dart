import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/features/home/home_screen.dart';
import 'package:whittle/features/review/review_screen.dart';
import 'package:whittle/features/sessions/sessions_screen.dart';
import 'package:whittle/state/review_controller.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../../support/local_storage_gateway.dart';
import '../../support/temp_dir.dart';
import '../../support/unmount.dart';

/// How an unfinished cleanup shows what is done and what is left.
void main() {
  late Directory tempDir;
  late WhittleDatabase db;
  late WhittleAppState appState;

  /// Ten files: [marked] of them kept, then one skipped.
  Future<void> start(WidgetTester tester, {required int marked}) =>
      tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('whittle_progress_');
        await tempDir.delete(recursive: true);
        final gateway = LocalTestStorageGateway(customRoot: tempDir);
        db = WhittleDatabase(inMemory: true);
        appState = WhittleAppState(database: db, gatewayOverride: gateway);
        await appState.initialize();
        await appState.completeOnboarding();
        await appState.libraryIndex.settled;
        var s = await appState.createSession(
          title: 'Camera',
          subtitle: '',
          files: (await gateway.listAllAccessibleFiles()).take(10).toList(),
        );
        for (var i = 0; i < 10 && i <= marked; i++) {
          s = (await appState.sessionEngine.applyIndividualAction(
            session: s,
            itemIndex: i,
            decision: i < marked ? DecisionType.keep : DecisionType.unmarked,
          )).session;
        }
        await appState.refreshSessions();
      });

  Future<void> open(WidgetTester tester, Widget screen) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: WhittleScope(
          state: appState,
          child: MaterialApp(theme: WTheme.light(), home: screen),
        ),
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> close(WidgetTester tester) async {
    await unmountApp(tester);
    await tester.runAsync(() async {
      await db.close();
      await deleteTempDir(tempDir);
    });
  }

  testWidgets('a reopened review counts everything and hides earlier marks', (
    tester,
  ) async {
    await start(tester, marked: 4);
    await open(
      tester,
      ReviewScreen(
        sessionId: appState.sessions.single.id,
        initialMode: ReviewMode.grid,
      ),
    );
    expect(find.text('4 of 10 (40%)'), findsOneWidget);
    expect(find.text('6 left, 1 skipped'), findsOneWidget);
    expect(find.text('4 marked'), findsOneWidget);

    await tester.tap(find.text('Show 4 reviewed'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Show 4 reviewed'), findsNothing);
    expect(find.text('4 of 10 (40%)'), findsOneWidget);
    await close(tester);
  });

  testWidgets('one at a time says how far it is and brings back marks', (
    tester,
  ) async {
    await start(tester, marked: 4);
    await open(tester, ReviewScreen(sessionId: appState.sessions.single.id));
    expect(find.text('4 of 10 (40%)'), findsOneWidget);

    // It starts the strip, before the files on screen.
    final button = find.bySemanticsLabel('Show 4 reviewed');
    expect(
      tester.getTopRight(button).dx,
      lessThan(
        tester.getTopLeft(find.bySemanticsLabel(RegExp('^Item 1 of 6,'))).dx,
      ),
    );
    await tester.tap(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(button, findsNothing);
    expect(find.bySemanticsLabel(RegExp('^Item [0-9]+ of 10,')), findsWidgets);
    expect(find.text('4 of 10 (40%)'), findsOneWidget);
    await close(tester);
  });

  testWidgets('kept and moved files say so when they are shown', (
    tester,
  ) async {
    await start(tester, marked: 3);
    final id = appState.sessions.single.id;
    await tester.runAsync(() async {
      final items = (await db.loadSession(id))!.items;
      await db.recordDecisionAtomic(
        sessionId: id,
        itemId: items[2].itemId,
        newDecision: DecisionType.move,
        destinationLabel: 'Sorted',
        destinationUri: tempDir.path,
        previousPosition: 0,
        newPosition: 0,
      );
      for (final i in items.take(3)) {
        await db.updateItemExecution(
          itemId: i.itemId,
          status: ExecutionStatus.succeeded,
          applied: true,
          retireUndo: true,
        );
      }
    });
    await open(
      tester,
      ReviewScreen(sessionId: id, initialMode: ReviewMode.grid),
    );
    expect(find.text('Kept'), findsNothing);
    await tester.tap(find.text('Show 3 reviewed'));
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Kept'), findsNWidgets(2));
    expect(find.text('Moved to Sorted'), findsOneWidget);
    expect(find.text('Nothing marked yet'), findsOneWidget);
    await close(tester);
  });

  testWidgets('Home and the list say how far a cleanup is', (tester) async {
    await start(tester, marked: 4);
    await open(tester, const HomeScreen());
    expect(find.text('40%, 4 of 10 reviewed, 1 skipped'), findsOneWidget);

    await open(tester, const SessionsScreen());
    expect(find.textContaining('4 of 10, '), findsOneWidget);
    expect(find.textContaining('to free'), findsNothing);
    await close(tester);
  });

  testWidgets('a fully marked cleanup is ready to check', (tester) async {
    await start(tester, marked: 10);
    await open(tester, const HomeScreen());
    expect(find.text('Ready to check'), findsOneWidget);
    await open(tester, const SessionsScreen());
    expect(find.textContaining('Ready to check, '), findsOneWidget);
    await close(tester);
  });
}
