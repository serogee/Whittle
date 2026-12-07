import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../design/design.dart';
import '../../domain/models/cleanup_history.dart';
import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../domain/search_query.dart';
import '../../state/whittle_app_state.dart';
import '../shell/app_shell.dart';

/// Chronological audit log of applied cleanup batches with search,
/// decision/issue filters, per-batch file detail, and Clear History controls.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key, this.showBackButton = true});

  final bool showBackButton;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  final TextEditingController _searchController = TextEditingController();

  List<HistoryBatch> _batches = const [];
  HistoryFilter _filter = HistoryFilter.all;
  String _query = '';
  bool _loading = true;
  int _lastHistoryRevision = -1;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      if (_query != _searchController.text) {
        setState(() => _query = _searchController.text);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadData());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = WhittleScope.of(context);
    if (_lastHistoryRevision != -1 &&
        _lastHistoryRevision != state.historyRevision) {
      _loadData();
    }
    _lastHistoryRevision = state.historyRevision;
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    final state = WhittleScope.read(context);
    try {
      final batches = await state.db.loadHistoryBatches();
      if (!mounted) return;
      setState(() {
        _batches = batches;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<HistoryBatch> get _filteredBatches {
    final matcher = SearchMatcher.parse(_query);
    return [
      for (final b in _batches)
        if (_matchesFilter(b) && _matchesQuery(b, matcher)) b,
    ];
  }

  bool _matchesFilter(HistoryBatch b) => switch (_filter) {
    HistoryFilter.all => true,
    HistoryFilter.discard => b.discardedCount > 0,
    HistoryFilter.move => b.movedCount > 0,
    HistoryFilter.keep => b.keptCount > 0,
    HistoryFilter.issues => b.failedCount > 0,
  };

  bool _matchesQuery(HistoryBatch b, SearchMatcher matcher) {
    if (matcher.isEmpty) return true;
    final fields = <String>[
      b.title,
      b.sourceLabel,
      for (final item in b.items) ...[
        item.fileName,
        if (item.destinationLabel != null) item.destinationLabel!,
      ],
    ];
    return matcher.matchesAny(fields);
  }

  Future<void> _openClearSheet(BuildContext context) async {
    var resetTotals = false;
    final confirmed = await showWBottomSheet<bool>(
      context: context,
      title: 'Clear history?',
      scrollable: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final c = WColors.of(ctx);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Removes the activity log from Whittle. None of the files on '
                'your phone are changed.',
                style: WType.body.copyWith(color: c.inkMuted),
              ),
              const SizedBox(height: WSpace.md),
              InkWell(
                borderRadius: WRadius.mdAll,
                onTap: () => setSheetState(() => resetTotals = !resetTotals),
                child: Container(
                  padding: const EdgeInsets.all(WSpace.sm),
                  decoration: BoxDecoration(
                    color: c.sunken,
                    borderRadius: WRadius.mdAll,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Checkbox(
                        value: resetTotals,
                        onChanged: (v) =>
                            setSheetState(() => resetTotals = v ?? false),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      const SizedBox(width: WSpace.xs),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Also reset lifetime statistics',
                              style: WType.label.copyWith(color: c.ink),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Leave unchecked to keep your all-time space '
                              'freed totals.',
                              style: WType.caption.copyWith(color: c.inkMuted),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
      footer: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WButton.destructive(
            label: 'Clear history',
            expand: true,
            onPressed: () => Navigator.of(ctx).pop(true),
          ),
          const SizedBox(height: WSpace.xxs),
          WButton.text(
            label: 'Cancel',
            expand: true,
            onPressed: () => Navigator.of(ctx).pop(false),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      final state = WhittleScope.read(context);
      await state.clearHistory(resetLifetimeStats: resetTotals);
      if (mounted) {
        await _loadData();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final shell = AppShellScope.maybeOf(context);
    final filtered = _filteredBatches;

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
                    child: Text(
                      'History',
                      style: WType.title.copyWith(color: c.ink),
                    ),
                  ),
                  if (_batches.isNotEmpty)
                    WPressable(
                      borderRadius: WRadius.smAll,
                      onTap: () => _openClearSheet(context),
                      child: Container(
                        height: 36,
                        padding: const EdgeInsets.symmetric(
                          horizontal: WSpace.sm,
                        ),
                        decoration: BoxDecoration(
                          color: c.sunken,
                          borderRadius: WRadius.smAll,
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          'Clear',
                          style: WType.caption.copyWith(
                            color: c.inkMuted,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            // Search field (single-border pill)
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
                          hintText: 'Search batches or filenames',
                          hintStyle: WType.body.copyWith(color: c.inkSubtle),
                        ),
                      ),
                    ),
                    if (_query.isNotEmpty)
                      GestureDetector(
                        onTap: _searchController.clear,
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
            // Filter chips
            SizedBox(
              height: 48,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
                itemCount: HistoryFilter.values.length,
                separatorBuilder: (_, _) => const SizedBox(width: WSpace.xs),
                itemBuilder: (_, i) {
                  final f = HistoryFilter.values[i];
                  return Center(
                    child: WChip(
                      label: f.label,
                      selected: _filter == f,
                      onTap: () => setState(() => _filter = f),
                    ),
                  );
                },
              ),
            ),
            // Batch list
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : filtered.isEmpty
                  ? WEmptyState(
                      message: _batches.isEmpty
                          ? 'No history yet. Applied cleanup batches appear '
                                'here after Final Review.'
                          : 'No matching history.',
                      actionLabel: _batches.isNotEmpty ? 'Reset filters' : null,
                      onAction: _batches.isNotEmpty
                          ? () {
                              _searchController.clear();
                              setState(() => _filter = HistoryFilter.all);
                            }
                          : null,
                    )
                  : RefreshIndicator(
                      color: c.ink,
                      onRefresh: _loadData,
                      child: ListView.separated(
                        padding: EdgeInsets.fromLTRB(
                          WSpace.gutter,
                          WSpace.xs,
                          WSpace.gutter,
                          MediaQuery.paddingOf(context).bottom + WSpace.xl,
                        ),
                        itemCount: filtered.length,
                        separatorBuilder: (_, _) =>
                            const SizedBox(height: WSpace.xs),
                        itemBuilder: (_, i) {
                          final batch = filtered[i];
                          return _HistoryBatchCard(
                            batch: batch,
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) =>
                                    HistoryBatchDetailScreen(batch: batch),
                              ),
                            ),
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

class _HistoryBatchCard extends StatelessWidget {
  const _HistoryBatchCard({required this.batch, required this.onTap});

  final HistoryBatch batch;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final mode = batch.deletionMode;
    final badgeBg = mode == BatchDeletionMode.trash ? c.sunken : c.warningTint;
    final badgeFg = mode == BatchDeletionMode.trash ? c.inkMuted : c.warning;

    return WCard(
      padding: EdgeInsets.zero,
      child: WPressable(
        borderRadius: WRadius.mdAll,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(WSpace.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          batch.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: WType.label.copyWith(
                            color: c.ink,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${batch.sourceLabel}, ${formatShortDate(batch.appliedAt)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: WType.caption.copyWith(color: c.inkMuted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: WSpace.xs),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        formatBytes(batch.freedBytes),
                        style: WType.figures(
                          WType.label,
                        ).copyWith(color: c.ink, fontWeight: FontWeight.w600),
                      ),
                      if (mode != BatchDeletionMode.none) ...[
                        const SizedBox(height: 3),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: badgeBg,
                            borderRadius: WRadius.pillAll,
                          ),
                          child: Text(
                            mode.label,
                            style: WType.caption.copyWith(
                              color: badgeFg,
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
              const SizedBox(height: WSpace.xs),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (batch.discardedCount > 0)
                    _CountPill(
                      label: '${batch.discardedCount} discarded',
                      bg: c.discardTint,
                      fg: c.discard,
                    ),
                  if (batch.movedCount > 0)
                    _CountPill(
                      label: '${batch.movedCount} moved',
                      bg: c.moveTint,
                      fg: c.move,
                    ),
                  if (batch.keptCount > 0)
                    _CountPill(
                      label: '${batch.keptCount} kept',
                      bg: c.keepTint,
                      fg: c.keep,
                    ),
                  if (batch.failedCount > 0)
                    _CountPill(
                      label: '${batch.failedCount} failed',
                      bg: c.warningTint,
                      fg: c.warning,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CountPill extends StatelessWidget {
  const _CountPill({required this.label, required this.bg, required this.fg});

  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: WRadius.smAll),
      child: Text(
        label,
        style: WType.figures(WType.caption)
            .copyWith(color: fg, fontSize: 11, fontWeight: FontWeight.w500),
      ),
    );
  }
}

/// Per-batch audit detail showing every file's recorded outcome grouped by
/// Needs attention, Moved to Trash, Permanently deleted, Moved to folders,
/// and Kept.
class HistoryBatchDetailScreen extends StatelessWidget {
  const HistoryBatchDetailScreen({super.key, required this.batch});

  final HistoryBatch batch;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final state = WhittleScope.of(context);
    final shell = AppShellScope.maybeOf(context);

    final failedItems = [
      for (final i in batch.items)
        if (!i.succeeded) i,
    ];
    final trashItems = [
      for (final i in batch.items)
        if (i.succeeded &&
            i.decision == DecisionType.discard &&
            i.deletionMode == DeletionMode.trash)
          i,
    ];
    final permanentItems = [
      for (final i in batch.items)
        if (i.succeeded &&
            i.decision == DecisionType.discard &&
            i.deletionMode != DeletionMode.trash)
          i,
    ];
    final movedItems = [
      for (final i in batch.items)
        if (i.succeeded && i.decision == DecisionType.move) i,
    ];
    final keptItems = [
      for (final i in batch.items)
        if (i.succeeded && i.decision == DecisionType.keep) i,
    ];

    void openDestination(HistoryItem item) {
      final uri = item.destinationUri;
      if (uri == null || uri.isEmpty) return;
      final label = item.destinationLabel ?? folderBucketName(uri);
      String? resolvedDisplayPath = item.destinationDisplayPath;
      if (resolvedDisplayPath == null || resolvedDisplayPath.isEmpty) {
        for (final preset in state.movePresets) {
          if (preset.uri == uri && preset.displayPath.isNotEmpty) {
            resolvedDisplayPath = preset.displayPath;
            break;
          }
        }
      }
      if (resolvedDisplayPath == null || resolvedDisplayPath.isEmpty) {
        for (final loc in state.accessStatus.locations) {
          if (loc.uri == uri && loc.displayPath.isNotEmpty) {
            resolvedDisplayPath = loc.displayPath;
            break;
          }
        }
      }
      final displayPath =
          (resolvedDisplayPath != null && resolvedDisplayPath.isNotEmpty)
          ? resolvedDisplayPath
          : formatFolderDisplayPath(
              uri,
              fallbackLabel: label,
              storageRoot: state.gateway.internalStorageRoot,
            );
      if (shell != null) {
        shell.openFolderLocation(
          uri: uri,
          title: label,
          displayPath: displayPath,
        );
      }
    }

    return Scaffold(
      backgroundColor: c.paper,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Container(
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: c.hairline)),
              ),
              padding: const EdgeInsets.fromLTRB(
                WSpace.xxs,
                WSpace.xxs,
                WSpace.gutter,
                WSpace.xs,
              ),
              child: Row(
                children: [
                  WIconButton(
                    icon: Symbols.arrow_back_rounded,
                    tooltip: 'Back to history',
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: WSpace.xxs),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          batch.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: WType.title.copyWith(color: c.ink),
                        ),
                        Text(
                          '${batch.sourceLabel}, ${formatShortDate(batch.appliedAt)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: WType.caption.copyWith(color: c.inkMuted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  WSpace.gutter,
                  WSpace.sm,
                  WSpace.gutter,
                  MediaQuery.paddingOf(context).bottom + WSpace.xl,
                ),
                children: [
                  // Batch summary hero
                  WCard(
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Space freed in this batch',
                                style: WType.caption.copyWith(
                                  color: c.inkMuted,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                formatBytes(batch.freedBytes),
                                style: WType.figures(WType.title)
                                    .copyWith(color: c.ink, fontSize: 22),
                              ),
                            ],
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              '${batch.appliedCount} applied',
                              style: WType.figures(WType.caption)
                                  .copyWith(color: c.inkMuted),
                            ),
                            Text(
                              batch.failedCount > 0
                                  ? '${batch.failedCount} failed'
                                  : 'All succeeded',
                              style: WType.figures(WType.caption).copyWith(
                                color: batch.failedCount > 0
                                    ? c.warning
                                    : c.inkMuted,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (failedItems.isNotEmpty) ...[
                    const SizedBox(height: WSpace.md),
                    _AuditGroupSection(
                      title: 'NEEDS ATTENTION',
                      color: c.warning,
                      items: failedItems,
                    ),
                  ],
                  if (trashItems.isNotEmpty) ...[
                    const SizedBox(height: WSpace.md),
                    _AuditGroupSection(
                      title: 'MOVED TO TRASH',
                      note: 'Recoverable in Android Trash for 30 days.',
                      color: c.discard,
                      items: trashItems,
                    ),
                  ],
                  if (permanentItems.isNotEmpty) ...[
                    const SizedBox(height: WSpace.md),
                    _AuditGroupSection(
                      title: 'PERMANENTLY DELETED',
                      color: c.discard,
                      items: permanentItems,
                    ),
                  ],
                  if (movedItems.isNotEmpty) ...[
                    const SizedBox(height: WSpace.md),
                    _AuditGroupSection(
                      title: 'MOVED TO FOLDERS',
                      color: c.move,
                      items: movedItems,
                      onOpenDestination:
                          shell != null && state.hasAllFilesAccess
                          ? openDestination
                          : null,
                    ),
                  ],
                  if (keptItems.isNotEmpty) ...[
                    const SizedBox(height: WSpace.md),
                    _AuditGroupSection(
                      title: 'KEPT',
                      color: c.keep,
                      items: keptItems,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AuditGroupSection extends StatelessWidget {
  const _AuditGroupSection({
    required this.title,
    required this.color,
    required this.items,
    this.note,
    this.onOpenDestination,
  });

  final String title;
  final Color color;
  final List<HistoryItem> items;
  final String? note;
  final ValueChanged<HistoryItem>? onOpenDestination;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: WType.caption.copyWith(
                    color: color,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
              Text(
                '${items.length}',
                style: WType.figures(WType.caption)
                    .copyWith(color: c.inkSubtle),
              ),
            ],
          ),
        ),
        if (note != null) ...[
          const SizedBox(height: 2),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Text(
              note!,
              style: WType.caption.copyWith(color: c.inkMuted, fontSize: 11),
            ),
          ),
        ],
        const SizedBox(height: WSpace.xs),
        WCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) Divider(height: 1, color: c.hairline),
                _AuditItemTile(
                  item: items[i],
                  onOpenDestination: onOpenDestination,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _AuditItemTile extends StatelessWidget {
  const _AuditItemTile({required this.item, this.onOpenDestination});

  final HistoryItem item;
  final ValueChanged<HistoryItem>? onOpenDestination;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final canOpenDest =
        onOpenDestination != null &&
        item.succeeded &&
        item.decision == DecisionType.move &&
        item.destinationUri != null &&
        item.destinationUri!.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.all(WSpace.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  item.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: WType.caption.copyWith(
                    color: c.ink,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: WSpace.xs),
              Text(
                formatBytes(item.sizeBytes),
                style: WType.figures(WType.caption).copyWith(color: c.inkMuted),
              ),
            ],
          ),
          const SizedBox(height: 3),
          if (!item.succeeded && item.errorMessage != null)
            Text(
              item.errorMessage!,
              style: WType.caption.copyWith(color: c.warning, fontSize: 11),
            )
          else if (item.decision == DecisionType.move &&
              item.destinationLabel != null)
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${item.parentFolder.isEmpty ? 'Storage' : item.parentFolder} '
                    '-> ${item.destinationLabel}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: WType.caption.copyWith(
                      color: c.inkMuted,
                      fontSize: 11,
                    ),
                  ),
                ),
                if (canOpenDest) ...[
                  const SizedBox(width: WSpace.xs),
                  GestureDetector(
                    onTap: () => onOpenDestination!(item),
                    child: Text(
                      'Open folder',
                      style: WType.caption.copyWith(
                        color: c.move,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ],
            )
          else
            Text(
              item.parentFolder.isEmpty ? 'Storage' : item.parentFolder,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: WType.caption.copyWith(color: c.inkSubtle, fontSize: 11),
            ),
        ],
      ),
    );
  }
}
