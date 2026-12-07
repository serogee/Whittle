import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../data/storage_gateway.dart';
import '../../design/design.dart';
import '../../domain/models/cleanup_history.dart';
import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../state/whittle_app_state.dart';
import '../../widgets/file_thumbnail.dart';
import '../review/review_screen.dart';
import '../shell/app_shell.dart';
import 'file_preview_screen.dart';

/// Tabbed file browser with All Files Access gate, interactive folder-only
/// breadcrumbs, List view with folder child counts, compact 4-column Grid
/// view, multi-select Copy/Move/Rename, and persistent 6-icon bottom toolbar.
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

class _FilesScreenState extends State<FilesScreen> with WidgetsBindingObserver {
  final Map<String, ScrollController> _scroll = {};
  final TextEditingController _search = TextEditingController();
  bool _searching = false;
  bool _requestingAccess = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final c in _scroll.values) {
      c.dispose();
    }
    _search.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      WhittleScope.read(context).refreshAccessAndData();
    }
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
                isGridView: tab.isGridView,
                onSearch: () => setState(() => _searching = true),
                onToggleView: () => state.toggleTabViewMode(tabIdx),
                onAdd: () => _openAddSheet(context, state, tab, tabIdx),
                onRefresh: () => state.loadTabEntries(tabIdx),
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
              else if (_searching && tab != null)
                _SearchBar(
                  controller: _search,
                  hint: 'Search in ${tab.title}',
                  onChanged: (v) => state.setTabSearch(tabIdx, v),
                  onClose: () => _closeSearch(state, tabIdx),
                )
              else ...[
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
              if (tab != null && tab.isLoading)
                const WProgressBar(value: null, semanticLabel: 'Opening folder')
              else
                const SizedBox(height: 2),
              Expanded(
                child: tab == null
                    ? WEmptyState(
                        message: 'No folders open yet.',
                        actionLabel: 'Open storage',
                        onAction: () => state.refreshAccessAndData(),
                      )
                    : _content(context, state, tab, tabIdx),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _closeSearch(WhittleAppState state, int tabIdx) {
    if (tabIdx >= 0) state.setTabSearch(tabIdx, '');
    setState(() => _searching = false);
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
    final q = tab.searchQuery.trim().toLowerCase();
    return q.isEmpty
        ? tab.entries
        : tab.entries.where((e) => e.name.toLowerCase().contains(q)).toList();
  }

  Widget _content(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
    int tabIdx,
  ) {
    final c = WColors.of(context);
    if (tab.isLoading && tab.entries.isEmpty) return const SizedBox.shrink();
    if (tab.loadError != null) {
      return WEmptyState(
        message: "This folder couldn't be opened. ${tab.loadError}",
        actionLabel: 'Try again',
        onAction: () => state.loadTabEntries(tabIdx),
      );
    }
    final visible = _visible(tab);
    if (visible.isEmpty) {
      return WEmptyState(
        message: tab.searchQuery.isEmpty
            ? '${tab.title} is empty.'
            : 'Nothing called "${tab.searchQuery}" here.',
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

    if (tab.isGridView) {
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

    return ListView.builder(
      controller: ctrl,
      itemCount: visible.length + 1,
      itemBuilder: (_, i) {
        if (i == visible.length) return footer;
        final e = visible[i];
        return _EntryRow(
          entry: e,
          gateway: state.gateway,
          selected: tab.selectedUris.contains(e.uri),
          selecting: selecting,
          onTap: () => tap(e),
          onLongPress: () => longPress(e),
        );
      },
    );
  }

  // ------------------------------------------------------------ actions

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
        final name = await _askName(context, 'New folder', '');
        if (name == null) return;
        final res = await state.gateway.createFolder(tab.currentUri, name);
        await state.loadTabEntries(tabIdx);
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
    await _review(
      context,
      state,
      tab,
      files,
      recursive
          ? '${files.length} files, with subfolders'
          : '${files.length} files',
      recursive: recursive,
    );
  }

  Future<void> _cleanSelected(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
  ) async {
    final files = tab.entries
        .where((e) => tab.selectedUris.contains(e.uri) && !e.isDirectory)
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
    String subtitle, {
    bool recursive = false,
  }) async {
    final session = await state.createSession(
      title: tab.title,
      subtitle: subtitle,
      files: files,
      originTabId: tab.id,
      recursive: recursive,
      sourceKind: CleanupSourceKind.files,
      sourceLabel: 'Files browser',
    );
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReviewScreen(sessionId: session.id),
      ),
    );
    state.restoreTabById(tab.id);
    await state.refreshSessions();
    await state.loadTabEntries(state.activeTabIndex);
  }

  Future<void> _rename(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
  ) async {
    final entry = tab.entries.firstWhere(
      (e) => e.uri == tab.selectedUris.first,
    );
    final name = await _askName(context, 'Rename', entry.name);
    if (name == null || name == entry.name) return;
    final res = await state.gateway.renameEntry(entry, name);
    state.clearTabSelection(state.activeTabIndex);
    await state.loadTabEntries(state.activeTabIndex);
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
    final dest = await showWBottomSheet<String>(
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
                onTap: () => Navigator.of(ctx).pop(t.currentUri),
              ),
            const SizedBox(height: WSpace.sm),
          ],
          const WSectionHeader(title: 'Folders', padding: EdgeInsets.zero),
          for (final l in locations)
            WListRow(
              leading: const WRowIcon(Symbols.folder_rounded),
              title: l.label,
              subtitle: l.displayPath,
              onTap: () => Navigator.of(ctx).pop(l.uri),
            ),
        ],
      ),
    );
    if (dest == null || !context.mounted) return;

    final entries = source.entries
        .where((e) => source.selectedUris.contains(e.uri) && !e.isDirectory)
        .toList();
    var done = 0;
    ConflictStrategy? forAll;
    for (final entry in entries) {
      Future<FileOperationResult> run(ConflictStrategy s) => isMove
          ? state.gateway.moveEntry(entry, dest, conflict: s)
          : state.gateway.copyEntry(entry, dest, conflict: s);
      var res = await run(forAll ?? ConflictStrategy.ask);
      if (res.outcome == FileOpOutcome.nameConflict && context.mounted) {
        final choice = await _askConflict(context, entry.name);
        if (choice == null) break;
        if (choice.applyToAll) forAll = choice.strategy;
        if (choice.strategy != ConflictStrategy.skip) {
          res = await run(choice.strategy);
        }
      }
      if (res.isSuccess) done++;
    }

    state.clearTabSelection(state.activeTabIndex);
    for (var i = 0; i < state.folderTabs.length; i++) {
      await state.loadTabEntries(i);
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

  Future<String?> _askName(BuildContext context, String title, String initial) {
    final controller = TextEditingController(text: initial);
    return showWBottomSheet<String>(
      context: context,
      title: title,
      scrollable: false,
      builder: (ctx) => TextField(
        controller: controller,
        autofocus: true,
        style: WType.body.copyWith(color: WColors.of(ctx).ink),
        decoration: const InputDecoration(hintText: 'Name'),
        onSubmitted: (v) =>
            Navigator.of(ctx).pop(v.trim().isEmpty ? null : v.trim()),
      ),
      footer: (ctx) => WButton.primary(
        label: 'Save',
        expand: true,
        onPressed: () {
          final v = controller.text.trim();
          Navigator.of(ctx).pop(v.isEmpty ? null : v);
        },
      ),
    ).whenComplete(controller.dispose);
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

class _FilesBottomToolbar extends StatelessWidget {
  const _FilesBottomToolbar({
    required this.isGridView,
    required this.onSearch,
    required this.onToggleView,
    required this.onAdd,
    required this.onRefresh,
    required this.onSort,
    required this.onClean,
  });

  final bool isGridView;
  final VoidCallback onSearch;
  final VoidCallback onToggleView;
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
                icon: isGridView
                    ? Symbols.view_list_rounded
                    : Symbols.grid_view_rounded,
                tooltip: isGridView ? 'List view' : '4-column grid',
                onPressed: onToggleView,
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
    required this.onChanged,
    required this.onClose,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Padding(
      padding: const EdgeInsets.all(WSpace.xxs),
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

class _EntryRow extends StatelessWidget {
  const _EntryRow({
    required this.entry,
    required this.gateway,
    required this.selected,
    required this.selecting,
    required this.onTap,
    required this.onLongPress,
  });

  final FileEntry entry;
  final StorageGateway gateway;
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
    final thumb = entry.isDirectory
        ? const WRowIcon(Symbols.folder_rounded)
        : WRowThumbnail(
            child: FileThumbnail(
              entry: entry,
              gateway: gateway,
              size: WSize.leading,
              borderRadius: 0,
            ),
          );
    return Semantics(
      selected: selecting ? selected : null,
      child: ColoredBox(
        color: selected ? c.sunken : Colors.transparent,
        child: WListRow(
          leading: selecting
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
              : thumb,
          title: entry.name,
          subtitle: dateText,
          value: trailingValue,
          onTap: onTap,
          onLongPress: onLongPress,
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
  });

  final FileEntry entry;
  final StorageGateway gateway;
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
                          ? Icon(
                              Symbols.folder_rounded,
                              size: 40,
                              color: c.inkMuted,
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
            Text(
              entry.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: WType.caption.copyWith(color: c.ink),
            ),
          ],
        ),
      ),
    );
  }
}
