import 'package:flutter/foundation.dart';

import '../file_classifier.dart';
import 'file_entry.dart';

enum DecisionType {
  unmarked,
  keep,
  discard,
  move;

  static DecisionType fromName(String value) {
    return DecisionType.values.firstWhere(
      (e) => e.name == value,
      orElse: () => DecisionType.unmarked,
    );
  }
}

enum ExecutionStatus {
  pending,
  inProgress,
  succeeded,
  failed,
  unavailable,

  /// Edited since it was listed, so the mark may not be right any more.
  changed,
  conflict,
  needsInspection,
  trashUnavailable;

  static ExecutionStatus fromName(String value) {
    return ExecutionStatus.values.firstWhere(
      (e) => e.name == value,
      orElse: () => ExecutionStatus.pending,
    );
  }
}

enum CleanupGrouping {
  folder('Folder'),
  fileType('File type'),
  dateRange('Date range'),
  itemCount('Item count');

  const CleanupGrouping(this.label);
  final String label;
}

enum DateRangePreset {
  any('Any time'),
  last7Days('Last 7 days'),
  last30Days('Last 30 days'),
  olderThan30Days('Older than 30 days'),
  olderThan90Days('Older than 90 days'),
  olderThan1Year('Older than 1 year'),
  custom('Custom range');

  const DateRangePreset(this.label);
  final String label;
}

enum DeletionPreference {
  trashWhenAvailable('Move to Trash when available'),
  permanentlyDelete('Permanently delete');

  const DeletionPreference(this.label);
  final String label;

  static DeletionPreference fromName(String value) {
    return DeletionPreference.values.firstWhere(
      (e) => e.name == value,
      orElse: () => DeletionPreference.trashWhenAvailable,
    );
  }
}

enum SortField {
  name('Name'),
  dateModified('Modified'),
  size('Size'),
  type('Type');

  const SortField(this.label);
  final String label;

  static SortField fromName(String value) {
    return SortField.values.firstWhere(
      (e) => e.name == value,
      orElse: () => SortField.dateModified,
    );
  }
}

enum GalleryDensity {
  comfortable('Comfortable', 2),
  standard('Standard', 3),
  compact('Compact', 4);

  const GalleryDensity(this.label, this.columns);
  final String label;
  final int columns;

  static GalleryDensity fromName(String value) {
    return GalleryDensity.values.firstWhere(
      (e) => e.name == value,
      orElse: () => GalleryDensity.standard,
    );
  }
}

enum CategorySelectionState { none, partial, all }

/// Unified Simple (categories) and Advanced (formats) filter model.
/// Both modes mutate the exact same selection state.
@immutable
class FilterSelection {
  const FilterSelection({
    required this.selectedFormats,
    required this.includeOtherCategory,
    required this.allTypesSelected,
  });

  /// Formats are keyed as `categoryName:ext` so `.ts` in Videos vs Code can
  /// be toggled independently.
  final Set<String> selectedFormats;
  final bool includeOtherCategory;
  final bool allTypesSelected;

  factory FilterSelection.all() {
    final formats = <String>{};
    for (final entry in FileClassifier.categoryExtensions.entries) {
      for (final ext in entry.value) {
        formats.add(formatKey(entry.key, ext));
      }
    }
    return FilterSelection(
      selectedFormats: formats,
      includeOtherCategory: true,
      allTypesSelected: true,
    );
  }

  factory FilterSelection.none() => const FilterSelection(
    selectedFormats: {},
    includeOtherCategory: false,
    allTypesSelected: false,
  );

  static String formatKey(FileCategory category, String ext) =>
      '${category.name}:${ext.toLowerCase()}';

  CategorySelectionState stateForCategory(FileCategory category) {
    if (allTypesSelected) return CategorySelectionState.all;
    if (category == FileCategory.other) {
      return includeOtherCategory
          ? CategorySelectionState.all
          : CategorySelectionState.none;
    }
    final exts = FileClassifier.categoryExtensions[category] ?? const [];
    if (exts.isEmpty) {
      return includeOtherCategory
          ? CategorySelectionState.all
          : CategorySelectionState.none;
    }
    int count = 0;
    for (final ext in exts) {
      if (selectedFormats.contains(formatKey(category, ext))) {
        count++;
      }
    }
    if (count == 0) return CategorySelectionState.none;
    if (count == exts.length) return CategorySelectionState.all;
    return CategorySelectionState.partial;
  }

  bool isFormatSelected(FileCategory category, String ext) {
    if (allTypesSelected) return true;
    return selectedFormats.contains(formatKey(category, ext));
  }

