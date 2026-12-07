import 'package:flutter/foundation.dart';

import 'cleanup_session.dart';
import 'file_entry.dart';

enum CleanupSourceKind {
  suggested('Suggested cleanup'),
  groupCleanup('Group cleanup'),
  files('Files browser'),
  duplicates('Duplicate files'),
  session('Cleanup');

  const CleanupSourceKind(this.defaultLabel);
  final String defaultLabel;

  static CleanupSourceKind fromName(String? value) {
    if (value == null) return CleanupSourceKind.session;
    return CleanupSourceKind.values.firstWhere(
      (e) => e.name == value,
      orElse: () => CleanupSourceKind.session,
    );
  }
}

/// Actual deletion path executed for a discarded file.
enum DeletionMode {
  trash('Trash'),
  permanent('Permanent');

  const DeletionMode(this.label);
  final String label;

  static DeletionMode? fromName(String? value) {
    if (value == null || value.isEmpty) return null;
    for (final mode in DeletionMode.values) {
      if (mode.name == value) return mode;
    }
    return null;
  }
}

enum BatchDeletionMode {
  trash('Trash'),
  permanent('Permanent'),
  mixed('Mixed'),
  none('');

  const BatchDeletionMode(this.label);
  final String label;
}

enum StatsTimeframe {
  week('7 days'),
  month('30 days'),
  allTime('All time');

  const StatsTimeframe(this.label);
  final String label;
}

enum HistoryFilter {
  all('All'),
  discard('Discarded'),
  move('Moved'),
  keep('Kept'),
  issues('Had issues');

  const HistoryFilter(this.label);
  final String label;
}

/// Stats bucket key used for "Space freed by file type".
/// Splits screenshots out from general images to match Suggested cleanups.
String statsCategoryKeyForFile(FileEntry file) {
  final path = file.parentPath.toLowerCase();
  final name = file.name.toLowerCase();
  if ((file.category == FileCategory.images ||
          file.category == FileCategory.animatedImages) &&
      (path.contains('screenshot') || name.startsWith('screenshot'))) {
    return 'screenshots';
  }
  return switch (file.category) {
    FileCategory.videos => 'videos',
    FileCategory.images || FileCategory.animatedImages => 'images',
    FileCategory.archives || FileCategory.diskImages => 'archives',
    FileCategory.appPackages => 'installers',
    FileCategory.documents ||
    FileCategory.spreadsheets ||
    FileCategory.presentations ||
    FileCategory.plainText ||
    FileCategory.codeAndText ||
    FileCategory.ebooks ||
    FileCategory.subtitles => 'documents',
    FileCategory.audio => 'audio',
    FileCategory.fonts ||
    FileCategory.databases ||
    FileCategory.backups ||
    FileCategory.temporary ||
    FileCategory.other => 'other',
  };
}

String statsCategoryLabel(String key) => switch (key) {
  'videos' => 'Videos',
  'screenshots' => 'Screenshots',
  'images' => 'Images',
  'archives' => 'Archives',
  'installers' => 'Installers (APK)',
  'documents' => 'Documents',
  'audio' => 'Audio',
  _ => 'Other',
};

/// Human-friendly folder leaf name from a file's `parentPath`.
String folderBucketName(String parentPath) {
  final normalized = parentPath.replaceAll('\\', '/').trim();
  if (normalized.isEmpty) return 'Storage';
  final parts = normalized.split('/').where((s) => s.isNotEmpty).toList();
  if (parts.isEmpty) return 'Storage';
  return parts.last;
}

