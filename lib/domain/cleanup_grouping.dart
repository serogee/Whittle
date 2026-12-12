import 'package:flutter/foundation.dart';

import 'library_reviews.dart';
import 'models/cleanup_session.dart';
import 'models/file_entry.dart';
import 'search_query.dart';

enum CleanupGroupBy {
  folder('Folder'),
  fileType('File type'),
  month('Month');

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
  mostLeft('Most left to review');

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
    required this.left,
    required this.totalBytes,
    required this.lastKeptAt,
    required this.newestAt,
    required this.oldestAt,
    required this.isCompleted,
    this.matching,
    this.category,
  });

  final String id;
  final String title;
  final String subtitle;

  /// Every file of the group, newest first.
  final List<FileEntry> files;

  /// The files with a name that the search found, when those are only some of
  /// [files]. Null without a search, and when it found the group by its name.
  final List<FileEntry>? matching;

  /// The files to review: not kept, and not marked in another cleanup.
  final List<FileEntry> left;
  final int totalBytes;

  /// When a file of this group was last kept.
  final DateTime? lastKeptAt;

  /// Dates of the newest and oldest file, see [FileEntry.takenOrModified].
  final DateTime newestAt;
  final DateTime oldestAt;
  final FileCategory? category;

  int get totalCount => files.length;

  CleanupGroup _withMatching(List<FileEntry>? matching) => CleanupGroup(
    id: id,
    title: title,
    subtitle: subtitle,
    files: files,
    left: left,
    totalBytes: totalBytes,
    lastKeptAt: lastKeptAt,
    newestAt: newestAt,
    oldestAt: oldestAt,
    isCompleted: isCompleted,
    matching: matching,
    category: category,
  );

  /// Every file was kept. Marks that are not applied yet do not count.
  final bool isCompleted;

  /// "8 left to review", or "5 new" when the rest came after the last review.
  String get statusLabel {
    if (isCompleted) return 'All reviewed';
    if (left.isEmpty) return 'All marked, not applied yet';
    final last = lastKeptAt;
    final onlyNew =
        last != null && left.every((f) => f.modifiedAt.isAfter(last));
    return '${formatCount(left.length)} ${onlyNew ? 'new' : 'left to review'}';
  }
}

/// The filters in use as one short line, such as "Videos, over 50 MB", or
/// null when nothing is filtered.
String? describeCleanupFilters({
  required FilterSelection filterSelection,
  required CleanupAgeFilter ageFilter,
  required CleanupMinSizeFilter minSizeFilter,
  required CleanupItemLimit itemLimit,
}) {
  final types = [
    for (final c in FileCategory.values)
      if (filterSelection.stateForCategory(c) != CategorySelectionState.none)
        c.label,
  ];
  final parts = [
    if (!filterSelection.allTypesSelected)
      types.length <= 2 ? types.join(' and ') : '${types.length} file types',
    if (ageFilter.olderThan != null)
      'older than ${ageFilter.label.replaceAll('+', '')}',
    if (minSizeFilter.minBytes > 0)
      'over ${minSizeFilter.label.replaceAll('+', '')}',
    if (itemLimit.maxCount != null) 'newest ${itemLimit.maxCount}',
  ];
  if (parts.isEmpty) return null;
  final line = parts.join(', ');
  return line[0].toUpperCase() + line.substring(1);
}

