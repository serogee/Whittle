import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../domain/duplicate_scanner.dart';
import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../state/whittle_app_state.dart';
import '../../theme/whittle_tokens.dart';
import '../../widgets/file_thumbnail.dart';
import '../../widgets/whittle_primitives.dart';
import '../../widgets/whittle_rive_art.dart';
import '../review/final_review_screen.dart';

class DuplicateImagesScreen extends StatefulWidget {
  const DuplicateImagesScreen({super.key});

  @override
  State<DuplicateImagesScreen> createState() => _DuplicateImagesScreenState();
}

class _DuplicateImagesScreenState extends State<DuplicateImagesScreen> {
  String? _scanLocationUri; // null = all accessible locations
  String _scanLocationLabel = 'All accessible locations';
  bool _scanning = false;
  bool _hasScanned = false;
  DuplicateScanProgress _progress = const DuplicateScanProgress(
    stage: 'Ready to scan',
    processed: 0,
    total: 1,
    groupsFound: 0,
  );
  DuplicateScanToken? _token;
  List<DuplicateGroup> _groups = const [];
  final Set<String> _selectedFileIds = {};

  @override
  void dispose() {
    _token?.cancel();
    super.dispose();
  }

  Future<void> _startScan(WhittleAppState state) async {
    _token?.cancel();
    final token = DuplicateScanToken();
    setState(() {
      _token = token;
      _scanning = true;
      _hasScanned = false;
      _groups = const [];
      _selectedFileIds.clear();
      _progress = const DuplicateScanProgress(
        stage: 'Listing accessible images',
        processed: 0,
        total: 1,
        groupsFound: 0,
      );
    });

    final candidates = _scanLocationUri == null
        ? await state.gateway.listAllAccessibleFiles(excludeProtected: true)
        : await state.gateway.listDirectory(
            _scanLocationUri!,
            recursive: true,
            excludeProtected: true,
          );

    final scanner = DuplicateScanner(state.gateway);
    final groups = await scanner.scan(
      candidates: candidates,
      cancelToken: token,
      onProgress: (p) {
        if (mounted) setState(() => _progress = p);
      },
    );

    if (!mounted) return;
    setState(() {
      _scanning = false;
      _hasScanned = !token.isCancelled;
      _groups = token.isCancelled ? const [] : groups;
    });
  }

  void _cancelScan() {
    _token?.cancel();
    setState(() {
      _scanning = false;
    });
  }

