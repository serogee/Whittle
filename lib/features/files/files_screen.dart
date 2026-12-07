import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../data/storage_gateway.dart';
import '../../design/design.dart';
import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../state/whittle_app_state.dart';
import '../../widgets/file_thumbnail.dart';
import '../review/review_screen.dart';
import 'file_preview_screen.dart';

/// Browse a folder and clean it. Power features stay out of the way until
/// they are needed: the tab strip appears only with two or more tabs, sort,
/// view and new folder live in ⋯, and Copy/Move/Rename appear once you
/// long-press to select.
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

class _FilesScreenState extends State<FilesScreen> {
  final Map<String, ScrollController> _scroll = {};
  final TextEditingController _search = TextEditingController();
  bool _searching = false;

  @override
  void dispose() {
    for (final c in _scroll.values) {
      c.dispose();
    }
    _search.dispose();
    super.dispose();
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

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final state = WhittleScope.of(context);
    final tab = state.activeTab;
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
          state.clearTabSelection(state.activeTabIndex);
        } else if (_searching) {
          _closeSearch(state);
        } else if (inSubfolder) {
          state.navigateTabBack(state.activeTabIndex);
        }
      },
      child: Scaffold(
        backgroundColor: c.paper,
        floatingActionButton: tab == null || selecting
            ? null
            : FloatingActionButton.extended(
                onPressed: () => _cleanFolder(context, state, tab),
                backgroundColor: c.ink,
                foregroundColor: c.onInk,
                elevation: 2,
                shape: const StadiumBorder(),
                icon: const Icon(Symbols.cleaning_services_rounded),
                label: Text(
                  'Clean this folder',
                  style: WType.label.copyWith(color: c.onInk),
                ),
              ),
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
            : null,
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (selecting)
                _SelectionTopBar(
                  count: tab.selectedUris.length,
                  onClose: () => state.clearTabSelection(state.activeTabIndex),
                  onSelectAll: () => _selectAll(state, tab),
                )
              else if (_searching && tab != null)
                _SearchBar(
                  controller: _search,
                  hint: 'Search in ${tab.title}',
                  onChanged: (v) => state.setTabSearch(state.activeTabIndex, v),
                  onClose: () => _closeSearch(state),
                )
              else
                _TopBar(
                  tab: tab,
                  onBack: () => inSubfolder
                      ? state.navigateTabBack(state.activeTabIndex)
                      : Navigator.of(context).maybePop(),
                  onTitle: tab == null
                      ? null
                      : () => _jumpSheet(context, state, tab),
                  onSearch: () => setState(() => _searching = true),
                  onMenu: tab == null ? null : () => _menu(context, state, tab),
                ),
              if (state.folderTabs.length >= 2 && !selecting)
                _TabStrip(state: state),
              if (tab != null && tab.isLoading)
                const WProgressBar(value: null, semanticLabel: 'Opening folder')
              else
                const SizedBox(height: 4),
              Expanded(
                child: tab == null
                    ? WEmptyState(
                        message: 'No folders yet. Add one to browse it here.',
                        actionLabel: 'Add folder',
                        onAction: () => state.addLocalFolder(),
                      )
                    : _content(context, state, tab),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _closeSearch(WhittleAppState state) {
    state.setTabSearch(state.activeTabIndex, '');
    setState(() => _searching = false);
  }

  void _selectAll(WhittleAppState state, FolderTabState tab) {
    for (final e in _visible(tab)) {
      if (!tab.selectedUris.contains(e.uri)) {
        state.toggleTabSelection(state.activeTabIndex, e.uri);
      }
    }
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
  ) {
    final c = WColors.of(context);
    if (tab.isLoading && tab.entries.isEmpty) return const SizedBox.shrink();
    if (tab.loadError != null) {
      return WEmptyState(
        message: "This folder couldn't be opened. ${tab.loadError}",
        actionLabel: 'Try again',
        onAction: () => state.loadTabEntries(state.activeTabIndex),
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
      padding: const EdgeInsets.fromLTRB(0, WSpace.md, 0, 96),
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
        state.toggleTabSelection(state.activeTabIndex, e.uri);
      } else if (e.isDirectory) {
        state.navigateTabInto(
          state.activeTabIndex,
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

    void longPress(FileEntry e) =>
        state.toggleTabSelection(state.activeTabIndex, e.uri);

    if (tab.isGridView) {
      return CustomScrollView(
        controller: ctrl,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: WSpace.xs,
                crossAxisSpacing: WSpace.xs,
                childAspectRatio: 0.78,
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

  Future<void> _jumpSheet(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
  ) async {
    // Parents, nearest first; picking one walks back that many steps.
    final parents = tab.history.reversed.toList();
    final pick = await showWBottomSheet<int>(
      context: context,
      title: tab.title,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < parents.length; i++)
            WListRow(
              leading: const WRowIcon(Symbols.subdirectory_arrow_left_rounded),
              title: parents[i].title,
              subtitle: parents[i].displayPath,
              onTap: () => Navigator.of(ctx).pop(i + 1),
            ),
          WListRow(
            leading: const WRowIcon(Symbols.tab_rounded),
            title: 'Open another folder in a new tab',
            onTap: () => Navigator.of(ctx).pop(0),
          ),
        ],
      ),
    );
    if (pick == null || !context.mounted) return;
    if (pick == 0) {
      await _newTab(context, state);
      return;
    }
    for (var i = 0; i < pick; i++) {
      await state.navigateTabBack(state.activeTabIndex);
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

  Future<void> _menu(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
  ) async {
    final c = WColors.of(context);
    final action = await showWBottomSheet<String>(
      context: context,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          WListRow(
            leading: const WRowIcon(Symbols.sort_rounded),
            title: 'Sort by',
            value: '${tab.sortField.label} ${tab.sortAscending ? '↑' : '↓'}',
            chevron: true,
            onTap: () => Navigator.of(ctx).pop('sort'),
          ),
          WListRow(
            leading: WRowIcon(
              tab.isGridView ? Symbols.list_rounded : Symbols.grid_view_rounded,
            ),
            title: tab.isGridView ? 'Show as list' : 'Show as grid',
            onTap: () => Navigator.of(ctx).pop('view'),
          ),
          WListRow(
            leading: const WRowIcon(Symbols.check_circle_rounded),
            title: 'Select files',
            subtitle: 'Or long-press any file',
            onTap: () => Navigator.of(ctx).pop('select'),
          ),
          WListRow(
            leading: const WRowIcon(Symbols.create_new_folder_rounded),
            title: 'New folder',
            onTap: () => Navigator.of(ctx).pop('folder'),
          ),
          WListRow(
            leading: const WRowIcon(Symbols.tab_rounded),
            title: 'Open another folder in a new tab',
            onTap: () => Navigator.of(ctx).pop('tab'),
          ),
          Container(height: 1, color: c.hairline),
        ],
      ),
    );
    if (action == null || !context.mounted) return;
    switch (action) {
      case 'sort':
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
          state.updateTabSort(state.activeTabIndex, field, asc);
        }
      case 'view':
        state.toggleTabViewMode(state.activeTabIndex);
      case 'select':
        final first = _visible(tab).firstOrNull;
        if (first != null) {
          state.toggleTabSelection(state.activeTabIndex, first.uri);
        }
      case 'folder':
        final name = await _askName(context, 'New folder', '');
        if (name == null) return;
        final res = await state.gateway.createFolder(tab.currentUri, name);
        await state.loadTabEntries(state.activeTabIndex);
        if (context.mounted && !res.isSuccess) {
          showWSnackbar(context, res.message ?? "Couldn't create the folder.");
        }
      case 'tab':
        await _newTab(context, state);
    }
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

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.tab,
    required this.onBack,
    required this.onTitle,
    required this.onSearch,
    required this.onMenu,
  });

  final FolderTabState? tab;
  final VoidCallback onBack;
  final VoidCallback? onTitle;
  final VoidCallback onSearch;
  final VoidCallback? onMenu;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final t = tab;
    final inSub = t != null && t.history.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.all(WSpace.xxs),
      child: Row(
        children: [
          WIconButton(
            icon: Symbols.arrow_back_rounded,
            tooltip: inSub ? 'Up one folder' : 'Back',
            onPressed: onBack,
          ),
          Expanded(
            child: WPressable(
              onTap: onTitle,
              borderRadius: WRadius.smAll,
              child: Semantics(
                button: onTitle != null,
                hint: 'Jump to a parent folder',
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: WSpace.xs,
                    vertical: WSpace.xxs,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              t?.title ?? 'Files',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: WType.title.copyWith(color: c.ink),
                            ),
                          ),
                          if (onTitle != null)
                            Icon(
                              Symbols.arrow_drop_down_rounded,
                              color: c.inkMuted,
                            ),
                        ],
                      ),
                      if (t != null)
                        Text(
                          t.displayPath,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: WType.caption.copyWith(color: c.inkMuted),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (t != null)
            WIconButton(
              icon: Symbols.search_rounded,
              tooltip: 'Search',
              onPressed: onSearch,
            ),
          if (onMenu != null)
            WIconButton(
              icon: Symbols.more_vert_rounded,
              tooltip: 'More',
              onPressed: onMenu,
            ),
        ],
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
  const _TabStrip({required this.state});

  final WhittleAppState state;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
        itemCount: state.folderTabs.length,
        separatorBuilder: (_, _) => const SizedBox(width: WSpace.xs),
        itemBuilder: (_, i) {
          final t = state.folderTabs[i];
          return Center(
            child: WChip(
              label: t.title,
              icon: Symbols.folder_rounded,
              selected: i == state.activeTabIndex,
              onTap: () => state.selectTab(i),
              onRemove: () => state.closeTab(i),
              removeTooltip: 'Close ${t.title} tab',
            ),
          );
        },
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
    final meta = entry.isDirectory
        ? 'Folder, ${formatShortDate(entry.modifiedAt)}'
        : '${formatBytes(entry.sizeBytes)}, ${formatShortDate(entry.modifiedAt)}';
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
          subtitle: meta,
          chevron: entry.isDirectory && !selecting,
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
