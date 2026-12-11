import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../design/design.dart';
import '../../data/storage_gateway.dart';
import '../../domain/duplicate_scanner.dart';
import '../../domain/models/cleanup_history.dart';
import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../state/whittle_app_state.dart';
import '../../widgets/file_thumbnail.dart';
import '../../widgets/whittle_rive_art.dart';
import '../review/final_review_screen.dart';
import '../shell/app_shell.dart';

/// Finds photos that are exact copies, then lets the user pick which
/// copies go. The scan starts on open; nothing is selected until the user
/// says so, and the oldest copy in each group is marked as the original.
class DuplicateImagesScreen extends StatefulWidget {
  const DuplicateImagesScreen({super.key, this.showBackButton = true});

  final bool showBackButton;

  @override
  State<DuplicateImagesScreen> createState() => _DuplicateImagesScreenState();
}

enum _Phase { scanning, stopped, results }

class _DuplicateImagesScreenState extends State<DuplicateImagesScreen> {
  _Phase _phase = _Phase.scanning;
  StorageLocation? _where; // null: everywhere Whittle can see
  DuplicateTypeFilter _typeFilter = DuplicateTypeFilter.photos;
  DuplicateScanProgress? _progress;
  DuplicateScanToken? _token;
  List<DuplicateGroup> _groups = const [];
  final Set<String> _selected = {};