  bool get isEmpty =>
      !allTypesSelected && selectedFormats.isEmpty && !includeOtherCategory;

  FilterSelection selectAll() => FilterSelection.all();

  FilterSelection toggleCategory(FileCategory category) {
    final current = stateForCategory(category);
    final nextFormats = Set<String>.from(
      allTypesSelected
          ? FilterSelection.all().selectedFormats
          : selectedFormats,
    );
    var nextOther = allTypesSelected ? true : includeOtherCategory;

    if (category == FileCategory.other) {
      nextOther = current != CategorySelectionState.all;
    } else {
      final exts = FileClassifier.categoryExtensions[category] ?? const [];
      if (current == CategorySelectionState.all) {
        for (final ext in exts) {
          nextFormats.remove(formatKey(category, ext));
        }
      } else {
        for (final ext in exts) {
          nextFormats.add(formatKey(category, ext));
        }
      }
    }

    final totalPossible = _totalFormatCount();
    final nowAll = nextOther && nextFormats.length == totalPossible;
    return FilterSelection(
      selectedFormats: nextFormats,
      includeOtherCategory: nextOther,
      allTypesSelected: nowAll,
    );
  }

  FilterSelection toggleFormat(FileCategory category, String ext) {
    final nextFormats = Set<String>.from(
      allTypesSelected
          ? FilterSelection.all().selectedFormats
          : selectedFormats,
    );
    final nextOther = allTypesSelected ? true : includeOtherCategory;
    final key = formatKey(category, ext);
    if (nextFormats.contains(key)) {
      nextFormats.remove(key);
    } else {
      nextFormats.add(key);
    }
    final nowAll = nextOther && nextFormats.length == _totalFormatCount();
    return FilterSelection(
      selectedFormats: nextFormats,
      includeOtherCategory: nextOther,
      allTypesSelected: nowAll,
    );
  }

  bool matches(FileEntry entry) {
    if (entry.isDirectory) return false;
    if (allTypesSelected) return true;
    if (entry.category == FileCategory.other) return includeOtherCategory;
    final exts = FileClassifier.categoryExtensions[entry.category] ?? const [];
    if (exts.isEmpty || entry.extension.isEmpty) {
      if (entry.category == FileCategory.temporary && entry.sizeBytes == 0) {
        return stateForCategory(FileCategory.temporary) !=
            CategorySelectionState.none;
      }
      return includeOtherCategory;
    }
    return selectedFormats.contains(formatKey(entry.category, entry.extension));
  }

  int _totalFormatCount() {
    int count = 0;
    for (final list in FileClassifier.categoryExtensions.values) {
      count += list.length;
    }
    return count;
  }

  String summaryLabel() {
    if (allTypesSelected) return 'All types';
    if (isEmpty) return 'No types selected';
    final selectedCats = <String>[];
    for (final cat in FileCategory.values) {
      final st = stateForCategory(cat);
      if (st == CategorySelectionState.all) {
        selectedCats.add(cat.label);
      } else if (st == CategorySelectionState.partial) {
        selectedCats.add('${cat.label} (partial)');
      }
    }
    if (selectedCats.length <= 2) return selectedCats.join(', ');
    return '${selectedCats.take(2).join(', ')} +${selectedCats.length - 2}';
  }
}

/// Backward-compatible alias for a single destination folder inside a Preset.
typedef MovePreset = QuickMoveFolder;

@immutable
class QuickMoveFolder {
  const QuickMoveFolder({
    required this.id,
    this.presetId = QuickMovePreset.defaultPresetId,
    required this.label,
    required this.uri,
    required this.displayPath,
    this.visibleInReview = true,
    this.isAvailable = true,
    this.sortOrder = 0,
  });

  final String id;
  final String presetId;
  final String label;
  final String uri;
  final String displayPath;
  final bool visibleInReview;
  final bool isAvailable;
  final int sortOrder;

  QuickMoveFolder copyWith({
    String? id,
    String? presetId,
    String? label,
    String? uri,
    String? displayPath,
    bool? visibleInReview,
    bool? isAvailable,
    int? sortOrder,
  }) {
    return QuickMoveFolder(
      id: id ?? this.id,
      presetId: presetId ?? this.presetId,
      label: label ?? this.label,
      uri: uri ?? this.uri,
      displayPath: displayPath ?? this.displayPath,
      visibleInReview: visibleInReview ?? this.visibleInReview,
      isAvailable: isAvailable ?? this.isAvailable,
      sortOrder: sortOrder ?? this.sortOrder,
    );
  }
}

