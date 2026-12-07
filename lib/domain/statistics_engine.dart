import 'models/cleanup_history.dart';
import 'models/cleanup_session.dart';

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// Computes Statistics view data for [timeframe] strictly from real applied
/// history batches, persistent lifetime totals, and live library review counts.
CleanupStatistics buildCleanupStatistics({
  required StatsTimeframe timeframe,
  required List<HistoryBatch> batches,
  required LifetimeStatsSnapshot lifetimeStats,
  required int libraryReviewedCount,
  required int libraryTotalCount,
  DateTime? now,
}) {
  final clock = (now ?? DateTime.now()).toLocal();
  final todayStart = DateTime(clock.year, clock.month, clock.day);

  if (timeframe == StatsTimeframe.allTime) {
    final buckets =
        (lifetimeStats.monthlyFreedBytes.isNotEmpty ||
            lifetimeStats.monthlyFilesSorted.isNotEmpty)
        ? _monthlyBucketsFromLifetime(lifetimeStats, todayStart, count: 6)
        : _monthlyBuckets(batches, todayStart, count: 6);
    final totalFreed = lifetimeStats.freedBytes;
    final categories = _buildCategoryStats(
      lifetimeStats.categoryFreedBytes,
      totalFreed,
    );
    final topFolders = _topRanked(lifetimeStats.folderFreedBytes, limit: 3);
    final topDestinations = _topRanked(
      lifetimeStats.destinationMoveCounts,
      limit: 3,
    );
    final avgBytes = lifetimeStats.sessionsCompleted > 0
        ? (totalFreed / lifetimeStats.sessionsCompleted).round()
        : 0;
    final streak = _computeStreakDays(lifetimeStats.activeDays, todayStart);
    final pace = _computeReviewPace(
      filesSorted: lifetimeStats.filesSorted,
      activeReviewMs: lifetimeStats.activeReviewMs,
    );

    return CleanupStatistics(
      timeframe: timeframe,
      freedBytes: totalFreed,
      filesSorted: lifetimeStats.filesSorted,
      libraryReviewedCount: libraryReviewedCount,
      libraryTotalCount: libraryTotalCount,
      discardedCount: lifetimeStats.discardedCount,
      trashCount: lifetimeStats.trashCount,
      permanentCount: lifetimeStats.permanentCount,
      movedCount: lifetimeStats.movedCount,
      movedBytes: lifetimeStats.movedBytes,
      movedFolderCount: lifetimeStats.destinationMoveCounts.length,
      keptCount: lifetimeStats.keptCount,
      activityTitle: 'Space freed by month',
      activityBuckets: buckets,
      categories: categories,
      topFolders: topFolders,
      topDestinations: topDestinations,
      sessionsCompleted: lifetimeStats.sessionsCompleted,
      avgFreedPerSessionBytes: avgBytes,
      duplicatesRemoved: lifetimeStats.duplicatesRemoved,
      duplicateBytesFreed: lifetimeStats.duplicateBytesFreed,
      activeDaysCount: lifetimeStats.activeDays.length,
      currentStreakDays: streak,
      reviewPacePerMin: pace,
    );
  }

  final windowDays = timeframe == StatsTimeframe.week ? 7 : 28;
  final windowStart = todayStart.subtract(Duration(days: windowDays - 1));
  final scoped = [
    for (final b in batches)
      if (!b.appliedAt.toLocal().isBefore(windowStart)) b,
  ];

  var freedBytes = 0;
  var filesSorted = 0;
  var discardedCount = 0;
  var trashCount = 0;
  var permanentCount = 0;
  var movedCount = 0;
  var movedBytes = 0;
  var keptCount = 0;
  final completedSessionIds = <String>{};
  var duplicatesRemoved = 0;
  var duplicateBytesFreed = 0;
  var activeReviewMs = 0;
  final activeDays = <String>{};
  final categoryBytes = <String, int>{};
  final folderBytes = <String, int>{};
  final destCounts = <String, int>{};

  for (final b in scoped) {
    freedBytes += b.freedBytes;
    filesSorted += b.appliedCount;
    discardedCount += b.discardedCount;
    trashCount += b.trashCount;
    permanentCount += b.permanentCount;
    movedCount += b.movedCount;
    movedBytes += b.movedBytes;
    keptCount += b.keptCount;
    if (b.appliedCount > 0) {
      activeDays.add(localDayKey(b.appliedAt));
    }
    if (b.sessionCompleted && b.appliedCount > 0) {
      completedSessionIds.add(b.sessionId);
    }
    if (b.isDuplicateBatch) {
      duplicatesRemoved += b.discardedCount;
      duplicateBytesFreed += b.freedBytes;
    }
    if (b.reviewDurationMs > 0) {
      activeReviewMs += b.reviewDurationMs;
    }

    for (final item in b.items) {
      if (!item.succeeded) continue;
      if (item.decision == DecisionType.discard && item.sizeBytes > 0) {
        categoryBytes[item.category] =
            (categoryBytes[item.category] ?? 0) + item.sizeBytes;
        final folder = folderBucketName(item.parentFolder);
        folderBytes[folder] = (folderBytes[folder] ?? 0) + item.sizeBytes;
      } else if (item.decision == DecisionType.move &&
          item.destinationLabel != null &&
          item.destinationLabel!.isNotEmpty) {
        final dest = item.destinationLabel!;
        destCounts[dest] = (destCounts[dest] ?? 0) + 1;
      }
    }
  }

  final sessionsCompleted = completedSessionIds.length;
  final buckets = timeframe == StatsTimeframe.week
      ? _dailyBuckets(scoped, todayStart, days: 7)
      : _weeklyBuckets(scoped, todayStart, weeks: 4);

  return CleanupStatistics(
    timeframe: timeframe,
    freedBytes: freedBytes,
    filesSorted: filesSorted,
    libraryReviewedCount: libraryReviewedCount,
    libraryTotalCount: libraryTotalCount,
    discardedCount: discardedCount,
    trashCount: trashCount,
    permanentCount: permanentCount,
    movedCount: movedCount,
    movedBytes: movedBytes,
    movedFolderCount: destCounts.length,
    keptCount: keptCount,
    activityTitle: timeframe == StatsTimeframe.week
        ? 'Space freed this week'
        : 'Space freed by week',
    activityBuckets: buckets,
    categories: _buildCategoryStats(categoryBytes, freedBytes),
    topFolders: _topRanked(folderBytes, limit: 3),
    topDestinations: _topRanked(destCounts, limit: 3),
    sessionsCompleted: sessionsCompleted,
    avgFreedPerSessionBytes: sessionsCompleted > 0
        ? (freedBytes / sessionsCompleted).round()
        : 0,
    duplicatesRemoved: duplicatesRemoved,
    duplicateBytesFreed: duplicateBytesFreed,
    activeDaysCount: activeDays.length,
    currentStreakDays: _computeStreakDays(activeDays, todayStart),
    reviewPacePerMin: _computeReviewPace(
      filesSorted: filesSorted,
      activeReviewMs: activeReviewMs,
    ),
  );
}

