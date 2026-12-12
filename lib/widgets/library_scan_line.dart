import 'package:flutter/material.dart';

import '../design/design.dart';
import '../domain/models/file_entry.dart';
import '../state/library_index.dart';

/// One quiet line while a scan runs behind files that can already be used.
/// Takes no space when nothing is running.
class LibraryScanLine extends StatelessWidget {
  const LibraryScanLine({super.key, required this.index});

  final LibraryIndex index;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return ListenableBuilder(
      listenable: index,
      builder: (context, _) {
        if (!index.refreshing) return const SizedBox.shrink();
        final count = index.scannedFileCount;
        final message = index.status == LibraryStatus.ready
            ? [
                'Updating',
                if (count > 0)
                  '${formatCount(count)} ${count == 1 ? 'file' : 'files'}',
              ].join(', ')
            : index.isPartial
            ? 'Still looking, more may appear'
            : 'Looking through your files…';
        return Padding(
          padding: const EdgeInsets.fromLTRB(
            WSpace.gutter,
            WSpace.xxs,
            WSpace.gutter,
            WSpace.xs,
          ),
          child: Row(
            children: [
              SizedBox.square(
                dimension: WSpace.sm,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: c.ink,
                  backgroundColor: c.border,
                  // A still ring when the phone asks for less motion.
                  value: WMotion.reduced(context) ? 0.25 : null,
                ),
              ),
              const SizedBox(width: WSpace.xs),
              Expanded(
                child: Text(
                  message,
                  style: WType.figures(WType.caption)
                      .copyWith(color: c.inkMuted),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
