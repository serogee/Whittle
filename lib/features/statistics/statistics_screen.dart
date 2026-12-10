import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../data/whittle_database.dart';
import '../../design/design.dart';
import '../../domain/models/cleanup_history.dart';
import '../../domain/models/file_entry.dart';
import '../../domain/statistics_engine.dart';
import '../../state/library_index.dart';
import '../../state/whittle_app_state.dart';
import '../cleanup/group_cleanup_screen.dart';
import '../history/history_screen.dart';
import '../shell/app_shell.dart';

/// Displays cleanup payoff metrics, decision breakdown, interactive activity
/// chart, file-type & folder rankings, and habits across 7d / 30d / All time.
class StatisticsScreen extends StatefulWidget {
  const StatisticsScreen({super.key, this.showBackButton = true});

  final bool showBackButton;

  @override
  State<StatisticsScreen> createState() => _StatisticsScreenState();
}

class _StatisticsScreenState extends State<StatisticsScreen> {
  StatsTimeframe _timeframe = StatsTimeframe.allTime;
  List<HistoryBatch> _batches = const [];
  LifetimeStatsSnapshot _lifetime = const LifetimeStatsSnapshot();
  int _libraryReviewed = 0;
  int _libraryTotal = 0;
  bool _loading = true;
  int _lastHistoryRevision = -1;
  late final LibraryIndex _index = WhittleScope.read(context).libraryIndex;
  int _shownRevision = -1;
  int? _selectedBarIndex;

  @override
  void initState() {
    super.initState();
    _index.addListener(_onIndexChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadData());
  }

  /// Reads the file totals again once a scan ends, not for each part of it.
  void _onIndexChanged() {
    if (_index.isPartial || _index.revision == _shownRevision) return;
    _shownRevision = _index.revision;
    _loadData();
  }

