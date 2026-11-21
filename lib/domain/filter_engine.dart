import 'models/cleanup_session.dart';
import 'models/file_entry.dart';

class FastCleanupQuery {
  const FastCleanupQuery({
    required this.grouping,
    required this.filterSelection,
    this.folderUri,
    this.folderLabel,
    this.includeSubfolders = false,
    this.datePreset = DateRangePreset.any,
    this.customStart,
    this.customEnd,
    this.itemLimit,
  });

  final CleanupGrouping grouping;
  final FilterSelection filterSelection;
  final String? folderUri;
  final String? folderLabel;
  final bool includeSubfolders;
  final DateRangePreset datePreset;
  final DateTime? customStart;
  final DateTime? customEnd;
  final int? itemLimit;
}

class FilterEngine {
  /// Filters candidate files by:
  /// 1. Excluding directories & protected/high-risk files.
  /// 2. Matching active file type / format selection.
  /// 3. Matching last-modified date range criteria.
  /// 4. Sorting newest-first and applying optional item limit AFTER filtering.
  static List<FileEntry> apply(
    List<FileEntry> candidates,
    FastCleanupQuery query, {
    DateTime? now,
  }) {
    final clock = now ?? DateTime.now();

    final filtered = candidates.where((entry) {
      if (entry.isDirectory) return false;
      if (entry.isProtectedOrHighRisk) return false;
      if (!query.filterSelection.matches(entry)) return false;
      if (!_matchesDate(entry.modifiedAt, query, clock)) return false;
      return true;
    }).toList();

    // Sort newest first by last modified time.
    filtered.sort((a, b) {
      final cmp = b.modifiedAt.compareTo(a.modifiedAt);
      if (cmp != 0) return cmp;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

    final limit = query.itemLimit;
    if (limit != null && limit > 0 && filtered.length > limit) {
      return filtered.sublist(0, limit);
    }
    return filtered;
  }

  static bool _matchesDate(
    DateTime modifiedAt,
    FastCleanupQuery query,
    DateTime now,
  ) {
    switch (query.datePreset) {
      case DateRangePreset.any:
        return true;
      case DateRangePreset.last7Days:
        return !modifiedAt.isBefore(now.subtract(const Duration(days: 7)));
      case DateRangePreset.last30Days:
        return !modifiedAt.isBefore(now.subtract(const Duration(days: 30)));
      case DateRangePreset.olderThan30Days:
        return modifiedAt.isBefore(now.subtract(const Duration(days: 30)));
      case DateRangePreset.olderThan90Days:
        return modifiedAt.isBefore(now.subtract(const Duration(days: 90)));
      case DateRangePreset.olderThan1Year:
        return modifiedAt.isBefore(now.subtract(const Duration(days: 365)));
      case DateRangePreset.custom:
        final start = query.customStart;
        final end = query.customEnd;
        if (start != null && modifiedAt.isBefore(start)) return false;
        if (end != null && modifiedAt.isAfter(end)) return false;
        return true;
    }
  }
}
