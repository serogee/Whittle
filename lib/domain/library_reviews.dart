import 'package:flutter/foundation.dart';

import 'models/file_entry.dart';

/// What is already decided about the indexed files.
@immutable
class LibraryReviews {
  const LibraryReviews({this.keptAt = const {}, this.markedKeys = const {}});

  /// When each kept file was kept, by uri. A file that changed afterwards is
  /// not in here, so it needs a look again.
  final Map<String, DateTime> keptAt;

  /// [FileEntry.reviewKeys] of files marked in an unfinished cleanup, where
  /// nothing is applied yet.
  final Set<String> markedKeys;

  bool isKept(FileEntry file) => keptAt.containsKey(file.uri);

  /// Marked in an unfinished cleanup, and not kept before.
  bool isMarked(FileEntry file) =>
      markedKeys.isNotEmpty &&
      !isKept(file) &&
      file.reviewKeys.any(markedKeys.contains);
}

/// The files of a group or suggestion, split by what is left to do.
class CleanupFiles {
  CleanupFiles.split(
    Iterable<FileEntry> files,
    LibraryReviews reviews, {
    Set<String> inThisCleanup = const {},
  }) {
    for (final file in files) {
      if (inThisCleanup.isNotEmpty &&
          file.reviewKeys.any(inThisCleanup.contains)) {
        included++;
        continue;
      }
      if (reviews.isMarked(file)) {
        waiting.add(file);
        continue;
      }
      all.add(file);
      if (!reviews.isKept(file)) left.add(file);
    }
  }

  /// Files still to review.
  final List<FileEntry> left = [];

  /// [left] and the kept files, in their original order.
  final List<FileEntry> all = [];

  /// Files the cleanup already has. They are in neither list.
  int included = 0;

  /// Files marked in another cleanup. They are in neither list.
  final List<FileEntry> waiting = [];
}
