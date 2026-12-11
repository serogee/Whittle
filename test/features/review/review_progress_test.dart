import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/features/home/home_screen.dart';
import 'package:whittle/features/review/final_review_screen.dart';
import 'package:whittle/features/review/review_screen.dart';
import 'package:whittle/features/sessions/sessions_screen.dart';
import 'package:whittle/state/review_controller.dart';
import 'package:whittle/state/whittle_app_state.dart';
import 'package:whittle/widgets/tab_visibility.dart';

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

  final active = ValueNotifier(true);

  Future<void> open(WidgetTester tester, Widget screen) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: WhittleScope(
          state: appState,
          child: MaterialApp(
            theme: WTheme.light(),
            home: ValueListenableBuilder(
              valueListenable: active,
              builder: (_, value, child) =>
                  AppTabVisibility(isActive: value, child: child!),
              child: screen,
            ),
          ),
        ),
      ),
    );
    Future<void> settle(int times) async {
      for (var i = 0; i < times; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    for (var i = 0; i < 50 && find.byType(Text).evaluate().isEmpty; i++) {
      await settle(1);
    }
    await settle(12);
  }

  /// Switches to another tab and back.
  Future<void> returnToReview(WidgetTester tester) async {
    for (final value in [false, true]) {
      active.value = value;
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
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

  testWidgets('it says when everything is marked', (tester) async {
    await start(tester, marked: 9);
    final id = appState.sessions.single.id;
    for (final mode in ReviewMode.values) {
      // The only file without a mark gets one in another cleanup.
      late CleanupSession other;
      await open(tester, ReviewScreen(sessionId: id, initialMode: mode));
      expect(find.text('9 of 10 (90%)'), findsOneWidget);
      await tester.runAsync(() async {
        final last = (await db.loadSession(id))!.items.last.file;
        other = await appState.createSession(
          title: 'Other',
          subtitle: '',
          files: [last],
        );
        await appState.sessionEngine.cycleGalleryItem(other, 0);
      });
      await returnToReview(tester);
      expect(find.text('Everything is marked'), findsOneWidget);
      expect(find.text('10 of 10 (100%)'), findsOneWidget);
      expect(find.text('1 file was marked in Other'), findsOneWidget);
      await tester.tap(find.text('Show 10 reviewed'));
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('Everything is marked'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => appState.finishSession(other.id));
    }
    await close(tester);
  });

  testWidgets('from there the changes can be checked', (tester) async {
    await start(tester, marked: 9);
    final id = appState.sessions.single.id;
    await tester.runAsync(() async {
      final last = (await db.loadSession(id))!.items.last.file;
      await File(last.uri).delete();
    });
    await open(tester, ReviewScreen(sessionId: id));
    await tester.tap(find.text('Check and apply'));
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(FinalReviewScreen), findsOneWidget);
    // Coming back shows the marks.
    await tester.binding.handlePopRoute();
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Everything is marked'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('^Item 1 of 9,')), findsOneWidget);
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
    expect(find.textContaining('4 of 10, 1 skipped, '), findsOneWidget);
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

  testWidgets('files that were skipped or failed show in every status', (
    tester,
  ) async {
    await start(tester, marked: 9);
    SessionSummary summary() => appState.sessions.single;
    Future<void> fail(int count) async {
      final items = (await db.loadSession(summary().id))!.items;
      for (final i in items.take(count)) {
        await db.updateItemExecution(
          itemId: i.itemId,
          status: ExecutionStatus.failed,
          lastError: 'No',
        );
      }
      await appState.refreshSessions();
    }

    expect(summary().statusLabel, '90%, 1 skipped');
    expect(SessionSummary.statusOf([summary()]), '9 of 10, 1 skipped');
    await tester.runAsync(() => fail(1));
    expect(summary().statusLabel, '90%, 1 skipped, 1 needs a look');

    await tester.runAsync(() async {
      final last = (await db.loadSession(summary().id))!;
      await appState.sessionEngine.cycleGalleryItem(last, 9);
      await fail(3);
    });
    expect(summary().statusLabel, '3 need a look');
    await open(tester, const HomeScreen());
    expect(find.textContaining('3 need a look'), findsOneWidget);
    expect(find.text('Ready to check'), findsNothing);
    await open(tester, const SessionsScreen());
    expect(find.textContaining('3 need a look, '), findsOneWidget);
    await close(tester);
  });
}