  @override
  void dispose() {
    _index.removeListener(_onIndexChanged);
    super.dispose();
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

  Future<void> _loadData() async {
    final state = WhittleScope.read(context);
    try {
      await _index.saved;
      _shownRevision = _index.revision;
      final batches = await state.db.loadHistoryBatches();
      final lifetime = await state.db.loadLifetimeStats();
      final allFiles = await _index.allFiles();
      final progress = await state.db.loadReviewedProgressKeys();
      final allReviewedKeys = {
        ...progress.appliedKeys,
        ...progress.pendingKeys,
      };
      var reviewedCount = 0;
      for (final f in allFiles) {
        final keys = WhittleDatabase.reviewedFileKeys(f);
        if (keys.any(allReviewedKeys.contains)) {
          reviewedCount++;
        }
      }
      if (!mounted) return;
      setState(() {
        _batches = batches;
        _lifetime = lifetime;
        _libraryReviewed = reviewedCount;
        _libraryTotal = allFiles.length;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _openHistory(BuildContext context) {
    final shell = AppShellScope.maybeOf(context);
    if (shell != null) {
      shell.openHistory();
    } else {
      Navigator.of(context)
          .push(MaterialPageRoute<void>(builder: (_) => const HistoryScreen()));
    }
  }

  void _openGroupCleanup(BuildContext context) {
    final shell = AppShellScope.maybeOf(context);
    if (shell != null) {
      shell.openGroupCleanup();
    } else {
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const GroupCleanupScreen()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final shell = AppShellScope.maybeOf(context);
    final stats = buildCleanupStatistics(
      timeframe: _timeframe,
      batches: _batches,
      lifetimeStats: _lifetime,
      libraryReviewedCount: _libraryReviewed,
      libraryTotalCount: _libraryTotal,
    );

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
                WSpace.xs,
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
                      'Statistics',
                      style: WType.title.copyWith(color: c.ink),
                    ),
                  ),
                  WPressable(
                    borderRadius: WRadius.smAll,
                    onTap: () => _openHistory(context),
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
                        'View history',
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
            // Timeframe segmented control
            Padding(
              padding: const EdgeInsets.fromLTRB(
                WSpace.gutter,
                0,
                WSpace.gutter,
                WSpace.sm,
              ),
              child: WSegmented<StatsTimeframe>(
                expand: true,
                segments: const [
                  WSegment(value: StatsTimeframe.week, label: '7 days'),
                  WSegment(value: StatsTimeframe.month, label: '30 days'),
                  WSegment(value: StatsTimeframe.allTime, label: 'All time'),
                ],
                selected: _timeframe,
                onChanged: (next) => setState(() {
                  _timeframe = next;
                  _selectedBarIndex = null;
                }),
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : stats.isEmpty
                  ? _buildEmptyState(context, stats)
                  : RefreshIndicator(
                      color: c.ink,
                      onRefresh: _loadData,
                      child: ListView(
                        padding: EdgeInsets.fromLTRB(
                          WSpace.gutter,
                          0,
                          WSpace.gutter,
                          MediaQuery.paddingOf(context).bottom + WSpace.xl,
                        ),
                        children: [
                          _HeroPayoffCard(stats: stats),
                          const SizedBox(height: WSpace.md),
                          _DecisionsSection(stats: stats),
                          const SizedBox(height: WSpace.md),
                          _ActivitySection(
                            stats: stats,
                            selectedIndex: _selectedBarIndex,
                            onSelectBar: (idx) =>
                                setState(() => _selectedBarIndex = idx),
                          ),
                          if (stats.categories.isNotEmpty) ...[
                            const SizedBox(height: WSpace.md),
                            _CategoriesSection(stats: stats),
                          ],
                          if (stats.topFolders.isNotEmpty ||
                              stats.topDestinations.isNotEmpty) ...[
                            const SizedBox(height: WSpace.md),
                            _RankingsRow(stats: stats),
                          ],
                          const SizedBox(height: WSpace.md),
                          _HabitsSection(stats: stats),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context, CleanupStatistics stats) {
    final isAllTime = _timeframe == StatsTimeframe.allTime;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(WSpace.gutter),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (stats.libraryTotalCount > 0) ...[
              _HeroPayoffCard(stats: stats),
              const SizedBox(height: WSpace.md),
            ],
            WEmptyState(
              message: isAllTime
                  ? 'No cleanups applied yet. Once you apply a batch in Final Review, your space freed and activity appear here.'
                  : 'No cleanups applied in this timeframe.',
              actionLabel: isAllTime ? 'Start a cleanup' : 'Show all time',
              onAction: () {
                if (isAllTime) {
                  _openGroupCleanup(context);
                } else {
                  setState(() {
                    _timeframe = StatsTimeframe.allTime;
                    _selectedBarIndex = null;
                  });
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _HeroPayoffCard extends StatelessWidget {
  const _HeroPayoffCard({required this.stats});

  final CleanupStatistics stats;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final reviewedLabel = stats.libraryTotalCount > 0
        ? '${stats.libraryReviewedPercent}% '
              '(${_formatCount(stats.libraryReviewedCount)} of '
              '${_formatCount(stats.libraryTotalCount)})'
        : '0%';

    return WCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Space freed',
                      style: WType.caption.copyWith(color: c.inkMuted),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      formatBytes(stats.freedBytes),
                      style: WType.figures(WType.display)
                          .copyWith(color: c.ink, fontSize: 28, height: 1.15),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    'Files sorted',
                    style: WType.caption.copyWith(color: c.inkMuted),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _formatCount(stats.filesSorted),
                    style: WType.figures(WType.title)
                        .copyWith(color: c.ink, fontSize: 20, height: 1.2),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: WSpace.sm),
          Divider(height: 1, color: c.hairline),
          const SizedBox(height: WSpace.sm),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Library reviewed',
                  style: WType.caption.copyWith(color: c.inkMuted),
                ),
              ),
              Text(
                reviewedLabel,
                style: WType.figures(WType.caption)
                    .copyWith(color: c.ink, fontWeight: FontWeight.w500),
              ),
            ],
          ),
          const SizedBox(height: WSpace.xs),
          ClipRRect(
            borderRadius: WRadius.pillAll,
            child: SizedBox(
              height: 8,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: c.sunken),
                  FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: stats.libraryReviewedRatio,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: c.keep,
                        borderRadius: WRadius.pillAll,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DecisionsSection extends StatelessWidget {
  const _DecisionsSection({required this.stats});

  final CleanupStatistics stats;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final discardFlex = stats.discardedCount;
    final moveFlex = stats.movedCount;
    final keepFlex = stats.keptCount;
    final hasAny = discardFlex + moveFlex + keepFlex > 0;
    final folderWord = stats.movedFolderCount == 1 ? 'folder' : 'folders';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _StatsSectionLabel(
          title: 'DECISIONS',
          trailing: '${stats.discardPercent}% discarded',
        ),
        const SizedBox(height: WSpace.xs),
        WCard(
          child: Column(
            children: [
              // Proportional 3-color bar
              ClipRRect(
                borderRadius: WRadius.pillAll,
                child: SizedBox(
                  height: 10,
                  child: hasAny
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (discardFlex > 0)
                              Expanded(
                                flex: discardFlex,
                                child: ColoredBox(color: c.discard),
                              ),
                            if (discardFlex > 0 &&
                                (moveFlex > 0 || keepFlex > 0))
                              const SizedBox(width: 2),
                            if (moveFlex > 0)
                              Expanded(
                                flex: moveFlex,
                                child: ColoredBox(color: c.move),
                              ),
                            if (moveFlex > 0 && keepFlex > 0)
                              const SizedBox(width: 2),
                            if (keepFlex > 0)
                              Expanded(
                                flex: keepFlex,
                                child: ColoredBox(color: c.keep),
                              ),
                          ],
                        )
                      : ColoredBox(color: c.sunken),
                ),
              ),
              const SizedBox(height: WSpace.md),
              _DecisionStatRow(
                icon: Symbols.delete_rounded,
                tint: c.discardTint,
                color: c.discard,
                title: 'Discarded',
                subtitle:
                    '${_formatCount(stats.trashCount)} Trash, '
                    '${_formatCount(stats.permanentCount)} Permanent',
                count: _formatCount(stats.discardedCount),
                secondary: formatBytes(stats.freedBytes),
              ),
              const SizedBox(height: WSpace.sm),
              _DecisionStatRow(
                icon: Symbols.drive_file_move_rounded,
                tint: c.moveTint,
                color: c.move,
                title: 'Moved',
                subtitle: stats.movedFolderCount > 0
                    ? 'Organized into ${stats.movedFolderCount} $folderWord'
                    : 'No files moved yet',
                count: _formatCount(stats.movedCount),
                secondary: formatBytes(stats.movedBytes),
              ),
              const SizedBox(height: WSpace.sm),
              _DecisionStatRow(
                icon: Symbols.check_rounded,
                tint: c.keepTint,
                color: c.keep,
                title: 'Kept',
                subtitle: 'Reviewed and left in place',
                count: _formatCount(stats.keptCount),
                secondary: '${stats.keepPercent}%',
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DecisionStatRow extends StatelessWidget {
  const _DecisionStatRow({
    required this.icon,
    required this.tint,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.count,
    required this.secondary,
  });

  final IconData icon;
  final Color tint;
  final Color color;
  final String title;
  final String subtitle;
  final String count;
  final String secondary;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(color: tint, borderRadius: WRadius.smAll),
          child: Icon(icon, size: 17, color: color),
        ),
        const SizedBox(width: WSpace.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: WType.label.copyWith(
                  color: c.ink,
                  fontWeight: FontWeight.w500,
                ),
              ),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: WType.figures(WType.caption).copyWith(color: c.inkMuted),
              ),
            ],
          ),
        ),
        const SizedBox(width: WSpace.xs),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              count,
              style: WType.figures(WType.label)
                  .copyWith(color: color, fontWeight: FontWeight.w600),
            ),
            Text(
              secondary,
              style: WType.figures(WType.caption).copyWith(color: c.inkMuted),
            ),
          ],
        ),
      ],
    );
  }
}

class _ActivitySection extends StatelessWidget {
  const _ActivitySection({
    required this.stats,
    required this.selectedIndex,
    required this.onSelectBar,
  });

  final CleanupStatistics stats;
  final int? selectedIndex;
  final ValueChanged<int> onSelectBar;

  @override
  Widget build(BuildContext context) {
    final buckets = stats.activityBuckets;
    final activeIdx =
        selectedIndex != null &&
            selectedIndex! >= 0 &&
            selectedIndex! < buckets.length
        ? selectedIndex!
        : (buckets.isEmpty ? -1 : buckets.length - 1);
    final maxBytes = buckets.fold<int>(
      1,
      (prev, b) => math.max(prev, b.freedBytes),
    );
    final hint =
        selectedIndex != null &&
            selectedIndex! >= 0 &&
            selectedIndex! < buckets.length
        ? _bucketReadout(buckets[selectedIndex!])
        : 'Tap a bar';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _StatsSectionLabel(
          title: stats.activityTitle.toUpperCase(),
          trailing: hint,
        ),
        const SizedBox(height: WSpace.xs),
        WCard(
          child: SizedBox(
            height: 120,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < buckets.length; i++)
                  Expanded(
                    child: _ActivityBarColumn(
                      bucket: buckets[i],
                      ratio: buckets[i].freedBytes == 0
                          ? 0.05
                          : (buckets[i].freedBytes / maxBytes).clamp(0.14, 1.0),
                      selected: i == activeIdx,
                      onTap: () => onSelectBar(i),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  String _bucketReadout(ActivityBucket b) {
    if (b.freedBytes == 0 && b.filesSorted == 0) {
      return '${b.label}: 0 B';
    }
    final word = b.filesSorted == 1 ? 'file' : 'files';
    return '${b.label}: ${formatBytes(b.freedBytes)} (${b.filesSorted} $word)';
  }
}

class _ActivityBarColumn extends StatelessWidget {
  const _ActivityBarColumn({
    required this.bucket,
    required this.ratio,
    required this.selected,
    required this.onTap,
  });

  final ActivityBucket bucket;
  final double ratio;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: '${bucket.label}: ${formatBytes(bucket.freedBytes)}',
      child: InkWell(
        borderRadius: WRadius.smAll,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: FractionallySizedBox(
                    heightFactor: ratio,
                    child: AnimatedContainer(
                      key: ValueKey(c.brightness),
                      duration: WMotion.duration(context, WDurations.state),
                      curve: WCurves.standard,
                      width: 26,
                      decoration: BoxDecoration(
                        color: selected ? c.ink : c.border,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(6),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                bucket.label,
                maxLines: 1,
                style: WType.caption.copyWith(
                  color: selected ? c.ink : c.inkMuted,
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CategoriesSection extends StatelessWidget {
  const _CategoriesSection({required this.stats});

  final CleanupStatistics stats;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _StatsSectionLabel(title: 'SPACE FREED BY FILE TYPE'),
        const SizedBox(height: WSpace.xs),
        WCard(
          child: Column(
            children: [
              for (var i = 0; i < stats.categories.length; i++) ...[
                if (i > 0) const SizedBox(height: WSpace.sm),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        stats.categories[i].label,
                        style: WType.caption.copyWith(
                          color: c.ink,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    Text(
                      '${formatBytes(stats.categories[i].freedBytes)} '
                      '(${stats.categories[i].percent}%)',
                      style: WType.figures(WType.caption)
                          .copyWith(color: c.inkMuted),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                ClipRRect(
                  borderRadius: WRadius.pillAll,
                  child: SizedBox(
                    height: 6,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ColoredBox(color: c.sunken),
                        FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: (stats.categories[i].percent / 100)
                              .clamp(0.03, 1.0),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: c.discard,
                              borderRadius: WRadius.pillAll,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _RankingsRow extends StatelessWidget {
  const _RankingsRow({required this.stats});

  final CleanupStatistics stats;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: WCard(
              padding: const EdgeInsets.all(WSpace.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Top cleaned folders',
                    style: WType.caption.copyWith(
                      color: c.inkMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: WSpace.xs),
                  if (stats.topFolders.isEmpty)
                    Text(
                      'None yet',
                      style: WType.caption.copyWith(color: c.inkSubtle),
                    )
                  else
                    for (final f in stats.topFolders)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                f.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: WType.caption.copyWith(color: c.ink),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              formatBytes(f.value),
                              style: WType.figures(WType.caption)
                                  .copyWith(color: c.inkMuted),
                            ),
                          ],
                        ),
                      ),
                ],
              ),
            ),
          ),
          const SizedBox(width: WSpace.xs),
          Expanded(
            child: WCard(
              padding: const EdgeInsets.all(WSpace.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Top Move targets',
                    style: WType.caption.copyWith(
                      color: c.inkMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: WSpace.xs),
                  if (stats.topDestinations.isEmpty)
                    Text(
                      'None yet',
                      style: WType.caption.copyWith(color: c.inkSubtle),
                    )
                  else
                    for (final d in stats.topDestinations)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                d.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: WType.caption.copyWith(color: c.ink),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '${d.value} ${d.value == 1 ? 'file' : 'files'}',
                              style: WType.figures(WType.caption)
                                  .copyWith(color: c.move),
                            ),
                          ],
                        ),
                      ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HabitsSection extends StatelessWidget {
  const _HabitsSection({required this.stats});

  final CleanupStatistics stats;

  @override
  Widget build(BuildContext context) {
    final streakLabel = stats.currentStreakDays > 0
        ? '${stats.currentStreakDays}-day streak'
        : 'No active streak';
    final paceValue = stats.reviewPacePerMin != null
        ? '${stats.reviewPacePerMin} / min'
        : '—';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _StatsSectionLabel(title: 'HABITS & PACE'),
        const SizedBox(height: WSpace.xs),
        Row(
          children: [
            Expanded(
              child: _HabitTile(
                label: 'Sessions completed',
                value: _formatCount(stats.sessionsCompleted),
                detail: '${formatBytes(stats.avgFreedPerSessionBytes)} avg',
              ),
            ),
            const SizedBox(width: WSpace.xs),
            Expanded(
              child: _HabitTile(
                label: 'Duplicates removed',
                value: _formatCount(stats.duplicatesRemoved),
                detail: '${formatBytes(stats.duplicateBytesFreed)} freed',
              ),
            ),
          ],
        ),
        const SizedBox(height: WSpace.xs),
        Row(
          children: [
            Expanded(
              child: _HabitTile(
                label: 'Active days',
                value: _formatCount(stats.activeDaysCount),
                detail: streakLabel,
              ),
            ),
            const SizedBox(width: WSpace.xs),
            Expanded(
              child: _HabitTile(
                label: 'Review pace',
                value: paceValue,
                detail: 'Active review time',
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _HabitTile extends StatelessWidget {
  const _HabitTile({
    required this.label,
    required this.value,
    required this.detail,
  });

  final String label;
  final String value;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return WCard(
      padding: const EdgeInsets.all(WSpace.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: WType.caption.copyWith(color: c.inkMuted)),
          const SizedBox(height: 2),
          Text(
            value,
            style: WType.figures(WType.title)
                .copyWith(color: c.ink, fontSize: 18),
          ),
          Text(
            detail,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: WType.figures(WType.caption).copyWith(color: c.inkSubtle),
          ),
        ],
      ),
    );
  }
}

class _StatsSectionLabel extends StatelessWidget {
  const _StatsSectionLabel({required this.title, this.trailing});

  final String title;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: WType.caption.copyWith(
                color: c.inkMuted,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.6,
              ),
            ),
          ),
          if (trailing != null)
            Text(
              trailing!,
              style: WType.figures(WType.caption).copyWith(color: c.inkSubtle),
            ),
        ],
      ),
    );
  }
}

String _formatCount(int n) {
  final s = n.toString();
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  return buf.toString();
}