  /// Keys of files marked Discard in another cleanup. Those copies are as good
  /// as gone, so they can't be picked and never count as the one that stays.
  Set<String> _discardKeys = const {};
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scan());
  }

  @override
  void dispose() {
    _token?.cancel();
    super.dispose();
  }

  Future<void> _scan() async {
    final state = WhittleScope.read(context);
    _token?.cancel();
    final token = DuplicateScanToken();
    setState(() {
      _token = token;
      _phase = _Phase.scanning;
      _progress = DuplicateScanProgress(
        stage: 'Listing ${_typeFilter.noun}',
        processed: 0,
        total: 0,
        groupsFound: 0,
      );
      _groups = const [];
      _selected.clear();
    });

    List<DuplicateGroup> groups = const [];
    var discardKeys = const <String>{};
    try {
      final files = _where == null
          ? await state.gateway.listAllAccessibleFiles(excludeProtected: true)
          : await state.gateway.listDirectory(
              _where!.uri,
              recursive: true,
              excludeProtected: true,
            );
      if (token.isCancelled) return;
      if (mounted) {
        setState(() {
          _progress = DuplicateScanProgress(
            stage: 'Grouping ${files.length} files by size',
            processed: 0,
            total: files.length,
            groupsFound: 0,
          );
        });
      }
      groups = await DuplicateScanner(state.gateway, cache: state.db).scan(
        candidates: files,
        cancelToken: token,
        typeFilter: _typeFilter,
        onProgress: (p) {
          if (mounted && !token.isCancelled) setState(() => _progress = p);
        },
      );
      discardKeys = await state.db.discardFileKeys();
    } catch (e) {
      debugPrint('Duplicate scan failed: $e');
    }
    if (!mounted || token.isCancelled) return;
    setState(() {
      _groups = groups;
      _discardKeys = discardKeys;
      _phase = _Phase.results;
    });
  }

  void _stop() {
    _token?.cancel();
    setState(() => _phase = _Phase.stopped);
  }

  Future<void> _chooseWhere() async {
    final state = WhittleScope.read(context);
    final locations = state.accessStatus.locations;
    final picked = await showWBottomSheet<Object>(
      context: context,
      title: 'Where to look',
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          WListRow(
            leading: const WRowIcon(Symbols.devices_rounded),
            title: 'Everywhere',
            subtitle: 'All photos Whittle can see',
            trailing: _where == null ? const _Tick() : null,
            onTap: () => Navigator.of(ctx).pop('all'),
          ),
          for (final loc in locations)
            WListRow(
              leading: const WRowIcon(Symbols.folder_rounded),
              title: loc.label,
              subtitle: loc.displayPath,
              trailing: _where?.uri == loc.uri ? const _Tick() : null,
              onTap: () => Navigator.of(ctx).pop(loc),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    final next = picked is StorageLocation ? picked : null;
    if (next?.uri == _where?.uri) return;
    setState(() => _where = next);
    await _scan();
  }

  void _toggle(FileEntry f) => setState(() {
    if (!_selected.remove(f.id)) _selected.add(f.id);
  });

  bool _isTaken(FileEntry f) => f.reviewKeys.any(_discardKeys.contains);

  /// Everything but the oldest copy that stays in each group.
  void _selectExtras() => setState(() {
    _selected
      ..clear()
      ..addAll([
        for (final g in _groups)
          for (final f in g.files.where((f) => !_isTaken(f)).skip(1)) f.id,
      ]);
  });

  Future<void> _selectTypeFilter(DuplicateTypeFilter next) async {
    if (next == _typeFilter) return;
    setState(() => _typeFilter = next);
    await _scan();
  }

  Future<void> _review() async {
    if (_sending) return;
    final state = WhittleScope.read(context);
    final files = [
      for (final g in _groups)
        for (final f in g.files)
          if (_selected.contains(f.id)) f,
    ];
    if (files.isEmpty) return;

    // Another cleanup may have marked some since the scan.
    final discardKeys = await state.db.discardFileKeys();
    if (!mounted) return;
    setState(() => _discardKeys = discardKeys);
    if (files.any(_isTaken)) {
      setState(
        () => _selected.removeAll(files.where(_isTaken).map((f) => f.id)),
      );
      showWSnackbar(
        context,
        'Some of these are now marked Discard in another cleanup.',
      );
      return;
    }

    // Verify at least one unselected copy still survives on storage for each
    // group with selected deletions.
    final atRiskGroups = await DuplicateScanner.groupsLosingLastCopy(
      gateway: state.gateway,
      groups: _groups,
      selectedIds: _selected,
      discardKeys: _discardKeys,
    );
    if (!mounted) return;
    if (atRiskGroups.isNotEmpty) {
      final count = atRiskGroups.length;
      final go = await showWBottomSheet<bool>(
        context: context,
        title: 'No copy would be left',
        builder: (ctx) => Text(
          count == 1
              ? 'No surviving copy of one file would remain on storage. If '
                    'you discard the selected copies, that file is gone.'
              : 'No surviving copy of $count files would remain on storage. '
                    'If you discard the selected copies, those files are gone.',
          style: WType.body.copyWith(color: WColors.of(ctx).inkMuted),
        ),
        footer: (ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            WButton.primary(
              label: 'Keep one of each',
              expand: true,
              onPressed: () => Navigator.of(ctx).pop(false),
            ),
            WButton.text(
              label: 'Discard them all',
              expand: true,
              onPressed: () => Navigator.of(ctx).pop(true),
            ),
          ],
        ),
      );
      if (!mounted || go == null) return;
      if (!go) {
        // Keep the oldest selected copy in each at-risk group.
        setState(() {
          for (final g in atRiskGroups) {
            final firstSelected = g.files
                .where((f) => _selected.contains(f.id))
                .firstOrNull;
            if (firstSelected != null) {
              _selected.remove(firstSelected.id);
            }
          }
        });
        return;
      }
    }

    setState(() => _sending = true);
    try {
      var session = await state.createSession(
        title: 'Duplicate ${_typeFilter.noun}',
        subtitle: '${files.length} ${files.length == 1 ? 'copy' : 'copies'}',
        files: files,
        sourceKind: CleanupSourceKind.duplicates,
        sourceLabel: '${_typeFilter.label} scan',
        copies: {
          for (final g in _groups)
            for (final f in g.files)
              if (_selected.contains(f.id))
                f.uri: [
                  for (final other in g.files)
                    if (other.id != f.id) other,
                ],
        },
      );
      for (final item in session.items) {
        session = await state.sessionEngine
            .updatePendingDecisionFromFinalReview(
              session: session,
              itemId: item.itemId,
              newDecision: DecisionType.discard,
              recordUndo: false,
              // A mark from another cleanup was not shown here. It stays, and
              // the final check asks about a Keep.
              onlyHere: item.markedElsewhere,
            );
      }
      await state.refreshSessions();
      if (!mounted) return;
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => FinalReviewScreen(sessionId: session.id),
        ),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final state = WhittleScope.of(context);
    final canChoose = state.accessStatus.locations.isNotEmpty;

    final body = switch (_phase) {
      _Phase.scanning => _Scanning(
        progress: _progress,
        noun: _typeFilter.noun,
        onStop: _stop,
      ),
      _Phase.stopped => WEmptyState(
        message: 'Scan stopped.',
        actionLabel: 'Scan again',
        onAction: _scan,
      ),
      _Phase.results when _groups.isEmpty => _NoCopies(
        where: _where?.label,
        noun: _typeFilter.noun,
        onDone: () => Navigator.of(context).maybePop(),
      ),
      _Phase.results => _Results(
        groups: _groups,
        noun: _typeFilter.noun,
        selected: _selected,
        isTaken: _isTaken,
        onToggle: _toggle,
        onSelectExtras: _selectExtras,
        onClear: () => setState(_selected.clear),
      ),
    };

    var selectedBytes = 0;
    for (final g in _groups) {
      for (final f in g.files) {
        if (_selected.contains(f.id)) selectedBytes += f.sizeBytes;
      }
    }

    final shell = AppShellScope.maybeOf(context);
    return Scaffold(
      backgroundColor: c.paper,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(WSpace.xxs),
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
                  const SizedBox(width: WSpace.xxs),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Duplicate files',
                          style: WType.title.copyWith(color: c.ink),
                        ),
                        Text(
                          _where?.label ?? 'Everywhere',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: WType.caption.copyWith(color: c.inkMuted),
                        ),
                      ],
                    ),
                  ),
                  if (canChoose)
                    WIconButton(
                      icon: Symbols.tune_rounded,
                      tooltip: 'Where to look',
                      onPressed: _chooseWhere,
                    ),
                ],
              ),
            ),
            SizedBox(
              height: 44,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: WSpace.gutter,
                  vertical: WSpace.xxs,
                ),
                itemCount: DuplicateTypeFilter.values.length,
                separatorBuilder: (_, _) => const SizedBox(width: WSpace.xs),
                itemBuilder: (_, i) {
                  final filter = DuplicateTypeFilter.values[i];
                  return WChip(
                    label: filter.label,
                    selected: filter == _typeFilter,
                    onTap: () => _selectTypeFilter(filter),
                  );
                },
              ),
            ),
            Expanded(
              child: AnimatedSwitcher(
                duration: WMotion.duration(context, WDurations.page),
                switchInCurve: WCurves.standard,
                switchOutCurve: WCurves.standard,
                child: KeyedSubtree(
                  key: ValueKey('$_phase${_groups.isEmpty}${_typeFilter.name}'),
                  child: body,
                ),
              ),
            ),
            if (_phase == _Phase.results && _selected.isNotEmpty)
              DecoratedBox(
                decoration: BoxDecoration(
                  color: c.surface,
                  border: Border(top: BorderSide(color: c.hairline)),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    WSpace.gutter,
                    WSpace.sm,
                    WSpace.gutter,
                    WSpace.sm,
                  ),
                  child: WButton.primary(
                    label:
                        'Review ${_selected.length} '
                        '${_selected.length == 1 ? 'copy' : 'copies'} '
                        '(${formatBytes(selectedBytes)})',
                    expand: true,
                    loading: _sending,
                    onPressed: _review,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Scanning extends StatelessWidget {
  const _Scanning({
    required this.progress,
    required this.noun,
    required this.onStop,
  });

  final DuplicateScanProgress? progress;
  final String noun;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final p = progress;
    final counting = p != null && p.total > 1 && p.processed > 0;
    final percent = counting ? '${(p.fraction * 100).round()}%' : null;
    final stageText = p != null && p.stage.isNotEmpty
        ? p.stage
        : 'Listing $noun';
    final lowerStage = stageText.toLowerCase();
    final step = lowerStage.contains('verif')
        ? 3
        : (lowerStage.contains('hash') ||
              lowerStage.contains('compar') ||
              lowerStage.contains('check') ||
              counting)
        ? 2
        : 1;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(WSpace.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const WhittleBirdMascot(mood: WhittleBirdMood.peck, size: 120),
            const SizedBox(height: WSpace.lg),
            Text(
              'Looking for copies…',
              style: WType.title.copyWith(color: c.ink),
            ),
            const SizedBox(height: WSpace.md),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: WCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              stageText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: WType.label.copyWith(color: c.ink),
                            ),
                          ),
                        ),
                        if (percent != null) ...[
                          const SizedBox(width: WSpace.xs),
                          Text(
                            percent,
                            style: WType.figures(WType.caption)
                                .copyWith(color: c.inkMuted),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: WSpace.xs),
                    WProgressBar(
                      value: counting ? p.fraction : null,
                      semanticLabel: 'Checking $noun',
                    ),
                    const SizedBox(height: WSpace.xs),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        counting
                            ? p.groupsFound > 0
                                  ? '${p.processed} of ${p.total} $noun checked, '
                                        '${p.groupsFound} '
                                        '${p.groupsFound == 1 ? 'group' : 'groups'} found'
                                  : '${p.processed} of ${p.total} $noun checked'
                            : 'Preparing $noun scan',
                        style: WType.figures(WType.caption)
                            .copyWith(color: c.inkMuted),
                      ),
                    ),
                    const SizedBox(height: WSpace.sm),
                    Divider(height: 1, color: c.hairline),
                    const SizedBox(height: WSpace.xs),
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      spacing: WSpace.sm,
                      runSpacing: WSpace.xxs,
                      children: [
                        _ScanStepLabel(label: '1. List', active: step == 1),
                        _ScanStepLabel(label: '2. Hash', active: step == 2),
                        _ScanStepLabel(label: '3. Verify', active: step == 3),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: WSpace.lg),
            WButton.text(label: 'Stop', onPressed: onStop),
          ],
        ),
      ),
    );
  }
}

