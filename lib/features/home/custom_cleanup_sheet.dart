import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../design/design.dart';
import '../../domain/file_classifier.dart';
import '../../domain/filter_engine.dart';
import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../state/whittle_app_state.dart';
import 'start_session.dart';

/// One sheet for every way of picking files: where, what type, when, and
/// how many. The button always says exactly what you'll get.
Future<void> showCustomCleanupSheet(BuildContext context) async {
  final state = WhittleScope.read(context);
  final model = CustomCleanupModel(state);
  model.load();
  final start = await showWBottomSheet<bool>(
    context: context,
    title: 'Custom cleanup',
    builder: (_) => _CustomCleanupBody(model: model),
    footer: (ctx) => ListenableBuilder(
      listenable: model,
      builder: (ctx, _) {
        final n = model.matched.length;
        final label = model.loading
            ? 'Counting files…'
            : n == 0
            ? 'No files match'
            : 'Review $n ${n == 1 ? 'file' : 'files'} · '
                  '${formatBytes(model.matchedBytes)}';
        return WButton.primary(
          label: label,
          expand: true,
          loading: model.loading,
          onPressed: n == 0 || model.loading
              ? null
              : () => Navigator.of(ctx).pop(true),
        );
      },
    ),
  );
  if (start == true && context.mounted) {
    final files = List<FileEntry>.of(model.matched);
    final title = model.sessionTitle;
    model.dispose();
    await startCleanupSession(context, title: title, files: files);
  } else {
    model.dispose();
  }
}

const _limits = <int?>[null, 50, 100, 250];

/// State behind the sheet; kept outside the widgets so the sticky button
/// and the scrolling body read the same numbers.
class CustomCleanupModel extends ChangeNotifier {
  CustomCleanupModel(this._state);

  final WhittleAppState _state;

  bool loading = true;
  String? error;

  /// Null means everywhere Whittle can see (served from the index).
  StorageLocation? scope;
  bool includeSubfolders = true;
  FilterSelection selection = FilterSelection.all();
  DateRangePreset datePreset = DateRangePreset.any;
  DateTimeRange? customRange;
  int? limit;
  bool showFormats = false;
  bool _allLocations = false;

  static const int _locationPreview = 3;

  /// The first few folders, plus the chosen one if it is further down.
  List<StorageLocation> get visibleLocations {
    final all = locations;
    if (_allLocations || all.length <= _locationPreview + 1) return all;
    final shown = all.take(_locationPreview).toList();
    final chosen = scope;
    if (chosen != null && !shown.any((l) => l.uri == chosen.uri)) {
      shown.add(chosen);
    }
    return shown;
  }

  int get hiddenLocationCount => locations.length - visibleLocations.length;

  void showAllLocations() => _update(() => _allLocations = true);

  List<FileEntry> _candidates = const [];
  List<FileEntry> matched = const [];
  int matchedBytes = 0;
  int _loadGeneration = 0;
  bool _disposed = false;

  List<StorageLocation> get locations => _state.accessStatus.locations;

  /// Categories present in the current place, with file counts.
  Map<FileCategory, int> categoryCounts = const {};

  Future<void> load() async {
    final gen = ++_loadGeneration;
    loading = true;
    error = null;
    _notify();
    try {
      final files = scope == null
          ? await _state.libraryIndex.allFiles()
          : await _state.gateway.listDirectory(
              scope!.uri,
              recursive: includeSubfolders,
            );
      if (gen != _loadGeneration || _disposed) return;
      _candidates = files
          .where((f) => !f.isDirectory && !f.isProtectedOrHighRisk)
          .toList();
      final counts = <FileCategory, int>{};
      for (final f in _candidates) {
        counts[f.category] = (counts[f.category] ?? 0) + 1;
      }
      categoryCounts = counts;
    } catch (e) {
      if (gen != _loadGeneration || _disposed) return;
      _candidates = const [];
      categoryCounts = const {};
      error = "Couldn't read that folder.";
    }
    loading = false;
    _recompute();
  }

