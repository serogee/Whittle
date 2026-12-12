import 'models/cleanup_session.dart' show SessionSummary;
import 'models/file_entry.dart';

/// One ready-made cleanup shown on Home ("Screenshots, 212, 340 MB").
///
/// Each rule is a SQL condition over the `library_files` index plus a Dart
/// predicate with the same meaning, so counts and the files a session gets
/// can never disagree (see suggestion_rules_test.dart).
class SuggestionRule {
  const SuggestionRule({
    required this.id,
    required this.title,
    required this.blurb,
    required this.orderBy,
    required this.where,
    required this.whereArgs,
    required this.matches,
  });

  final String id;
  final String title;

  /// Finds the cleanups this rule started, see [SessionSummary.sourceKey].
  String get sourceKey => 'suggestion:$id';

  /// Short reason shown under the title.
  final String blurb;

  /// Review order for the session this rule starts.
  final String orderBy;

  /// SQL condition over `library_files`.
  final String Function(DateTime now) where;
  final List<Object?> Function(DateTime now) whereArgs;

  /// The same condition in Dart.
  final bool Function(FileEntry f, DateTime now) matches;
}

/// What a rule has left to review on this device.
class Suggestion {
  const Suggestion({
    required this.rule,
    required this.count,
    required this.bytes,
  });

  final SuggestionRule rule;

  /// Files that are not kept, and not marked in an unfinished cleanup.
  final int count;
  final int bytes;
}

class SuggestionRules {
  static const int largeFileBytes = 50 * 1024 * 1024;
  static const Duration oldDownloadAge = Duration(days: 180);

  /// True when any folder in [parentPath] is named one of [names].
  static bool hasSegment(String parentPath, Set<String> names) {
    for (final seg in parentPath.toLowerCase().split('/')) {
      if (names.contains(seg.trim())) return true;
    }
    return false;
  }

  static String _segmentSql(List<String> names) =>
      '(${names.map((_) => "('/' || lower(parent_path) || '/') LIKE ?").join(' OR ')})';

  static List<String> _segmentArgs(List<String> names) => [
    for (final n in names) '%/$n/%',
  ];

  static const _screenshotDirs = [
    'screenshots',
    'screenshot',
    'screen recordings',
  ];
  static const _downloadDirs = ['download', 'downloads'];

  static final SuggestionRule screenshots = SuggestionRule(
    id: 'screenshots',
    title: 'Screenshots',
    blurb: 'Rarely needed for long',
    orderBy: 'modified_at ASC',
    where: (_) =>
        "category IN ('images', 'animatedImages') AND "
        '${_segmentSql(_screenshotDirs)}',
    whereArgs: (_) => _segmentArgs(_screenshotDirs),
    matches: (f, _) =>
        (f.category == FileCategory.images ||
            f.category == FileCategory.animatedImages) &&
        hasSegment(f.parentPath, _screenshotDirs.toSet()),
  );

  static final SuggestionRule largeFiles = SuggestionRule(
    id: 'large',
    title: 'Large files',
    blurb: 'Over 50 MB each',
    orderBy: 'size_bytes DESC',
    where: (_) => 'size_bytes >= ?',
    whereArgs: (_) => [largeFileBytes],
    matches: (f, _) => f.sizeBytes >= largeFileBytes,
  );

  static final SuggestionRule oldDownloads = SuggestionRule(
    id: 'old-downloads',
    title: 'Old downloads',
    blurb: 'Untouched for 6 months',
    orderBy: 'modified_at ASC',
    where: (_) => 'modified_at < ? AND ${_segmentSql(_downloadDirs)}',
    whereArgs: (now) => [
      now.subtract(oldDownloadAge).millisecondsSinceEpoch,
      ..._segmentArgs(_downloadDirs),
    ],
    matches: (f, now) =>
        f.modifiedAt.isBefore(now.subtract(oldDownloadAge)) &&
        hasSegment(f.parentPath, _downloadDirs.toSet()),
  );

  static final SuggestionRule videos = SuggestionRule(
    id: 'videos',
    title: 'Videos',
    blurb: 'Biggest first',
    orderBy: 'size_bytes DESC',
    where: (_) => "category = 'videos'",
    whereArgs: (_) => const [],
    matches: (f, _) => f.category == FileCategory.videos,
  );

  static final SuggestionRule installers = SuggestionRule(
    id: 'installers',
    title: 'App installers',
    blurb: 'Done once installed',
    orderBy: 'size_bytes DESC',
    where: (_) => "category = 'appPackages'",
    whereArgs: (_) => const [],
    matches: (f, _) => f.category == FileCategory.appPackages,
  );

  /// Home order: most often useful first.
  static final List<SuggestionRule> all = [
    screenshots,
    largeFiles,
    oldDownloads,
    videos,
    installers,
  ];

  static SuggestionRule? byId(String id) {
    for (final r in all) {
      if (r.id == id) return r;
    }
    return null;
  }
}
