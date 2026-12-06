import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../data/storage_gateway.dart';
import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../state/whittle_app_state.dart';
import '../../theme/whittle_motion.dart';
import '../../theme/whittle_tokens.dart';
import '../../widgets/file_thumbnail.dart';
import '../../widgets/whittle_primitives.dart';
import '../../widgets/whittle_rive_art.dart';
import '../review/gallery_review_screen.dart';
import 'file_preview_screen.dart';

class FilesScreen extends StatefulWidget {
  const FilesScreen({super.key});

  @override
  State<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends State<FilesScreen> {
  final Map<String, ScrollController> _scrollControllers = {};
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    for (final c in _scrollControllers.values) {
      c.dispose();
    }
    _searchController.dispose();
    super.dispose();
  }

  ScrollController _controllerFor(FolderTabState tab) {
    return _scrollControllers.putIfAbsent(tab.id, () {
      final ctrl = ScrollController(initialScrollOffset: tab.scrollOffset);
      ctrl.addListener(() {
        if (ctrl.hasClients) tab.scrollOffset = ctrl.offset;
      });
      return ctrl;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.whittle;
    final state = WhittleScope.of(context);
    final tab = state.activeTab;

    if (tab != null && _searchController.text != tab.searchQuery) {
      _searchController.value = TextEditingValue(
        text: tab.searchQuery,
        selection: TextSelection.collapsed(offset: tab.searchQuery.length),
      );
    }

    // Android back walks up the folder history before leaving the screen.
    final inSubfolder = tab != null && tab.history.isNotEmpty;
    return PopScope(
      canPop: !inSubfolder,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && inSubfolder) {
          state.navigateTabBack(state.activeTabIndex);
        }
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top folder header and quick actions
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Row(
                  children: [
                    WhittleCircleIconButton(
                      icon: CupertinoIcons.back,
                      size: 36,
                      tooltip: tab != null && tab.history.isNotEmpty
                          ? 'Up one folder'
                          : 'Back',
                      onTap: () => tab != null && tab.history.isNotEmpty
                          ? state.navigateTabBack(state.activeTabIndex)
                          : Navigator.of(context).maybePop(),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            tab?.title ?? 'Files',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: WhittleTextStyles.largeTitle(p),
                          ),
                          if (tab != null)
                            WhittlePathBreadcrumb(path: tab.displayPath),
                        ],
                      ),
                    ),
                    if (tab != null) ...[
                      WhittleCircleIconButton(
                        icon: tab.isGridView
                            ? CupertinoIcons.list_bullet
                            : CupertinoIcons.square_grid_2x2,
                        size: 38,
                        tooltip: tab.isGridView ? 'List view' : 'Grid view',
                        onTap: () =>
                            state.toggleTabViewMode(state.activeTabIndex),
                      ),
                      const SizedBox(width: 8),
                      WhittleCircleIconButton(
                        icon: CupertinoIcons.ellipsis,
                        size: 38,
                        tooltip: 'Folder options',
                        onTap: () => _showFolderMenu(context, state, tab),
                      ),
                    ],
                  ],
                ),
              ),

              // MiXplorer-inspired folder tabs strip
              _buildFolderTabsStrip(context, state),

              // Search bar + Clean this folder CTA
              if (tab != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 40,
                          child: TextField(
                            controller: _searchController,
                            onChanged: (v) =>
                                state.setTabSearch(state.activeTabIndex, v),
                            style: WhittleTextStyles.body(p),
                            decoration: InputDecoration(
                              hintText: 'Search in ${tab.title}',
                              prefixIcon: Icon(
                                CupertinoIcons.search,
                                size: 18,
                                color: p.inkTertiary,
                              ),
                              suffixIcon: tab.searchQuery.isNotEmpty
                                  ? GestureDetector(
                                      onTap: () => state.setTabSearch(
                                        state.activeTabIndex,
                                        '',
                                      ),
                                      child: Icon(
                                        CupertinoIcons.clear_circled_solid,
                                        size: 16,
                                        color: p.inkTertiary,
                                      ),
                                    )
                                  : null,
                              contentPadding: const EdgeInsets.symmetric(
                                vertical: 8,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      WhittlePillButton(
                        label: 'Clean',
                        icon: CupertinoIcons.sparkles,
                        compact: true,
                        onTap: () => _startCleanThisFolder(context, state, tab),
                      ),
                    ],
                  ),
                ),

              // Multi-select action bar (copy/move between tabs, rename)
              if (tab != null && tab.selectedUris.isNotEmpty)
                _buildSelectionBar(context, state, tab),

              // Content body
              Expanded(
                child: tab == null
                    ? _buildNoLocations(context, state)
                    : _buildTabContent(context, state, tab),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFolderTabsStrip(BuildContext context, WhittleAppState state) {
    final p = context.whittle;
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
        itemCount: state.folderTabs.length + 1,
        separatorBuilder: (context, index) => const SizedBox(width: 8),
        itemBuilder: (context, idx) {
          if (idx == state.folderTabs.length) {
            return WhittlePressable(
              onTap: () => _showNewTabSheet(context, state),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: p.surfaceSecondary,
                  borderRadius: BorderRadius.circular(WhittleRadii.pill),
                  border: Border.all(color: p.hairline),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(CupertinoIcons.add, size: 15, color: p.inkPrimary),
                    const SizedBox(width: 4),
                    Text(
                      'Tab',
                      style: WhittleTextStyles.caption(p)
                          .copyWith(color: p.inkPrimary),
                    ),
                  ],
                ),
              ),
            );
          }

          final tab = state.folderTabs[idx];
          final active = idx == state.activeTabIndex;
          return WhittlePressable(
            onTap: () => state.selectTab(idx),
            child: AnimatedContainer(
              duration: WhittleDurations.badge,
              curve: WhittleCurves.easeOut,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: active ? p.actionPrimary : p.surface,
                borderRadius: BorderRadius.circular(WhittleRadii.pill),
                border: Border.all(
                  color: active ? Colors.transparent : p.hairline,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    CupertinoIcons.folder_fill,
                    size: 13,
                    color: active ? p.onActionPrimary : p.move,
                  ),
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 110),
                    child: Text(
                      tab.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: WhittleTextStyles.caption(p).copyWith(
                        fontSize: 12,
                        color: active ? p.onActionPrimary : p.inkPrimary,
                      ),
                    ),
                  ),
                  if (state.folderTabs.length > 1) ...[
                    const SizedBox(width: 6),
                    GestureDetector(
                      onTap: () => state.closeTab(idx),
                      child: Icon(
                        CupertinoIcons.xmark,
                        size: 12,
                        color: active
                            ? p.onActionPrimary.withValues(alpha: 0.7)
                            : p.inkTertiary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSelectionBar(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
  ) {
    final p = context.whittle;
    final count = tab.selectedUris.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: WhittleGroupedCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        backgroundColor: p.moveSoft,
        elevated: false,
        child: Row(
          children: [
            Text(
              '$count selected',
              style: WhittleTextStyles.bodyStrong(p).copyWith(
                color: p.move,
                fontFeatures: WhittleTextStyles.tabular,
              ),
            ),
            const Spacer(),
            if (count == 1)
              _miniAction(
                p,
                CupertinoIcons.pencil,
                'Rename',
                () => _renameSelected(context, state, tab),
              ),
            _miniAction(
              p,
              CupertinoIcons.doc_on_doc,
              'Copy',
              () => _transferSelected(context, state, tab, isMove: false),
            ),
            _miniAction(
              p,
              CupertinoIcons.arrow_right_square,
              'Move',
              () => _transferSelected(context, state, tab, isMove: true),
            ),
            GestureDetector(
              onTap: () => state.clearTabSelection(state.activeTabIndex),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Icon(
                  CupertinoIcons.xmark,
                  size: 16,
                  color: p.inkSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _miniAction(
    WhittlePalette p,
    IconData icon,
    String label,
    VoidCallback onTap,
  ) {
    return WhittlePressable(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: p.move),
            const SizedBox(width: 4),
            Text(
              label,
              style: WhittleTextStyles.caption(p).copyWith(color: p.move),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTabContent(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
  ) {
    final p = context.whittle;
    if (tab.isLoading) {
      return const Center(
        child: WhittleBirdMascot(
          mood: WhittleBirdMood.peck,
          size: 112,
          caption: 'Opening folder…',
        ),
      );
    }

    final q = tab.searchQuery.trim().toLowerCase();
    final visible = q.isEmpty
        ? tab.entries
        : tab.entries.where((e) => e.name.toLowerCase().contains(q)).toList();

    if (visible.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              WhittleBirdMascot(
                mood: q.isEmpty
                    ? WhittleBirdMood.rest
                    : WhittleBirdMood.surprised,
                size: 124,
                caption: q.isEmpty
                    ? 'All whittled down here.'
                    : 'Nothing matched "$q".',
              ),
              const SizedBox(height: 10),
              Text(
                q.isEmpty
                    ? '${tab.title} is empty.'
                    : 'Try another filename or clear the filter.',
                style: WhittleTextStyles.meta(p),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    final folderCount = visible.where((e) => e.isDirectory).length;
    final fileCount = visible.length - folderCount;
    final scrollCtrl = _controllerFor(tab);

    if (tab.isGridView) {
      return GridView.builder(
        controller: scrollCtrl,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 1.05,
        ),
        itemCount: visible.length,
        itemBuilder: (context, index) =>
            _buildGridCard(context, state, tab, visible[index]),
      );
    }

    return ListView.builder(
      controller: scrollCtrl,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 100),
      itemCount: visible.length + 1,
      itemBuilder: (context, index) {
        if (index == visible.length) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Center(
              child: Text(
                '$folderCount ${folderCount == 1 ? 'Folder' : 'Folders'}, '
                '$fileCount ${fileCount == 1 ? 'File' : 'Files'}',
                style: WhittleTextStyles.meta(p),
              ),
            ),
          );
        }
        final entry = visible[index];
        final isFirst = index == 0;
        final isLast = index == visible.length - 1;
        return _buildListRow(context, state, tab, entry, isFirst, isLast);
      },
    );
  }

  Widget _buildGridCard(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
    FileEntry entry,
  ) {
    final p = context.whittle;
    final selected = tab.selectedUris.contains(entry.uri);
    return WhittlePressable(
      onTap: () => _handleEntryTap(context, state, tab, entry),
      onLongPress: () =>
          state.toggleTabSelection(state.activeTabIndex, entry.uri),
      child: WhittleGroupedCard(
        backgroundColor: selected ? p.moveSoft : p.surface,
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Expanded(
              child: Center(
                child: entry.isDirectory
                    ? WhittleFileTypeIcon(entry: entry, size: 52)
                    : FileThumbnail(
                        entry: entry,
                        gateway: state.gateway,
                        size: 64,
                        borderRadius: WhittleRadii.md,
                      ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              entry.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: WhittleTextStyles.bodyStrong(p).copyWith(fontSize: 13),
            ),
            const SizedBox(height: 2),
            Text(
              entry.isDirectory ? 'Folder' : formatBytes(entry.sizeBytes),
              style: WhittleTextStyles.caption(p),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildListRow(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
    FileEntry entry,
    bool isFirst,
    bool isLast,
  ) {
    final p = context.whittle;
    final selected = tab.selectedUris.contains(entry.uri);
    final radius = BorderRadius.vertical(
      top: Radius.circular(isFirst ? WhittleRadii.lg : 0),
      bottom: Radius.circular(isLast ? WhittleRadii.lg : 0),
    );

    return Container(
      decoration: BoxDecoration(
        color: selected ? p.moveSoft : p.surface,
        borderRadius: radius,
        border: Border(
          left: BorderSide(color: p.hairline),
          right: BorderSide(color: p.hairline),
          top: isFirst ? BorderSide(color: p.hairline) : BorderSide.none,
          bottom: BorderSide(color: p.hairline),
        ),
      ),
      child: WhittlePressable(
        pressedScale: 0.985,
        onTap: () => _handleEntryTap(context, state, tab, entry),
        onLongPress: () =>
            state.toggleTabSelection(state.activeTabIndex, entry.uri),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              if (tab.selectedUris.isNotEmpty) ...[
                Icon(
                  selected
                      ? CupertinoIcons.checkmark_circle_fill
                      : CupertinoIcons.circle,
                  color: selected ? p.move : p.inkTertiary,
                  size: 20,
                ),
                const SizedBox(width: 10),
              ],
              FileThumbnail(
                entry: entry,
                gateway: state.gateway,
                size: 46,
                borderRadius: 10,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: WhittleTextStyles.bodyStrong(p),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      entry.isDirectory
                          ? 'Folder · ${formatShortDate(entry.modifiedAt)}'
                          : '${formatBytes(entry.sizeBytes)} · ${formatShortDate(entry.modifiedAt)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: WhittleTextStyles.meta(p),
                    ),
                  ],
                ),
              ),
              if (entry.isDirectory)
                Icon(
                  CupertinoIcons.chevron_right,
                  size: 16,
                  color: p.inkTertiary,
                ),
            ],
          ),
        ),
      ),
    );
  }

  void _handleEntryTap(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
    FileEntry entry,
  ) {
    if (tab.selectedUris.isNotEmpty) {
      state.toggleTabSelection(state.activeTabIndex, entry.uri);
      return;
    }
    if (entry.isDirectory) {
      state.navigateTabInto(
        state.activeTabIndex,
        uri: entry.uri,
        title: entry.name,
        displayPath: entry.fullLocation,
      );
    } else {
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => FilePreviewScreen(file: entry)),
      );
    }
  }

  Widget _buildNoLocations(BuildContext context, WhittleAppState state) {
    final p = context.whittle;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const WhittleBirdMascot(
              mood: WhittleBirdMood.surprised,
              size: 118,
              caption: 'Point me at a folder to start!',
            ),
            const SizedBox(height: 14),
            Text(
              'No folders connected',
              style: WhittleTextStyles.sectionTitle(p),
            ),
            const SizedBox(height: 12),
            WhittlePillButton(
              label: 'Choose local folder',
              onTap: () => state.addLocalFolder(),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _startCleanThisFolder(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
  ) async {
    final p = context.whittle;
    final recursive = await showWhittleModalSheet<bool>(
      context: context,
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Clean "${tab.title}"',
                style: WhittleTextStyles.sectionTitle(p),
              ),
              const SizedBox(height: 4),
              Text(
                'Files stay untouched until you confirm Apply changes in Final Review.',
                style: WhittleTextStyles.meta(p),
              ),
              const SizedBox(height: 16),
              WhittlePillButton(
                label: 'This folder only',
                icon: CupertinoIcons.folder,
                expanded: true,
                onTap: () => Navigator.of(ctx).pop(false),
              ),
              const SizedBox(height: 10),
              WhittlePillButton(
                label: 'Include subfolders',
                icon: CupertinoIcons.folder_fill_badge_plus,
                variant: WhittleButtonVariant.secondary,
                expanded: true,
                onTap: () => Navigator.of(ctx).pop(true),
              ),
            ],
          ),
        );
      },
    );
    if (recursive == null || !context.mounted) return;

    final raw = await state.gateway.listDirectory(
      tab.currentUri,
      recursive: recursive,
      excludeProtected: true,
    );
    final files = raw.where((e) => !e.isDirectory).toList()
      ..sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));

    if (files.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No files to clean in ${tab.title}.')),
        );
      }
      return;
    }

    final session = await state.createSession(
      title: tab.title,
      subtitle: recursive
          ? '${files.length} files · including subfolders'
          : '${files.length} files · this folder only',
      files: files,
      originTabId: tab.id,
      recursive: recursive,
    );
    if (!context.mounted) return;

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GalleryReviewScreen(sessionId: session.id),
      ),
    );
    state.restoreTabById(tab.id);
    await state.refreshSessions();
  }

  void _showNewTabSheet(BuildContext context, WhittleAppState state) {
    final p = context.whittle;
    showWhittleModalSheet<void>(
      context: context,
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Open folder in new tab',
                style: WhittleTextStyles.sectionTitle(p),
              ),
              const SizedBox(height: 12),
              for (final loc in state.accessStatus.locations)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(CupertinoIcons.folder_fill, color: p.move),
                  title: Text(
                    loc.label,
                    style: WhittleTextStyles.bodyStrong(p),
                  ),
                  subtitle: Text(
                    loc.displayPath,
                    style: WhittleTextStyles.meta(p),
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    state.openNewFolderTab(
                      uri: loc.uri,
                      title: loc.label,
                      displayPath: loc.displayPath,
                    );
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  void _showFolderMenu(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
  ) {
    final p = context.whittle;
    showWhittleModalSheet<void>(
      context: context,
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Folder actions', style: WhittleTextStyles.sectionTitle(p)),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(CupertinoIcons.folder_badge_plus, color: p.move),
                title: Text(
                  'New folder',
                  style: WhittleTextStyles.bodyStrong(p),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _promptCreateFolder(context, state, tab);
                },
              ),
              const Divider(height: 16),
              Text('SORT BY', style: WhittleTextStyles.caption(p)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final field in SortField.values)
                    ChoiceChip(
                      label: Text(
                        tab.sortField == field
                            ? '${field.label} ${tab.sortAscending ? '↑' : '↓'}'
                            : field.label,
                      ),
                      selected: tab.sortField == field,
                      onSelected: (_) {
                        final asc = tab.sortField == field
                            ? !tab.sortAscending
                            : (field == SortField.name);
                        state.updateTabSort(state.activeTabIndex, field, asc);
                        Navigator.of(ctx).pop();
                      },
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _promptCreateFolder(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
  ) async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New folder'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Folder name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    final res = await state.gateway.createFolder(tab.currentUri, name);
    await state.loadTabEntries(state.activeTabIndex);
    if (context.mounted && !res.isSuccess) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.message ?? 'Could not create folder.')),
      );
    }
  }

  Future<void> _renameSelected(
    BuildContext context,
    WhittleAppState state,
    FolderTabState tab,
  ) async {
    final uri = tab.selectedUris.first;
    final entry = tab.entries.firstWhere((e) => e.uri == uri);
    final controller = TextEditingController(text: entry.name);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename'),
        content: TextField(controller: controller, autofocus: true),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('Rename'),
          ),
        ],
      ),
    );
    if (newName == null || newName.isEmpty || newName == entry.name) return;
    final res = await state.gateway.renameEntry(entry, newName);
    state.clearTabSelection(state.activeTabIndex);
    await state.loadTabEntries(state.activeTabIndex);
    if (context.mounted && !res.isSuccess) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(res.message ?? 'Rename failed.')));
    }
  }

  Future<void> _transferSelected(
    BuildContext context,
    WhittleAppState state,
    FolderTabState sourceTab, {
    required bool isMove,
  }) async {
    final p = context.whittle;
    final otherTabs = [
      for (int i = 0; i < state.folderTabs.length; i++)
        if (i != state.activeTabIndex) (index: i, tab: state.folderTabs[i]),
    ];

    final destUri = await showWhittleModalSheet<String>(
      context: context,
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isMove ? 'Move to folder' : 'Copy to folder',
                style: WhittleTextStyles.sectionTitle(p),
              ),
              const SizedBox(height: 10),
              if (otherTabs.isNotEmpty) ...[
                Text('OPEN TABS', style: WhittleTextStyles.caption(p)),
                for (final item in otherTabs)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(CupertinoIcons.folder_fill, color: p.move),
                    title: Text(
                      item.tab.title,
                      style: WhittleTextStyles.bodyStrong(p),
                    ),
                    subtitle: Text(
                      item.tab.displayPath,
                      style: WhittleTextStyles.meta(p),
                    ),
                    onTap: () => Navigator.of(ctx).pop(item.tab.currentUri),
                  ),
                const Divider(),
              ],
              Text('CONNECTED LOCATIONS', style: WhittleTextStyles.caption(p)),
              for (final loc in state.accessStatus.locations.where(
                (l) => l.isWritable && l.uri != sourceTab.currentUri,
              ))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(CupertinoIcons.folder, color: p.inkSecondary),
                  title: Text(
                    loc.label,
                    style: WhittleTextStyles.bodyStrong(p),
                  ),
                  subtitle: Text(
                    loc.displayPath,
                    style: WhittleTextStyles.meta(p),
                  ),
                  onTap: () => Navigator.of(ctx).pop(loc.uri),
                ),
            ],
          ),
        );
      },
    );
    if (destUri == null || !context.mounted) return;

    final selectedEntries = sourceTab.entries
        .where((e) => sourceTab.selectedUris.contains(e.uri) && !e.isDirectory)
        .toList();

    int done = 0;
    for (final entry in selectedEntries) {
      var res = isMove
          ? await state.gateway.moveEntry(
              entry,
              destUri,
              conflict: ConflictStrategy.ask,
            )
          : await state.gateway.copyEntry(
              entry,
              destUri,
              conflict: ConflictStrategy.ask,
            );

      if (res.outcome == FileOpOutcome.nameConflict && context.mounted) {
        final choice = await showDialog<ConflictStrategy>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('File already exists'),
            content: Text(
              '"${entry.name}" already exists in the destination folder. Choose how to resolve this conflict before overwriting.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(ConflictStrategy.skip),
                child: const Text('Skip'),
              ),
              TextButton(
                onPressed: () =>
                    Navigator.of(ctx).pop(ConflictStrategy.keepBoth),
                child: const Text('Keep both'),
              ),
              FilledButton(
                onPressed: () =>
                    Navigator.of(ctx).pop(ConflictStrategy.replace),
                child: const Text('Replace'),
              ),
            ],
          ),
        );
        if (choice != null && choice != ConflictStrategy.skip) {
          res = isMove
              ? await state.gateway.moveEntry(entry, destUri, conflict: choice)
              : await state.gateway.copyEntry(entry, destUri, conflict: choice);
        }
      }
      if (res.isSuccess) done++;
    }

    state.clearTabSelection(state.activeTabIndex);
    for (int i = 0; i < state.folderTabs.length; i++) {
      await state.loadTabEntries(i);
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${isMove ? 'Moved' : 'Copied'} $done of ${selectedEntries.length} files.',
          ),
        ),
      );
    }
  }
}