class _ScanStepLabel extends StatelessWidget {
  const _ScanStepLabel({required this.label, required this.active});

  final String label;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Text(
      label,
      style: WType.caption.copyWith(
        color: active ? c.ink : c.inkSubtle,
        fontWeight: active ? FontWeight.w600 : FontWeight.w400,
      ),
    );
  }
}

class _NoCopies extends StatelessWidget {
  const _NoCopies({
    required this.where,
    required this.noun,
    required this.onDone,
  });

  final String? where;
  final String noun;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(WSpace.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const WhittleBirdMascot(mood: WhittleBirdMood.happy, size: 120),
            const SizedBox(height: WSpace.lg),
            Text('No copies found', style: WType.title.copyWith(color: c.ink)),
            const SizedBox(height: WSpace.xs),
            Text(
              where == null
                  ? 'No duplicate $noun found.'
                  : 'No duplicate $noun found in $where.',
              textAlign: TextAlign.center,
              style: WType.body.copyWith(color: c.inkMuted),
            ),
            const SizedBox(height: WSpace.lg),
            WButton.secondary(label: 'Done', onPressed: onDone),
          ],
        ),
      ),
    );
  }
}

class _Results extends StatelessWidget {
  const _Results({
    required this.groups,
    required this.noun,
    required this.selected,
    required this.isTaken,
    required this.onToggle,
    required this.onSelectExtras,
    required this.onClear,
  });