/// Named group of Quick Move folders. The first [pinnedCount] folders appear
/// on the non-scrolling review bar; the rest unfold upward in the pull-up dock.
@immutable
class QuickMovePreset {
  const QuickMovePreset({
    required this.id,
    required this.name,
    this.sortOrder = 0,
    this.folders = const [],
  });

  static const String defaultPresetId = 'preset_group_general';
  static const int pinnedCount = 4;

  final String id;
  final String name;
  final int sortOrder;
  final List<QuickMoveFolder> folders;

  List<QuickMoveFolder> get visibleFolders =>
      folders.where((f) => f.visibleInReview).toList();

  List<QuickMoveFolder> get pinnedFolders =>
      visibleFolders.take(pinnedCount).toList();

  List<QuickMoveFolder> get overflowFolders =>
      visibleFolders.skip(pinnedCount).toList();

  QuickMovePreset copyWith({
    String? id,
    String? name,
    int? sortOrder,
    List<QuickMoveFolder>? folders,
  }) {
    return QuickMovePreset(
      id: id ?? this.id,
      name: name ?? this.name,
      sortOrder: sortOrder ?? this.sortOrder,
      folders: folders ?? this.folders,
    );
  }
}

@immutable
class SessionItem {
  const SessionItem({
    required this.itemId,
    required this.sessionId,
    required this.orderIndex,
    required this.file,
    this.decision = DecisionType.unmarked,
    this.destinationPresetId,
    this.destinationLabel,
    this.destinationUri,
    this.executionStatus = ExecutionStatus.pending,
    this.lastError,
    this.conflictResolution,
    this.applied = false,
    this.skipped = false,
    this.decidedAt,
    this.addedAt,
    this.movedAt,
    this.movedTo,
    this.markSessionId,
    this.markedIn,
    this.copies = const [],
  });

  final String itemId;
  final String sessionId;
  final int orderIndex;
  final FileEntry file;
  final DecisionType decision;
  final String? destinationPresetId;
  final String? destinationLabel;
  final String? destinationUri;
  final ExecutionStatus executionStatus;
  final String? lastError;
  final String? conflictResolution;
  final bool applied;

  /// Skipped while reviewing: seen, and left for later. Marking the file
  /// clears it.
  final bool skipped;

  /// When the current mark was made. Null when that is not known: a mark from
  /// an older version, or one that Undo brought back.
  final DateTime? decidedAt;

  /// When the file joined, if that was after its cleanup started.
  final DateTime? addedAt;

  /// When Whittle moved the file after it was marked, and the name of the
  /// folder it went to. A new mark clears both.
  final DateTime? movedAt;
  final String? movedTo;

  /// The cleanup where the current mark was set, and its name. All cleanups
  /// that have the file share its mark. Null when it was set in this one
  /// before marks were shared.
  final String? markSessionId;
  final String? markedIn;

  /// The other copies a duplicate scan found of this file.
  final List<FileEntry> copies;

  /// [lastError] of a Discard that counts as done because the file was already
  /// deleted.
  static const String alreadyDeleted = 'Already deleted.';

  bool get wasAlreadyDeleted => applied && lastError == alreadyDeleted;

  bool get hasPendingDecision => !applied && decision != DecisionType.unmarked;

  /// Marked, not applied yet, and the mark was set in another cleanup.
  bool get markedElsewhere =>
      hasPendingDecision && markSessionId != null && markSessionId != sessionId;

  /// Kept or moved, so the file is still there and can get a new mark.
  bool get canMarkAgain =>
      applied &&
      (decision == DecisionType.keep || decision == DecisionType.move);

  /// Applied or marked, so nothing is left to choose.
  bool get isDecided => applied || decision != DecisionType.unmarked;

