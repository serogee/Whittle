import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../data/storage_gateway.dart';
import '../../design/design.dart';
import '../../domain/models/file_entry.dart';
import '../../state/whittle_app_state.dart';
import '../../widgets/file_preview_surface.dart';

/// A file on its own: the preview fills the screen, with name and
/// folder above and size and date below.
class FilePreviewScreen extends StatelessWidget {
  const FilePreviewScreen({super.key, required this.file});

  final FileEntry file;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final state = WhittleScope.of(context);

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
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          file.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: WType.label.copyWith(color: c.ink),
                        ),
                        Text(
                          file.parentPath,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: WType.caption.copyWith(color: c.inkMuted),
                        ),
                      ],
                    ),
                  ),
                  if (file.category != FileCategory.appPackages)
                    WIconButton(
                      icon: Symbols.open_in_new_rounded,
                      tooltip: 'Open in another app',
                      onPressed: () async {
                        final ok = await state.gateway.openWith(file);
                        if (!ok && context.mounted) {
                          showWSnackbar(
                            context,
                            'No app on this phone can open it.',
                          );
                        }
                      },
                    ),
                  WIconButton(
                    icon: Symbols.info_rounded,
                    tooltip: 'Details',
                    onPressed: () => showFileInfoSheet(context, file),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
                child: ClipRRect(
                  borderRadius: WRadius.mdAll,
                  child: ColoredBox(
                    color: c.sunken,
                    child: FilePreviewSurface(
                      file: file,
                      gateway: state.gateway,
                      interactive: true,
                      onOpenWith: () => state.gateway.openWith(file),
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                WSpace.gutter,
                WSpace.sm,
                WSpace.gutter,
                WSpace.md,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      file.category.label,
                      style: WType.caption.copyWith(color: c.inkMuted),
                    ),
                  ),
                  Text(
                    '${formatBytes(file.sizeBytes)}, '
                    '${formatShortDate(file.modifiedAt)}',
                    style: WType.figures(WType.caption)
                        .copyWith(color: c.inkMuted),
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

/// Plain facts about a file: size, date, where it lives.
void showFileInfoSheet(BuildContext context, FileEntry file) {
  final state = WhittleScope.read(context);
  final needsLazyMeta =
      file.isAccessible &&
      (((file.category == FileCategory.videos ||
                  file.category == FileCategory.audio) &&
              (file.durationMs == null || file.durationMs! <= 0)) ||
          (file.category == FileCategory.appPackages &&
              (file.extraMeta == null || file.extraMeta!.isEmpty)));
  final metaFuture = needsLazyMeta
      ? state.gateway.loadFileMetadata(file)
      : Future.value(
          FileMetadata(durationMs: file.durationMs, extraMeta: file.extraMeta),
        );

  showWBottomSheet<void>(
    context: context,
    title: file.name,
    builder: (ctx) => FutureBuilder<FileMetadata>(
      future: metaFuture,
      initialData: FileMetadata(
        durationMs: file.durationMs,
        extraMeta: file.extraMeta,
      ),
      builder: (ctx, snap) {
        final durationMs = snap.data?.durationMs ?? file.durationMs;
        final extraMeta = snap.data?.extraMeta ?? file.extraMeta;
        final appLabel = extraMeta?['appLabel'];
        final packageName = extraMeta?['packageName'];
        final versionName = extraMeta?['versionName'];
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            WListRow(title: 'Type', value: file.category.label),
            WListRow(title: 'Size', value: formatBytes(file.sizeBytes)),
            WListRow(title: 'Changed', value: formatShortDate(file.modifiedAt)),
            if (durationMs != null && durationMs > 0)
              WListRow(title: 'Length', value: formatDurationMs(durationMs)),
            if (appLabel != null && appLabel.isNotEmpty)
              WListRow(title: 'App', value: appLabel),
            if (packageName != null && packageName.isNotEmpty)
              WListRow(title: 'Package', subtitle: packageName),
            if (versionName != null && versionName.isNotEmpty)
              WListRow(title: 'Version', value: versionName),
            WListRow(title: 'Folder', subtitle: file.parentPath),
            if (!file.isAccessible)
              const WListRow(
                title: 'Access',
                subtitle: "Whittle can't open this file",
              ),
          ],
        );
      },
    ),
  );
}
