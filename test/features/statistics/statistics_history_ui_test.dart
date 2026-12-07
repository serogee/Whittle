import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/app.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/domain/models/cleanup_history.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/features/history/history_screen.dart';
import 'package:whittle/features/statistics/statistics_screen.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../../support/local_storage_gateway.dart';

void main() {
  testWidgets(
    'StatisticsScreen and HistoryScreen reflect real applied batches, filter/detail, and clear safely',
    (WidgetTester tester) async {
      late Directory tempDir;
      late WhittleDatabase db;
      late LocalTestStorageGateway gateway;
      late WhittleAppState appState;

      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('whittle_stats_ui_');
        await tempDir.delete(recursive: true);
        gateway = LocalTestStorageGateway(customRoot: tempDir);
        db = WhittleDatabase(inMemory: true);
        appState = WhittleAppState(database: db, gatewayOverride: gateway);
        await appState.initialize();
        await gateway.seedTestPresets(appState);
        await appState.completeOnboarding();
        await appState.libraryIndex.load();

        // Apply a real session with Discard, Move, and Keep decisions so
        // SessionEngine records a genuine HistoryBatch + LifetimeStatsSnapshot.
        final files = (await gateway.listAllAccessibleFiles())
            .where((f) => f.previewCapability == PreviewCapability.image)
            .take(3)
            .toList();
        final session = await appState.createSession(
          title: 'Screenshots',
          subtitle: '${files.length} files',
          files: files,
          sourceKind: CleanupSourceKind.groupCleanup,
          sourceLabel: 'Group cleanup',
        );
        await db.addSessionReviewDuration(session.id, 60000);
        final preset = appState.visibleMovePresets.first;
        await db.recordDecisionAtomic(
          sessionId: session.id,
          previousItem: session.items[0],
          newDecision: DecisionType.discard,
          previousPosition: 0,
          newPosition: 1,
        );
        await db.recordDecisionAtomic(
          sessionId: session.id,
          previousItem: session.items[1],
          newDecision: DecisionType.move,
          destinationPresetId: preset.id,
          destinationLabel: preset.label,
          destinationUri: preset.uri,
          previousPosition: 1,
          newPosition: 2,
        );
        await db.recordDecisionAtomic(
          sessionId: session.id,
          previousItem: session.items[2],
          newDecision: DecisionType.keep,
          previousPosition: 2,
          newPosition: 2,
        );
        final reloaded = (await db.loadSession(session.id))!;
        final applied = await appState.sessionEngine.applyChanges(
          session: reloaded,
          deletionPreference: DeletionPreference.trashWhenAvailable,
          confirmedPermanentFallbackIds: {session.items[0].itemId},
        );
        await appState.afterApply(applied.session);
      });

      Future<void> settle() async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 250));
      }

      Future<void> waitFor(Finder finder, {int maxSteps = 20}) async {
        for (var i = 0; i < maxSteps && finder.evaluate().isEmpty; i++) {
          await settle();
        }
      }

      // 1. Open Statistics & History inside AppShell via drawer.
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: WhittleApp(appState: appState),
        ),
      );
      await waitFor(find.byTooltip('Navigation menu'));

      await tester.tap(find.byTooltip('Navigation menu').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.text('Statistics').last);
      await waitFor(find.text('Space freed'));

      expect(appState.activeWorkspaceTab.kind, WorkspaceTabKind.statistics);
      expect(find.text('Space freed'), findsOneWidget);
      expect(find.text('Files sorted'), findsOneWidget);
      expect(find.text('DECISIONS'), findsOneWidget);
      expect(find.text('Tap a bar'), findsOneWidget);

      // Switch timeframe to 7 days.
      final seg = find.byType(WSegmented<StatsTimeframe>);
      tester
          .widget<WSegmented<StatsTimeframe>>(seg)
          .onChanged
          ?.call(StatsTimeframe.week);
      await settle();
      expect(find.text('SPACE FREED THIS WEEK'), findsOneWidget);

      // Jump to History via "View history".
      await tester.tap(find.text('View history'));
      await waitFor(find.text('1 discarded'));
      expect(appState.activeWorkspaceTab.kind, WorkspaceTabKind.history);
      expect(find.text('Screenshots'), findsWidgets);
      expect(find.text('1 discarded'), findsOneWidget);
      expect(find.text('1 moved'), findsOneWidget);
      expect(find.text('1 kept'), findsOneWidget);

      // Filter by "Had issues" shows empty filtered state, then Reset returns it.
      await tester.tap(find.text('Had issues'));
      await settle();
      expect(find.text('No matching history.'), findsOneWidget);
      await tester.tap(find.text('Reset filters'));
      await settle();
      expect(find.text('1 discarded'), findsOneWidget);

      // Open batch audit detail.
      await tester.tap(find.text('1 discarded'));
      await waitFor(find.text('Space freed in this batch'));
      expect(find.text('Space freed in this batch'), findsOneWidget);
      expect(find.text('MOVED TO FOLDERS'), findsOneWidget);
      expect(find.text('KEPT'), findsOneWidget);
      await tester.tap(find.byTooltip('Back to history'));
      await settle();

      // Clear history without resetting lifetime stats.
      await tester.tap(find.text('Clear'));
      await waitFor(find.text('Clear history?'));
      expect(find.text('Clear history?'), findsOneWidget);
      final clearBtn = find.ancestor(
        of: find.text('Clear history'),
        matching: find.byType(WButton),
      );
      tester.widget<WButton>(clearBtn.first).onPressed?.call();
      await waitFor(find.textContaining('No history yet'));

      expect(find.textContaining('No history yet'), findsOneWidget);
      // Lifetime stats survived!
      expect(appState.lifetimeStats.filesSorted, 3);
      expect(appState.lifetimeStats.freedBytes, greaterThan(0));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await db.close();
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
    },
  );

  testWidgets('StatisticsScreen shows calm empty state before first apply', (
    WidgetTester tester,
  ) async {
    late Directory tempDir;
    late WhittleDatabase db;
    late WhittleAppState appState;

    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('whittle_stats_empty_');
      await tempDir.delete(recursive: true);
      final gateway = LocalTestStorageGateway(customRoot: tempDir);
      db = WhittleDatabase(inMemory: true);
      appState = WhittleAppState(database: db, gatewayOverride: gateway);
      await appState.initialize();
      await appState.completeOnboarding();
      await appState.libraryIndex.load();
    });

    await tester.pumpWidget(
      WhittleScope(
        state: appState,
        child: MaterialApp(
          theme: WTheme.light(),
          home: const StatisticsScreen(),
        ),
      ),
    );
    for (
      var i = 0;
      i < 20 &&
          find.textContaining('No cleanups applied yet').evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 250));
    }

    expect(find.textContaining('No cleanups applied yet'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await db.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });
  });

  testWidgets('HistoryScreen renders standalone without shell', (
    WidgetTester tester,
  ) async {
    late Directory tempDir;
    late WhittleDatabase db;
    late WhittleAppState appState;

    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('whittle_hist_empty_');
      await tempDir.delete(recursive: true);
      final gateway = LocalTestStorageGateway(customRoot: tempDir);
      db = WhittleDatabase(inMemory: true);
      appState = WhittleAppState(database: db, gatewayOverride: gateway);
      await appState.initialize();
      await appState.completeOnboarding();
      await appState.libraryIndex.settled;
    });

    await tester.pumpWidget(
      WhittleScope(
        state: appState,
        child: MaterialApp(theme: WTheme.light(), home: const HistoryScreen()),
      ),
    );
    for (
      var i = 0;
      i < 20 && find.textContaining('No history yet').evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 250));
    }

    expect(find.text('History'), findsOneWidget);
    expect(find.textContaining('No history yet'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await db.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });
  });
}