List<ActivityBucket> _dailyBuckets(
  List<HistoryBatch> batches,
  DateTime todayStart, {
  required int days,
}) {
  final buckets = <ActivityBucket>[];
  for (var offset = days - 1; offset >= 0; offset--) {
    final day = todayStart.subtract(Duration(days: offset));
    final key = localDayKey(day);
    var bytes = 0;
    var sorted = 0;
    for (final b in batches) {
      if (localDayKey(b.appliedAt) == key) {
        bytes += b.freedBytes;
        sorted += b.appliedCount;
      }
    }
    buckets.add(
      ActivityBucket(
        label: _weekdays[day.weekday - 1],
        freedBytes: bytes,
        filesSorted: sorted,
      ),
    );
  }
  return buckets;
}

List<ActivityBucket> _weeklyBuckets(
  List<HistoryBatch> batches,
  DateTime todayStart, {
  required int weeks,
}) {
  final start = todayStart.subtract(Duration(days: weeks * 7 - 1));
  final bytesPerWeek = List<int>.filled(weeks, 0);
  final filesPerWeek = List<int>.filled(weeks, 0);

  for (final b in batches) {
    final local = b.appliedAt.toLocal();
    final day = DateTime(local.year, local.month, local.day);
    final diffDays = day.difference(start).inDays;
    if (diffDays < 0 || diffDays >= weeks * 7) continue;
    final idx = diffDays ~/ 7;
    bytesPerWeek[idx] += b.freedBytes;
    filesPerWeek[idx] += b.appliedCount;
  }

  return [
    for (var i = 0; i < weeks; i++)
      ActivityBucket(
        label: 'W${i + 1}',
        freedBytes: bytesPerWeek[i],
        filesSorted: filesPerWeek[i],
      ),
  ];
}

