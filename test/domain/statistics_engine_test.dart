import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/domain/models/cleanup_history.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/domain/statistics_engine.dart';

void main() {
  test('statsCategoryKeyForFile separates screenshots from general images', () {
    final shot = FileEntry(
      id: '1',
      uri: 'content://media/external/images/media/1',
      name: 'Screenshot_20261207.png',
      extension: 'png',
      parentName: 'Screenshots',
      parentPath: 'Pictures/Screenshots',
      sizeBytes: 1000,
      modifiedAt: DateTime(2026, 12, 7),
      sourceType: FileSourceType.mediaStore,
      category: FileCategory.images,
      previewCapability: PreviewCapability.image,
      physicalKey: 'Pictures/Screenshots/Screenshot_20261207.png',
    );
    final photo = shot.copyWith(
      id: '2',
      name: 'IMG_0001.jpg',
      parentPath: 'DCIM/Camera',
    );
    final apk = shot.copyWith(
      id: '3',
      name: 'app.apk',
      extension: 'apk',
      category: FileCategory.appPackages,
    );

    expect(statsCategoryKeyForFile(shot), 'screenshots');
    expect(statsCategoryKeyForFile(photo), 'images');
    expect(statsCategoryKeyForFile(apk), 'installers');
  });

  test(
    'buildCleanupStatistics aggregates 7d, 30d, All time, streaks, and pace',
    () {
      final now = DateTime(2026, 12, 7, 18, 0);
      final bToday = HistoryBatch(
        id: 'b1',
        sessionId: 's1',
        title: 'Screenshots',
        sourceKind: CleanupSourceKind.groupCleanup,
        sourceLabel: 'Group cleanup',
        appliedAt: DateTime(2026, 12, 7, 12, 0),
        reviewDurationMs: 120000, // 2 min
        discardedCount: 10,
        trashCount: 8,
        permanentCount: 2,
        movedCount: 4,
        keptCount: 6,
        failedCount: 0,
        freedBytes: 200 * 1024 * 1024,
        movedBytes: 20 * 1024 * 1024,
        isDuplicateBatch: false,
        items: const [
          HistoryItem(
            id: 'i1',
            batchId: 'b1',
            fileName: 'Screenshot_1.png',
            category: 'screenshots',
            sizeBytes: 200 * 1024 * 1024,
            parentFolder: 'Pictures/Screenshots',
            decision: DecisionType.discard,
            deletionMode: DeletionMode.trash,
            succeeded: true,
          ),
          HistoryItem(
            id: 'i2',
            batchId: 'b1',
            fileName: 'Receipt.png',
            category: 'images',
            sizeBytes: 20 * 1024 * 1024,
            parentFolder: 'Pictures/Screenshots',
            decision: DecisionType.move,
            destinationLabel: 'Receipts',
            succeeded: true,
          ),
        ],
      );

      final bYesterday = HistoryBatch(
        id: 'b2',
        sessionId: 's2',
        title: 'Duplicate photos',
        sourceKind: CleanupSourceKind.duplicates,
        sourceLabel: 'Photos scan',
        appliedAt: DateTime(2026, 12, 6, 10, 0),
        reviewDurationMs: 60000, // 1 min
        discardedCount: 5,
        trashCount: 5,
        permanentCount: 0,
        movedCount: 0,
        keptCount: 5,
        failedCount: 0,
        freedBytes: 50 * 1024 * 1024,
        movedBytes: 0,
        isDuplicateBatch: true,
        items: const [
          HistoryItem(
            id: 'i3',
            batchId: 'b2',
            fileName: 'IMG_copy.jpg',
            category: 'images',
            sizeBytes: 50 * 1024 * 1024,
            parentFolder: 'DCIM/Camera',
            decision: DecisionType.discard,
            deletionMode: DeletionMode.trash,
            succeeded: true,
          ),
        ],
      );

      final bOld = HistoryBatch(
        id: 'b3',
        sessionId: 's3',
        title: 'Videos',
        sourceKind: CleanupSourceKind.suggested,
        sourceLabel: 'Suggested cleanup',
        appliedAt: DateTime(2026, 11, 20, 9, 0),
        reviewDurationMs: 0,
        discardedCount: 2,
        trashCount: 2,
        permanentCount: 0,
        movedCount: 0,
        keptCount: 0,
        failedCount: 0,
        freedBytes: 500 * 1024 * 1024,
        movedBytes: 0,
        isDuplicateBatch: false,
        items: const [
          HistoryItem(
            id: 'i4',
            batchId: 'b3',
            fileName: 'clip.mp4',
            category: 'videos',
            sizeBytes: 500 * 1024 * 1024,
            parentFolder: 'DCIM/Camera',
            decision: DecisionType.discard,
            deletionMode: DeletionMode.trash,
            succeeded: true,
          ),
        ],
      );

      final lifetime = LifetimeStatsSnapshot(
        freedBytes: 750 * 1024 * 1024,
        filesSorted: 32,
        discardedCount: 17,
        trashCount: 15,
        permanentCount: 2,
        movedCount: 4,
        movedBytes: 20 * 1024 * 1024,
        keptCount: 11,
        sessionsCompleted: 3,
        duplicatesRemoved: 5,
        duplicateBytesFreed: 50 * 1024 * 1024,
        activeReviewMs: 180000,
        activeDays: const {'2026-12-07', '2026-12-06', '2026-11-20'},
        categoryFreedBytes: const {
          'videos': 500 * 1024 * 1024,
          'screenshots': 200 * 1024 * 1024,
          'images': 50 * 1024 * 1024,
        },
        folderFreedBytes: const {
          'Camera': 550 * 1024 * 1024,
          'Screenshots': 200 * 1024 * 1024,
        },
        destinationMoveCounts: const {'Receipts': 4},
      );

      // 7 days includes bToday and bYesterday only.
      final week = buildCleanupStatistics(
        timeframe: StatsTimeframe.week,
        batches: [bToday, bYesterday, bOld],
        lifetimeStats: lifetime,
        libraryReviewedCount: 68,
        libraryTotalCount: 100,
        now: now,
      );
      expect(week.freedBytes, 250 * 1024 * 1024);
      expect(week.filesSorted, 30);
      expect(week.trashCount, 13);
      expect(week.permanentCount, 2);
      expect(week.duplicatesRemoved, 5);
      expect(week.currentStreakDays, 2);
      expect(week.reviewPacePerMin, 10); // 30 files / 3 min
      expect(week.activityBuckets.length, 7);
      expect(week.libraryReviewedPercent, 68);

      // 30 days includes all 3 batches across 4 weekly buckets.
      final month = buildCleanupStatistics(
        timeframe: StatsTimeframe.month,
        batches: [bToday, bYesterday, bOld],
        lifetimeStats: lifetime,
        libraryReviewedCount: 68,
        libraryTotalCount: 100,
        now: now,
      );
      expect(month.freedBytes, 750 * 1024 * 1024);
      expect(month.activityBuckets.length, 4);

      // All time survives even if batches list was cleared (history cleared, lifetime kept).
      final allAfterClear = buildCleanupStatistics(
        timeframe: StatsTimeframe.allTime,
        batches: const [],
        lifetimeStats: lifetime,
        libraryReviewedCount: 68,
        libraryTotalCount: 100,
        now: now,
      );
      expect(allAfterClear.freedBytes, 750 * 1024 * 1024);
      expect(allAfterClear.filesSorted, 32);
      expect(allAfterClear.categories.first.label, 'Videos');
      expect(allAfterClear.topFolders.first.label, 'Camera');
      expect(allAfterClear.topDestinations.first.label, 'Receipts');
      expect(allAfterClear.activityBuckets.length, 6);
    },
  );

  test('reviewPacePerMin returns null when active review time is zero', () {
    final stats = buildCleanupStatistics(
      timeframe: StatsTimeframe.allTime,
      batches: const [],
      lifetimeStats: const LifetimeStatsSnapshot(
        freedBytes: 1024,
        filesSorted: 5,
        discardedCount: 5,
        sessionsCompleted: 1,
        activeReviewMs: 0,
      ),
      libraryReviewedCount: 0,
      libraryTotalCount: 0,
      now: DateTime(2026, 12, 7),
    );
    expect(stats.reviewPacePerMin, isNull);
  });
}