  void setScope(StorageLocation? next) {
    if (next?.uri == scope?.uri) return;
    scope = next;
    load();
  }

  void toggleSubfolders() {
    includeSubfolders = !includeSubfolders;
    if (scope != null) load();
  }

  void selectAllTypes() => _update(() => selection = FilterSelection.all());

  void toggleCategory(FileCategory cat) {
    _update(() {
      // From "everything", tapping a type means "just this type".
      selection = selection.allTypesSelected
          ? FilterSelection.none().toggleCategory(cat)
          : selection.toggleCategory(cat);
      if (selection.isEmpty) selection = FilterSelection.all();
    });
  }

  void toggleFormat(FileCategory cat, String ext) {
    _update(() {
      selection = selection.toggleFormat(cat, ext);
      if (selection.isEmpty) selection = FilterSelection.all();
    });
  }

  void setDate(DateRangePreset preset, [DateTimeRange? range]) {
    _update(() {
      datePreset = preset;
      customRange = preset == DateRangePreset.custom ? range : null;
    });
  }

  void setLimit(int? next) => _update(() => limit = next);

  void toggleFormats() => _update(() => showFormats = !showFormats);

  String get sessionTitle {
    final parts = <String>[
      scope?.label ?? (selection.allTypesSelected ? 'Everything' : ''),
      if (!selection.allTypesSelected) selection.summaryLabel(),
      if (datePreset != DateRangePreset.any) datePreset.label.toLowerCase(),
    ].where((p) => p.isNotEmpty).toList();
    return parts.join(' · ');
  }

  void _update(void Function() change) {
    change();
    _recompute();
  }

