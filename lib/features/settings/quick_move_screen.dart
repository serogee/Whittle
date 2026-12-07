import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../design/design.dart';
import '../../domain/models/cleanup_session.dart';
import '../../state/whittle_app_state.dart';

/// Manage named Quick Move Presets (groups of folders) and the ordered folders
/// inside each Preset. The first 4 visible folders are pinned to the bottom
/// bar in Individual Review; the rest unfold upward in the pull-up dock.
class QuickMoveScreen extends StatefulWidget {
  const QuickMoveScreen({super.key});

  @override
  State<QuickMoveScreen> createState() => _QuickMoveScreenState();
}

class _QuickMoveScreenState extends State<QuickMoveScreen> {
  String? _selectedPresetId;

  QuickMovePreset? _currentPreset(WhittleAppState state) {
    final presets = state.quickMovePresets;
    if (presets.isEmpty) return null;
    final wanted = _selectedPresetId ?? state.activeQuickMovePreset?.id;
    if (wanted != null) {
      for (final p in presets) {
        if (p.id == wanted) return p;
      }
    }
    return presets.first;
  }

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final state = WhittleScope.of(context);
    final presets = state.quickMovePresets;
    final active = _currentPreset(state);
    final folders = active == null
        ? const <QuickMoveFolder>[]
        : (List.of(active.folders)
            ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)));

    return Scaffold(
      backgroundColor: c.paper,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(WSpace.xxs),
              child: Row(
                children: [
                  WIconButton(
                    icon: Symbols.arrow_back_rounded,
                    tooltip: 'Back',
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: WSpace.xxs),
                  Expanded(
                    child: Text(
                      'Quick Move presets',
                      style: WType.title.copyWith(color: c.ink),
                    ),
                  ),
                  if (active != null)
                    WIconButton(
                      icon: Symbols.more_vert_rounded,
                      tooltip: 'Preset options',
                      onPressed: () => _editPreset(context, state, active),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                WSpace.gutter,
                0,
                WSpace.gutter,
                WSpace.sm,
              ),
              child: Text(
                'Each preset groups Quick Move folders. The first 4 visible '
                'folders stay pinned on the review bar; drag to reorder.',
                style: WType.body.copyWith(color: c.inkMuted),
              ),
            ),
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
                children: [
                  for (final p in presets) ...[
                    Center(
                      child: WChip(
                        label: p.name,
                        count: '${p.folders.length}',
                        selected: active?.id == p.id,
                        onTap: () {
                          setState(() => _selectedPresetId = p.id);
                          state.selectQuickMovePreset(p.id);
                        },
                      ),
                    ),
                    const SizedBox(width: WSpace.xs),
                  ],
                  Center(
                    child: WChip(
                      label: 'New preset',
                      icon: Symbols.add_rounded,
                      onTap: () => _addPreset(context, state),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: WSpace.sm),
            Expanded(
              child: active == null
                  ? const WEmptyState(
                      message:
                          'No Quick Move presets yet. Create a preset and add '
                          'the folders you sort files into most.',
                    )
                  : folders.isEmpty
                  ? WEmptyState(
                      message:
                          'No folders in ${active.name} yet. Add up to 4 '
                          'pinned folders and any extras for the pull-up bar.',
                    )
                  : ReorderableListView.builder(
                      buildDefaultDragHandles: false,
                      padding: const EdgeInsets.symmetric(
                        horizontal: WSpace.gutter,
                      ),
                      itemCount: folders.length,
                      onReorderItem: (from, to) async {
                        final next = List.of(folders);
                        next.insert(to, next.removeAt(from));
                        for (var i = 0; i < next.length; i++) {
                          if (next[i].sortOrder != i) {
                            await state.updateMovePreset(
                              next[i].copyWith(sortOrder: i),
                            );
                          }
                        }
                      },
                      itemBuilder: (context, i) {
                        final folder = folders[i];
                        final slotHint = i < QuickMovePreset.pinnedCount
                            ? 'Pinned on bar'
                            : 'Pull-up dock';
                        return Padding(
                          key: ValueKey(folder.id),
                          padding: const EdgeInsets.only(bottom: WSpace.xs),
                          child: WCard(
                            padding: EdgeInsets.zero,
                            child: WListRow(
                              leading: ReorderableDragStartListener(
                                index: i,
                                child: Semantics(
                                  label: 'Drag to reorder',
                                  child: Icon(
                                    Symbols.drag_indicator_rounded,
                                    color: c.inkSubtle,
                                  ),
                                ),
                              ),
                              title: folder.label,
                              subtitle: folder.isAvailable
                                  ? '$slotHint, ${folder.displayPath}'
                                  : 'Folder not found. Tap to fix.',
                              trailing: Switch(
                                value: folder.visibleInReview,
                                onChanged: (v) => state.updateMovePreset(
                                  folder.copyWith(visibleInReview: v),
                                ),
                              ),
                              onTap: () => _editFolder(context, state, folder),
                            ),
                          ),
                        );
                      },
                    ),
            ),
            Padding(
              padding: const EdgeInsets.all(WSpace.gutter),
              child: WButton.secondary(
                label: active == null
                    ? 'Create first preset'
                    : 'Add folder to ${active.name}',
                icon: active == null
                    ? Symbols.add_rounded
                    : Symbols.create_new_folder_rounded,
                expand: true,
                onPressed: () => active == null
                    ? _addPreset(context, state)
                    : _addFolder(context, state, active),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _addPreset(BuildContext context, WhittleAppState state) async {
    final name = await _askName(context, 'New preset name', '');
    if (name == null || !mounted) return;
    final created = await state.addQuickMovePreset(name);
    if (mounted) setState(() => _selectedPresetId = created.id);
  }

  Future<void> _editPreset(
    BuildContext context,
    WhittleAppState state,
    QuickMovePreset preset,
  ) async {
    final action = await showWBottomSheet<String>(
      context: context,
      title: preset.name,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          WListRow(
            leading: const WRowIcon(Symbols.edit_rounded),
            title: 'Rename preset',
            onTap: () => Navigator.of(ctx).pop('rename'),
          ),
          WListRow(
            leading: WRowIcon(
              Symbols.delete_rounded,
              color: WColors.of(ctx).discard,
              background: WColors.of(ctx).discardTint,
            ),
            title: 'Delete preset',
            subtitle: 'Folders and files on your phone stay untouched',
            onTap: () => Navigator.of(ctx).pop('delete'),
          ),
        ],
      ),
    );
    if (!context.mounted || action == null) return;
    switch (action) {
      case 'rename':
        final name = await _askName(context, 'Rename preset', preset.name);
        if (name != null) {
          await state.renameQuickMovePreset(preset.id, name);
        }
      case 'delete':
        await state.deleteQuickMovePreset(preset.id);
        if (mounted) {
          setState(() => _selectedPresetId = state.activeQuickMovePreset?.id);
        }
    }
  }

  Future<void> _addFolder(
    BuildContext context,
    WhittleAppState state,
    QuickMovePreset preset,
  ) async {
    final picked = await state.addLocalFolder();
    if (picked == null || !context.mounted) return;
    final name = await _askName(context, 'Name this folder', picked.label);
    if (name == null) return;
    await state.addMovePreset(
      label: name,
      location: picked,
      presetId: preset.id,
    );
  }

  Future<void> _editFolder(
    BuildContext context,
    WhittleAppState state,
    QuickMoveFolder folder,
  ) async {
    final action = await showWBottomSheet<String>(
      context: context,
      title: folder.label,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          WListRow(
            leading: const WRowIcon(Symbols.edit_rounded),
            title: 'Rename',
            onTap: () => Navigator.of(ctx).pop('rename'),
          ),
          WListRow(
            leading: const WRowIcon(Symbols.folder_open_rounded),
            title: 'Choose a different folder',
            onTap: () => Navigator.of(ctx).pop('folder'),
          ),
          WListRow(
            leading: WRowIcon(
              Symbols.delete_rounded,
              color: WColors.of(ctx).discard,
              background: WColors.of(ctx).discardTint,
            ),
            title: 'Remove from preset',
            subtitle: 'The folder and its files stay',
            onTap: () => Navigator.of(ctx).pop('remove'),
          ),
        ],
      ),
    );
    if (!context.mounted) return;
    switch (action) {
      case 'rename':
        final name = await _askName(context, 'Rename', folder.label);
        if (name != null) {
          await state.updateMovePreset(folder.copyWith(label: name));
        }
      case 'folder':
        final picked = await state.addLocalFolder();
        if (picked != null) {
          await state.updateMovePreset(
            folder.copyWith(
              uri: picked.uri,
              displayPath: picked.displayPath,
              isAvailable: true,
            ),
          );
        }
      case 'remove':
        await state.deleteMovePreset(folder.id);
        if (context.mounted) {
          showWSnackbar(
            context,
            '${folder.label} removed from preset',
            onUndo: () => state.updateMovePreset(folder),
          );
        }
    }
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
        textCapitalization: TextCapitalization.sentences,
        style: WType.body.copyWith(color: WColors.of(ctx).ink),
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
