import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../domain/models/file_entry.dart';
import '../../state/whittle_app_state.dart';
import '../../theme/whittle_tokens.dart';
import '../../widgets/file_preview_surface.dart';
import '../../widgets/whittle_primitives.dart';

class FilePreviewScreen extends StatelessWidget {
  const FilePreviewScreen({
    super.key,
    required this.file,
  });

  final FileEntry file;

  @override
  Widget build(BuildContext context) {
    final p = context.whittle;
    final state = WhittleScope.of(context);

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(CupertinoIcons.back),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              file.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: WhittleTextStyles.bodyStrong(p),
            ),
            WhittlePathBreadcrumb(path: file.parentPath),
          ],
        ),
        actions: [
          if (file.category != FileCategory.appPackages)
            IconButton(
              tooltip: 'Open with',
              icon: const Icon(CupertinoIcons.arrow_up_right_square),
              onPressed: () async {
                final ok = await state.gateway.openWith(file);
                if (!ok && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('No compatible external app found.'),
                    ),
                  );
                }
              },
            ),
          IconButton(
            tooltip: 'File info',
            icon: const Icon(CupertinoIcons.info_circle),
            onPressed: () => showFileInfoSheet(context, file),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: WhittleGroupedCard(
                radius: WhittleRadii.card,
                child: FilePreviewSurface(
                  file: file,
                  gateway: state.gateway,
                  interactive: true,
                  onOpenWith: () => state.gateway.openWith(file),
                ),
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '${file.category.label} · ${file.displayExtension}',
                    style: WhittleTextStyles.meta(p),
                  ),
                  Text(
                    '${formatBytes(file.sizeBytes)} · ${formatShortDate(file.modifiedAt)}',
                    style: WhittleTextStyles.meta(p),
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

void showFileInfoSheet(BuildContext context, FileEntry file) {
  final p = context.whittle;
  showWhittleModalSheet<void>(
    context: context,
    builder: (ctx) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                WhittleFileTypeIcon(entry: file, size: 44),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        file.name,
                        style: WhittleTextStyles.sectionTitle(p),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        '${file.category.label} · ${file.displayExtension}',
                        style: WhittleTextStyles.meta(p),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            _infoRow(p, 'Size', formatBytes(file.sizeBytes)),
            _infoRow(p, 'Modified', formatShortDate(file.modifiedAt)),
            _infoRow(p, 'Location', file.parentPath),
            if (file.durationMs != null && file.durationMs! > 0)
              _infoRow(p, 'Duration', formatDurationMs(file.durationMs!)),
            if (file.mimeType != null && file.mimeType!.isNotEmpty)
              _infoRow(p, 'MIME type', file.mimeType!),
            _infoRow(
              p,
              'Access',
              file.isAccessible ? 'Readable (${file.sourceType.name})' : 'Restricted',
            ),
          ],
        ),
      );
    },
  );
}

Widget _infoRow(WhittlePalette p, String label, String value) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 90,
          child: Text(label, style: WhittleTextStyles.meta(p)),
        ),
        Expanded(
          child: Text(
            value,
            style: WhittleTextStyles.bodyStrong(p).copyWith(fontSize: 13),
          ),
        ),
      ],
    ),
  );
}
