import 'dart:async';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:path/path.dart' as p;

import '../../data/storage_gateway.dart';
import '../../design/design.dart';
import '../../domain/models/cleanup_history.dart';
import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../domain/search_query.dart';
import '../../state/whittle_app_state.dart';
import '../../widgets/access_resume_observer.dart';
import '../../widgets/ask_name.dart';
import '../../widgets/file_thumbnail.dart';
import '../home/start_session.dart';
import '../review/review_screen.dart';
import '../shell/app_shell.dart';
import 'file_preview_screen.dart';

/// Tabbed file browser with All Files Access gate, interactive folder-only
/// breadcrumbs, Compact/Detailed/Grid/Gallery views with fast folder sizes,
/// multi-token and recursive search, multi-select Copy/Move/Rename, and a
/// persistent 6-icon bottom toolbar.
class FilesScreen extends StatefulWidget {
  const FilesScreen({
    super.key,
    this.folderTabId,
    this.embeddedInShell = false,
  });

  final String? folderTabId;
  final bool embeddedInShell;

  @override
  State<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends State<FilesScreen>
    with WidgetsBindingObserver, AccessResumeObserver {
  final Map<String, ScrollController> _scroll = {};
  final TextEditingController _search = TextEditingController();
  bool _searching = false;
  bool _requestingAccess = false;
  FilesSearchScope _searchScope = FilesSearchScope.thisFolder;
  bool _searchRegex = false;
  FileCategory? _searchCategory;
  int _searchMinBytes = 0;
  Timer? _searchDebounce;
  int _searchGen = 0;
  bool _searchRunning = false;
  int _searchScannedCount = 0;
  int _searchFoundCount = 0;
  List<FileEntry> _indexedSearchResults = const [];
  String? _lastIndexedTabUri;

  @override
  void dispose() {
    _searchDebounce?.cancel();
    for (final c in _scroll.values) {
      c.dispose();
    }
    _search.dispose();
    super.dispose();
  }

  int _resolveTabIndex(WhittleAppState state) {
    if (widget.folderTabId != null) {
      final idx = state.folderTabIndexById(widget.folderTabId);
      if (idx >= 0) return idx;
    }
    return state.folderTabs.isEmpty ? -1 : state.activeTabIndex;
  }

  ScrollController _controllerFor(FolderTabState tab) {
    return _scroll.putIfAbsent(tab.id, () {
      final ctrl = ScrollController(initialScrollOffset: tab.scrollOffset);
      ctrl.addListener(() {
        if (ctrl.hasClients) tab.scrollOffset = ctrl.offset;
      });
      return ctrl;
    });
  }

  Future<void> _requestAllFiles(WhittleAppState state) async {
    if (_requestingAccess) return;
    setState(() => _requestingAccess = true);
    try {
      await state.requestAllFilesAccess();
    } finally {
      if (mounted) setState(() => _requestingAccess = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final state = WhittleScope.of(context);

    // Option A: Files is locked until All Files Access (Android 11+) or
    // WRITE_EXTERNAL_STORAGE (Android 7-10) is granted.
    if (!state.hasAllFilesAccess) {
      return Scaffold(
        backgroundColor: c.paper,
        body: SafeArea(
          top: !widget.embeddedInShell,
          child: _AllFilesAccessGate(
            sdkInt: state.gateway.sdkInt,
            showBackButton: !widget.embeddedInShell,
            loading: _requestingAccess,
            onAllow: () => _requestAllFiles(state),
            onBack: () => Navigator.of(context).maybePop(),
          ),
        ),
      );
    }

    final tabIdx = _resolveTabIndex(state);
    final tab = tabIdx >= 0 && tabIdx < state.folderTabs.length
        ? state.folderTabs[tabIdx]
        : null;
    final selecting = tab != null && tab.selectedUris.isNotEmpty;

    if (tab != null && _search.text != tab.searchQuery) {
      _search.value = TextEditingValue(
        text: tab.searchQuery,
        selection: TextSelection.collapsed(offset: tab.searchQuery.length),
      );
    }

    if (tab != null &&
        _isIndexedSearch &&
        _lastIndexedTabUri != tab.currentUri) {
      _lastIndexedTabUri = tab.currentUri;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scheduleIndexedSearch(state, tab, immediate: true);
      });
    }

    // Changed while another screen was open.
    if (tab != null &&
        tab.needsReload &&
        (ModalRoute.of(context)?.isCurrent ?? true)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !tab.needsReload) return;
        unawaited(state.loadTabEntries(tabIdx));
        _scheduleIndexedSearch(state, tab, immediate: true);
      });
    }

    final matcher = tab == null
        ? SearchMatcher.empty
        : _activeMatcher(tab.searchQuery);
    final visibleEntries = tab == null ? const <FileEntry>[] : _visible(tab);
    final visibleFileCount = visibleEntries.where((e) => !e.isDirectory).length;

    // Back leaves selection, then search, then walks up the folder history.
    final inSubfolder = tab != null && tab.history.isNotEmpty;
    final canLeave = !selecting && !_searching && !inSubfolder;
    return PopScope(
      canPop: canLeave,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (selecting) {
          state.clearTabSelection(tabIdx);
        } else if (_searching) {
          _closeSearch(state, tabIdx);
        } else if (inSubfolder) {
          state.navigateTabBack(tabIdx);
        }
      },
      child: Scaffold(
        backgroundColor: c.paper,
        bottomNavigationBar: selecting
            ? _SelectionBar(
                count: tab.selectedUris.length,
                onClean: () => _cleanSelected(context, state, tab),
                onMove: () => _transfer(context, state, tab, isMove: true),
                onCopy: () => _transfer(context, state, tab, isMove: false),
                onRename: tab.selectedUris.length == 1
                    ? () => _rename(context, state, tab)
                    : null,
              )
            : tab == null
            ? null
            : _FilesBottomToolbar(
                viewMode: tab.viewMode,
                onSearch: () => setState(() => _searching = true),
                onOpenViewMenu: () =>
                    _openViewModeSheet(context, state, tab, tabIdx),
                onAdd: () => _openAddSheet(context, state, tab, tabIdx),
                onRefresh: () =>
                    state.loadTabEntries(tabIdx, forceMetrics: true),
                onSort: () => _openSortSheet(context, state, tab, tabIdx),
                onClean: () => _cleanFolder(context, state, tab),
              ),
        body: SafeArea(
          top: !widget.embeddedInShell,
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (selecting)
                _SelectionTopBar(
                  count: tab.selectedUris.length,
                  onClose: () => state.clearTabSelection(tabIdx),
                  onSelectAll: () => _selectAll(state, tab, tabIdx),
                )
              else if (_searching && tab != null) ...[
                _SearchBar(
                  controller: _search,
                  hint: _searchHint(tab),
                  regexEnabled: _searchRegex,
                  hasRegexError: matcher.hasError,
                  onToggleRegex: () {
                    setState(() => _searchRegex = !_searchRegex);
                    _scheduleIndexedSearch(state, tab, immediate: true);
                  },
                  onChanged: (v) {
                    state.setTabSearch(tabIdx, v);
                    _scheduleIndexedSearch(state, tab);
                  },
                  onClose: () => _closeSearch(state, tabIdx),
                ),
                if (matcher.hasError)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      WSpace.gutter,
                      0,
                      WSpace.gutter,
                      WSpace.xs,
                    ),
                    child: Text(
                      'Invalid regex: ${matcher.regexError}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: WType.caption.copyWith(color: c.warning),
                    ),
                  ),
                _SearchControlsBar(
                  scope: _searchScope,
                  category: _searchCategory,
                  minBytes: _searchMinBytes,
                  onSelectScope: (scope) {
                    if (_searchScope == scope) return;
                    setState(() {
                      _searchScope = scope;
                      _lastIndexedTabUri = tab.currentUri;
                      if (scope == FilesSearchScope.thisFolder) {
                        _searchDebounce?.cancel();
                        _searchGen++;
                        _searchRunning = false;
                        _indexedSearchResults = const [];
                      }
                    });
                    if (scope != FilesSearchScope.thisFolder) {
                      _scheduleIndexedSearch(state, tab, immediate: true);
                    }
                  },
                  onPickCategory: () =>
                      _openSearchCategorySheet(context, state, tab),
                  onClearCategory: () {
                    setState(() => _searchCategory = null);
                    _scheduleIndexedSearch(state, tab, immediate: true);
                  },
                  onPickMinSize: () =>
                      _openSearchMinSizeSheet(context, state, tab),
                  onClearMinSize: () {
                    setState(() => _searchMinBytes = 0);
                    _scheduleIndexedSearch(state, tab, immediate: true);
                  },
                ),
                if ((_hasActiveSearchQuery(tab) || _hasActiveSearchFilters) &&
                    !_searchRunning &&
                    !matcher.hasError &&
                    visibleFileCount > 0)
                  _SearchResultsBar(
                    totalCount: visibleEntries.length,
                    fileCount: visibleFileCount,
                    onClean: () => _cleanSearchResults(
                      context,
                      state,
                      tab,
                      visibleEntries.where((e) => !e.isDirectory).toList(),
                    ),
                  ),
              ] else ...[
                if (!widget.embeddedInShell)
                  _StandaloneHeader(
                    title: tab?.title ?? 'Files',
                    subtitle: tab == null ? null : _folderSummary(tab),
                    onBack: () => inSubfolder
                        ? state.navigateTabBack(tabIdx)
                        : Navigator.of(context).maybePop(),
                    onTabMenu: tab == null
                        ? null
                        : () => _tabMenu(context, state, tabIdx),
                  )
                else if (tab != null)
                  _EmbeddedHeader(
                    title: tab.title,
                    subtitle: _folderSummary(tab),
                    onOpenDrawer: AppShellScope.maybeOf(context)?.openDrawer,
                  ),
                if (!widget.embeddedInShell && state.folderTabs.isNotEmpty)
                  _TabStrip(
                    state: state,
                    onOpenMenu: () => _tabMenu(context, state, tabIdx),
                    onNewTab: () => _newTab(context, state),
                  ),
                if (tab != null)
                  _BreadcrumbBar(
                    tab: tab,
                    canGoUp: inSubfolder,
                    onGoUp: () => state.navigateTabBack(tabIdx),
                    onTapAncestor: (historyIndex) =>
                        state.navigateTabToBreadcrumb(tabIdx, historyIndex),
                  ),
              ],
              if ((tab != null && tab.isLoading) || _searchRunning)
                WProgressBar(
                  value: null,
                  semanticLabel: _searchRunning
                      ? 'Searching files'
                      : 'Opening folder',
                )
              else
                const SizedBox(height: 2),
              Expanded(
                child: tab == null
                    ? WEmptyState(
                        message: 'No folders open yet.',
                        actionLabel: 'Open storage',
                        onAction: () => state.refreshAccessAndData(),
                      )
                    : _content(context, state, tab, tabIdx, matcher),
              ),
            ],
          ),
        ),
      ),
    );
  }

  bool get _isIndexedSearch =>
      _searching && _searchScope != FilesSearchScope.thisFolder;

  bool get _hasActiveSearchFilters =>
      _searchCategory != null || _searchMinBytes > 0;

  bool _hasActiveSearchQuery(FolderTabState tab) =>
      tab.searchQuery.trim().isNotEmpty;

  SearchMatcher _activeMatcher(String query) =>
      SearchMatcher.parse(query, useRegex: _searchRegex);

  String _searchHint(FolderTabState tab) => switch (_searchScope) {
    FilesSearchScope.thisFolder => 'Search in ${tab.title}',
    FilesSearchScope.subfolders => 'Search subfolders of ${tab.title}',
    FilesSearchScope.everywhere => 'Search everywhere',
  };

  void _scheduleIndexedSearch(
    WhittleAppState state,
    FolderTabState tab, {
    bool immediate = false,
  }) {
    _searchDebounce?.cancel();
    if (!_isIndexedSearch) {
      if (_searchRunning) setState(() => _searchRunning = false);
      return;
    }

    final matcher = _activeMatcher(tab.searchQuery);
    if (matcher.hasError || (matcher.isEmpty && !_hasActiveSearchFilters)) {
      _searchGen++;
      setState(() {
        _searchRunning = false;
        _indexedSearchResults = const [];
      });
      return;
    }

    final gen = ++_searchGen;
    setState(() {
      _searchRunning = true;
      _searchScannedCount = 0;
      _searchFoundCount = 0;
    });

    Future<void> run() async {
      final results = await state.db.searchLibraryFiles(
        matcher: matcher,
        scopeFolderPath: _searchScope == FilesSearchScope.subfolders
            ? tab.currentUri
            : null,
        storageRoot: state.gateway.internalStorageRoot,
        categories: _searchCategory == null ? null : {_searchCategory!},
        minBytes: _searchMinBytes,
        limit: 250,
        isCancelled: () => !mounted || gen != _searchGen,
        onProgress: (scanned, found) {
          if (!mounted || gen != _searchGen) return;
          setState(() {
            _searchScannedCount = scanned;
            _searchFoundCount = found;
          });
        },
      );
      if (!mounted || gen != _searchGen) return;
      setState(() {
        _indexedSearchResults = results;
        _searchRunning = false;
        _searchScannedCount = 0;
        _searchFoundCount = 0;
      });
    }

    if (immediate) {
      unawaited(run());
    } else {
      _searchDebounce = Timer(
        const Duration(milliseconds: 140),
        () => unawaited(run()),
      );
    }
  }

  void _closeSearch(WhittleAppState state, int tabIdx) {
    _searchDebounce?.cancel();
    _searchGen++;
    if (tabIdx >= 0) state.setTabSearch(tabIdx, '');
    setState(() {
      _searching = false;
      _searchScope = FilesSearchScope.thisFolder;
      _searchRegex = false;
      _searchCategory = null;
      _searchMinBytes = 0;
      _searchRunning = false;
      _searchScannedCount = 0;
      _searchFoundCount = 0;
      _indexedSearchResults = const [];
      _lastIndexedTabUri = null;
    });
  }

  void _selectAll(WhittleAppState state, FolderTabState tab, int tabIdx) {
    for (final e in _visible(tab)) {
      if (!tab.selectedUris.contains(e.uri)) {
        state.toggleTabSelection(tabIdx, e.uri);
      }
    }
  }

  String? _folderSummary(FolderTabState tab) {
    if (tab.isLoading && tab.entries.isEmpty) return null;
    if (tab.loadError != null) return null;
    final visible = _visible(tab);
    if (visible.isEmpty) return 'Empty folder';
    final folders = visible.where((e) => e.isDirectory).length;
    final files = visible.length - folders;
    return [
      if (folders > 0) '$folders ${folders == 1 ? 'folder' : 'folders'}',
      if (files > 0) '$files ${files == 1 ? 'file' : 'files'}',
    ].join(', ');
  }

  List<FileEntry> _visible(FolderTabState tab) {
    if (_isIndexedSearch) return _indexedSearchResults;
    final matcher = _activeMatcher(tab.searchQuery);
    if (!_searching && matcher.isEmpty) return tab.entries;
    if (matcher.hasError) return const [];
    if (matcher.isEmpty && !_hasActiveSearchFilters) return tab.entries;

    final matches = <FileEntry>[];
    for (final e in tab.entries) {
      if (!matcher.isEmpty && !matcher.matches(e.name)) continue;
      if (_searchCategory != null &&
          (e.isDirectory || e.category != _searchCategory)) {
        continue;
      }
      if (_searchMinBytes > 0 &&
          (e.isDirectory || e.sizeBytes < _searchMinBytes)) {
        continue;
      }
      matches.add(e);
    }
    if (!matcher.isEmpty && matches.length > 1) {
      final scores = <String, int>{
        for (final e in matches) e.uri: matcher.relevanceScore(e.name),
      };
      matches.sort((a, b) {
        final byScore = (scores[b.uri] ?? 0).compareTo(scores[a.uri] ?? 0);
        if (byScore != 0) return byScore;
        if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    }
    return matches;
  }

  Widget _content(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
    int tabIdx,
    SearchMatcher matcher,
  ) {
    final c = WColors.of(context);
    if (tab.isLoading && tab.entries.isEmpty) return const SizedBox.shrink();
    if (tab.loadError != null && !_isIndexedSearch) {
      return WEmptyState(
        message: "This folder couldn't be opened. ${tab.loadError}",
        actionLabel: 'Try again',
        onAction: () => state.loadTabEntries(tabIdx, forceMetrics: true),
      );
    }
    if (_isIndexedSearch &&
        !_searchRunning &&
        matcher.isEmpty &&
        !_hasActiveSearchFilters) {
      return WEmptyState(
        message: _searchScope == FilesSearchScope.subfolders
            ? 'Type to search inside ${tab.title} and its subfolders.'
            : 'Type to search all indexed files on your phone.',
      );
    }
    if (_searching && matcher.hasError) {
      return const WEmptyState(
        message: 'Check the regular expression pattern above.',
      );
    }
    final visible = _visible(tab);
    if (visible.isEmpty) {
      if (_searchRunning) {
        if (_searchScannedCount <= 0) return const SizedBox.shrink();
        final label = _searchFoundCount > 0
            ? 'Searching… checked $_searchScannedCount files, $_searchFoundCount found'
            : 'Searching… checked $_searchScannedCount files';
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(WSpace.gutter),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: WType.figures(WType.caption).copyWith(color: c.inkMuted),
            ),
          ),
        );
      }
      final queryText = tab.searchQuery.trim();
      return WEmptyState(
        message: queryText.isEmpty && !_hasActiveSearchFilters
            ? '${tab.title} is empty.'
            : queryText.isEmpty
            ? 'No files match those filters.'
            : _searchScope == FilesSearchScope.thisFolder
            ? 'Nothing called "$queryText" here.'
            : 'No indexed files match "$queryText".',
      );
    }
    final selecting = tab.selectedUris.isNotEmpty;
    final ctrl = _controllerFor(tab);
    final folders = visible.where((e) => e.isDirectory).length;
    final files = visible.length - folders;
    final footer = Padding(
      padding: const EdgeInsets.fromLTRB(0, WSpace.md, 0, WSpace.xl),
      child: Text(
        [
          if (folders > 0) '$folders ${folders == 1 ? 'folder' : 'folders'}',
          if (files > 0) '$files ${files == 1 ? 'file' : 'files'}',
        ].join(', '),
        textAlign: TextAlign.center,
        style: WType.figures(WType.caption).copyWith(color: c.inkSubtle),
      ),
    );

    void tap(FileEntry e) {
      if (selecting) {
        state.toggleTabSelection(tabIdx, e.uri);
      } else if (e.isDirectory) {
        state.navigateTabInto(
          tabIdx,
          uri: e.uri,
          title: e.name,
          displayPath: e.fullLocation,
        );
      } else {
        Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => FilePreviewScreen(file: e)),
        );
      }
    }

    void longPress(FileEntry e) => state.toggleTabSelection(tabIdx, e.uri);

    final activeHighlight = _searching && !matcher.isEmpty ? matcher : null;

    if (tab.viewMode == FolderViewMode.grid && !_isIndexedSearch) {
      return CustomScrollView(
        controller: ctrl,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              WSpace.sm,
              WSpace.xs,
              WSpace.sm,
              0,
            ),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 4,
                mainAxisSpacing: WSpace.xs,
                crossAxisSpacing: WSpace.xs,
                childAspectRatio: 0.76,
              ),
              itemCount: visible.length,
              itemBuilder: (_, i) => _GridTile(
                entry: visible[i],
                gateway: state.gateway,
                folderMetrics: visible[i].isDirectory
                    ? state.cachedFolderMetrics(visible[i])
                    : null,
                highlightMatcher: activeHighlight,
                selected: tab.selectedUris.contains(visible[i].uri),
                selecting: selecting,
                onTap: () => tap(visible[i]),
                onLongPress: () => longPress(visible[i]),
              ),
            ),
          ),
          SliverToBoxAdapter(child: footer),
        ],
      );
    }

    if (tab.viewMode == FolderViewMode.gallery && !_isIndexedSearch) {
      return CustomScrollView(
        controller: ctrl,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              WSpace.gutter,
              WSpace.xs,
              WSpace.gutter,
              0,
            ),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: WSpace.sm,
                crossAxisSpacing: WSpace.sm,
                childAspectRatio: 0.84,
              ),
              itemCount: visible.length,
              itemBuilder: (_, i) => _GalleryTile(
                entry: visible[i],
                gateway: state.gateway,
                folderMetrics: visible[i].isDirectory
                    ? state.cachedFolderMetrics(visible[i])
                    : null,
                highlightMatcher: activeHighlight,
                selected: tab.selectedUris.contains(visible[i].uri),
                selecting: selecting,
                onTap: () => tap(visible[i]),
                onLongPress: () => longPress(visible[i]),
              ),
            ),
          ),
          SliverToBoxAdapter(child: footer),
        ],
      );
    }

    final detailed = tab.viewMode == FolderViewMode.detailed;
    final storageRoot = state.gateway.internalStorageRoot;
    return ListView.builder(
      controller: ctrl,
      itemCount: visible.length + 1,
      itemBuilder: (_, i) {
        if (i == visible.length) return footer;
        final e = visible[i];
        String? searchSubtitle;
        if (_isIndexedSearch) {
          final folderLabel = _displayRelativeFolder(e.parentPath, storageRoot);
          searchSubtitle = '$folderLabel | ${formatShortDate(e.modifiedAt)}';
        }
        return _EntryRow(
          entry: e,
          gateway: state.gateway,
          detailed: detailed,
          folderMetrics: e.isDirectory ? state.cachedFolderMetrics(e) : null,
          highlightMatcher: activeHighlight,
          overrideSubtitle: searchSubtitle,
          selected: tab.selectedUris.contains(e.uri),
          selecting: selecting,
          onTap: () => tap(e),
          onLongPress: () => longPress(e),
        );
      },
    );
  }

  // ------------------------------------------------------------ actions

  Future<void> _openViewModeSheet(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
    int tabIdx,
  ) async {
    final c = WColors.of(context);
    final picked = await showWBottomSheet<FolderViewMode>(
      context: context,
      title: 'View mode',
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final mode in FolderViewMode.values)
            WListRow(
              leading: WRowIcon(_viewModeIcon(mode)),
              title: mode.label,
              subtitle: mode.subtitle,
              trailing: tab.viewMode == mode
                  ? Icon(Symbols.check_rounded, color: c.ink)
                  : null,
              onTap: () => Navigator.of(ctx).pop(mode),
            ),
        ],
      ),
    );
    if (picked != null) {
      state.setTabViewMode(tabIdx, picked);
    }
  }

  Future<void> _openSearchCategorySheet(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
  ) async {
    final c = WColors.of(context);
    const allSentinel = '__all__';
    final picked = await showWBottomSheet<Object?>(
      context: context,
      title: 'File type',
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          WListRow(
            title: 'All types',
            trailing: _searchCategory == null
                ? Icon(Symbols.check_rounded, color: c.ink)
                : null,
            onTap: () => Navigator.of(ctx).pop(allSentinel),
          ),
          for (final cat in FileCategory.values)
            WListRow(
              title: cat.label,
              trailing: _searchCategory == cat
                  ? Icon(Symbols.check_rounded, color: c.ink)
                  : null,
              onTap: () => Navigator.of(ctx).pop(cat),
            ),
        ],
      ),
    );
    if (!mounted || picked == null) return;
    setState(() {
      _searchCategory = picked == allSentinel ? null : picked as FileCategory;
    });
    _scheduleIndexedSearch(state, tab, immediate: true);
  }

  Future<void> _openSearchMinSizeSheet(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
  ) async {
    final c = WColors.of(context);
    const options = <(String, int)>[
      ('Any size', 0),
      ('1 MB+', 1024 * 1024),
      ('10 MB+', 10 * 1024 * 1024),
      ('50 MB+', 50 * 1024 * 1024),
    ];
    final picked = await showWBottomSheet<int>(
      context: context,
      title: 'Minimum size',
      scrollable: false,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (label, bytes) in options)
            WListRow(
              title: label,
              trailing: _searchMinBytes == bytes
                  ? Icon(Symbols.check_rounded, color: c.ink)
                  : null,
              onTap: () => Navigator.of(ctx).pop(bytes),
            ),
        ],
      ),
    );
    if (!mounted || picked == null) return;
    setState(() => _searchMinBytes = picked);
    _scheduleIndexedSearch(state, tab, immediate: true);
  }

  Future<void> _cleanSearchResults(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
    List<FileEntry> files,
  ) async {
    if (files.isEmpty) return;
    final queryLabel = tab.searchQuery.trim();
    final sessionTitle = queryLabel.isEmpty
        ? '${tab.title} matches'
        : 'Search: $queryLabel';
    final session = await state.createSession(
      title: sessionTitle,
      subtitle:
          '${files.length} matching ${files.length == 1 ? 'file' : 'files'}',
      files: files,
      originTabId: tab.id,
      recursive: _searchScope != FilesSearchScope.thisFolder,
      sourceKind: CleanupSourceKind.files,
      sourceLabel: 'Files search',
    );
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReviewScreen(
          sessionId: session.id,
          // The results are still listed.
          onUntouched: () {},
        ),
      ),
    );
    state.restoreTabById(tab.id);
    await state.refreshSessions();
  }

  List<FileEntry> _selectedEntriesFor(FolderTabState tab) {
    final pool = <String, FileEntry>{
      for (final e in tab.entries) e.uri: e,
      for (final e in _indexedSearchResults) e.uri: e,
    };
    return [
      for (final uri in tab.selectedUris)
        if (pool[uri] != null) pool[uri]!,
    ];
  }

  Future<void> _tabMenu(
    BuildContext context,
    WhittleAppState state,
    int tabIdx,
  ) async {
    final choice = await showWBottomSheet<String>(
      context: context,
      title: 'Folder tabs',
      scrollable: false,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          WListRow(
            leading: const WRowIcon(Symbols.tab_rounded),
            title: 'New folder tab',
            onTap: () => Navigator.of(ctx).pop('new'),
          ),
          if (state.folderTabs.length > 1) ...[
            WListRow(
              leading: const WRowIcon(Symbols.close_rounded),
              title: 'Close this tab',
              onTap: () => Navigator.of(ctx).pop('close'),
            ),
            WListRow(
              leading: const WRowIcon(Symbols.tab_close_rounded),
              title: 'Close other tabs',
              onTap: () => Navigator.of(ctx).pop('close_others'),
            ),
          ],
        ],
      ),
    );
    if (!context.mounted || choice == null) return;
    switch (choice) {
      case 'new':
        await _newTab(context, state);
      case 'close':
        state.closeTab(tabIdx);
      case 'close_others':
        final keepId = state.folderTabs[tabIdx].id;
        for (var i = state.folderTabs.length - 1; i >= 0; i--) {
          if (state.folderTabs[i].id != keepId) {
            state.closeTab(i);
          }
        }
    }
  }

  Future<void> _openAddSheet(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
    int tabIdx,
  ) async {
    final action = await showWBottomSheet<String>(
      context: context,
      title: 'Add',
      scrollable: false,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          WListRow(
            leading: const WRowIcon(Symbols.create_new_folder_rounded),
            title: 'New folder',
            onTap: () => Navigator.of(ctx).pop('folder'),
          ),
          WListRow(
            leading: const WRowIcon(Symbols.tab_rounded),
            title: 'New folder tab',
            onTap: () => Navigator.of(ctx).pop('tab'),
          ),
          WListRow(
            leading: const WRowIcon(Symbols.check_circle_rounded),
            title: 'Select files',
            subtitle: 'Or long-press any item',
            onTap: () => Navigator.of(ctx).pop('select'),
          ),
        ],
      ),
    );
    if (!context.mounted || action == null) return;
    switch (action) {
      case 'folder':
        final name = await askName(context, title: 'New folder', hint: 'Name');
        if (name == null) return;
        final res = await _guard(
          () => state.gateway.createFolder(tab.currentUri, name),
        );
        state.invalidateFolderMetrics(tab.currentUri);
        await state.loadTabEntries(tabIdx, forceMetrics: true);
        if (context.mounted && !res.isSuccess) {
          showWSnackbar(context, res.message ?? "Couldn't create the folder.");
        }
      case 'tab':
        final shell = AppShellScope.maybeOf(context);
        if (shell != null && widget.embeddedInShell) {
          state.openWorkspaceTab(WorkspaceTabKind.folder, forceNewFolder: true);
        } else {
          await _newTab(context, state);
        }
      case 'select':
        final first = _visible(tab).firstOrNull;
        if (first != null) {
          state.toggleTabSelection(tabIdx, first.uri);
        }
    }
  }

  Future<void> _openSortSheet(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
    int tabIdx,
  ) async {
    final c = WColors.of(context);
    final field = await showWBottomSheet<SortField>(
      context: context,
      title: 'Sort by',
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final f in SortField.values)
            WListRow(
              title: f.label,
              subtitle: tab.sortField == f
                  ? (tab.sortAscending
                        ? 'Ascending, tap to flip'
                        : 'Descending, tap to flip')
                  : null,
              trailing: tab.sortField == f
                  ? Icon(Symbols.check_rounded, color: c.ink)
                  : null,
              onTap: () => Navigator.of(ctx).pop(f),
            ),
        ],
      ),
    );
    if (field != null) {
      final asc = tab.sortField == field
          ? !tab.sortAscending
          : field == SortField.name;
      state.updateTabSort(tabIdx, field, asc);
    }
  }

  Future<void> _newTab(BuildContext context, WhittleAppState state) async {
    final loc = await showWBottomSheet<StorageLocation>(
      context: context,
      title: 'Open in a new tab',
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final l in state.accessStatus.locations)
            WListRow(
              leading: const WRowIcon(Symbols.folder_rounded),
              title: l.label,
              subtitle: l.displayPath,
              onTap: () => Navigator.of(ctx).pop(l),
            ),
        ],
      ),
    );
    if (loc == null) return;
    state.openNewFolderTab(
      uri: loc.uri,
      title: loc.label,
      displayPath: loc.displayPath,
    );
  }

  Future<void> _cleanFolder(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
  ) async {
    final recursive = await showWBottomSheet<bool>(
      context: context,
      title: 'Clean ${tab.title}',
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WListRow(
            leading: const WRowIcon(Symbols.folder_rounded),
            title: 'This folder only',
            onTap: () => Navigator.of(ctx).pop(false),
          ),
          WListRow(
            leading: const WRowIcon(Symbols.account_tree_rounded),
            title: 'Include subfolders',
            onTap: () => Navigator.of(ctx).pop(true),
          ),
          Padding(
            padding: const EdgeInsets.only(top: WSpace.xs),
            child: Text(
              'Nothing changes until you check and apply.',
              style: WType.caption.copyWith(color: WColors.of(ctx).inkMuted),
            ),
          ),
        ],
      ),
    );
    if (recursive == null || !context.mounted) return;
    final raw = await state.gateway.listDirectory(
      tab.currentUri,
      recursive: recursive,
      excludeProtected: true,
    );
    final files = raw.where((e) => !e.isDirectory).toList()
      ..sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
    if (!context.mounted) return;
    if (files.isEmpty) {
      showWSnackbar(context, 'No files to clean in ${tab.title}.');
      return;
    }
    await chooseCleanup(
      context,
      title: tab.title,
      files: files,
      source: CleanupSource(
        kind: CleanupSourceKind.files,
        key: 'files:${recursive ? 'tree' : 'folder'}:${tab.currentUri}',
        label: 'Files browser',
        originTabId: tab.id,
        recursive: recursive,
      ),
      asPage: true,
    );
    await _returnTo(state, tab);
  }

  /// Shows the folder again as it is after a review.
  Future<void> _returnTo(WhittleAppState state, FolderTabState tab) async {
    state.restoreTabById(tab.id);
    await state.refreshSessions();
  }

  Future<void> _cleanSelected(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
  ) async {
    final files = _selectedEntriesFor(tab)
        .where((e) => !e.isDirectory)
        .toList();
    if (files.isEmpty) {
      showWSnackbar(context, 'Select files to clean. Folders are skipped.');
      return;
    }
    state.clearTabSelection(state.activeTabIndex);
    await _review(context, state, tab, files, '${files.length} selected files');
  }

  Future<void> _review(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
    List<FileEntry> files,
    String subtitle,
  ) async {
    final session = await state.createSession(
      title: tab.title,
      subtitle: subtitle,
      files: files,
      originTabId: tab.id,
      sourceKind: CleanupSourceKind.files,
      sourceLabel: 'Files browser',
    );
    if (!context.mounted) return;
    final folder = tab.currentUri;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReviewScreen(
          sessionId: session.id,
          onUntouched: () =>
              state.selectInTab(tab.id, folder, [for (final f in files) f.uri]),
        ),
      ),
    );
    await _returnTo(state, tab);
  }

  Future<void> _rename(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
  ) async {
    final entry = _selectedEntriesFor(tab).first;
    final name = await askName(
      context,
      title: 'Rename',
      initial: entry.name,
      hint: 'Name',
    );
    if (name == null || name == entry.name) return;
    final res = await _guard(() => state.gateway.renameEntry(entry, name));
    if (res.isSuccess) {
      // A search can list files from other folders than the one of the tab. A
      // folder the user added has no path to tell which, so the name alone
      // could find another file there.
      final byPath = !entry.uri.startsWith('content://');
      await state.followMoves({
        entry: (
          uri: res.resultUri,
          name: byPath ? res.resultName ?? name : null,
        ),
      }, folder: byPath ? p.dirname(entry.uri) : tab.currentUri);
    }
    state.clearTabSelection(state.activeTabIndex);
    state.invalidateFolderMetrics(tab.currentUri);
    await state.loadTabEntries(state.activeTabIndex, forceMetrics: true);
    if (context.mounted && !res.isSuccess) {
      showWSnackbar(context, res.message ?? "Couldn't rename it.");
    }
  }

  Future<void> _transfer(
    BuildContext context,
    WhittleAppState state,
    FolderTabState source, {
    required bool isMove,
  }) async {
    final otherTabs = [
      for (var i = 0; i < state.folderTabs.length; i++)
        if (i != state.activeTabIndex) state.folderTabs[i],
    ];
    final locations = state.accessStatus.locations
        .where((l) => l.isWritable && l.uri != source.currentUri)
        .toList();
    final picked = await showWBottomSheet<({String uri, String label})>(
      context: context,
      title: isMove ? 'Move to' : 'Copy to',
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (otherTabs.isNotEmpty) ...[
            const WSectionHeader(title: 'Open tabs', padding: EdgeInsets.zero),
            for (final t in otherTabs)
              WListRow(
                leading: const WRowIcon(Symbols.tab_rounded),
                title: t.title,
                subtitle: t.displayPath,
                onTap: () =>
                    Navigator.of(ctx).pop((uri: t.currentUri, label: t.title)),
              ),
            const SizedBox(height: WSpace.sm),
          ],
          const WSectionHeader(title: 'Folders', padding: EdgeInsets.zero),
          for (final l in locations)
            WListRow(
              leading: const WRowIcon(Symbols.folder_rounded),
              title: l.label,
              subtitle: l.displayPath,
              onTap: () => Navigator.of(ctx).pop((uri: l.uri, label: l.label)),
            ),
        ],
      ),
    );
    if (picked == null || !context.mounted) return;
    final dest = picked.uri;

    final entries = _selectedEntriesFor(source)
        .where((e) => !e.isDirectory)
        .toList();
    var done = 0;
    final moved = <FileEntry, ({String? uri, String? name})>{};
    ConflictStrategy? forAll;
    // Android 11+ media: the copy is in place, and removing the original
    // needs one system consent for the whole batch.
    final pending = <FileEntry, FileOperationResult>{};
    for (final entry in entries) {
      Future<FileOperationResult> run(ConflictStrategy s) => _guard(
        () => isMove
            ? state.gateway.moveEntry(entry, dest, conflict: s)
            : state.gateway.copyEntry(entry, dest, conflict: s),
      );
      var strategy = forAll ?? ConflictStrategy.ask;
      var res = await run(strategy);
      if (res.outcome == FileOpOutcome.nameConflict && context.mounted) {
        final choice = await _askConflict(context, entry.name);
        if (choice == null) break;
        if (choice.applyToAll) forAll = choice.strategy;
        strategy = choice.strategy;
        if (strategy != ConflictStrategy.skip) res = await run(strategy);
      }
      if (res.outcome == FileOpOutcome.copiedPendingSourceRemoval &&
          res.resultUri != null) {
        pending[entry] = res;
        continue;
      }
      if (!res.isSuccess) continue;
      done++;
      // With "skip", success can also mean that the file stayed.
      if (isMove && strategy != ConflictStrategy.skip) {
        moved[entry] = (uri: res.resultUri, name: res.resultName);
      }
    }
    done += await _removeMovedOriginals(state, pending, moved);
    await state.followMoves(moved, folder: dest, movedTo: picked.label);

    state.clearTabSelection(state.activeTabIndex);
    state.invalidateFolderMetrics(source.currentUri);
    state.invalidateFolderMetrics(dest);
    for (var i = 0; i < state.folderTabs.length; i++) {
      await state.loadTabEntries(i, forceMetrics: true);
    }
    if (context.mounted) {
      final verb = isMove ? 'Moved' : 'Copied';
      showWSnackbar(
        context,
        done == entries.length
            ? '$verb ${_files(done)}'
            : '$verb $done of ${_files(entries.length)}',
      );
    }
  }

  /// Removes the originals of moves whose copies are in place, behind one
  /// consent dialog per batch. Where Android refuses, the copy is removed
  /// again so nothing ends up twice. Returns how many moves finished.
  Future<int> _removeMovedOriginals(
    WhittleAppState state,
    Map<FileEntry, FileOperationResult> pending,
    Map<FileEntry, ({String? uri, String? name})> moved,
  ) async {
    var finished = 0;
    final entries = pending.keys.toList();
    const chunk = 400;
    for (var i = 0; i < entries.length; i += chunk) {
      final part = entries.sublist(
        i,
        i + chunk > entries.length ? entries.length : i + chunk,
      );
      Map<String, FileOperationResult> outcomes = const {};
      try {
        final batch = await state.gateway.mediaBatch(MediaBatchOp.delete, [
          for (final e in part) e.uri,
        ]);
        outcomes = batch.outcomes;
      } catch (_) {
        outcomes = const {};
      }
      for (final entry in part) {
        final copy = pending[entry]!;
        if (outcomes[entry.uri]?.outcome == FileOpOutcome.succeeded) {
          moved[entry] = (uri: copy.resultUri, name: copy.resultName);
          finished++;
        } else {
          await _guard(
            () => state.gateway.deleteEntryPermanently(
              entry.copyWith(
                uri: copy.resultUri!,
                name: copy.resultName ?? entry.name,
              ),
            ),
          );
        }
      }
    }
    return finished;
  }

  /// Runs one storage call. A platform error becomes a failed result, so one
  /// file can't stop the rest or fail without a message.
  static Future<FileOperationResult> _guard(
    Future<FileOperationResult> Function() op,
  ) async {
    try {
      return await op();
    } catch (_) {
      return const FileOperationResult(
        outcome: FileOpOutcome.failed,
        message: "Android couldn't do that here.",
      );
    }
  }

  static String _files(int n) => '$n ${n == 1 ? 'file' : 'files'}';

  Future<({ConflictStrategy strategy, bool applyToAll})?> _askConflict(
    BuildContext context,
    String name,
  ) {
    var all = false;
    return showWBottomSheet<({ConflictStrategy strategy, bool applyToAll})>(
      context: context,
      title: 'Already there',
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final c = WColors.of(ctx);
          ({ConflictStrategy strategy, bool applyToAll}) r(
            ConflictStrategy s,
          ) => (strategy: s, applyToAll: all);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'The folder already has a file called "$name".',
                style: WType.body.copyWith(color: c.inkMuted),
              ),
              const SizedBox(height: WSpace.md),
              WButton.primary(
                label: 'Keep both',
                expand: true,
                onPressed: () =>
                    Navigator.of(ctx).pop(r(ConflictStrategy.keepBoth)),
              ),
              const SizedBox(height: WSpace.xs),
              WButton.secondary(
                label: 'Replace the one there',
                expand: true,
                onPressed: () =>
                    Navigator.of(ctx).pop(r(ConflictStrategy.replace)),
              ),
              WButton.text(
                label: 'Skip this file',
                expand: true,
                onPressed: () =>
                    Navigator.of(ctx).pop(r(ConflictStrategy.skip)),
              ),
              CheckboxListTile(
                value: all,
                onChanged: (v) => setSheet(() => all = v ?? false),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(
                  'Do this for the rest',
                  style: WType.body.copyWith(color: c.ink),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ------------------------------------------------------------ pieces

class _AllFilesAccessGate extends StatelessWidget {
  const _AllFilesAccessGate({
    required this.sdkInt,
    required this.showBackButton,
    required this.loading,
    required this.onAllow,
    required this.onBack,
  });

  final int sdkInt;
  final bool showBackButton;
  final bool loading;
  final VoidCallback onAllow;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final isAndroid11Plus = sdkInt >= 30;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showBackButton)
          Padding(
            padding: const EdgeInsets.all(WSpace.xxs),
            child: Row(
              children: [
                WIconButton(
                  icon: Symbols.arrow_back_rounded,
                  tooltip: 'Back',
                  onPressed: onBack,
                ),
                const SizedBox(width: WSpace.xxs),
                Text('Files', style: WType.title.copyWith(color: c.ink)),
              ],
            ),
          ),
        Expanded(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(WSpace.lg),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                        color: c.sunken,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Symbols.folder_managed_rounded,
                        size: 34,
                        color: c.ink,
                      ),
                    ),
                    const SizedBox(height: WSpace.md),
                    Text(
                      'Allow All Files Access',
                      textAlign: TextAlign.center,
                      style: WType.title.copyWith(color: c.ink),
                    ),
                    const SizedBox(height: WSpace.xs),
                    Text(
                      isAndroid11Plus
                          ? 'Files needs All Files Access in Android settings '
                                'to browse Internal Storage directly. Group '
                                'cleanup, Duplicates, and Sessions still work '
                                'without it.'
                          : 'Files needs storage permission to browse and '
                                'manage folders in Internal Storage. Group '
                                'cleanup, Duplicates, and Sessions still work '
                                'without it.',
                      textAlign: TextAlign.center,
                      style: WType.body.copyWith(color: c.inkMuted),
                    ),
                    const SizedBox(height: WSpace.lg),
                    WButton.primary(
                      label: 'Allow',
                      expand: true,
                      loading: loading,
                      onPressed: onAllow,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _EmbeddedHeader extends StatelessWidget {
  const _EmbeddedHeader({
    required this.title,
    required this.subtitle,
    required this.onOpenDrawer,
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onOpenDrawer;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Container(
      color: c.surface,
      padding: const EdgeInsets.fromLTRB(
        WSpace.xxs,
        WSpace.xxs,
        WSpace.gutter,
        WSpace.xxs,
      ),
      child: Row(
        children: [
          if (onOpenDrawer != null)
            WIconButton(
              icon: Symbols.menu_rounded,
              tooltip: 'Navigation menu',
              onPressed: onOpenDrawer!,
            )
          else
            const SizedBox(width: WSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: WType.title.copyWith(color: c.ink),
                ),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: WType.figures(WType.caption)
                        .copyWith(color: c.inkMuted),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StandaloneHeader extends StatelessWidget {
  const _StandaloneHeader({
    required this.title,
    this.subtitle,
    required this.onBack,
    required this.onTabMenu,
  });

  final String title;
  final String? subtitle;
  final VoidCallback onBack;
  final VoidCallback? onTabMenu;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(WSpace.xxs, WSpace.xxs, WSpace.xxs, 0),
      child: Row(
        children: [
          WIconButton(
            icon: Symbols.arrow_back_rounded,
            tooltip: 'Back',
            onPressed: onBack,
          ),
          const SizedBox(width: WSpace.xxs),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: WType.title.copyWith(color: c.ink),
                ),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: WType.figures(WType.caption)
                        .copyWith(color: c.inkMuted),
                  ),
              ],
            ),
          ),
          if (onTabMenu != null)
            WIconButton(
              icon: Symbols.keyboard_arrow_down_rounded,
              tooltip: 'Tab options',
              onPressed: onTabMenu!,
            ),
        ],
      ),
    );
  }
}

class _BreadcrumbBar extends StatelessWidget {
  const _BreadcrumbBar({
    required this.tab,
    required this.canGoUp,
    required this.onGoUp,
    required this.onTapAncestor,
  });

  final FolderTabState tab;
  final bool canGoUp;
  final VoidCallback onGoUp;
  final ValueChanged<int> onTapAncestor;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Container(
      height: 38,
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(bottom: BorderSide(color: c.hairline)),
      ),
      child: Row(
        children: [
          Semantics(
            button: true,
            label: 'Up one folder',
            child: InkWell(
              onTap: canGoUp ? onGoUp : null,
              child: SizedBox(
                width: 40,
                height: 38,
                child: Icon(
                  Symbols.arrow_left_rounded,
                  size: 22,
                  color: canGoUp ? c.ink : c.inkSubtle,
                ),
              ),
            ),
          ),
          Container(width: 1, height: 18, color: c.hairline),
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: WSpace.xs),
              children: [
                for (var i = 0; i < tab.history.length; i++) ...[
                  Center(
                    child: InkWell(
                      borderRadius: WRadius.smAll,
                      onTap: () => onTapAncestor(i),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 6,
                        ),
                        child: Text(
                          tab.history[i].title,
                          style: WType.caption.copyWith(color: c.inkMuted),
                        ),
                      ),
                    ),
                  ),
                  Center(
                    child: Text(
                      '»',
                      style: WType.caption.copyWith(color: c.inkSubtle),
                    ),
                  ),
                ],
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 6,
                    ),
                    child: Text(
                      tab.title,
                      style: WType.caption.copyWith(
                        color: c.ink,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

IconData _viewModeIcon(FolderViewMode mode) => switch (mode) {
  FolderViewMode.compact => Symbols.view_list_rounded,
  FolderViewMode.detailed => Symbols.view_agenda_rounded,
  FolderViewMode.grid => Symbols.grid_view_rounded,
  FolderViewMode.gallery => Symbols.window_rounded,
};

String _displayRelativeFolder(String rawPath, String storageRoot) {
  var s = rawPath.replaceAll('\\', '/').trim();
  final normRoot = storageRoot
      .replaceAll('\\', '/')
      .replaceAll(RegExp(r'/+$'), '');
  if (normRoot.isNotEmpty &&
      s.toLowerCase().startsWith(normRoot.toLowerCase())) {
    s = s.substring(normRoot.length);
  }
  s = s.replaceAll(RegExp(r'^/+|/+$'), '');
  if (s.toLowerCase() == 'internal storage') return 'Internal Storage';
  if (s.toLowerCase().startsWith('internal storage/')) {
    s = s.substring('internal storage/'.length);
  }
  return s.isEmpty ? 'Internal Storage' : s;
}

class _FilesBottomToolbar extends StatelessWidget {
  const _FilesBottomToolbar({
    required this.viewMode,
    required this.onSearch,
    required this.onOpenViewMenu,
    required this.onAdd,
    required this.onRefresh,
    required this.onSort,
    required this.onClean,
  });

  final FolderViewMode viewMode;
  final VoidCallback onSearch;
  final VoidCallback onOpenViewMenu;
  final VoidCallback onAdd;
  final VoidCallback onRefresh;
  final VoidCallback onSort;
  final VoidCallback onClean;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.hairline)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 52,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              WIconButton(
                icon: Symbols.search_rounded,
                tooltip: 'Search folder',
                onPressed: onSearch,
              ),
              WIconButton(
                icon: _viewModeIcon(viewMode),
                tooltip: 'View mode',
                onPressed: onOpenViewMenu,
              ),
              WIconButton(
                icon: Symbols.add_rounded,
                tooltip: 'Add folder or tab',
                onPressed: onAdd,
              ),
              WIconButton(
                icon: Symbols.refresh_rounded,
                tooltip: 'Refresh folder',
                onPressed: onRefresh,
              ),
              WIconButton(
                icon: Symbols.sort_by_alpha_rounded,
                tooltip: 'Sort folder',
                onPressed: onSort,
              ),
              WIconButton(
                icon: Symbols.cleaning_services_rounded,
                tooltip: 'Clean this folder',
                onPressed: onClean,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SearchBar extends StatelessWidget {
  const _SearchBar({
    required this.controller,
    required this.hint,
    required this.regexEnabled,
    required this.hasRegexError,
    required this.onToggleRegex,
    required this.onChanged,
    required this.onClose,
  });

  final TextEditingController controller;
  final String hint;
  final bool regexEnabled;
  final bool hasRegexError;
  final VoidCallback onToggleRegex;
  final ValueChanged<String> onChanged;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final regexBg = hasRegexError
        ? c.warningTint
        : regexEnabled
        ? c.ink
        : c.sunken;
    final regexFg = hasRegexError
        ? c.warning
        : regexEnabled
        ? c.onInk
        : c.inkMuted;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WSpace.xxs,
        WSpace.xxs,
        WSpace.xs,
        WSpace.xxs,
      ),
      child: Row(
        children: [
          WIconButton(
            icon: Symbols.arrow_back_rounded,
            tooltip: 'Close search',
            onPressed: onClose,
          ),
          Expanded(
            child: TextField(
              controller: controller,
              autofocus: true,
              onChanged: onChanged,
              style: WType.body.copyWith(color: c.ink),
              decoration: InputDecoration(
                hintText: hint,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
              ),
            ),
          ),
          if (controller.text.isNotEmpty)
            WIconButton(
              icon: Symbols.close_rounded,
              tooltip: 'Clear',
              onPressed: () {
                controller.clear();
                onChanged('');
              },
            ),
          Tooltip(
            message: 'Regular expression',
            child: Semantics(
              button: true,
              toggled: regexEnabled,
              label: 'Regular expression',
              child: InkWell(
                borderRadius: WRadius.smAll,
                onTap: onToggleRegex,
                child: SizedBox(
                  width: WSize.target,
                  height: WSize.target,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: regexBg,
                        borderRadius: WRadius.smAll,
                        border: Border.all(
                          color: hasRegexError
                              ? c.warning
                              : regexEnabled
                              ? c.ink
                              : c.border,
                        ),
                      ),
                      child: Text(
                        '.*',
                        style: WType.figures(
                          WType.label,
                        ).copyWith(color: regexFg, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SearchControlsBar extends StatelessWidget {
  const _SearchControlsBar({
    required this.scope,
    required this.category,
    required this.minBytes,
    required this.onSelectScope,
    required this.onPickCategory,
    required this.onClearCategory,
    required this.onPickMinSize,
    required this.onClearMinSize,
  });

  final FilesSearchScope scope;
  final FileCategory? category;
  final int minBytes;
  final ValueChanged<FilesSearchScope> onSelectScope;
  final VoidCallback onPickCategory;
  final VoidCallback onClearCategory;
  final VoidCallback onPickMinSize;
  final VoidCallback onClearMinSize;

  String get _minSizeLabel {
    if (minBytes >= 50 * 1024 * 1024) return '50 MB+';
    if (minBytes >= 10 * 1024 * 1024) return '10 MB+';
    if (minBytes >= 1024 * 1024) return '1 MB+';
    return 'Size';
  }

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: c.hairline)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(
          horizontal: WSpace.gutter,
          vertical: 2,
        ),
        child: Row(
          children: [
            for (final s in FilesSearchScope.values) ...[
              WChip(
                label: s.label,
                selected: scope == s,
                onTap: () => onSelectScope(s),
              ),
              const SizedBox(width: WSpace.xs),
            ],
            Container(width: 1, height: 20, color: c.hairline),
            const SizedBox(width: WSpace.xs),
            WChip(
              label: category?.label ?? 'Type',
              selected: category != null,
              onTap: onPickCategory,
              onRemove: category != null ? onClearCategory : null,
            ),
            const SizedBox(width: WSpace.xs),
            WChip(
              label: _minSizeLabel,
              selected: minBytes > 0,
              onTap: onPickMinSize,
              onRemove: minBytes > 0 ? onClearMinSize : null,
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchResultsBar extends StatelessWidget {
  const _SearchResultsBar({
    required this.totalCount,
    required this.fileCount,
    required this.onClean,
  });

  final int totalCount;
  final int fileCount;
  final VoidCallback onClean;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(
        WSpace.gutter,
        WSpace.xxs,
        WSpace.xs,
        WSpace.xxs,
      ),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(bottom: BorderSide(color: c.hairline)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '$totalCount ${totalCount == 1 ? 'match' : 'matches'}',
              style: WType.figures(WType.caption).copyWith(color: c.inkMuted),
            ),
          ),
          WButton.text(
            label: 'Clean $fileCount',
            icon: Symbols.cleaning_services_rounded,
            onPressed: onClean,
          ),
        ],
      ),
    );
  }
}

class _SelectionTopBar extends StatelessWidget {
  const _SelectionTopBar({
    required this.count,
    required this.onClose,
    required this.onSelectAll,
  });

  final int count;
  final VoidCallback onClose;
  final VoidCallback onSelectAll;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Padding(
      padding: const EdgeInsets.all(WSpace.xxs),
      child: Row(
        children: [
          WIconButton(
            icon: Symbols.close_rounded,
            tooltip: 'Done selecting',
            onPressed: onClose,
          ),
          const SizedBox(width: WSpace.xxs),
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                '$count selected',
                style: WType.title.copyWith(color: c.ink),
              ),
            ),
          ),
          WButton.text(label: 'Select all', onPressed: onSelectAll),
        ],
      ),
    );
  }
}

class _SelectionBar extends StatelessWidget {
  const _SelectionBar({
    required this.count,
    required this.onClean,
    required this.onMove,
    required this.onCopy,
    required this.onRename,
  });

  final int count;
  final VoidCallback onClean;
  final VoidCallback onMove;
  final VoidCallback onCopy;
  final VoidCallback? onRename;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(top: BorderSide(color: c.hairline)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            WSpace.gutter,
            WSpace.sm,
            WSpace.xs,
            WSpace.sm,
          ),
          child: Row(
            children: [
              Expanded(
                child: WButton.primary(
                  label: 'Clean $count',
                  icon: Symbols.cleaning_services_rounded,
                  onPressed: onClean,
                ),
              ),
              const SizedBox(width: WSpace.xs),
              WIconButton(
                icon: Symbols.drive_file_move_rounded,
                tooltip: 'Move',
                onPressed: onMove,
              ),
              WIconButton(
                icon: Symbols.file_copy_rounded,
                tooltip: 'Copy',
                onPressed: onCopy,
              ),
              if (onRename != null)
                WIconButton(
                  icon: Symbols.edit_rounded,
                  tooltip: 'Rename',
                  onPressed: onRename,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TabStrip extends StatelessWidget {
  const _TabStrip({
    required this.state,
    required this.onOpenMenu,
    required this.onNewTab,
  });

  final WhittleAppState state;
  final VoidCallback onOpenMenu;
  final VoidCallback onNewTab;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Container(
      height: 49,
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(bottom: BorderSide(color: c.hairline)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            label: 'Folder tab menu',
            child: InkWell(
              onTap: onOpenMenu,
              child: SizedBox(
                width: WSize.target,
                height: WSize.target,
                child: Icon(
                  Symbols.keyboard_arrow_down_rounded,
                  size: 20,
                  color: c.inkMuted,
                ),
              ),
            ),
          ),
          Container(width: 1, color: c.hairline),
          Expanded(
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: state.folderTabs.length,
              itemBuilder: (_, i) {
                final t = state.folderTabs[i];
                final active = i == state.activeTabIndex;
                final closable = state.folderTabs.length > 1;
                return Semantics(
                  selected: active,
                  button: true,
                  label: t.title,
                  child: InkWell(
                    onTap: () => state.selectTab(i),
                    child: Container(
                      height: WSize.target,
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: active ? c.ink : Colors.transparent,
                            width: 3,
                          ),
                        ),
                      ),
                      padding: EdgeInsets.only(
                        left: WSpace.sm,
                        right: closable ? 0 : WSpace.sm,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Symbols.folder_rounded,
                            size: 16,
                            color: active ? c.ink : c.inkMuted,
                          ),
                          const SizedBox(width: 6),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 136),
                            child: Text(
                              t.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: WType.caption.copyWith(
                                color: active ? c.ink : c.inkMuted,
                                fontWeight: active
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                          if (closable)
                            Semantics(
                              button: true,
                              label: 'Close ${t.title} tab',
                              child: InkWell(
                                onTap: () => state.closeTab(i),
                                child: SizedBox(
                                  width: WSize.target,
                                  height: WSize.target,
                                  child: Icon(
                                    Symbols.close_rounded,
                                    size: 16,
                                    color: active ? c.ink : c.inkSubtle,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          Container(width: 1, color: c.hairline),
          Semantics(
            button: true,
            label: 'New folder tab',
            child: InkWell(
              onTap: onNewTab,
              child: SizedBox(
                width: WSize.target,
                height: WSize.target,
                child: Icon(Symbols.add_rounded, size: 20, color: c.inkMuted),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HighlightedText extends StatelessWidget {
  const _HighlightedText({
    required this.text,
    required this.matcher,
    required this.style,
    this.maxLines = 1,
  });

  final String text;
  final SearchMatcher? matcher;
  final TextStyle style;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final ranges = matcher == null
        ? const <({int start, int end})>[]
        : matcher!.highlightRanges(text);
    if (ranges.isEmpty) {
      return Text(
        text,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
        style: style,
      );
    }
    final c = WColors.of(context);
    final spans = <TextSpan>[];
    var cursor = 0;
    for (final r in ranges) {
      if (r.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, r.start)));
      }
      spans.add(
        TextSpan(
          text: text.substring(r.start, r.end),
          style: style.copyWith(
            color: c.ink,
            fontWeight: FontWeight.w600,
            backgroundColor: c.ink.withValues(alpha: 0.14),
          ),
        ),
      );
      cursor = r.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }
    return Text.rich(
      TextSpan(style: style, children: spans),
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
    );
  }
}

class _FolderIconWithPreview extends StatelessWidget {
  const _FolderIconWithPreview({required this.gateway, this.previewFile});

  final StorageGateway gateway;
  final FileEntry? previewFile;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    const base = WRowIcon(Symbols.folder_rounded);
    if (previewFile == null) return base;
    const badgeSize = 20.0;
    return SizedBox(
      width: WSize.leading,
      height: WSize.leading,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          base,
          Positioned(
            right: -2,
            bottom: -2,
            child: Container(
              width: badgeSize,
              height: badgeSize,
              decoration: BoxDecoration(
                color: c.paper,
                borderRadius: BorderRadius.circular(5),
                border: Border.all(color: c.paper, width: 1.5),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3.5),
                child: FileThumbnail(
                  entry: previewFile!,
                  gateway: gateway,
                  size: badgeSize,
                  borderRadius: 0,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({
    required this.entry,
    required this.gateway,
    required this.detailed,
    required this.selected,
    required this.selecting,
    required this.onTap,
    required this.onLongPress,
    this.folderMetrics,
    this.highlightMatcher,
    this.overrideSubtitle,
  });

  final FileEntry entry;
  final StorageGateway gateway;
  final bool detailed;
  final FolderSummaryMetrics? folderMetrics;
  final SearchMatcher? highlightMatcher;
  final String? overrideSubtitle;
  final bool selected;
  final bool selecting;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final dateText = formatShortDate(entry.modifiedAt);
    final trailingValue = entry.isDirectory
        ? (entry.childCount != null ? '(${entry.childCount})' : null)
        : formatBytes(entry.sizeBytes);
    final String subtitleText;
    if (overrideSubtitle != null) {
      subtitleText = overrideSubtitle!;
    } else if (detailed && entry.isDirectory) {
      final m = folderMetrics;
      subtitleText = m != null
          ? '$dateText | ${formatBytes(m.totalBytes)} | ${m.recursiveItemCount}'
          : '$dateText | …';
    } else if (detailed) {
      subtitleText = '$dateText | ${entry.category.label}';
    } else {
      subtitleText = dateText;
    }

    final thumb = entry.isDirectory
        ? _FolderIconWithPreview(
            gateway: gateway,
            previewFile: detailed ? folderMetrics?.previewFile : null,
          )
        : WRowThumbnail(
            child: FileThumbnail(
              entry: entry,
              gateway: gateway,
              size: WSize.leading,
              borderRadius: 0,
            ),
          );
    final leading = selecting
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                selected
                    ? Symbols.check_circle_rounded
                    : Symbols.radio_button_unchecked_rounded,
                fill: selected ? 1 : 0,
                color: selected ? c.ink : c.inkSubtle,
              ),
              const SizedBox(width: WSpace.sm),
              thumb,
            ],
          )
        : thumb;

    final useRichRow =
        detailed || highlightMatcher != null || overrideSubtitle != null;
    if (!useRichRow) {
      return Semantics(
        selected: selecting ? selected : null,
        child: ColoredBox(
          color: selected ? c.sunken : Colors.transparent,
          child: WListRow(
            leading: leading,
            title: entry.name,
            subtitle: subtitleText,
            value: trailingValue,
            onTap: onTap,
            onLongPress: onLongPress,
          ),
        ),
      );
    }

    final bigText = MediaQuery.textScalerOf(context).scale(1) >= 1.5;
    final subtitleStyle =
        (detailed ? WType.figures(WType.caption) : WType.caption).copyWith(
          color: c.inkMuted,
        );

    return Semantics(
      selected: selecting ? selected : null,
      button: true,
      label: [entry.name, subtitleText, ?trailingValue].join(', '),
      child: ColoredBox(
        color: selected ? c.sunken : Colors.transparent,
        child: WPressable(
          onTap: onTap,
          onLongPress: onLongPress,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 72),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: WSpace.gutter,
                vertical: WSpace.xs,
              ),
              child: Row(
                children: [
                  leading,
                  const SizedBox(width: WSpace.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _HighlightedText(
                          text: entry.name,
                          matcher: highlightMatcher,
                          maxLines: bigText ? 2 : 1,
                          style: WType.body.copyWith(color: c.ink),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitleText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: subtitleStyle,
                        ),
                      ],
                    ),
                  ),
                  if (trailingValue != null) ...[
                    const SizedBox(width: WSpace.sm),
                    Text(
                      trailingValue,
                      style: WType.figures(WType.label).copyWith(
                        color: c.inkMuted,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GridTile extends StatelessWidget {
  const _GridTile({
    required this.entry,
    required this.gateway,
    required this.selected,
    required this.selecting,
    required this.onTap,
    required this.onLongPress,
    this.folderMetrics,
    this.highlightMatcher,
  });

  final FileEntry entry;
  final StorageGateway gateway;
  final FolderSummaryMetrics? folderMetrics;
  final SearchMatcher? highlightMatcher;
  final bool selected;
  final bool selecting;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Semantics(
      label: entry.name,
      selected: selecting ? selected : null,
      button: true,
      child: WPressable(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: WRadius.mdAll,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ClipRRect(
                    borderRadius: WRadius.mdAll,
                    child: ColoredBox(
                      color: c.sunken,
                      child: entry.isDirectory
                          ? _FolderGridPreview(
                              gateway: gateway,
                              previewFile: folderMetrics?.previewFile,
                              iconSize: 36,
                              badgeSize: 22,
                            )
                          : FileThumbnail(
                              entry: entry,
                              gateway: gateway,
                              size: null,
                              borderRadius: 0,
                            ),
                    ),
                  ),
                  if (selecting)
                    Positioned(
                      top: WSpace.xxs,
                      right: WSpace.xxs,
                      child: Icon(
                        selected
                            ? Symbols.check_circle_rounded
                            : Symbols.radio_button_unchecked_rounded,
                        fill: selected ? 1 : 0,
                        color: selected ? c.ink : c.onInk,
                        shadows: const [
                          Shadow(blurRadius: 4, color: Color(0x66000000)),
                        ],
                      ),
                    ),
                  if (selected)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: WRadius.mdAll,
                        border: Border.all(color: c.ink, width: 2),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: WSpace.xxs),
            _HighlightedText(
              text: entry.name,
              matcher: highlightMatcher,
              style: WType.caption.copyWith(color: c.ink),
            ),
          ],
        ),
      ),
    );
  }
}

class _GalleryTile extends StatelessWidget {
  const _GalleryTile({
    required this.entry,
    required this.gateway,
    required this.selected,
    required this.selecting,
    required this.onTap,
    required this.onLongPress,
    this.folderMetrics,
    this.highlightMatcher,
  });

  final FileEntry entry;
  final StorageGateway gateway;
  final FolderSummaryMetrics? folderMetrics;
  final SearchMatcher? highlightMatcher;
  final bool selected;
  final bool selecting;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final metaText = entry.isDirectory
        ? (folderMetrics != null
              ? '${formatBytes(folderMetrics!.totalBytes)} | ${folderMetrics!.recursiveItemCount}'
              : (entry.childCount != null
                    ? '${entry.childCount} ${entry.childCount == 1 ? 'item' : 'items'}'
                    : formatShortDate(entry.modifiedAt)))
        : '${formatBytes(entry.sizeBytes)} | ${formatShortDate(entry.modifiedAt)}';

    return Semantics(
      label: '${entry.name}, $metaText',
      selected: selecting ? selected : null,
      button: true,
      child: WPressable(
        onTap: onTap,
        onLongPress: onLongPress,
        borderRadius: WRadius.mdAll,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ClipRRect(
                    borderRadius: WRadius.mdAll,
                    child: ColoredBox(
                      color: c.sunken,
                      child: entry.isDirectory
                          ? _FolderGridPreview(
                              gateway: gateway,
                              previewFile: folderMetrics?.previewFile,
                              iconSize: 48,
                              badgeSize: 36,
                            )
                          : FileThumbnail(
                              entry: entry,
                              gateway: gateway,
                              size: null,
                              borderRadius: 0,
                            ),
                    ),
                  ),
                  if (selecting)
                    Positioned(
                      top: WSpace.xs,
                      right: WSpace.xs,
                      child: Icon(
                        selected
                            ? Symbols.check_circle_rounded
                            : Symbols.radio_button_unchecked_rounded,
                        fill: selected ? 1 : 0,
                        color: selected ? c.ink : c.onInk,
                        shadows: const [
                          Shadow(blurRadius: 4, color: Color(0x66000000)),
                        ],
                      ),
                    ),
                  if (selected)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: WRadius.mdAll,
                        border: Border.all(color: c.ink, width: 2),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: WSpace.xs),
            _HighlightedText(
              text: entry.name,
              matcher: highlightMatcher,
              style: WType.label.copyWith(color: c.ink),
            ),
            const SizedBox(height: 2),
            Text(
              metaText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: WType.figures(WType.caption).copyWith(color: c.inkMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _FolderGridPreview extends StatelessWidget {
  const _FolderGridPreview({
    required this.gateway,
    required this.iconSize,
    required this.badgeSize,
    this.previewFile,
  });

  final StorageGateway gateway;
  final FileEntry? previewFile;
  final double iconSize;
  final double badgeSize;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    if (previewFile == null) {
      return Center(
        child: Icon(Symbols.folder_rounded, size: iconSize, color: c.inkMuted),
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        Center(
          child: Icon(
            Symbols.folder_rounded,
            size: iconSize,
            color: c.inkMuted,
          ),
        ),
        Positioned(
          right: WSpace.xs,
          bottom: WSpace.xs,
          child: Container(
            width: badgeSize,
            height: badgeSize,
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: c.surface, width: 1.5),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4.5),
              child: FileThumbnail(
                entry: previewFile!,
                gateway: gateway,
                size: badgeSize,
                borderRadius: 0,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