  final List<DuplicateGroup> groups;
  final String noun;
  final Set<String> selected;

  /// Marked Discard in another cleanup.
  final bool Function(FileEntry file) isTaken;
  final ValueChanged<FileEntry> onToggle;
  final VoidCallback onSelectExtras;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final gateway = WhittleScope.of(context).gateway;
    var extraBytes = 0;
    for (final g in groups) {
      extraBytes += g.sizeBytes * (g.files.length - 1);
    }
    final extras = {
      for (final g in groups)
        for (final f in g.files.where((f) => !isTaken(f)).skip(1)) f.id,
    };
    final allExtrasSelected =
        selected.length == extras.length && selected.containsAll(extras);

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        WSpace.gutter,
        WSpace.sm,
        WSpace.gutter,
        WSpace.lg,
      ),
      children: [
        Text(
          '${formatBytes(extraBytes)} in extra copies',
          style: WType.display.copyWith(
            color: c.ink,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: WSpace.xxs),
        Text(
          groups.length == 1
              ? 'One item is saved more than once. The oldest copy is '
                    'marked Original.'
              : '${groups.length} $noun are saved more than once. The '
                    'oldest copy of each is marked Original.',
          style: WType.body.copyWith(color: c.inkMuted),
        ),
        if (extras.isNotEmpty) ...[
          const SizedBox(height: WSpace.sm),
          Align(
            alignment: Alignment.centerLeft,
            child: allExtrasSelected
                ? WButton.secondary(
                    label: 'Clear selection',
                    onPressed: onClear,
                  )
                : WButton.secondary(
                    label: 'Select every extra copy',
                    icon: Symbols.done_all_rounded,
                    onPressed: onSelectExtras,
                  ),
          ),
        ],
        const SizedBox(height: WSpace.lg),
        for (final g in groups) ...[
          WSectionHeader(
            title: '${g.files.length} copies',
            value: '${formatBytes(g.sizeBytes)} each',
            padding: const EdgeInsets.only(bottom: WSpace.xs),
          ),
          WCard(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (var i = 0; i < g.files.length; i++)
                  _CopyRow(
                    file: g.files[i],
                    original: i == 0,
                    selected: selected.contains(g.files[i].id),
                    taken: isTaken(g.files[i]),
                    gateway: gateway,
                    onTap: () => onToggle(g.files[i]),
                  ),
              ],
            ),
          ),
          const SizedBox(height: WSpace.lg),
        ],
      ],
    );
  }
}

