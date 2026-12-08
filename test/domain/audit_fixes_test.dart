import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:whittle/data/storage_gateway.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/domain/models/cleanup_history.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/domain/session_engine.dart';
import 'package:whittle/domain/statistics_engine.dart';
import 'package:whittle/features/history/history_screen.dart';
import 'package:whittle/features/review/final_review_screen.dart';
import 'package:whittle/features/review/review_screen.dart';
import 'package:whittle/features/shell/app_shell.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../support/local_storage_gateway.dart';
import '../support/scripted_gateway.dart';

FileEntry _sampleFile(String name, {int sizeBytes = 4096}) {
  final uri = '/storage/emulated/0/Downloads/$name';
  return FileEntry(
    id: uri,
    uri: uri,
    physicalKey: uri.toLowerCase(),
    name: name,
    extension: name.contains('.') ? name.split('.').last : '',
    parentPath: 'Internal Storage/Downloads',
    parentName: 'Downloads',
    sizeBytes: sizeBytes,
    modifiedAt: DateTime(2026, 12, 7, 10, 0),
    category: FileCategory.images,
    previewCapability: PreviewCapability.image,
    sourceType: FileSourceType.directFile,
  );
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('Fix 1: Legacy sample cleanup on v7 -> v8 migration and startup', () {
    test('v7 -> v8 migration removes preset_demo_* folders, sample Study preset, and sample sessions while preserving real data', () async {
      final dir = await Directory.systemTemp.createTemp('whittle_mig_v8_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final path = p.join(dir.path, 'whittle_v7.db');
      final v7 = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 7,
          onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
          onCreate: (db, _) => WhittleDatabase.createV7SchemaForTest(db),
        ),
      );

      // Seed General preset with 1 legacy demo folder and 1 real user folder.
      await v7.insert('quick_move_presets', {
        'id': QuickMovePreset.defaultPresetId,
        'name': 'General',
        'sort_order': 0,
      });
      await v7.insert('quick_move_folders', {
        'id': 'preset_demo_0',
        'preset_id': QuickMovePreset.defaultPresetId,
        'label': 'Receipts',
        'uri': '/data/user/0/dev.whittle.whittle/files/whittle_demo_storage/Receipts',
        'display_path': 'Demo Storage/Receipts',
        'visible_in_review': 1,
        'sort_order': 0,
      });
      await v7.insert('quick_move_folders', {
        'id': 'real_folder_1',
        'preset_id': QuickMovePreset.defaultPresetId,
        'label': 'Invoices',
        'uri': '/storage/emulated/0/Documents/Invoices',
        'display_path': 'Internal Storage/Documents/Invoices',
        'visible_in_review': 1,
        'sort_order': 1,
      });

      // Seed legacy Study preset with demo folder and active setting pointing to it.
      await v7.insert('quick_move_presets', {
        'id': 'preset_group_study',
        'name': 'Study',
        'sort_order': 1,
      });
      await v7.insert('quick_move_folders', {
        'id': 'preset_demo_study_0',
        'preset_id': 'preset_group_study',
        'label': 'Study Notes',
        'uri': '/data/user/0/dev.whittle.whittle/files/whittle_demo_storage/Study Notes',
        'display_path': 'Demo Storage/Study Notes',
        'visible_in_review': 1,
        'sort_order': 0,
      });
      await v7.insert('settings', {
        'key': 'active_quick_move_preset_id',
        'value': 'preset_group_study',
      });
      await v7.insert('settings', {'key': 'demo_mode', 'value': 'true'});

      // Seed 1 sample session and 1 real session.
      final nowMs = DateTime(2026, 12, 7).millisecondsSinceEpoch;
      await v7.insert('sessions', {
        'id': 'sess_sample',
        'title': 'Sample Downloads',
        'subtitle': '2 files',
        'created_at': nowMs,
        'updated_at': nowMs,
        'current_index': 0,
        'kind': 'sample',
      });
      await v7.insert('session_items', {
        'item_id': 'sess_sample_0',
        'session_id': 'sess_sample',
        'order_index': 0,
        'file_json': jsonEncode(_sampleFile('demo.jpg').toJson()),
        'decision': 'unmarked',
        'size_bytes': 1024,
      });
      await v7.insert('sessions', {
        'id': 'sess_real',
        'title': 'Real Downloads',
        'subtitle': '1 file',
        'created_at': nowMs,
        'updated_at': nowMs,
        'current_index': 0,
        'kind': 'real',
        'active_review_ms': 30000,
      });
      await v7.insert('session_items', {
        'item_id': 'sess_real_0',
        'session_id': 'sess_real',
        'order_index': 0,
        'file_json': jsonEncode(_sampleFile('real.jpg').toJson()),
        'decision': 'unmarked',
        'size_bytes': 4096,
      });
      await v7.close();

      // Re-open with WhittleDatabase to trigger v7 -> v8 migration.
      final db = WhittleDatabase(pathOverride: path);
      final presets = await db.loadQuickMovePresets();
      expect(
        presets.map((p) => p.id),
        equals([QuickMovePreset.defaultPresetId]),
      );
      expect(
        presets.single.folders.map((f) => f.id),
        equals(['real_folder_1']),
      );

      final settings = await db.loadSettings();
      expect(settings.activeQuickMovePresetId, isNull);
      expect(await db.loadSetting('demo_mode'), isNull);

      expect(await db.loadSession('sess_sample'), isNull);
      expect(await db.loadSession('sess_real'), isNotNull);
      await db.close();
    });

    test(
      'cleanupLegacyDemoStorage deletes whittle_demo_storage folder at startup',
      () async {
        final supportDir = await Directory.systemTemp.createTemp(
          'whittle_sup_',
        );
        addTearDown(() async {
          if (await supportDir.exists()) {
            await supportDir.delete(recursive: true);
          }
        });
        final legacy = Directory(
          p.join(supportDir.path, 'whittle_demo_storage'),
        );
        final receipts = Directory(p.join(legacy.path, 'Receipts'));
        await receipts.create(recursive: true);
        await File(p.join(receipts.path, 'sample.txt')).writeAsString('old');

        expect(
          await WhittleAppState.cleanupLegacyDemoStorage(
            supportDirOverride: supportDir,
          ),
          isTrue,
        );
        expect(await legacy.exists(), isFalse);
        expect(
          await WhittleAppState.cleanupLegacyDemoStorage(
            supportDirOverride: supportDir,
          ),
          isFalse,
        );
      },
    );
  });

  group('Fixes 2 & 3: Multi-pass Apply review time and session completion', () {
    test('Retry / two-pass Apply counts review duration delta only and counts completed session once', () async {
      final dir = await Directory.systemTemp.createTemp('whittle_multipass_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      await dir.delete(recursive: true);

      final db = WhittleDatabase(inMemory: true);
      addTearDown(db.close);

      final gateway = ScriptedGateway(customRoot: dir);
      await gateway.initialize();
      final allFiles = await gateway.listAllAccessibleFiles();
      final f1 = allFiles[0];
      final f2 = allFiles[1];
      gateway.outcomeOverride[f2.name] = FileOpOutcome.failed;

      final engine = SessionEngine(db: db, gateway: gateway);
      var session = await db.createSession(
        id: 'sess_multipass',
        title: 'Downloads',
        subtitle: '2 files',
        files: [f1, f2],
        sourceKind: CleanupSourceKind.files.name,
        sourceLabel: 'Files browser',
      );

      // User spends 60s reviewing and marks both files to discard.
      await db.addSessionReviewDuration(session.id, 60000);
      session = (await engine.applyIndividualAction(
        session: session,
        itemIndex: 0,
        decision: DecisionType.discard,
      )).session;
      session = (await engine.applyIndividualAction(
        session: session,
        itemIndex: 1,
        decision: DecisionType.discard,
      )).session;

      // Pass 1: f1 succeeds, f2 fails -> session is NOT finished yet.
      final pass1 = await engine.applyChanges(
        session: session,
        deletionPreference: DeletionPreference.trashWhenAvailable,
        confirmedPermanentFallbackIds: const {},
      );
      expect(pass1.summary.succeededCount, 1);
      expect(pass1.summary.failedCount, 1);

      var lifetime = await db.loadLifetimeStats();
      expect(lifetime.activeReviewMs, 60000);
      expect(lifetime.sessionsCompleted, 0);
      expect(lifetime.freedBytes, f1.sizeBytes);

      // User spends 15s more reviewing and retries f2 -> succeeds, finishing session.
      await db.addSessionReviewDuration(session.id, 15000);
      gateway.outcomeOverride.remove(f2.name);
      final pass2 = await engine.applyChanges(
        session: pass1.session,
        deletionPreference: DeletionPreference.trashWhenAvailable,
        confirmedPermanentFallbackIds: const {},
      );
      expect(pass2.summary.succeededCount, 1);
      expect(pass2.summary.failedCount, 0);

      lifetime = await db.loadLifetimeStats();
      expect(lifetime.activeReviewMs, 75000); // 60s + 15s, NOT 60s + 75s
      expect(lifetime.sessionsCompleted, 1); // Counted once on completion
      expect(lifetime.freedBytes, f1.sizeBytes + f2.sizeBytes);

      final batches = await db.loadHistoryBatches();
      expect(batches, hasLength(2));
      final durations = batches.map((b) => b.reviewDurationMs).toList();
      expect(durations, containsAll([60000, 15000]));
      expect(batches.where((b) => b.sessionCompleted), hasLength(1));

      final weekStats = buildCleanupStatistics(
        timeframe: StatsTimeframe.week,
        batches: batches,
        lifetimeStats: lifetime,
        libraryReviewedCount: 2,
        libraryTotalCount: 2,
      );
      expect(weekStats.sessionsCompleted, 1);
      expect(weekStats.avgFreedPerSessionBytes, f1.sizeBytes + f2.sizeBytes);
    });
  });

  group('Fix 4: History Open folder uses saved display path, not raw content://', () {
    test('formatFolderDisplayPath converts SAF tree URIs cleanly', () {
      expect(
        formatFolderDisplayPath(
          'content://com.android.externalstorage.documents/tree/primary%3AReceipts%2F2026',
          fallbackLabel: '2026',
        ),
        'Internal Storage/Receipts/2026',
      );
      expect(
        formatFolderDisplayPath(
          'content://com.android.externalstorage.documents/tree/1234-5678%3APhotos',
          fallbackLabel: 'Photos',
        ),
        '1234-5678/Photos',
      );
      expect(
        formatFolderDisplayPath('/storage/emulated/0/Documents'),
        'Internal Storage/Documents',
      );
    });

    testWidgets(
      'HistoryBatchDetailScreen opens folder with saved displayPath instead of content://',
      (WidgetTester tester) async {
        late Directory tempDir;
        late WhittleDatabase db;
        late WhittleAppState appState;

        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp('whittle_hist_uri_');
          await tempDir.delete(recursive: true);
          final gateway = LocalTestStorageGateway(customRoot: tempDir);
          db = WhittleDatabase(inMemory: true);
          appState = WhittleAppState(database: db, gatewayOverride: gateway);
          await appState.initialize();
          await appState.libraryIndex.settled;
        });

        const safUri =
            'content://com.android.externalstorage.documents/tree/primary%3AReceipts';
        final batch = HistoryBatch(
          id: 'hist_saf_1',
          sessionId: 'sess_saf_1',
          title: 'Downloads',
          sourceKind: CleanupSourceKind.files,
          sourceLabel: 'Files browser',
          appliedAt: DateTime(2026, 12, 7, 12, 0),
          reviewDurationMs: 10000,
          discardedCount: 0,
          trashCount: 0,
          permanentCount: 0,
          movedCount: 1,
          keptCount: 0,
          failedCount: 0,
          freedBytes: 0,
          movedBytes: 4096,
          isDuplicateBatch: false,
          items: const [
            HistoryItem(
              id: 'hist_saf_1_0',
              batchId: 'hist_saf_1',
              fileName: 'coffee.jpg',
              category: 'images',
              sizeBytes: 4096,
              parentFolder: 'Internal Storage/Downloads',
              decision: DecisionType.move,
              destinationLabel: 'Receipts',
              destinationUri: safUri,
              succeeded: true,
            ),
          ],
        );

        String? openedDisplayPath;
        await tester.pumpWidget(
          WhittleScope(
            state: appState,
            child: MaterialApp(
              theme: WTheme.light(),
              home: AppShellScope(
                controller: AppShellController(
                  openDrawer: () {},
                  openGroupCleanup: () {},
                  openFiles: () {},
                  openFolderLocation:
                      ({
                        required String uri,
                        required String title,
                        required String displayPath,
                      }) {
                        openedDisplayPath = displayPath;
                      },
                  openDuplicates: () {},
                  openSessions: () {},
                  openStatistics: () {},
                  openHistory: () {},
                  openReview: (_, _, {startInIndividual = false}) {},
                  setIndividualReviewActive: (_) {},
                ),
                child: HistoryBatchDetailScreen(batch: batch),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open folder'));
        await tester.pump();
        expect(openedDisplayPath, 'Internal Storage/Receipts');
        expect(openedDisplayPath, isNot(startsWith('content://')));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          await db.close();
          try {
            if (await tempDir.exists()) await tempDir.delete(recursive: true);
          } on FileSystemException {
            // Ignore transient Windows file handle locks during teardown.
          }
        });
      },
    );
  });

  group(
    'Fix 5: ReviewScreen pauses under Final Review and enforces idle cutoff',
    () {
      testWidgets(
        'app resume while Final Review is open does not accumulate ReviewScreen time',
        (WidgetTester tester) async {
          late Directory tempDir;
          late WhittleDatabase db;
          late WhittleAppState appState;
          late CleanupSession session;

          await tester.runAsync(() async {
            tempDir = await Directory.systemTemp.createTemp(
              'whittle_rev_timer_',
            );
            await tempDir.delete(recursive: true);
            final gateway = LocalTestStorageGateway(customRoot: tempDir);
            db = WhittleDatabase(inMemory: true);
            appState = WhittleAppState(database: db, gatewayOverride: gateway);
            await appState.initialize();
            await appState.libraryIndex.settled;
            final files = await gateway.listAllAccessibleFiles();
            session = await appState.createSession(
              title: 'Timer check',
              subtitle: '2 files',
              files: files.take(2).toList(),
            );
            await appState.sessionEngine.applyIndividualAction(
              session: session,
              itemIndex: 0,
              decision: DecisionType.discard,
            );
          });

          await tester.pumpWidget(
            WhittleScope(
              state: appState,
              child: MaterialApp(
                theme: WTheme.light(),
                home: ReviewScreen(
                  sessionId: session.id,
                  idleTimeout: const Duration(milliseconds: 80),
                ),
              ),
            ),
          );
          for (
            var i = 0;
            i < 30 && find.text('Proceed (1)').evaluate().isEmpty;
            i++
          ) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 50)),
            );
            await tester.pump();
          }
          expect(find.text('Proceed (1)'), findsOneWidget);

          // Open Final Review (covers ReviewScreen).
          await tester.tap(find.text('Proceed (1)'));
          for (
            var i = 0;
            i < 20 && find.byType(FinalReviewScreen).evaluate().isEmpty;
            i++
          ) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 50)),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(find.byType(FinalReviewScreen), findsOneWidget);

          final afterOpenFinal = (await tester.runAsync(
            () => db.loadSession(session.id),
          ))!.activeReviewMs;

          // Simulate Android Trash dialog pausing and resuming the app while on Final Review.
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.paused,
          );
          await tester.pump();
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await tester.pump();
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 200)),
          );
          await tester.pump();

          // Unmount while Final Review is still on top so any wrongly-restarted
          // ReviewScreen timer would flush now.
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );

          final afterResume = (await tester.runAsync(
            () => db.loadSession(session.id),
          ))!.activeReviewMs;
          // ReviewScreen must NOT have counted ANY time while Final Review was on top.
          expect(afterResume, equals(afterOpenFinal));

          await tester.runAsync(() async {
            await db.close();
            try {
              if (await tempDir.exists()) await tempDir.delete(recursive: true);
            } on FileSystemException {
              // Ignore transient Windows file handle locks during teardown.
            }
          });
        },
      );

      testWidgets(
        'idle cutoff caps review duration when ReviewScreen is left open without interaction',
        (WidgetTester tester) async {
          late Directory tempDir;
          late WhittleDatabase db;
          late WhittleAppState appState;
          late CleanupSession session;

          await tester.runAsync(() async {
            tempDir = await Directory.systemTemp.createTemp(
              'whittle_rev_idle_',
            );
            await tempDir.delete(recursive: true);
            final gateway = LocalTestStorageGateway(customRoot: tempDir);
            db = WhittleDatabase(inMemory: true);
            appState = WhittleAppState(database: db, gatewayOverride: gateway);
            await appState.initialize();
            await appState.libraryIndex.settled;
            final files = await gateway.listAllAccessibleFiles();
            session = await appState.createSession(
              title: 'Idle check',
              subtitle: '2 files',
              files: files.take(2).toList(),
            );
          });

          await tester.pumpWidget(
            WhittleScope(
              state: appState,
              child: MaterialApp(
                theme: WTheme.light(),
                home: ReviewScreen(
                  sessionId: session.id,
                  idleTimeout: const Duration(milliseconds: 60),
                ),
              ),
            ),
          );
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 300)),
          );
          await tester.pump(const Duration(milliseconds: 100));
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)),
          );

          final recordedMs = (await tester.runAsync(
            () => db.loadSession(session.id),
          ))!.activeReviewMs;
          // Even after 300ms wall-clock idle, recorded time is capped near the 60ms cutoff.
          expect(recordedMs, lessThanOrEqualTo(110));

          await tester.runAsync(() async {
            await db.close();
            try {
              if (await tempDir.exists()) await tempDir.delete(recursive: true);
            } on FileSystemException {
              // Ignore transient Windows file handle locks during teardown.
            }
          });
        },
      );
    },
  );

  group('Fix 6: Clear history preserves All-time monthly activity chart', () {
    test('clearing history without resetting lifetime stats keeps All-time monthly chart populated', () async {
      final db = WhittleDatabase(inMemory: true);
      addTearDown(db.close);

      final now = DateTime(2026, 12, 7, 14, 0);
      final batch = HistoryBatch(
        id: 'hist_monthly_1',
        sessionId: 'sess_monthly_1',
        title: 'Screenshots',
        sourceKind: CleanupSourceKind.suggested,
        sourceLabel: 'Suggested cleanup',
        appliedAt: now,
        reviewDurationMs: 25000,
        discardedCount: 3,
        trashCount: 3,
        permanentCount: 0,
        movedCount: 0,
        keptCount: 0,
        failedCount: 0,
        freedBytes: 15 * 1024 * 1024,
        movedBytes: 0,
        isDuplicateBatch: false,
        sessionCompleted: true,
      );
      await db.recordAppliedBatchAtomic(batch, const []);

      // Clear history log, keeping lifetime totals.
      await db.clearHistory(resetLifetimeStats: false);
      final remainingBatches = await db.loadHistoryBatches();
      expect(remainingBatches, isEmpty);

      final lifetime = await db.loadLifetimeStats();
      final allTime = buildCleanupStatistics(
        timeframe: StatsTimeframe.allTime,
        batches: remainingBatches,
        lifetimeStats: lifetime,
        libraryReviewedCount: 3,
        libraryTotalCount: 10,
        now: now,
      );
      expect(allTime.freedBytes, 15 * 1024 * 1024);
      expect(allTime.activityBuckets.last.label, 'Dec');
      expect(allTime.activityBuckets.last.freedBytes, 15 * 1024 * 1024);
      expect(allTime.activityBuckets.last.filesSorted, 3);

      // Clearing WITH reset zeroes both totals and monthly chart.
      await db.clearHistory(resetLifetimeStats: true);
      final resetLifetime = await db.loadLifetimeStats();
      final resetStats = buildCleanupStatistics(
        timeframe: StatsTimeframe.allTime,
        batches: const [],
        lifetimeStats: resetLifetime,
        libraryReviewedCount: 0,
        libraryTotalCount: 10,
        now: now,
      );
      expect(resetStats.freedBytes, 0);
      expect(
        resetStats.activityBuckets.every((b) => b.freedBytes == 0),
        isTrue,
      );
    });
  });
}
