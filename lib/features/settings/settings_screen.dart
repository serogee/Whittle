import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../state/whittle_app_state.dart';
import '../../theme/whittle_tokens.dart';
import '../../widgets/whittle_primitives.dart';
import '../onboarding/onboarding_screen.dart';
import '../setup/storage_access_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.whittle;
    final state = WhittleScope.of(context);
    final s = state.settings;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(CupertinoIcons.back),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('Settings'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        children: [
          _sectionTitle(p, 'STORAGE & ACCESS'),
          WhittleGroupedCard(
            child: Column(
              children: [
                ListTile(
                  leading: Icon(CupertinoIcons.folder_fill, color: p.move),
                  title: Text('Manage storage access',
                      style: WhittleTextStyles.bodyStrong(p)),
                  subtitle: Text(
                    '${state.accessStatus.locations.length} connected locations',
                    style: WhittleTextStyles.meta(p),
                  ),
                  trailing: Icon(CupertinoIcons.chevron_right,
                      size: 16, color: p.inkTertiary),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const StorageAccessScreen(isModal: true),
                    ),
                  ),
                ),
                if (state.gateway.isDemoMode) ...[
                  Divider(height: 1, color: p.hairline),
                  ListTile(
                    leading: Icon(CupertinoIcons.trash, color: p.discard),
                    title: Text('Trash recovery (Demo)',
                        style: WhittleTextStyles.bodyStrong(p)),
                    subtitle: Text('Restore files moved to Trash',
                        style: WhittleTextStyles.meta(p)),
                    trailing: Icon(CupertinoIcons.chevron_right,
                        size: 16, color: p.inkTertiary),
                    onTap: () => _showDemoTrashSheet(context, state),
                  ),
                ],
                Divider(height: 1, color: p.hairline),
                ListTile(
                  leading: Icon(CupertinoIcons.sparkles, color: p.move),
                  title: Text('Replay onboarding & tutorial',
                      style: WhittleTextStyles.bodyStrong(p)),
                  subtitle: Text('Walk through gestures & storage setup again',
                      style: WhittleTextStyles.meta(p)),
                  trailing: Icon(CupertinoIcons.chevron_right,
                      size: 16, color: p.inkTertiary),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const OnboardingScreen(isReplay: true),
                    ),
                  ),
                ),
                Divider(height: 1, color: p.hairline),
                SwitchListTile(
                  title: Text('Demo Sandbox Mode',
                      style: WhittleTextStyles.bodyStrong(p)),
                  subtitle: Text(
                    'Test every review flow with sample local files',
                    style: WhittleTextStyles.meta(p),
                  ),
                  value: state.gateway.isDemoMode,
                  onChanged: (v) => state.setDemoMode(v),
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),
          _sectionTitle(p, 'DELETION PREFERENCE'),
          WhittleGroupedCard(
            child: Column(
              children: [
                for (int i = 0; i < DeletionPreference.values.length; i++) ...[
                  if (i > 0) Divider(height: 1, color: p.hairline),
                  _radioRow(
                    p: p,
                    title: DeletionPreference.values[i].label,
                    subtitle: DeletionPreference.values[i] ==
                            DeletionPreference.trashWhenAvailable
                        ? 'Default. Prompts separately if Trash is unavailable.'
                        : 'Deletes files directly upon Final Review confirmation.',
                    selected:
                        s.deletionPreference == DeletionPreference.values[i],
                    onTap: () => state.updateSettings(
                      s.copyWith(
                        deletionPreference: DeletionPreference.values[i],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(child: _sectionTitle(p, 'MOVE FOLDER PRESETS')),
              TextButton.icon(
                onPressed: () => _addMovePreset(context, state),
                icon: const Icon(CupertinoIcons.add, size: 16),
                label: const Text('Add'),
              ),
            ],
          ),
          WhittleGroupedCard(
            child: state.movePresets.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      'No move presets yet. Add writable folders to show quick Move chips in Individual Review.',
                      style: WhittleTextStyles.meta(p),
                    ),
                  )
                : Column(
                    children: [
                      for (int i = 0; i < state.movePresets.length; i++) ...[
                        if (i > 0) Divider(height: 1, color: p.hairline),
                        _buildPresetRow(context, p, state, state.movePresets[i]),
                      ],
                    ],
                  ),
          ),

          const SizedBox(height: 20),
          _sectionTitle(p, 'BROWSING & APPEARANCE'),
          WhittleGroupedCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Default sort', style: WhittleTextStyles.bodyStrong(p)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final field in SortField.values)
                      ChoiceChip(
                        label: Text(field.label),
                        selected: s.sortField == field,
                        onSelected: (_) =>
                            state.updateSettings(s.copyWith(sortField: field)),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Text('Gallery density', style: WhittleTextStyles.bodyStrong(p)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final density in GalleryDensity.values)
                      ChoiceChip(
                        label: Text('${density.label} (${density.columns} col)'),
                        selected: s.galleryDensity == density,
                        onSelected: (_) => state.updateSettings(
                          s.copyWith(galleryDensity: density),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Text('Theme', style: WhittleTextStyles.bodyStrong(p)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final mode in const ['system', 'light', 'dark'])
                      ChoiceChip(
                        label: Text(
                          mode[0].toUpperCase() + mode.substring(1),
                        ),
                        selected: s.themeMode == mode,
                        onSelected: (_) =>
                            state.updateSettings(s.copyWith(themeMode: mode)),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(WhittlePalette p, String label) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(label, style: WhittleTextStyles.caption(p)),
    );
  }

  Widget _radioRow({
    required WhittlePalette p,
    required String title,
    required String subtitle,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return ListTile(
      onTap: onTap,
      leading: Icon(
        selected
            ? CupertinoIcons.checkmark_circle_fill
            : CupertinoIcons.circle,
        color: selected ? p.move : p.inkTertiary,
      ),
      title: Text(title, style: WhittleTextStyles.bodyStrong(p)),
      subtitle: Text(subtitle, style: WhittleTextStyles.meta(p)),
    );
  }

  Widget _buildPresetRow(
    BuildContext context,
    WhittlePalette p,
    WhittleAppState state,
    MovePreset preset,
  ) {
    return ListTile(
      leading: Icon(
        preset.isAvailable
            ? CupertinoIcons.folder_fill
            : CupertinoIcons.exclamationmark_triangle_fill,
        color: preset.isAvailable ? p.move : p.warning,
      ),
      title: Text(preset.label, style: WhittleTextStyles.bodyStrong(p)),
      subtitle: Text(
        preset.isAvailable
            ? preset.displayPath
            : 'Access lost · tap to reconnect',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: WhittleTextStyles.meta(p)
            .copyWith(color: preset.isAvailable ? p.inkSecondary : p.warning),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Switch(
            value: preset.visibleInReview,
            onChanged: (v) => state.updateMovePreset(
              preset.copyWith(visibleInReview: v),
            ),
          ),
          IconButton(
            icon: Icon(CupertinoIcons.ellipsis, size: 18, color: p.inkSecondary),
            onPressed: () => _presetActions(context, state, preset),
          ),
        ],
      ),
    );
  }

  Future<void> _addMovePreset(
    BuildContext context,
    WhittleAppState state,
  ) async {
    final picked = await state.gateway.pickFolderTree();
    if (picked == null || !context.mounted) return;
    final ctrl = TextEditingController(text: picked.label);
    final label = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Name move preset'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'e.g. Receipts, Archive'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (label == null) return;
    await state.addMovePreset(label: label, location: picked);
  }

  Future<void> _presetActions(
    BuildContext context,
    WhittleAppState state,
    MovePreset preset,
  ) async {
    final p = context.whittle;
    final action = await showWhittleModalSheet<String>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(CupertinoIcons.pencil, color: p.inkPrimary),
              title: Text('Rename preset', style: WhittleTextStyles.bodyStrong(p)),
              onTap: () => Navigator.of(ctx).pop('rename'),
            ),
            ListTile(
              leading: Icon(CupertinoIcons.folder_badge_plus, color: p.move),
              title: Text('Reconnect / change folder',
                  style: WhittleTextStyles.bodyStrong(p)),
              onTap: () => Navigator.of(ctx).pop('reconnect'),
            ),
            ListTile(
              leading: Icon(CupertinoIcons.trash, color: p.discard),
              title: Text('Remove preset',
                  style: WhittleTextStyles.bodyStrong(p)
                      .copyWith(color: p.discard)),
              onTap: () => Navigator.of(ctx).pop('remove'),
            ),
          ],
        ),
      ),
    );
    if (action == null || !context.mounted) return;
    if (action == 'remove') {
      await state.deleteMovePreset(preset.id);
    } else if (action == 'reconnect') {
      final picked = await state.gateway.pickFolderTree();
      if (picked != null) {
        await state.updateMovePreset(
          preset.copyWith(
            uri: picked.uri,
            displayPath: picked.displayPath,
            isAvailable: true,
          ),
        );
      }
    } else if (action == 'rename') {
      final ctrl = TextEditingController(text: preset.label);
      final name = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Rename preset'),
          content: TextField(controller: ctrl, autofocus: true),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
              child: const Text('Save'),
            ),
          ],
        ),
      );
      if (name != null && name.isNotEmpty) {
        await state.updateMovePreset(preset.copyWith(label: name));
      }
    }
  }

  Future<void> _showDemoTrashSheet(
    BuildContext context,
    WhittleAppState state,
  ) async {
    final p = context.whittle;
    final trashed = await state.gateway.listTrashItems();
    if (!context.mounted) return;
    await showWhittleModalSheet<void>(
      context: context,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Trash (${trashed.length})',
                style: WhittleTextStyles.sectionTitle(p)),
            const SizedBox(height: 10),
            if (trashed.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text('Trash is empty.', style: WhittleTextStyles.meta(p)),
              )
            else
              for (final item in trashed.take(10))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(item.name, style: WhittleTextStyles.bodyStrong(p)),
                  subtitle: Text(formatBytes(item.sizeBytes),
                      style: WhittleTextStyles.meta(p)),
                  trailing: TextButton(
                    onPressed: () async {
                      await state.gateway.restoreFromTrash(item);
                      await state.refreshAccessAndData();
                      if (ctx.mounted) Navigator.of(ctx).pop();
                    },
                    child: const Text('Restore'),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}
