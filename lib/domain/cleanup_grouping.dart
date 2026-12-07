import 'package:flutter/foundation.dart';

import '../data/whittle_database.dart';
import 'models/cleanup_session.dart';
import 'models/file_entry.dart';
import 'search_query.dart';

enum CleanupGroupBy {
  folder('Folder'),
  fileType('File type'),
  dateRange('Date range');

  const CleanupGroupBy(this.label);
  final String label;
}

enum CleanupGroupSort {
  alphaAsc('Alphabetical (A-Z)'),
  alphaDesc('Alphabetical (Z-A)'),
  mostFiles('Most files'),
  fewestFiles('Fewest files'),
  largestSize('Largest size'),
  smallestSize('Smallest size'),
  newest('Newest'),
  oldest('Oldest'),
  leastReviewed('Least reviewed');

  const CleanupGroupSort(this.label);
  final String label;
}

enum CleanupItemLimit {
  all('All', null),
  newest50('Newest 50', 50),
  newest100('Newest 100', 100),
  newest250('Newest 250', 250);

  const CleanupItemLimit(this.label, this.maxCount);
  final String label;
  final int? maxCount;
}

enum CleanupAgeFilter {
  any('Any time', null),
  days30('30 days+', Duration(days: 30)),
  months6('6 months+', Duration(days: 180)),
  year1('1 year+', Duration(days: 365));

  const CleanupAgeFilter(this.label, this.olderThan);
  final String label;
  final Duration? olderThan;
}

enum CleanupMinSizeFilter {
  any('Any size', 0),
  mb1('1 MB+', 1024 * 1024),
  mb10('10 MB+', 10 * 1024 * 1024),
  mb50('50 MB+', 50 * 1024 * 1024);

  const CleanupMinSizeFilter(this.label, this.minBytes);
  final String label;
  final int minBytes;
}

@immutable
class CleanupGroup {
  const CleanupGroup({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.files,
    required this.totalBytes,
    required this.reviewedCount,
    required this.appliedCount,
    required this.newestModifiedAt,
    required this.oldestModifiedAt,
    required this.representativeFile,
    this.category,
  });

  final String id;
  final String title;
  final String subtitle;
  final List<FileEntry> files;
  final int totalBytes;
  final int reviewedCount;
  final int appliedCount;
  final DateTime newestModifiedAt;
  final DateTime oldestModifiedAt;
  final FileEntry representativeFile;
  final FileCategory? category;

  int get totalCount => files.length;

  /// Strikethrough activates strictly when all remaining files in the group
  /// have confirmed/applied decisions, never for unapplied pending marks.
  bool get isCompleted => files.isNotEmpty && appliedCount >= files.length;

  double get reviewedFraction =>
      files.isEmpty ? 0.0 : (reviewedCount / files.length).clamp(0.0, 1.0);

  /// Returns files ordered newest first, capped post-filter by [limit].
  List<FileEntry> filesForSession(CleanupItemLimit limit) {
    final sorted = List<FileEntry>.from(files)
      ..sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
    final cap = limit.maxCount;
    if (cap == null || sorted.length <= cap) return sorted;
    return sorted.sublist(0, cap);
  }
}