  SessionItem copyWith({
    String? itemId,
    String? sessionId,
    int? orderIndex,
    FileEntry? file,
    DecisionType? decision,
    String? destinationPresetId,
    bool clearDestination = false,
    String? destinationLabel,
    String? destinationUri,
    ExecutionStatus? executionStatus,
    String? lastError,
    bool clearError = false,
    String? conflictResolution,
    bool? applied,
    bool? skipped,
    DateTime? decidedAt,
    DateTime? addedAt,
    List<FileEntry>? copies,
  }) {
    return SessionItem(
      itemId: itemId ?? this.itemId,
      sessionId: sessionId ?? this.sessionId,
      orderIndex: orderIndex ?? this.orderIndex,
      file: file ?? this.file,
      decision: decision ?? this.decision,
      destinationPresetId: clearDestination
          ? null
          : (destinationPresetId ?? this.destinationPresetId),
      destinationLabel: clearDestination
          ? null
          : (destinationLabel ?? this.destinationLabel),
      destinationUri: clearDestination
          ? null
          : (destinationUri ?? this.destinationUri),
      executionStatus: executionStatus ?? this.executionStatus,
      lastError: clearError ? null : (lastError ?? this.lastError),
      conflictResolution: conflictResolution ?? this.conflictResolution,
      applied: applied ?? this.applied,
      skipped: skipped ?? this.skipped,
      decidedAt: decidedAt ?? this.decidedAt,
      addedAt: addedAt ?? this.addedAt,
      movedAt: movedAt,
      movedTo: movedTo,
      markSessionId: markSessionId,
      markedIn: markedIn,
      copies: copies ?? this.copies,
    );
  }
}

/// Whole percent, rounded down so 100% only ever means all of it.
int percentOf(int part, int total) => total == 0 ? 0 : part * 100 ~/ total;

@immutable
class UndoEntry {
  const UndoEntry({
    required this.seq,
    required this.sessionId,
    required this.itemId,
    required this.previousDecision,
    required this.previousPosition,
    this.previousDestPresetId,
    this.previousDestLabel,
    this.previousDestUri,
    this.retired = false,
  });

  final int seq;
  final String sessionId;
  final String itemId;
  final DecisionType previousDecision;
  final int previousPosition;
  final String? previousDestPresetId;
  final String? previousDestLabel;
  final String? previousDestUri;
  final bool retired;
}

@immutable
class CleanupSession {
  const CleanupSession({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.createdAt,
    required this.updatedAt,
    required this.currentIndex,
    required this.items,
    required this.activeUndoCount,
    this.originTabId,
    this.recursive = false,
    this.sourceKind,
    this.sourceLabel,
    this.sourceKey,
    this.activeReviewMs = 0,
    this.appliedReviewMs = 0,
    this.completedCounted = false,
  });

  final String id;
  final String title;
  final String subtitle;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int currentIndex;
  final List<SessionItem> items;
  final int activeUndoCount;
  final String? originTabId;
  final bool recursive;
  final String? sourceKind;
  final String? sourceLabel;

  /// See [SessionSummary.sourceKey].
  final String? sourceKey;
  final int activeReviewMs;
  final int appliedReviewMs;
  final bool completedCounted;

  List<SessionItem> get pendingMoves => items
      .where((i) => !i.applied && i.decision == DecisionType.move)
      .toList();

  List<SessionItem> get pendingDiscards => items
      .where((i) => !i.applied && i.decision == DecisionType.discard)
      .toList();

  List<SessionItem> get pendingKeeps => items
      .where((i) => !i.applied && i.decision == DecisionType.keep)
      .toList();

  int get pendingCount =>
      pendingMoves.length + pendingDiscards.length + pendingKeeps.length;

  /// Files that were not marked, skipped or applied.
  int get unseenCount => items.where((i) => !i.isDecided && !i.skipped).length;

  int get decidedCount => items.where((i) => i.isDecided).length;

  int get skippedCount => items.where((i) => i.skipped && !i.isDecided).length;

  int get pendingDiscardBytes => pendingDiscards
      .where(
        (item) =>
            item.executionStatus != ExecutionStatus.unavailable &&
            item.executionStatus != ExecutionStatus.changed,
      )
      .fold(
        0,
        (sum, item) =>
            sum + (item.file.sizeBytes > 0 ? item.file.sizeBytes : 0),
      );

  bool get hasUnresolvedFailures => items.any(
    (i) =>
        !i.applied &&
        (i.executionStatus == ExecutionStatus.failed ||
            i.executionStatus == ExecutionStatus.unavailable ||
            i.executionStatus == ExecutionStatus.changed ||
            i.executionStatus == ExecutionStatus.conflict ||
            i.executionStatus == ExecutionStatus.needsInspection ||
            i.executionStatus == ExecutionStatus.trashUnavailable),
  );

  /// This session with [changed] in place of the rows with the same ids.
  CleanupSession patched(List<SessionItem> changed, {int? undoCount}) {
    if (changed.isEmpty && undoCount == null) return this;
    final byId = {for (final i in changed) i.itemId: i};
    return copyWith(
      items: [for (final i in items) byId[i.itemId] ?? i],
      activeUndoCount: undoCount,
    );
  }