/// The filters in use, exactly, or null when nothing is filtered. The line of
/// [describeCleanupFilters] can be the same for different filters, so it
/// can't tell whether two cleanups cover the same files.
String? cleanupFilterKey({
  required FilterSelection filterSelection,
  required CleanupAgeFilter ageFilter,
  required CleanupMinSizeFilter minSizeFilter,
  required CleanupItemLimit itemLimit,
}) {
  final formats = filterSelection.selectedFormats.toList()..sort();
  final parts = [
    if (!filterSelection.allTypesSelected)
      'types=${[...formats, if (filterSelection.includeOtherCategory) 'other'].join(',')}',
    if (ageFilter.olderThan != null) 'age=${ageFilter.name}',
    if (minSizeFilter.minBytes > 0) 'size=${minSizeFilter.name}',
    if (itemLimit.maxCount != null) 'limit=${itemLimit.name}',
  ];
  return parts.isEmpty ? null : parts.join(';');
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
  LibraryReviews reviews = const LibraryReviews(),
  DateTime? now,
}) {
  final current = now ?? DateTime.now();
  final cutoff = ageFilter.olderThan == null
      ? null
      : current.subtract(ageFilter.olderThan!);
  DateTime dateOf(FileEntry f) => f.takenOrModified(current);

  // 1. Filter files by type/format selection, age, and minimum size.
  final filtered = <FileEntry>[];
  for (final file in files) {
    if (file.isDirectory || !file.isAccessible || file.isProtectedOrHighRisk) {
      continue;
    }
    if (!filterSelection.matches(file)) continue;
    if (cutoff != null && dateOf(file).isAfter(cutoff)) continue;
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
      CleanupGroupBy.month => _monthBucket(dateOf(file)),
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

  // 3. Build immutable CleanupGroup models.
  final groups = <CleanupGroup>[];
  for (final acc in buckets.values) {
    acc.files.sort((a, b) => dateOf(b).compareTo(dateOf(a)));
    var totalBytes = 0;
    final left = <FileEntry>[];
    var keptCount = 0;
    DateTime? lastKeptAt;
    for (final f in acc.files) {
      if (f.sizeBytes > 0) totalBytes += f.sizeBytes;
      final keptAt = reviews.keptAt[f.uri];
      if (keptAt != null) {
        keptCount++;
        if (lastKeptAt == null || keptAt.isAfter(lastKeptAt)) {
          lastKeptAt = keptAt;
        }
      } else if (!reviews.isMarked(f)) {
        left.add(f);
      }
    }

    groups.add(
      CleanupGroup(
        id: acc.id,
        title: acc.title,
        subtitle: acc.subtitle,
        files: List<FileEntry>.unmodifiable(acc.files),
        left: List<FileEntry>.unmodifiable(left),
        totalBytes: totalBytes,
        lastKeptAt: lastKeptAt,
        isCompleted: keptCount == acc.files.length,
        newestAt: dateOf(acc.files.first),
        oldestAt: dateOf(acc.files.last),
        category: acc.category,
      ),
    );
  }

  // 4. Sort according to the 9 sort options. Months follow the calendar where
  // other groups follow the alphabet; their ids start with the year.
  String nameOf(CleanupGroup g) =>
      groupBy == CleanupGroupBy.month ? g.id : g.title.toLowerCase();
  groups.sort((a, b) {
    final primary = switch (sort) {
      CleanupGroupSort.alphaAsc => nameOf(a).compareTo(nameOf(b)),
      CleanupGroupSort.alphaDesc => nameOf(b).compareTo(nameOf(a)),
      CleanupGroupSort.mostFiles => b.totalCount.compareTo(a.totalCount),
      CleanupGroupSort.fewestFiles => a.totalCount.compareTo(b.totalCount),
      CleanupGroupSort.largestSize => b.totalBytes.compareTo(a.totalBytes),
      CleanupGroupSort.smallestSize => a.totalBytes.compareTo(b.totalBytes),
      CleanupGroupSort.newest => b.newestAt.compareTo(a.newestAt),
      CleanupGroupSort.oldest => a.oldestAt.compareTo(b.oldestAt),
      CleanupGroupSort.mostLeft => b.left.length.compareTo(a.left.length),
    };
    if (primary != 0) return primary;
    return nameOf(a).compareTo(nameOf(b));
  });

  return searchCleanupGroups(groups, searchQuery);
}

/// File names in lower case, kept for the next letter of a search.
final _lowerNames = Expando<List<String>>();

/// The [groups] that [searchQuery] finds, by their name or the names of their
/// files. Search only changes which groups are shown, not a group's files,
/// total size, files left, or completion state. Much faster than grouping the
/// files again.
List<CleanupGroup> searchCleanupGroups(
  List<CleanupGroup> groups,
  String searchQuery,
) {
  final matcher = SearchMatcher.parse(searchQuery);
  if (matcher.isEmpty) return groups;
  final found = <CleanupGroup>[];
  for (final g in groups) {
    if (matcher.matchesAny([g.title, g.subtitle])) {
      found.add(g);
      continue;
    }
    final List<FileEntry> matching;
    if (matcher.tokensMissingFrom([g.title, g.subtitle]) case final words?) {
      // A file name needs only the words that the group name does not have.
      final names = _lowerNames[g.files] ??= [
        for (final f in g.files) f.name.toLowerCase(),
      ];
      matching = [
        for (final (i, name) in names.indexed)
          if (matcher.hasAll(name, words)) g.files[i],
      ];
    } else {
      matching = [
        for (final f in g.files)
          if (matcher.matchesAny([f.name, g.title, g.subtitle])) f,
      ];
    }
    if (matching.isEmpty) continue;
    found.add(
      g._withMatching(matching.length == g.files.length ? null : matching),
    );
  }
  return found;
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

_BucketMeta _monthBucket(DateTime dt) {
  final ym = '${dt.year}-${dt.month.toString().padLeft(2, '0')}';
  final label = '${_monthNames[dt.month - 1]} ${dt.year}';
  return _BucketMeta(id: 'date:$ym', title: label, subtitle: '');
}