/// Groups, filters, searches, and sorts indexed files for Group Cleanup.
List<CleanupGroup> buildCleanupGroups({
  required List<FileEntry> files,
  required CleanupGroupBy groupBy,
  required FilterSelection filterSelection,
  required CleanupGroupSort sort,
  String searchQuery = '',
  bool includeSubfolders = false,
  CleanupAgeFilter ageFilter = CleanupAgeFilter.any,
  CleanupMinSizeFilter minSizeFilter = CleanupMinSizeFilter.any,
  Set<String> appliedKeys = const {},
  Set<String> pendingKeys = const {},
  DateTime? now,
}) {
  final current = now ?? DateTime.now();
  final cutoff = ageFilter.olderThan == null
      ? null
      : current.subtract(ageFilter.olderThan!);
  final matcher = SearchMatcher.parse(searchQuery);

  // 1. Filter files by type/format selection, age, and minimum size.
  final filtered = <FileEntry>[];
  for (final file in files) {
    if (file.isDirectory || !file.isAccessible || file.isProtectedOrHighRisk) {
      continue;
    }
    if (!filterSelection.matches(file)) continue;
    if (cutoff != null && file.modifiedAt.isAfter(cutoff)) continue;
    if (minSizeFilter.minBytes > 0 && file.sizeBytes < minSizeFilter.minBytes) {
      continue;
    }
    filtered.add(file);
  }

  if (filtered.isEmpty) return const [];

  // 2. Partition into groups according to [groupBy].
  final buckets = <String, _GroupAccumulator>{};
  for (final file in filtered) {
    final bucket = switch (groupBy) {
      CleanupGroupBy.folder => _folderBucket(file, includeSubfolders),
      CleanupGroupBy.fileType => _typeBucket(file),
      CleanupGroupBy.dateRange => _monthBucket(file),
    };
    buckets
        .putIfAbsent(
          bucket.id,
          () => _GroupAccumulator(
            id: bucket.id,
            title: bucket.title,
            subtitle: bucket.subtitle,
            category: bucket.category,
          ),
        )
        .files
        .add(file);
  }

  // 3. Build immutable CleanupGroup models and apply search query.
  // Search filters which groups are shown without mutating a group's files,
  // total size, reviewed count, or completion strikethrough state.
  final groups = <CleanupGroup>[];
  for (final acc in buckets.values) {
    if (!matcher.isEmpty) {
      final matchesHeader = matcher.matchesAny([acc.title, acc.subtitle]);
      final matchesAnyFile =
          matchesHeader ||
          acc.files.any(
            (f) => matcher.matchesAny([f.name, acc.title, acc.subtitle]),
          );
      if (!matchesAnyFile) continue;
    }

    acc.files.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
    var totalBytes = 0;
    var reviewedCount = 0;
    var appliedCount = 0;
    for (final f in acc.files) {
      if (f.sizeBytes > 0) totalBytes += f.sizeBytes;
      final keys = WhittleDatabase.reviewedFileKeys(f);
      final isApplied = keys.any(appliedKeys.contains);
      if (isApplied) appliedCount++;
      if (isApplied || keys.any(pendingKeys.contains)) reviewedCount++;
    }

    groups.add(
      CleanupGroup(
        id: acc.id,
        title: acc.title,
        subtitle: acc.subtitle,
        files: List<FileEntry>.unmodifiable(acc.files),
        totalBytes: totalBytes,
        reviewedCount: reviewedCount,
        appliedCount: appliedCount,
        newestModifiedAt: acc.files.first.modifiedAt,
        oldestModifiedAt: acc.files.last.modifiedAt,
        representativeFile: acc.files.first,
        category: acc.category,
      ),
    );
  }

  // 4. Sort according to the 9 sort options.
  groups.sort((a, b) {
    final primary = switch (sort) {
      CleanupGroupSort.alphaAsc => a.title.toLowerCase().compareTo(
        b.title.toLowerCase(),
      ),
      CleanupGroupSort.alphaDesc => b.title.toLowerCase().compareTo(
        a.title.toLowerCase(),
      ),
      CleanupGroupSort.mostFiles => b.totalCount.compareTo(a.totalCount),
      CleanupGroupSort.fewestFiles => a.totalCount.compareTo(b.totalCount),
      CleanupGroupSort.largestSize => b.totalBytes.compareTo(a.totalBytes),
      CleanupGroupSort.smallestSize => a.totalBytes.compareTo(b.totalBytes),
      CleanupGroupSort.newest => b.newestModifiedAt.compareTo(
        a.newestModifiedAt,
      ),
      CleanupGroupSort.oldest => a.oldestModifiedAt.compareTo(
        b.oldestModifiedAt,
      ),
      CleanupGroupSort.leastReviewed => a.reviewedFraction.compareTo(
        b.reviewedFraction,
      ),
    };
    if (primary != 0) return primary;
    return a.title.toLowerCase().compareTo(b.title.toLowerCase());
  });

  return groups;
}

class _BucketMeta {
  const _BucketMeta({
    required this.id,
    required this.title,
    required this.subtitle,
    this.category,
  });

  final String id;
  final String title;
  final String subtitle;
  final FileCategory? category;
}

class _GroupAccumulator {
  _GroupAccumulator({
    required this.id,
    required this.title,
    required this.subtitle,
    this.category,
  });

  final String id;
  final String title;
  final String subtitle;
  final FileCategory? category;
  final List<FileEntry> files = [];
}

_BucketMeta _folderBucket(FileEntry file, bool includeSubfolders) {
  final rawPath = file.parentPath.replaceAll('\\', '/').trim();
  final segments = rawPath.split('/').where((s) => s.isNotEmpty).toList();
  if (segments.isEmpty) {
    final fallback = file.parentName.isEmpty ? 'Storage' : file.parentName;
    return _BucketMeta(id: 'folder:$fallback', title: fallback, subtitle: '');
  }
  if (includeSubfolders) {
    // Roll nested folders into their top-level folder under storage root.
    var start = 0;
    if (segments.length > 1 &&
        (segments.first.toLowerCase() == 'internal storage' ||
            segments.first.toLowerCase() == 'shared media')) {
      start = 1;
    }
    final rootFolder = segments[start];
    final keyPath = segments.take(start + 1).join('/');
    return _BucketMeta(
      id: 'folder_tree:$keyPath',
      title: rootFolder,
      subtitle: 'Including subfolders',
    );
  }
  final leaf = segments.last;
  final pathSubtitle = segments.length > 1 ? segments.join('/') : '';
  return _BucketMeta(
    id: 'folder:$rawPath',
    title: leaf,
    subtitle: pathSubtitle,
  );
}

_BucketMeta _typeBucket(FileEntry file) {
  return _BucketMeta(
    id: 'type:${file.category.name}',
    title: file.category.label,
    subtitle: '',
    category: file.category,
  );
}

const List<String> _monthNames = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

_BucketMeta _monthBucket(FileEntry file) {
  final dt = file.modifiedAt;
  final ym = '${dt.year}-${dt.month.toString().padLeft(2, '0')}';
  final label = '${_monthNames[dt.month - 1]} ${dt.year}';
  return _BucketMeta(id: 'date:$ym', title: label, subtitle: '');
}