  CleanupSession copyWith({
    String? id,
    String? title,
    String? subtitle,
    DateTime? createdAt,
    DateTime? updatedAt,
    int? currentIndex,
    List<SessionItem>? items,
    int? activeUndoCount,
    String? originTabId,
    bool? recursive,
    String? sourceKind,
    String? sourceLabel,
    int? activeReviewMs,
    int? appliedReviewMs,
    bool? completedCounted,
  }) {
    return CleanupSession(
      id: id ?? this.id,
      title: title ?? this.title,
      subtitle: subtitle ?? this.subtitle,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      currentIndex: currentIndex ?? this.currentIndex,
      items: items ?? this.items,
      activeUndoCount: activeUndoCount ?? this.activeUndoCount,
      originTabId: originTabId ?? this.originTabId,
      recursive: recursive ?? this.recursive,
      sourceKind: sourceKind ?? this.sourceKind,
      sourceLabel: sourceLabel ?? this.sourceLabel,
      sourceKey: sourceKey,
      activeReviewMs: activeReviewMs ?? this.activeReviewMs,
      appliedReviewMs: appliedReviewMs ?? this.appliedReviewMs,
      completedCounted: completedCounted ?? this.completedCounted,
    );
  }
}

@immutable
class DuplicateGroup {
  const DuplicateGroup({
    required this.hash,
    required this.sizeBytes,
    required this.files,
  });

  final String hash;
  final int sizeBytes;
  final List<FileEntry> files;
}

/// Lightweight per-session counts for lists and the Home resume card. Built by
/// one aggregate query, so it never decodes every item of every session.
class SessionSummary {
  const SessionSummary({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.updatedAt,
    required this.currentIndex,
    required this.totalCount,
    required this.reviewedCount,
    this.skippedCount = 0,
    required this.discardCount,
    required this.discardBytes,
    required this.moveCount,
    required this.keepCount,
    required this.issueCount,
    this.kind,
    this.sourceKey,
    this.sourceFilter,
    this.filterKey,
    this.previewFiles = const [],
  });

  final String id;
  final String title;
  final String subtitle;
  final DateTime updatedAt;
  final int currentIndex;
  final String? kind;

  /// The suggestion or group this came from. Missing for files picked by
  /// hand, and for sessions from before this was saved.
  final String? sourceKey;

  /// The filters it was started with, ready to show.
  final String? sourceFilter;

  /// The same filters in an exact form, to compare. Missing without filters,
  /// and for sessions from before this was saved.
  final String? filterKey;
  final int totalCount;
  final int reviewedCount;

  /// Files skipped while reviewing, still without a choice.
  final int skippedCount;
  final int discardCount;
  final int discardBytes;
  final int moveCount;
  final int keepCount;
  final int issueCount;
  final List<FileEntry> previewFiles;

  /// Whether it was started with exactly these filters.
  bool hasFilter(String? key) =>
      key == filterKey && (key != null || sourceFilter == null);

  int get pendingCount => discardCount + moveCount + keepCount;
  double get progress => totalCount == 0 ? 0 : reviewedCount / totalCount;
  int get percent => percentOf(reviewedCount, totalCount);
  bool get isComplete => totalCount > 0 && reviewedCount >= totalCount;

  /// "Ready to check" once every file is marked, unless changes did not go
  /// through.
  String get completeLabel => _problems ?? 'Ready to check';

  String? get _problems => issueCount == 0
      ? null
      : '${formatCount(issueCount)} ${issueCount == 1 ? 'needs' : 'need'} '
            'a look';

  /// What still needs attention: "2 skipped", "3 need a look".
  List<String> get remarks => [
    if (skippedCount > 0) '${formatCount(skippedCount)} skipped',
    ?_problems,
  ];

  /// "In progress, 40%", or "95%, 2 skipped"
  String get statusLabel => _status('$percent%');

  /// The same with "49 of 50", so a cleanup of some files is not taken for one
  /// of the whole group.
  String get _coverage =>
      _status('${formatCount(reviewedCount)} of ${formatCount(totalCount)}');

  String _status(String soFar) => isComplete
      ? completeLabel
      : [if (remarks.isEmpty) 'In progress', soFar, ...remarks].join(', ');

  /// One line for all unfinished cleanups of a group or suggestion.
  static String? statusOf(List<SessionSummary> sessions) =>
      switch (sessions.length) {
        0 => null,
        1 => sessions.single._coverage,
        final n => '$n in progress',
      };
}