  void _recompute() {
    final end = customRange?.end;
    final query = FastCleanupQuery(
      grouping: CleanupGrouping.fileType,
      filterSelection: selection,
      datePreset: datePreset,
      customStart: customRange?.start,
      // Include the whole last day of a custom range.
      customEnd: end == null
          ? null
          : DateTime(end.year, end.month, end.day, 23, 59, 59, 999),
      itemLimit: limit,
    );
    matched = FilterEngine.apply(_candidates, query);
    matchedBytes = matched.fold<int>(
      0,
      (s, f) => s + (f.sizeBytes > 0 ? f.sizeBytes : 0),
    );
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class _CustomCleanupBody extends StatelessWidget {
  const _CustomCleanupBody({required this.model});

  final CustomCleanupModel model;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        final c = WColors.of(context);
        final cats = FileCategory.values
            .where((cat) => (model.categoryCounts[cat] ?? 0) > 0)
            .toList();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _Label('Where'),
            _Wrap(
              children: [
                WChip(
                  label: 'Everywhere',
                  icon: Symbols.public_rounded,
                  selected: model.scope == null,
                  onTap: () => model.setScope(null),
                ),
                for (final loc in model.visibleLocations)
                  WChip(
                    label: loc.label,
                    icon: Symbols.folder_rounded,
                    selected: model.scope?.uri == loc.uri,
                    onTap: () => model.setScope(loc),
                  ),
                if (model.hiddenLocationCount > 0)
                  WChip(
                    label: '+${model.hiddenLocationCount} more',
                    onTap: model.showAllLocations,
                  ),
              ],
            ),
            if (model.scope != null) ...[
              const SizedBox(height: WSpace.xs),
              _Wrap(
                children: [
                  WChip(
                    label: 'Include subfolders',
                    selected: model.includeSubfolders,
                    onTap: model.toggleSubfolders,
                  ),
                ],
              ),
            ],
            if (model.error != null)
              Padding(
                padding: const EdgeInsets.only(top: WSpace.xs),
                child: Text(
                  model.error!,
                  style: WType.caption.copyWith(color: c.warning),
                ),
              ),
            const _Label('Type'),
            if (!model.loading && cats.isEmpty)
              Text(
                'No files here.',
                style: WType.body.copyWith(color: c.inkMuted),
              )
            else
              _Wrap(
                children: [
                  WChip(
                    label: 'All types',
                    selected: model.selection.allTypesSelected,
                    onTap: model.selectAllTypes,
                  ),
                  for (final cat in cats)
                    WChip(
                      label: cat.label,
                      count: '${model.categoryCounts[cat]}',
                      selected:
                          !model.selection.allTypesSelected &&
                          model.selection.stateForCategory(cat) ==
                              CategorySelectionState.all,
                      partial:
                          !model.selection.allTypesSelected &&
                          model.selection.stateForCategory(cat) ==
                              CategorySelectionState.partial,
                      onTap: () => model.toggleCategory(cat),
                    ),
                ],
              ),
            if (!model.selection.allTypesSelected) ...[
              const SizedBox(height: WSpace.xxs),
              WButton.text(
                label: model.showFormats ? 'Hide formats' : 'Pick formats',
                icon: model.showFormats
                    ? Symbols.expand_less_rounded
                    : Symbols.expand_more_rounded,
                onPressed: model.toggleFormats,
              ),
              if (model.showFormats) _Formats(model: model, cats: cats),
            ],
            const _Label('When'),
            _Wrap(
              children: [
                for (final preset in DateRangePreset.values)
                  WChip(
                    label:
                        preset == DateRangePreset.custom &&
                            model.customRange != null
                        ? _rangeLabel(context, model.customRange!)
                        : preset.label,
                    selected: model.datePreset == preset,
                    onTap: () => _pickDate(context, preset),
                  ),
              ],
            ),
            const _Label('How many'),
            _Wrap(
              children: [
                for (final l in _limits)
                  WChip(
                    label: l == null ? 'All' : 'Newest $l',
                    selected: model.limit == l,
                    onTap: () => model.setLimit(l),
                  ),
              ],
            ),
            const SizedBox(height: WSpace.xs),
          ],
        );
      },
    );
  }

  Future<void> _pickDate(BuildContext context, DateRangePreset preset) async {
    if (preset != DateRangePreset.custom) {
      model.setDate(preset);
      return;
    }
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: now,
      initialDateRange:
          model.customRange ??
          DateTimeRange(
            start: now.subtract(const Duration(days: 30)),
            end: now,
          ),
    );
    if (range != null) model.setDate(DateRangePreset.custom, range);
  }

  static String _rangeLabel(BuildContext context, DateTimeRange r) {
    final loc = MaterialLocalizations.of(context);
    return '${loc.formatShortMonthDay(r.start)} – ${loc.formatShortMonthDay(r.end)}';
  }
}

class _Formats extends StatelessWidget {
  const _Formats({required this.model, required this.cats});

  final CustomCleanupModel model;
  final List<FileCategory> cats;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final picked = cats
        .where(
          (cat) =>
              model.selection.stateForCategory(cat) !=
                  CategorySelectionState.none &&
              (FileClassifier.categoryExtensions[cat] ?? const []).isNotEmpty,
        )
        .toList();
    if (picked.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final cat in picked) ...[
          Padding(
            padding: const EdgeInsets.only(top: WSpace.xs, bottom: WSpace.xxs),
            child: Text(
              cat.label,
              style: WType.caption.copyWith(color: c.inkMuted),
            ),
          ),
          _Wrap(
            children: [
              for (final ext in FileClassifier.categoryExtensions[cat]!)
                WChip(
                  label: '.$ext',
                  selected: model.selection.isFormatSelected(cat, ext),
                  onTap: () => model.toggleFormat(cat, ext),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: WSpace.md, bottom: WSpace.xs),
      child: Text(text, style: WType.label.copyWith(color: c.ink)),
    );
  }
}

class _Wrap extends StatelessWidget {
  const _Wrap({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Wrap(spacing: WSpace.xs, runSpacing: WSpace.xs, children: children);
  }
}
