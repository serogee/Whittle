import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../design/design.dart';
import '../../domain/models/file_entry.dart';
import '../../state/whittle_app_state.dart';

/// What Whittle can see: photos and videos, and each folder you added,
/// with a way to fix or remove each one.
class ManageAccessScreen extends StatelessWidget {
  const ManageAccessScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final state = WhittleScope.of(context);
    final access = state.accessStatus;
    final folders = access.locations
        .where((l) => l.sourceType == FileSourceType.saf)
        .toList();

    return Scaffold(
      backgroundColor: c.paper,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: WSpace.xl),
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
                  Text('Access', style: WType.title.copyWith(color: c.ink)),
                ],
              ),
            ),
            const WSectionHeader(title: 'All Files Access'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
              child: WCard(
                padding: EdgeInsets.zero,
                child: WListRow(
                  leading: const WRowIcon(Symbols.sd_storage_rounded),
                  title: access.hasAllFilesAccess ? 'Allowed' : 'Not allowed',
                  subtitle: access.hasAllFilesAccess
                      ? 'Full Internal Storage browser and folder management'
                      : 'Needed to browse all folders in Files',
                  trailing: access.hasAllFilesAccess
                      ? null
                      : WButton.secondary(
                          label: 'Allow',
                          onPressed: () => state.requestAllFilesAccess(),
                        ),
                ),
              ),
            ),
            const WSectionHeader(title: 'Photos and videos'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
              child: WCard(
                padding: EdgeInsets.zero,
                child: WListRow(
                  leading: const WRowIcon(Symbols.photo_library_rounded),
                  title: access.hasMediaAccess ? 'Allowed' : 'Not allowed',
                  subtitle: access.hasMediaAccess
                      ? 'Screenshots, camera photos, videos and audio'
                      : 'Whittle cannot see your photos or videos yet',
                  trailing: access.hasMediaAccess
                      ? null
                      : WButton.secondary(
                          label: 'Allow',
                          onPressed: () => state.requestMediaPermissions(),
                        ),
                ),
              ),
            ),
            WSectionHeader(
              title: 'Folders',
              value: folders.isEmpty ? null : '${folders.length}',
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
              child: WCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (final f in folders)
                      WListRow(
                        leading: WRowIcon(
                          f.isConnected
                              ? Symbols.folder_rounded
                              : Symbols.folder_off_rounded,
                          color: f.isConnected ? null : c.warning,
                          background: f.isConnected ? null : c.warningTint,
                        ),
                        title: f.label,
                        subtitle: f.isConnected
                            ? f.displayPath
                            : 'Disconnected. Choose it again to reconnect.',
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (!f.isConnected)
                              WButton.text(
                                label: 'Reconnect',
                                onPressed: () => state.addLocalFolder(),
                              ),
                            WIconButton(
                              icon: Symbols.close_rounded,
                              tooltip: 'Remove ${f.label}',
                              onPressed: () =>
                                  _confirmRemove(context, state, f),
                            ),
                          ],
                        ),
                      ),
                    WListRow(
                      leading: const WRowIcon(
                        Symbols.create_new_folder_rounded,
                      ),
                      title: 'Add folder',
                      subtitle: 'Downloads, documents, anything you pick',
                      onTap: () => state.addLocalFolder(),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmRemove(
    BuildContext context,
    WhittleAppState state,
    StorageLocation f,
  ) async {
    final ok = await showWBottomSheet<bool>(
      context: context,
      title: 'Remove ${f.label}?',
      scrollable: false,
      builder: (ctx) => Text(
        'Whittle stops seeing this folder. Its files stay where they are.',
        style: WType.body.copyWith(color: WColors.of(ctx).inkMuted),
      ),
      footer: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          WButton.primary(
            label: 'Remove folder',
            expand: true,
            onPressed: () => Navigator.of(ctx).pop(true),
          ),
          WButton.text(
            label: 'Keep it',
            expand: true,
            onPressed: () => Navigator.of(ctx).pop(false),
          ),
        ],
      ),
    );
    if (ok == true) await state.removeLocalFolder(f.uri);
  }
}