class _CopyRow extends StatelessWidget {
  const _CopyRow({
    required this.file,
    required this.original,
    required this.selected,
    required this.taken,
    required this.gateway,
    required this.onTap,
  });

  final FileEntry file;
  final bool original;
  final bool selected;

  /// Marked Discard in another cleanup, so it can't be picked here.
  final bool taken;
  final StorageGateway gateway;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Semantics(
      selected: selected,
      child: ColoredBox(
        color: selected ? c.discardTint : Colors.transparent,
        child: WListRow(
          leading: WRowThumbnail(
            child: FileThumbnail(
              entry: file,
              gateway: gateway,
              size: WSize.leading,
              borderRadius: 0,
            ),
          ),
          title: file.name,
          subtitle: [
            if (original) 'Original',
            file.parentPath,
            formatShortDate(file.modifiedAt),
          ].join(', '),
          note: taken ? 'Marked Discard in another cleanup' : null,
          trailing: Icon(
            taken
                ? Symbols.lock_rounded
                : selected
                ? Symbols.check_circle_rounded
                : Symbols.radio_button_unchecked_rounded,
            fill: selected ? 1 : 0,
            color: selected ? c.discard : c.inkSubtle,
          ),
          onTap: taken ? null : onTap,
        ),
      ),
    );
  }
}

class _Tick extends StatelessWidget {
  const _Tick();

  @override
  Widget build(BuildContext context) =>
      Icon(Symbols.check_rounded, color: WColors.of(context).ink);
}
