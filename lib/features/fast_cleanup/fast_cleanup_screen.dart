import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../domain/file_classifier.dart';
import '../../domain/filter_engine.dart';
import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../state/whittle_app_state.dart';
import '../../theme/whittle_motion.dart';
import '../../theme/whittle_tokens.dart';
import '../../widgets/whittle_primitives.dart';
import '../duplicates/duplicate_images_screen.dart';
import '../review/gallery_review_screen.dart';
import '../settings/settings_screen.dart';

class FastCleanupScreen extends StatefulWidget {
  const FastCleanupScreen({super.key});

  @override
  State<FastCleanupScreen> createState() => _FastCleanupScreenState();
}

class _FastCleanupScreenState extends State<FastCleanupScreen> {
  CleanupGrouping _grouping = CleanupGrouping.folder;
  bool _advancedMode = false;
  FilterSelection _filterSelection = FilterSelection.all();
  String? _selectedFolderUri;
  String? _selectedFolderLabel;
  bool _includeSubfolders = false;
  DateRangePreset _datePreset = DateRangePreset.last30Days;
  DateTime? _customStart;
  DateTime? _customEnd;
  int _itemLimit = 50;
  bool _starting = false;

  @override
  Widget build(BuildContext context) {
    final p = context.whittle;
    final state = WhittleScope.of(context);
    final locations = state.accessStatus.locations;

    if (_selectedFolderUri == null && locations.isNotEmpty) {
      _selectedFolderUri = locations.first.uri;
      _selectedFolderLabel = locations.first.label;
    }

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 110),
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Fast Cleanup',
                          style: WhittleTextStyles.largeTitle(p)),
                      Text(
                        'Start a focused session without touching files until Final Review.',
                        style: WhittleTextStyles.meta(p),
                      ),
                    ],
                  ),
                ),
                WhittleCircleIconButton(
                  icon: CupertinoIcons.gear_alt,
                  size: 38,
                  tooltip: 'Settings',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const SettingsScreen(),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Duplicate Images shortcut card
            WhittlePressable(
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const DuplicateImagesScreen(),
                ),
              ),
              child: WhittleGroupedCard(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: p.moveSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        CupertinoIcons.doc_on_doc_fill,
                        color: p.move,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Duplicate Images',
                            style: WhittleTextStyles.bodyStrong(p),
                          ),
                          Text(
                            'Find exact byte-identical copies across folders',
                            style: WhittleTextStyles.meta(p),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      CupertinoIcons.chevron_right,
                      size: 16,
                      color: p.inkTertiary,
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 18),
            Text('START BY', style: WhittleTextStyles.caption(p)),
            const SizedBox(height: 8),

            // 4 Grouping pills
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final group in CleanupGrouping.values) ...[
                    WhittlePressable(
                      onTap: () => setState(() => _grouping = group),
                      child: AnimatedContainer(
                        duration: WhittleDurations.badge,
                        curve: WhittleCurves.easeOut,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: _grouping == group
                              ? p.actionPrimary
                              : p.surface,
                          borderRadius:
                              BorderRadius.circular(WhittleRadii.pill),
                          border: Border.all(
                            color: _grouping == group
                                ? Colors.transparent
                                : p.hairline,
                          ),
                        ),
                        child: Text(
                          group.label,
                          style: WhittleTextStyles.bodyStrong(p).copyWith(
                            fontSize: 13,
                            color: _grouping == group
                                ? p.onActionPrimary
                                : p.inkPrimary,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            ),

            const SizedBox(height: 16),

            // Grouping-specific criteria card
            _buildGroupingCriteriaCard(context, p, locations),

            const SizedBox(height: 16),

            // Unified File Type Filter (Simple / Advanced) in EVERY grouping
            _buildFileTypeFilterCard(p),

            const SizedBox(height: 20),

            WhittlePillButton(
              label: _starting ? 'Building session...' : 'Start cleanup session',
              icon: CupertinoIcons.sparkles,
              expanded: true,
              enabled: !_starting && !_filterSelection.isEmpty,
              onTap: () => _startSession(context, state),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGroupingCriteriaCard(
    BuildContext context,
    WhittlePalette p,
    List<StorageLocation> locations,
  ) {
    switch (_grouping) {
      case CleanupGrouping.folder:
        return WhittleGroupedCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Folder', style: WhittleTextStyles.sectionTitle(p)),
              const SizedBox(height: 10),
              if (locations.isEmpty)
                Text('No accessible folders yet.',
                    style: WhittleTextStyles.meta(p))
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final loc in locations)
                      ChoiceChip(
                        label: Text(loc.label),
                        selected: _selectedFolderUri == loc.uri,
                        onSelected: (_) => setState(() {
                          _selectedFolderUri = loc.uri;
                          _selectedFolderLabel = loc.label;
                        }),
                      ),
                  ],
                ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Include subfolders',
                            style: WhittleTextStyles.bodyStrong(p)),
                        Text(
                          _includeSubfolders
                              ? 'Recursive scan — preserves original folder paths.'
                              : 'This folder only (default).',
                          style: WhittleTextStyles.meta(p),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: _includeSubfolders,
                    onChanged: (v) => setState(() => _includeSubfolders = v),
                  ),
                ],
              ),
            ],
          ),
        );

      case CleanupGrouping.fileType:
        return WhittleGroupedCard(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(CupertinoIcons.square_stack_3d_up, color: p.move, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Across all accessible locations',
                        style: WhittleTextStyles.bodyStrong(p)),
                    Text(
                      'Matches any selected category or format below.',
                      style: WhittleTextStyles.meta(p),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );

      case CleanupGrouping.dateRange:
        return WhittleGroupedCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Modified date', style: WhittleTextStyles.sectionTitle(p)),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in DateRangePreset.values)
                    ChoiceChip(
                      label: Text(preset.label),
                      selected: _datePreset == preset,
                      onSelected: (_) async {
                        if (preset == DateRangePreset.custom) {
                          final picked = await showDateRangePicker(
                            context: context,
                            firstDate: DateTime(2015),
                            lastDate: DateTime.now(),
                          );
                          if (picked != null && mounted) {
                            setState(() {
                              _datePreset = DateRangePreset.custom;
                              _customStart = picked.start;
                              _customEnd = picked.end
                                  .add(const Duration(hours: 23, minutes: 59));
                            });
                          }
                        } else {
                          setState(() => _datePreset = preset);
                        }
                      },
                    ),
                ],
              ),
              if (_datePreset == DateRangePreset.custom &&
                  _customStart != null &&
                  _customEnd != null) ...[
                const SizedBox(height: 8),
                Text(
                  '${formatShortDate(_customStart!)} – ${formatShortDate(_customEnd!)}',
                  style: WhittleTextStyles.meta(p),
                ),
              ],
            ],
          ),
        );

      case CleanupGrouping.itemCount:
        return WhittleGroupedCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Item limit (newest first)',
                  style: WhittleTextStyles.sectionTitle(p)),
              const SizedBox(height: 4),
              Text(
                'Applied after filtering by file type so you get a short, finishable batch.',
                style: WhittleTextStyles.meta(p),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final count in const [15, 25, 50, 100, 200])
                    ChoiceChip(
                      label: Text('$count items'),
                      selected: _itemLimit == count,
                      onSelected: (_) => setState(() => _itemLimit = count),
                    ),
                ],
              ),
            ],
          ),
        );
    }
  }

  Widget _buildFileTypeFilterCard(WhittlePalette p) {
    return WhittleGroupedCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('File types', style: WhittleTextStyles.sectionTitle(p)),
                    Text(
                      _filterSelection.summaryLabel(),
                      style: WhittleTextStyles.meta(p),
                    ),
                  ],
                ),
              ),
              // Simple / Advanced segmented toggle
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: p.surfaceSecondary,
                  borderRadius: BorderRadius.circular(WhittleRadii.pill),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _modeChip(p, 'Simple', !_advancedMode, () {
                      setState(() => _advancedMode = false);
                    }),
                    _modeChip(p, 'Advanced', _advancedMode, () {
                      setState(() => _advancedMode = true);
                    }),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              WhittlePressable(
                onTap: () =>
                    setState(() => _filterSelection = FilterSelection.all()),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: _filterSelection.allTypesSelected
                        ? p.moveSoft
                        : p.surfaceSecondary,
                    borderRadius: BorderRadius.circular(WhittleRadii.pill),
                  ),
                  child: Text(
                    'All types',
                    style: WhittleTextStyles.caption(p).copyWith(
                      color: _filterSelection.allTypesSelected
                          ? p.move
                          : p.inkPrimary,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              WhittlePressable(
                onTap: () =>
                    setState(() => _filterSelection = FilterSelection.none()),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: p.surfaceSecondary,
                    borderRadius: BorderRadius.circular(WhittleRadii.pill),
                  ),
                  child: Text('Clear', style: WhittleTextStyles.caption(p)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (!_advancedMode)
            _buildSimpleCategoryGrid(p)
          else
            _buildAdvancedFormatList(p),
        ],
      ),
    );
  }

  Widget _modeChip(
    WhittlePalette p,
    String label,
    bool active,
    VoidCallback onTap,
  ) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: WhittleDurations.badge,
        curve: WhittleCurves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: active ? p.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(WhittleRadii.pill),
        ),
        child: Text(
          label,
          style: WhittleTextStyles.caption(p).copyWith(
            color: active ? p.inkPrimary : p.inkSecondary,
          ),
        ),
      ),
    );
  }

  Widget _buildSimpleCategoryGrid(WhittlePalette p) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final cat in FileCategory.values) _buildCategoryPill(p, cat),
      ],
    );
  }

  Widget _buildCategoryPill(WhittlePalette p, FileCategory category) {
    final st = _filterSelection.stateForCategory(category);
    final isAll = st == CategorySelectionState.all;
    final isPartial = st == CategorySelectionState.partial;

    return WhittlePressable(
      onTap: () => setState(
        () => _filterSelection = _filterSelection.toggleCategory(category),
      ),
      child: AnimatedContainer(
        duration: WhittleDurations.badge,
        curve: WhittleCurves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: isAll
              ? p.moveSoft
              : isPartial
                  ? p.warningSoft
                  : p.surfaceSecondary,
          borderRadius: BorderRadius.circular(WhittleRadii.pill),
          border: Border.all(
            color: isAll
                ? p.move.withValues(alpha: 0.4)
                : isPartial
                    ? p.warning.withValues(alpha: 0.5)
                    : Colors.transparent,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isAll
                  ? CupertinoIcons.checkmark_circle_fill
                  : isPartial
                      ? CupertinoIcons.minus_circle_fill
                      : CupertinoIcons.circle,
              size: 14,
              color: isAll
                  ? p.move
                  : isPartial
                      ? p.warning
                      : p.inkTertiary,
            ),
            const SizedBox(width: 6),
            Text(
              category.label,
              style: WhittleTextStyles.caption(p).copyWith(
                fontSize: 12,
                color: isAll
                    ? p.move
                    : isPartial
                        ? p.warning
                        : p.inkPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAdvancedFormatList(WhittlePalette p) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final cat in FileCategory.values)
          if ((FileClassifier.categoryExtensions[cat] ?? const []).isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(cat.label, style: WhittleTextStyles.caption(p)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final ext
                          in FileClassifier.categoryExtensions[cat]!)
                        _buildFormatChip(p, cat, ext),
                    ],
                  ),
                ],
              ),
            ),
      ],
    );
  }

  Widget _buildFormatChip(WhittlePalette p, FileCategory cat, String ext) {
    final selected = _filterSelection.isFormatSelected(cat, ext);
    return WhittlePressable(
      onTap: () => setState(
        () => _filterSelection = _filterSelection.toggleFormat(cat, ext),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? p.moveSoft : p.surfaceSecondary,
          borderRadius: BorderRadius.circular(WhittleRadii.sm),
          border: Border.all(
            color: selected ? p.move.withValues(alpha: 0.45) : Colors.transparent,
          ),
        ),
        child: Text(
          '.${ext.toUpperCase()}',
          style: WhittleTextStyles.caption(p).copyWith(
            color: selected ? p.move : p.inkSecondary,
          ),
        ),
      ),
    );
  }

  Future<void> _startSession(
    BuildContext context,
    WhittleAppState state,
  ) async {
    setState(() => _starting = true);
    try {
      final List<FileEntry> candidates;
      if (_grouping == CleanupGrouping.folder && _selectedFolderUri != null) {
        candidates = await state.gateway.listDirectory(
          _selectedFolderUri!,
          recursive: _includeSubfolders,
          excludeProtected: true,
        );
      } else {
        candidates = await state.gateway.listAllAccessibleFiles(
          excludeProtected: true,
        );
      }

      final query = FastCleanupQuery(
        grouping: _grouping,
        filterSelection: _filterSelection,
        folderUri: _selectedFolderUri,
        folderLabel: _selectedFolderLabel,
        includeSubfolders: _includeSubfolders,
        datePreset: _grouping == CleanupGrouping.dateRange
            ? _datePreset
            : DateRangePreset.any,
        customStart: _customStart,
        customEnd: _customEnd,
        itemLimit: _grouping == CleanupGrouping.itemCount ? _itemLimit : null,
      );

      final matched = FilterEngine.apply(candidates, query);
      if (matched.isEmpty) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('No accessible files match those filters.'),
            ),
          );
        }
        return;
      }

      final title = switch (_grouping) {
        CleanupGrouping.folder => _selectedFolderLabel ?? 'Folder cleanup',
        CleanupGrouping.fileType => _filterSelection.summaryLabel(),
        CleanupGrouping.dateRange => _datePreset.label,
        CleanupGrouping.itemCount => 'Top ${matched.length} newest',
      };

      final session = await state.createSession(
        title: title,
        subtitle:
            '${matched.length} files · ${_filterSelection.summaryLabel()}',
        files: matched,
        recursive: _grouping == CleanupGrouping.folder && _includeSubfolders,
      );

      if (!context.mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => GalleryReviewScreen(sessionId: session.id),
        ),
      );
      await state.refreshSessions();
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }
}
