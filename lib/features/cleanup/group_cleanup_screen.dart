import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../data/storage_gateway.dart';
import '../../design/design.dart';
import '../../domain/cleanup_grouping.dart';
import '../../domain/file_classifier.dart';
import '../../domain/library_reviews.dart';
import '../../domain/models/cleanup_history.dart';
import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../state/library_index.dart';
import '../../state/whittle_app_state.dart';
import '../../widgets/cleanup_thumbnail.dart';
import '../../widgets/library_scan_line.dart';
import '../duplicates/duplicate_images_screen.dart';
import '../home/start_session.dart';
import '../shell/app_shell.dart';

/// Group Cleanup screen: browse files grouped by Folder, File type,
/// or Month with search, shared Simple/Advanced filters, item count limits,
/// sorting, and what is left to review.
class GroupCleanupScreen extends StatefulWidget {
  const GroupCleanupScreen({super.key, this.showBackButton = true});

  final bool showBackButton;

  @override
  State<GroupCleanupScreen> createState() => _GroupCleanupScreenState();
}

class _GroupCleanupScreenState extends State<GroupCleanupScreen> {
  final TextEditingController _searchController = TextEditingController();

  CleanupGroupBy _groupBy = CleanupGroupBy.folder;
  CleanupGroupSort? _pickedSort;

  /// Months start with the newest one, like a calendar. The other groups
  /// start where the most space is.
  CleanupGroupSort get _sort =>
      _pickedSort ??
      (_groupBy == CleanupGroupBy.month
          ? CleanupGroupSort.newest
          : CleanupGroupSort.largestSize);
  FilterSelection _filterSelection = FilterSelection.all();
  CleanupItemLimit _itemLimit = CleanupItemLimit.all;
  bool _includeSubfolders = false;
  CleanupAgeFilter _ageFilter = CleanupAgeFilter.any;
  CleanupMinSizeFilter _minSizeFilter = CleanupMinSizeFilter.any;

  List<FileEntry> _allFiles = const [];
  LibraryReviews _reviews = const LibraryReviews();
  bool _loading = true;
  bool _starting = false;
  String _searchQuery = '';
  Timer? _searchWait;

  /// Grouping every file takes long with many files, so it runs only when
  /// something it uses changes, and not for each letter of a search.
  List<CleanupGroup> _grouped = const [];
  Object? _groupedFor;
  List<CleanupGroup> _found = const [];
  Object? _foundFor;