  Future<void> _sendToFinalReview(
    BuildContext context,
    WhittleAppState state,
  ) async {
    final selectedFiles = <FileEntry>[];
    bool anyWholeGroupSelected = false;

    for (final group in _groups) {
      int selectedInGroup = 0;
      for (final file in group.files) {
        if (_selectedFileIds.contains(file.id)) {
          selectedFiles.add(file);
          selectedInGroup++;
        }
      }
      if (selectedInGroup == group.files.length) {
        anyWholeGroupSelected = true;
      }
    }

    if (selectedFiles.isEmpty) return;

    if (anyWholeGroupSelected) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('All copies selected'),
          content: const Text(
            'You selected every copy in at least one duplicate group. Confirm you want to queue the entire group for deletion in Final Review.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Go back'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Continue to Final Review'),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
    }

    var session = await state.createSession(
      title: 'Duplicate Images',
      subtitle: '${selectedFiles.length} exact copies selected',
      files: selectedFiles,
    );

    // Queue all selected copies as pending Discard decisions.
    for (final item in session.items) {
      session = await state.sessionEngine.updatePendingDecisionFromFinalReview(
        session: session,
        itemId: item.itemId,
        newDecision: DecisionType.discard,
        recordUndo: false,
      );
    }
    await state.refreshSessions();
    if (!context.mounted) return;

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FinalReviewScreen(sessionId: session.id),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.whittle;
    final state = WhittleScope.of(context);
    final locations = state.accessStatus.locations;

    int selectedBytes = 0;
    for (final g in _groups) {
      for (final f in g.files) {
        if (_selectedFileIds.contains(f.id)) selectedBytes += f.sizeBytes;
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Duplicate Images'),
        leading: IconButton(
          icon: const Icon(CupertinoIcons.back),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: Column(
        children: [
          // Location selector & Start button
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: WhittleGroupedCard(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('SCAN LOCATION', style: WhittleTextStyles.caption(p)),
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        ChoiceChip(
                          label: const Text('All locations'),
                          selected: _scanLocationUri == null,
                          onSelected: _scanning
                              ? null
                              : (_) => setState(() {
                                    _scanLocationUri = null;
                                    _scanLocationLabel =
                                        'All accessible locations';
                                  }),
                        ),
                        for (final loc in locations) ...[
                          const SizedBox(width: 8),
                          ChoiceChip(
                            label: Text(loc.label),
                            selected: _scanLocationUri == loc.uri,
                            onSelected: _scanning
                                ? null
                                : (_) => setState(() {
                                      _scanLocationUri = loc.uri;
                                      _scanLocationLabel = loc.label;
                                    }),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Byte-identical matching (size → SHA-256 → byte verify)',
                          style: WhittleTextStyles.meta(p),
                        ),
                      ),
                      const SizedBox(width: 8),
                      WhittlePillButton(
                        label: _scanning ? 'Cancel' : 'Scan',
                        variant: _scanning
                            ? WhittleButtonVariant.secondary
                            : WhittleButtonVariant.primary,
                        compact: true,
                        onTap: _scanning
                            ? _cancelScan
                            : () => _startScan(state),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          Expanded(
            child: _scanning
                ? _buildScanningView(p)
                : !_hasScanned
                    ? _buildReadyView(p)
                    : _groups.isEmpty
                        ? _buildNoDuplicatesView(p)
                        : _buildGroupsList(p, state),
          ),

          if (_selectedFileIds.isNotEmpty)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: WhittlePillButton(
                  label:
                      'Send ${_selectedFileIds.length} to Final Review (${formatBytes(selectedBytes)})',
                  expanded: true,
                  onTap: () => _sendToFinalReview(context, state),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildReadyView(WhittlePalette p) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const WhittleBirdMascot(
              mood: WhittleBirdMood.idle,
              size: 132,
              caption: 'Ready to hunt exact copies.',
            ),
            const SizedBox(height: 14),
            Text(
              'Ready to scan $_scanLocationLabel',
              style: WhittleTextStyles.sectionTitle(p),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              'Finds exact byte-identical image copies even when filenames differ. Nothing is pre-selected.',
              style: WhittleTextStyles.meta(p),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScanningView(WhittlePalette p) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const WhittleBirdMascot(
              mood: WhittleBirdMood.peck,
              size: 132,
              caption: 'Pecking byte-for-byte…',
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: 220,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: _progress.fraction > 0 ? _progress.fraction : null,
                  minHeight: 6,
                  backgroundColor: p.surfaceSecondary,
                  color: p.move,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              _progress.stage,
              style: WhittleTextStyles.bodyStrong(p),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 6),
            Text(
              '${_progress.processed} / ${_progress.total} · ${_progress.groupsFound} duplicate groups found',
              style: WhittleTextStyles.meta(p),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNoDuplicatesView(WhittlePalette p) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const WhittleBirdMascot(
              mood: WhittleBirdMood.happy,
              size: 128,
              caption: 'Spotless! Every image is unique.',
            ),
            const SizedBox(height: 12),
            Text('No exact duplicate images found',
                style: WhittleTextStyles.sectionTitle(p)),
            const SizedBox(height: 6),
            Text(
              'Every accessible image in $_scanLocationLabel is byte-unique.',
              style: WhittleTextStyles.meta(p),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGroupsList(WhittlePalette p, WhittleAppState state) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      itemCount: _groups.length,
      separatorBuilder: (context, index) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final group = _groups[index];
        return WhittleGroupedCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                child: Row(
                  children: [
                    Text(
                      '${group.files.length} identical copies',
                      style: WhittleTextStyles.bodyStrong(p),
                    ),
                    const Spacer(),
                    Text(
                      '${formatBytes(group.sizeBytes)} each',
                      style: WhittleTextStyles.meta(p),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: p.hairline),
              for (int i = 0; i < group.files.length; i++) ...[
                if (i > 0) Divider(height: 1, color: p.hairline),
                _buildCopyRow(p, state, group.files[i]),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildCopyRow(
    WhittlePalette p,
    WhittleAppState state,
    FileEntry file,
  ) {
    final selected = _selectedFileIds.contains(file.id);
    return WhittlePressable(
      pressedScale: 0.985,
      onTap: () => setState(() {
        if (selected) {
          _selectedFileIds.remove(file.id);
        } else {
          _selectedFileIds.add(file.id);
        }
      }),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: [
            Icon(
              selected
                  ? CupertinoIcons.checkmark_circle_fill
                  : CupertinoIcons.circle,
              color: selected ? p.discard : p.inkTertiary,
              size: 22,
            ),
            const SizedBox(width: 12),
            FileThumbnail(
              entry: file,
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
                    file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: WhittleTextStyles.bodyStrong(p),
                  ),
                  Text(
                    file.parentPath,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: WhittleTextStyles.meta(p),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
