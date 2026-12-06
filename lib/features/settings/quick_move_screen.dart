import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../design/design.dart';
import '../../domain/models/cleanup_session.dart';
import '../../state/whittle_app_state.dart';

/// The folders offered as one-tap Move chips while reviewing: add, rename,
/// hide from review, reorder by dragging, or remove.
class QuickMoveScreen extends StatelessWidget {
  const QuickMoveScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final state = WhittleScope.of(context);
    final presets = List.of(state.movePresets)
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

    return Scaffold(
      backgroundColor: c.paper,
      body: SafeArea(
        child: Column(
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
                      'Quick Move folders',
                      style: WType.title.copyWith(color: c.ink),
                    ),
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
                'Shown as one-tap Move buttons while you review. Drag to '
                'change the order.',
                style: WType.body.copyWith(color: c.inkMuted),
              ),
            ),
            Expanded(
              child: presets.isEmpty
                  ? const WEmptyState(
                      message:
                          'No Quick Move folders yet. Add the folders '
                          'you sort files into most.',
                    )
                  : ReorderableListView.builder(
                      buildDefaultDragHandles: false,
                      padding: const EdgeInsets.symmetric(
                        horizontal: WSpace.gutter,
                      ),
                      itemCount: presets.length,
                      onReorderItem: (from, to) async {
                        final next = List.of(presets);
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
                        final preset = presets[i];
                        return Padding(
                          key: ValueKey(preset.id),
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
                              title: preset.label,
                              subtitle: preset.isAvailable
                                  ? preset.displayPath
                                  : 'Folder not found. Tap to choose it again.',
                              trailing: Switch(
                                value: preset.visibleInReview,
                                onChanged: (v) => state.updateMovePreset(
                                  preset.copyWith(visibleInReview: v),
                                ),
                              ),
                              onTap: () => _edit(context, state, preset),
                            ),
                          ),
                        );
                      },
                    ),
            ),
            Padding(
              padding: const EdgeInsets.all(WSpace.gutter),
              child: WButton.secondary(
                label: 'Add folder',
                icon: Symbols.create_new_folder_rounded,
                expand: true,
                onPressed: () => _add(context, state),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _add(BuildContext context, WhittleAppState state) async {
    final picked = await state.addLocalFolder();
    if (picked == null || !context.mounted) return;
    final name = await _askName(context, 'Name this folder', picked.label);
    if (name == null) return;
    await state.addMovePreset(label: name, location: picked);
  }

  Future<void> _edit(
    BuildContext context,
    WhittleAppState state,
    MovePreset preset,
  ) async {
    final action = await showWBottomSheet<String>(
      context: context,
      title: preset.label,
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
            title: 'Remove from Quick Move',
            subtitle: 'The folder and its files stay',
            onTap: () => Navigator.of(ctx).pop('remove'),
          ),
        ],
      ),
    );
    if (!context.mounted) return;
    switch (action) {
      case 'rename':
        final name = await _askName(context, 'Rename', preset.label);
        if (name != null) {
          await state.updateMovePreset(preset.copyWith(label: name));
        }
      case 'folder':
        final picked = await state.addLocalFolder();
        if (picked != null) {
          await state.updateMovePreset(
            preset.copyWith(uri: picked.uri, displayPath: picked.displayPath),
          );
        }
      case 'remove':
        await state.deleteMovePreset(preset.id);
        if (context.mounted) {
          showWSnackbar(
            context,
            '${preset.label} removed from Quick Move',
            onUndo: () => state.updateMovePreset(preset),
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