  late final LibraryIndex _index = WhittleScope.read(context).libraryIndex;
  int _shownRevision = -1;
  int _shownReviews = -1;
  Future<void>? _reading;
  bool _readAgain = false;
  bool _askedForScan = false;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      final text = _searchController.text;
      _searchWait?.cancel();
      if (text == _searchQuery) return;
      // Typing goes on undisturbed, and a cleared search shows at once.
      _searchWait = Timer(
        text.isEmpty ? Duration.zero : const Duration(milliseconds: 250),
        () {
          if (mounted) setState(() => _searchQuery = text);
        },
      );
    });
    _index.addListener(_onIndexChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadData());
  }

  void _onIndexChanged() {
    if (_index.revision != _shownRevision ||
        _index.reviewRevision != _shownReviews) {
      _loadData();
    }
  }

  @override
  void dispose() {
    _index.removeListener(_onIndexChanged);
    _searchWait?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  /// Shows the saved files, without waiting for a scan. Runs again when the
  /// files change, keeping the list on screen meanwhile.
  Future<void> _loadData() {
    _readAgain = true;
    return _reading ??= () async {
      while (_readAgain && mounted) {
        _readAgain = false;
        await _readFiles();
      }
    }().whenComplete(() => _reading = null);
  }

  Future<void> _readFiles() async {
    final state = WhittleScope.read(context);
    try {
      await _index.saved;
      final revision = _index.revision;
      final reviewRevision = _index.reviewRevision;
      // Marking files changes what is left, not the files themselves.
      final files = revision == _shownRevision
          ? _allFiles
          : await _index.allFiles();
      final reviews = await state.db.loadLibraryReviews();
      if (!mounted) return;
      setState(() {
        _shownRevision = revision;
        _allFiles = files;
        _shownReviews = reviewRevision;
        _reviews = reviews;
        _loading = false;
      });
      if (files.isEmpty && !_askedForScan) {
        _askedForScan = true;
        unawaited(_index.refresh());
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  int get _activeFilterCount {
    var count = 0;
    if (!_filterSelection.allTypesSelected) count++;
    if (_itemLimit != CleanupItemLimit.all) count++;
    if (_includeSubfolders) count++;
    if (_ageFilter != CleanupAgeFilter.any) count++;
    if (_minSizeFilter != CleanupMinSizeFilter.any) count++;
    return count;
  }

  Future<void> _pickGrouping() async {
    final c = WColors.of(context);
    final picked = await showWBottomSheet<CleanupGroupBy>(
      context: context,
      title: 'Group by',
      scrollable: false,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final mode in CleanupGroupBy.values)
            WListRow(
              leading: WRowIcon(_iconForGroupBy(mode)),
              title: mode.label,
              subtitle: switch (mode) {
                CleanupGroupBy.folder => 'Group files by their folder',
                CleanupGroupBy.fileType =>
                  'Images, videos, documents, and more',
                CleanupGroupBy.month => 'By the date taken, or last changed',
              },
              trailing: mode == _groupBy
                  ? Icon(Symbols.check_rounded, color: c.ink)
                  : null,
              onTap: () => Navigator.of(ctx).pop(mode),
            ),
        ],
      ),
    );
    if (picked != null && picked != _groupBy && mounted) {
      setState(() => _groupBy = picked);
    }
  }

  Future<void> _pickSort() async {
    final c = WColors.of(context);
    final picked = await showWBottomSheet<CleanupGroupSort>(
      context: context,
      title: 'Sort groups',
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final opt in CleanupGroupSort.values)
            WListRow(
              title: opt.label,
              trailing: opt == _sort
                  ? Icon(Symbols.check_rounded, color: c.ink)
                  : null,
              onTap: () => Navigator.of(ctx).pop(opt),
            ),
        ],
      ),
    );
    if (picked != null && picked != _sort && mounted) {
      setState(() => _pickedSort = picked);
    }
  }

  Future<void> _openFilters() async {
    var draftFilter = _filterSelection;
    var draftLimit = _itemLimit;
    var draftSubfolders = _includeSubfolders;
    var draftAge = _ageFilter;
    var draftMinSize = _minSizeFilter;
    var advancedMode = false;
    final expandedCats = <FileCategory>{};

    final applied = await showWBottomSheet<bool>(
      context: context,
      title: 'Filters',
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final c = WColors.of(ctx);
          final previewCount = buildCleanupGroups(
            files: _allFiles,
            groupBy: _groupBy,
            filterSelection: draftFilter,
            sort: _sort,
            searchQuery: _searchQuery,
            includeSubfolders: draftSubfolders,
            ageFilter: draftAge,
            minSizeFilter: draftMinSize,
          ).fold<int>(0, (sum, g) => sum + g.totalCount);

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'File types',
                      style: WType.label.copyWith(color: c.ink),
                    ),
                  ),
                  Text(
                    '$previewCount matching',
                    style: WType.figures(WType.caption)
                        .copyWith(color: c.inkMuted),
                  ),
                ],
              ),
              const SizedBox(height: WSpace.xs),
              WSegmented<bool>(
                expand: true,
                segments: const [
                  WSegment(value: false, label: 'Simple'),
                  WSegment(value: true, label: 'Advanced'),
                ],
                selected: advancedMode,
                onChanged: (v) => setSheetState(() => advancedMode = v),
              ),
              const SizedBox(height: WSpace.sm),
              if (!advancedMode)
                Wrap(
                  spacing: WSpace.xs,
                  runSpacing: WSpace.xs,
                  children: [
                    WChip(
                      label: 'All types',
                      selected: draftFilter.allTypesSelected,
                      onTap: () => setSheetState(() {
                        draftFilter = draftFilter.allTypesSelected
                            ? FilterSelection.none()
                            : FilterSelection.all();
                      }),
                    ),
                    for (final cat in FileCategory.values)
                      WChip(
                        label: cat.label,
                        selected:
                            draftFilter.stateForCategory(cat) ==
                            CategorySelectionState.all,
                        partial:
                            draftFilter.stateForCategory(cat) ==
                            CategorySelectionState.partial,
                        onTap: () => setSheetState(() {
                          draftFilter = draftFilter.toggleCategory(cat);
                        }),
                      ),
                  ],
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final cat in FileCategory.values) ...[
                      Builder(
                        builder: (_) {
                          final exts =
                              FileClassifier.categoryExtensions[cat] ??
                              const <String>[];
                          final st = draftFilter.stateForCategory(cat);
                          final open = expandedCats.contains(cat);
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  WChip(
                                    label: cat.label,
                                    selected: st == CategorySelectionState.all,
                                    partial:
                                        st == CategorySelectionState.partial,
                                    onTap: () => setSheetState(() {
                                      draftFilter = draftFilter.toggleCategory(
                                        cat,
                                      );
                                    }),
                                  ),
                                  if (exts.isNotEmpty) ...[
                                    const Spacer(),
                                    WButton.text(
                                      label: open
                                          ? 'Hide formats'
                                          : '${exts.length} formats',
                                      onPressed: () => setSheetState(() {
                                        if (!expandedCats.remove(cat)) {
                                          expandedCats.add(cat);
                                        }
                                      }),
                                    ),
                                  ],
                                ],
                              ),
                              if (open && exts.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    left: WSpace.sm,
                                    top: WSpace.xxs,
                                    bottom: WSpace.xs,
                                  ),
                                  child: Wrap(
                                    spacing: WSpace.xxs,
                                    runSpacing: WSpace.xxs,
                                    children: [
                                      for (final ext in exts)
                                        WChip(
                                          label: '.$ext',
                                          selected: draftFilter
                                              .isFormatSelected(cat, ext),
                                          onTap: () => setSheetState(() {
                                            draftFilter = draftFilter
                                                .toggleFormat(cat, ext);
                                          }),
                                        ),
                                    ],
                                  ),
                                ),
                              const SizedBox(height: WSpace.xxs),
                            ],
                          );
                        },
                      ),
                    ],
                  ],
                ),
              const SizedBox(height: WSpace.md),
              Text(
                'Item count limit per session',
                style: WType.label.copyWith(color: c.ink),
              ),
              const SizedBox(height: WSpace.xxs),
              Text(
                'Applied after filtering, newest files first.',
                style: WType.caption.copyWith(color: c.inkMuted),
              ),
              const SizedBox(height: WSpace.xs),
              WSegmented<CleanupItemLimit>(
                expand: true,
                segments: const [
                  WSegment(value: CleanupItemLimit.all, label: 'All'),
                  WSegment(value: CleanupItemLimit.newest50, label: '50'),
                  WSegment(value: CleanupItemLimit.newest100, label: '100'),
                  WSegment(value: CleanupItemLimit.newest250, label: '250'),
                ],
                selected: draftLimit,
                onChanged: (v) => setSheetState(() => draftLimit = v),
              ),
              const SizedBox(height: WSpace.md),
              Text('Folder scope', style: WType.label.copyWith(color: c.ink)),
              const SizedBox(height: WSpace.xs),
              WSegmented<bool>(
                expand: true,
                segments: const [
                  WSegment(value: false, label: 'This folder only'),
                  WSegment(value: true, label: 'Include subfolders'),
                ],
                selected: draftSubfolders,
                onChanged: (v) => setSheetState(() => draftSubfolders = v),
              ),
              const SizedBox(height: WSpace.md),
              Text('Age', style: WType.label.copyWith(color: c.ink)),
              const SizedBox(height: WSpace.xs),
              Wrap(
                spacing: WSpace.xs,
                runSpacing: WSpace.xs,
                children: [
                  for (final age in CleanupAgeFilter.values)
                    WChip(
                      label: age.label,
                      selected: draftAge == age,
                      onTap: () => setSheetState(() => draftAge = age),
                    ),
                ],
              ),
              const SizedBox(height: WSpace.md),
              Text('Minimum size', style: WType.label.copyWith(color: c.ink)),
              const SizedBox(height: WSpace.xs),
              Wrap(
                spacing: WSpace.xs,
                runSpacing: WSpace.xs,
                children: [
                  for (final sz in CleanupMinSizeFilter.values)
                    WChip(
                      label: sz.label,
                      selected: draftMinSize == sz,
                      onTap: () => setSheetState(() => draftMinSize = sz),
                    ),
                ],
              ),
            ],
          );
        },
      ),
      footer: (ctx) => Row(
        children: [
          WButton.text(
            label: 'Reset',
            onPressed: () {
              draftFilter = FilterSelection.all();
              draftLimit = CleanupItemLimit.all;
              draftSubfolders = false;
              draftAge = CleanupAgeFilter.any;
              draftMinSize = CleanupMinSizeFilter.any;
              Navigator.of(ctx).pop(true);
            },
          ),
          const Spacer(),
          WButton.primary(
            label: 'Apply filters',
            onPressed: () => Navigator.of(ctx).pop(true),
          ),
        ],
      ),
    );

    if (applied == true && mounted) {
      setState(() {
        _filterSelection = draftFilter;
        _itemLimit = draftLimit;
        _includeSubfolders = draftSubfolders;
        _ageFilter = draftAge;
        _minSizeFilter = draftMinSize;
      });
    }
  }

  Future<void> _openGroup(CleanupGroup group) async {
    if (_starting) return;
    setState(() => _starting = true);
    try {
      await chooseCleanup(
        context,
        title: group.title,
        files: group.files,
        matching: switch (group.matching) {
          final found? => (files: found, query: _searchQuery),
          null => null,
        },
        limit: _itemLimit.maxCount,
        source: CleanupSource(
          kind: CleanupSourceKind.groupCleanup,
          key: group.id,
          filter: describeCleanupFilters(
            filterSelection: _filterSelection,
            ageFilter: _ageFilter,
            minSizeFilter: _minSizeFilter,
            itemLimit: _itemLimit,
          ),
          filterKey: cleanupFilterKey(
            filterSelection: _filterSelection,
            ageFilter: _ageFilter,
            minSizeFilter: _minSizeFilter,
            itemLimit: _itemLimit,
          ),
        ),
      );
      if (mounted) await _loadData();
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  static IconData _iconForGroupBy(CleanupGroupBy mode) => switch (mode) {
    CleanupGroupBy.folder => Symbols.folder_rounded,
    CleanupGroupBy.fileType => Symbols.category_rounded,
    CleanupGroupBy.month => Symbols.calendar_month_rounded,
  };

  List<CleanupGroup> get _groups {
    final groupedFor = (
      _allFiles,
      _reviews,
      _groupBy,
      _filterSelection,
      _sort,
      _includeSubfolders,
      _ageFilter,
      _minSizeFilter,
    );
    if (groupedFor != _groupedFor) {
      _groupedFor = groupedFor;
      _grouped = buildCleanupGroups(
        files: _allFiles,
        groupBy: _groupBy,
        filterSelection: _filterSelection,
        sort: _sort,
        includeSubfolders: _includeSubfolders,
        ageFilter: _ageFilter,
        minSizeFilter: _minSizeFilter,
        reviews: _reviews,
      );
    }
    final foundFor = (_grouped, _searchQuery);
    if (foundFor != _foundFor) {
      _foundFor = foundFor;
      _found = searchCleanupGroups(_grouped, _searchQuery);
    }
    return _found;
  }

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final state = WhittleScope.of(context);
    final groups = _groups;
    final filterCount = _activeFilterCount;
    final shell = AppShellScope.maybeOf(context);

    return Scaffold(
      backgroundColor: c.paper,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(
                WSpace.xxs,
                WSpace.xxs,
                WSpace.gutter,
                WSpace.xxs,
              ),
              child: Row(
                children: [
                  if (widget.showBackButton)
                    WIconButton(
                      icon: Symbols.arrow_back_rounded,
                      tooltip: 'Back',
                      onPressed: () => Navigator.of(context).maybePop(),
                    )
                  else if (shell != null)
                    WIconButton(
                      icon: Symbols.menu_rounded,
                      tooltip: 'Navigation menu',
                      onPressed: shell.openDrawer,
                    )
                  else
                    const SizedBox(width: WSpace.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Group cleanup',
                          style: WType.title.copyWith(color: c.ink),
                        ),
                        if (!_loading)
                          Text(
                            '${groups.length} '
                            '${groups.length == 1 ? 'group' : 'groups'}',
                            style: WType.figures(WType.caption)
                                .copyWith(color: c.inkMuted),
                          ),
                      ],
                    ),
                  ),
                  WPressable(
                    borderRadius: WRadius.pillAll,
                    onTap: () {
                      if (shell != null) {
                        shell.openDuplicates();
                      } else {
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const DuplicateImagesScreen(),
                          ),
                        );
                      }
                    },
                    child: Container(
                      height: 36,
                      padding: const EdgeInsets.symmetric(
                        horizontal: WSpace.sm,
                      ),
                      decoration: BoxDecoration(
                        color: c.surface,
                        borderRadius: WRadius.pillAll,
                        border: Border.all(color: c.border),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Symbols.content_copy_rounded,
                            size: 16,
                            color: c.ink,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Duplicates',
                            style: WType.caption.copyWith(
                              color: c.ink,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            // Search bar
            Padding(
              padding: const EdgeInsets.fromLTRB(
                WSpace.gutter,
                WSpace.xxs,
                WSpace.gutter,
                WSpace.xs,
              ),
              child: Container(
                height: 44,
                decoration: BoxDecoration(
                  color: c.sunken,
                  borderRadius: WRadius.pillAll,
                  border: Border.all(color: c.hairline),
                ),
                padding: const EdgeInsets.symmetric(horizontal: WSpace.sm),
                child: Row(
                  children: [
                    Icon(Symbols.search_rounded, size: 20, color: c.inkMuted),
                    const SizedBox(width: WSpace.xs),
                    Expanded(
                      child: TextField(
                        controller: _searchController,
                        style: WType.body.copyWith(color: c.ink),
                        decoration: InputDecoration(
                          isDense: true,
                          filled: false,
                          contentPadding: EdgeInsets.zero,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          hintText: 'Search folders, types, or files',
                          hintStyle: WType.body.copyWith(color: c.inkSubtle),
                        ),
                      ),
                    ),
                    if (_searchQuery.isNotEmpty)
                      GestureDetector(
                        onTap: () => _searchController.clear(),
                        child: Icon(
                          Symbols.close_rounded,
                          size: 18,
                          color: c.inkMuted,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            // 3 Dropdown Pills: Grouping, Filters, Sort
            Padding(
              padding: const EdgeInsets.fromLTRB(
                WSpace.gutter,
                0,
                WSpace.gutter,
                WSpace.xs,
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _DropdownPill(
                      icon: _iconForGroupBy(_groupBy),
                      label: _groupBy.label,
                      semanticLabel: 'Grouping: ${_groupBy.label}',
                      onTap: _pickGrouping,
                    ),
                    const SizedBox(width: WSpace.xs),
                    _DropdownPill(
                      icon: Symbols.tune_rounded,
                      label: filterCount > 0
                          ? 'Filters ($filterCount)'
                          : 'Filters',
                      selected: filterCount > 0,
                      semanticLabel: 'Filters',
                      onTap: _openFilters,
                    ),
                    const SizedBox(width: WSpace.xs),
                    _DropdownPill(
                      icon: Symbols.swap_vert_rounded,
                      label: _sort.label,
                      semanticLabel: 'Sort: ${_sort.label}',
                      onTap: _pickSort,
                    ),
                  ],
                ),
              ),
            ),
            LibraryScanLine(index: _index),
            // Group cards list
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _allFiles.isEmpty && _index.refreshing
                  ? const WEmptyState(
                      message: 'Groups appear here as files are found.',
                    )
                  : groups.isEmpty
                  ? WEmptyState(
                      message: filterCount > 0 || _searchQuery.isNotEmpty
                          ? 'No groups match these filters.'
                          : 'No files to group right now.',
                      actionLabel: filterCount > 0 || _searchQuery.isNotEmpty
                          ? 'Reset filters'
                          : 'Refresh',
                      onAction: () {
                        if (filterCount > 0 || _searchQuery.isNotEmpty) {
                          _searchController.clear();
                          setState(() {
                            _filterSelection = FilterSelection.all();
                            _itemLimit = CleanupItemLimit.all;
                            _includeSubfolders = false;
                            _ageFilter = CleanupAgeFilter.any;
                            _minSizeFilter = CleanupMinSizeFilter.any;
                          });
                        } else {
                          _index.refresh();
                        }
                      },
                    )
                  : RefreshIndicator(
                      color: c.ink,
                      // The Updating line shows the scan, so the pull lets
                      // go at once.
                      onRefresh: () async => unawaited(
                        _index.refresh().then((_) {
                          if (mounted) return _loadData();
                        }),
                      ),
                      child: ListView.separated(
                        padding: EdgeInsets.fromLTRB(
                          WSpace.gutter,
                          WSpace.xs,
                          WSpace.gutter,
                          MediaQuery.paddingOf(context).bottom + WSpace.xl,
                        ),
                        itemCount: groups.length,
                        separatorBuilder: (_, _) =>
                            const SizedBox(height: WSpace.xs),
                        itemBuilder: (_, i) {
                          final g = groups[i];
                          return _GroupCard(
                            group: g,
                            inProgress: state.sessionsFrom(g.id),
                            itemLimit: _itemLimit,
                            gateway: state.gateway,
                            onTap: () => _openGroup(g),
                          );
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DropdownPill extends StatelessWidget {
  const _DropdownPill({
    required this.icon,
    required this.label,
    required this.semanticLabel,
    required this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final String semanticLabel;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final bg = selected ? c.ink : c.surface;
    final fg = selected ? c.onInk : c.ink;
    return Semantics(
      button: true,
      label: semanticLabel,
      child: WPressable(
        borderRadius: WRadius.pillAll,
        onTap: onTap,
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: WSpace.sm),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: WRadius.pillAll,
            border: Border.all(color: selected ? c.ink : c.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: fg),
              const SizedBox(width: 6),
              Text(
                label,
                style: WType.caption.copyWith(
                  color: fg,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(width: 2),
              Icon(Symbols.keyboard_arrow_down_rounded, size: 16, color: fg),
            ],
          ),
        ),
      ),
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({
    required this.group,
    required this.inProgress,
    required this.itemLimit,
    required this.gateway,
    required this.onTap,
  });

  final CleanupGroup group;

  /// Unfinished cleanups of this group, whatever their filters were.
  final List<SessionSummary> inProgress;
  final CleanupItemLimit itemLimit;
  final StorageGateway gateway;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final completed = group.isCompleted;
    final cap = itemLimit.maxCount;
    final status = SessionSummary.statusOf(inProgress);

    return WCard(
      padding: EdgeInsets.zero,
      child: WPressable(
        borderRadius: WRadius.mdAll,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(WSpace.sm),
          child: Row(
            children: [
              CleanupThumbnail(
                files: CleanupThumbnail.pick(
                  group.left.isEmpty ? group.files : group.left,
                ),
                gateway: gateway,
                size: 64,
                // Several at once have no single progress to show.
                progress: switch (inProgress.length) {
                  0 => completed ? 1 : null,
                  1 => inProgress.single.progress,
                  _ => null,
                },
              ),
              const SizedBox(width: WSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      group.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: WType.label.copyWith(
                        color: completed ? c.inkSubtle : c.ink,
                        decoration: completed
                            ? TextDecoration.lineThrough
                            : TextDecoration.none,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            group.statusLabel,
                            style: WType.figures(WType.caption)
                                .copyWith(color: c.inkMuted),
                          ),
                        ),
                        const SizedBox(width: WSpace.xs),
                        Text(
                          formatBytes(group.totalBytes),
                          style: WType.figures(WType.caption)
                              .copyWith(color: c.inkSubtle),
                        ),
                      ],
                    ),
                    if (status != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        status,
                        style: WType.figures(WType.caption)
                            .copyWith(color: c.ink),
                      ),
                    ],
                    if (cap != null && group.left.length > cap) ...[
                      const SizedBox(height: 2),
                      Text(
                        'Opens newest $cap files',
                        style: WType.caption.copyWith(
                          color: c.inkSubtle,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: WSpace.xs),
              Semantics(
                button: true,
                label: 'Review ${group.title}',
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: completed ? c.keepTint : Colors.transparent,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: completed ? c.keep : c.border,
                      width: 1.5,
                    ),
                  ),
                  child: Icon(
                    completed
                        ? Symbols.check_rounded
                        : Symbols.arrow_forward_rounded,
                    size: 20,
                    color: completed ? c.keep : c.ink,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