/// Calendar day key (`YYYY-MM-DD`) in local time for active-day & streak stats.
String localDayKey(DateTime dt) {
  final local = dt.toLocal();
  final y = local.year.toString().padLeft(4, '0');
  final m = local.month.toString().padLeft(2, '0');
  final d = local.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

@immutable
class HistoryItem {
  const HistoryItem({
    required this.id,
    required this.batchId,
    required this.fileName,
    required this.category,
    required this.sizeBytes,
    required this.parentFolder,
    required this.decision,
    this.deletionMode,
    this.destinationLabel,
    this.destinationUri,
    required this.succeeded,
    this.errorMessage,
  });

  final String id;
  final String batchId;
  final String fileName;
  final String category;
  final int sizeBytes;
  final String parentFolder;
  final DecisionType decision;
  final DeletionMode? deletionMode;
  final String? destinationLabel;
  final String? destinationUri;
  final bool succeeded;
  final String? errorMessage;
}

@immutable
class HistoryBatch {
  const HistoryBatch({
    required this.id,
    required this.sessionId,
    required this.title,
    required this.sourceKind,
    required this.sourceLabel,
    required this.appliedAt,
    required this.reviewDurationMs,
    required this.discardedCount,
    required this.trashCount,
    required this.permanentCount,
    required this.movedCount,
    required this.keptCount,
    required this.failedCount,
    required this.freedBytes,
    required this.movedBytes,
    required this.isDuplicateBatch,
    this.items = const [],
  });

  final String id;
  final String sessionId;
  final String title;
  final CleanupSourceKind sourceKind;
  final String sourceLabel;
  final DateTime appliedAt;
  final int reviewDurationMs;
  final int discardedCount;
  final int trashCount;
  final int permanentCount;
  final int movedCount;
  final int keptCount;
  final int failedCount;
  final int freedBytes;
  final int movedBytes;
  final bool isDuplicateBatch;
  final List<HistoryItem> items;

  int get appliedCount => discardedCount + movedCount + keptCount;

  BatchDeletionMode get deletionMode {
    if (trashCount > 0 && permanentCount > 0) return BatchDeletionMode.mixed;
    if (trashCount > 0) return BatchDeletionMode.trash;
    if (permanentCount > 0) return BatchDeletionMode.permanent;
    return BatchDeletionMode.none;
  }

  HistoryBatch copyWith({List<HistoryItem>? items}) {
    return HistoryBatch(
      id: id,
      sessionId: sessionId,
      title: title,
      sourceKind: sourceKind,
      sourceLabel: sourceLabel,
      appliedAt: appliedAt,
      reviewDurationMs: reviewDurationMs,
      discardedCount: discardedCount,
      trashCount: trashCount,
      permanentCount: permanentCount,
      movedCount: movedCount,
      keptCount: keptCount,
      failedCount: failedCount,
      freedBytes: freedBytes,
      movedBytes: movedBytes,
      isDuplicateBatch: isDuplicateBatch,
      items: items ?? this.items,
    );
  }
}

@immutable
class LifetimeStatsSnapshot {
  const LifetimeStatsSnapshot({
    this.freedBytes = 0,
    this.filesSorted = 0,
    this.discardedCount = 0,
    this.trashCount = 0,
    this.permanentCount = 0,
    this.movedCount = 0,
    this.movedBytes = 0,
    this.keptCount = 0,
    this.sessionsCompleted = 0,
    this.duplicatesRemoved = 0,
    this.duplicateBytesFreed = 0,
    this.activeReviewMs = 0,
    this.activeDays = const {},
    this.categoryFreedBytes = const {},
    this.folderFreedBytes = const {},
    this.destinationMoveCounts = const {},
  });

  final int freedBytes;
  final int filesSorted;
  final int discardedCount;
  final int trashCount;
  final int permanentCount;
  final int movedCount;
  final int movedBytes;
  final int keptCount;
  final int sessionsCompleted;
  final int duplicatesRemoved;
  final int duplicateBytesFreed;
  final int activeReviewMs;
  final Set<String> activeDays;
  final Map<String, int> categoryFreedBytes;
  final Map<String, int> folderFreedBytes;
  final Map<String, int> destinationMoveCounts;

  bool get isEmpty => filesSorted == 0 && sessionsCompleted == 0;
}

@immutable
class ActivityBucket {
  const ActivityBucket({
    required this.label,
    required this.freedBytes,
    required this.filesSorted,
  });

  final String label;
  final int freedBytes;
  final int filesSorted;
}

@immutable
class CategoryStat {
  const CategoryStat({
    required this.key,
    required this.label,
    required this.freedBytes,
    required this.percent,
  });

  final String key;
  final String label;
  final int freedBytes;
  final int percent;
}

@immutable
class RankedStat {
  const RankedStat({required this.label, required this.value});

  final String label;
  final int value;
}

@immutable
class CleanupStatistics {
  const CleanupStatistics({
    required this.timeframe,
    required this.freedBytes,
    required this.filesSorted,
    required this.libraryReviewedCount,
    required this.libraryTotalCount,
    required this.discardedCount,
    required this.trashCount,
    required this.permanentCount,
    required this.movedCount,
    required this.movedBytes,
    required this.movedFolderCount,
    required this.keptCount,
    required this.activityTitle,
    required this.activityBuckets,
    required this.categories,
    required this.topFolders,
    required this.topDestinations,
    required this.sessionsCompleted,
    required this.avgFreedPerSessionBytes,
    required this.duplicatesRemoved,
    required this.duplicateBytesFreed,
    required this.activeDaysCount,
    required this.currentStreakDays,
    required this.reviewPacePerMin,
  });

  final StatsTimeframe timeframe;
  final int freedBytes;
  final int filesSorted;
  final int libraryReviewedCount;
  final int libraryTotalCount;
  final int discardedCount;
  final int trashCount;
  final int permanentCount;
  final int movedCount;
  final int movedBytes;
  final int movedFolderCount;
  final int keptCount;
  final String activityTitle;
  final List<ActivityBucket> activityBuckets;
  final List<CategoryStat> categories;
  final List<RankedStat> topFolders;
  final List<RankedStat> topDestinations;
  final int sessionsCompleted;
  final int avgFreedPerSessionBytes;
  final int duplicatesRemoved;
  final int duplicateBytesFreed;
  final int activeDaysCount;
  final int currentStreakDays;
  final int? reviewPacePerMin;

  bool get isEmpty => filesSorted == 0 && sessionsCompleted == 0;

  double get libraryReviewedRatio => libraryTotalCount <= 0
      ? 0
      : (libraryReviewedCount / libraryTotalCount).clamp(0.0, 1.0);

  int get libraryReviewedPercent => (libraryReviewedRatio * 100).round();

  int get discardPercent =>
      filesSorted == 0 ? 0 : ((discardedCount / filesSorted) * 100).round();

  int get movePercent =>
      filesSorted == 0 ? 0 : ((movedCount / filesSorted) * 100).round();

  int get keepPercent =>
      filesSorted == 0 ? 0 : ((keptCount / filesSorted) * 100).round();
}