List<ActivityBucket> _monthlyBucketsFromLifetime(
  LifetimeStatsSnapshot stats,
  DateTime todayStart, {
  required int count,
}) {
  final buckets = <ActivityBucket>[];
  for (var offset = count - 1; offset >= 0; offset--) {
    final monthDate = DateTime(todayStart.year, todayStart.month - offset, 1);
    final key = localMonthKey(monthDate);
    buckets.add(
      ActivityBucket(
        label: _months[monthDate.month - 1],
        freedBytes: stats.monthlyFreedBytes[key] ?? 0,
        filesSorted: stats.monthlyFilesSorted[key] ?? 0,
      ),
    );
  }
  return buckets;
}

List<ActivityBucket> _monthlyBuckets(
  List<HistoryBatch> batches,
  DateTime todayStart, {
  required int count,
}) {
  final buckets = <ActivityBucket>[];
  for (var offset = count - 1; offset >= 0; offset--) {
    final monthDate = DateTime(todayStart.year, todayStart.month - offset, 1);
    var bytes = 0;
    var sorted = 0;
    for (final b in batches) {
      final local = b.appliedAt.toLocal();
      if (local.year == monthDate.year && local.month == monthDate.month) {
        bytes += b.freedBytes;
        sorted += b.appliedCount;
      }
    }
    buckets.add(
      ActivityBucket(
        label: _months[monthDate.month - 1],
        freedBytes: bytes,
        filesSorted: sorted,
      ),
    );
  }
  return buckets;
}

List<CategoryStat> _buildCategoryStats(
  Map<String, int> categoryFreedBytes,
  int totalFreedBytes,
) {
  final entries = categoryFreedBytes.entries.where((e) => e.value > 0).toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  final top = entries.take(5).toList();
  final denom = totalFreedBytes > 0
      ? totalFreedBytes
      : top.fold<int>(0, (s, e) => s + e.value);

  return [
    for (final e in top)
      CategoryStat(
        key: e.key,
        label: statsCategoryLabel(e.key),
        freedBytes: e.value,
        percent: denom > 0 ? ((e.value / denom) * 100).round() : 0,
      ),
  ];
}

List<RankedStat> _topRanked(Map<String, int> map, {required int limit}) {
  final entries = map.entries.where((e) => e.value > 0).toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  return [
    for (final e in entries.take(limit))
      RankedStat(label: e.key, value: e.value),
  ];
}

int _computeStreakDays(Set<String> activeDays, DateTime todayStart) {
  if (activeDays.isEmpty) return 0;
  var cursor = todayStart;
  if (!activeDays.contains(localDayKey(cursor))) {
    final yesterday = todayStart.subtract(const Duration(days: 1));
    if (!activeDays.contains(localDayKey(yesterday))) return 0;
    cursor = yesterday;
  }
  var streak = 0;
  while (activeDays.contains(localDayKey(cursor))) {
    streak++;
    cursor = cursor.subtract(const Duration(days: 1));
  }
  return streak;
}

int? _computeReviewPace({
  required int filesSorted,
  required int activeReviewMs,
}) {
  if (filesSorted <= 0 || activeReviewMs < 1000) return null;
  final minutes = activeReviewMs / 60000.0;
  if (minutes <= 0) return null;
  return (filesSorted / minutes).round().clamp(1, 999);
}
