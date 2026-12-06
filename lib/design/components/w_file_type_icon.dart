import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../domain/models/file_entry.dart';
import '../tokens.dart';

/// A file's kind as a neutral tile: the shape says what it is, so colour
/// stays free to mean a decision.
class WFileTypeIcon extends StatelessWidget {
  const WFileTypeIcon({super.key, required this.entry, this.size = 40});

  final FileEntry entry;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final quiet = entry.category == FileCategory.temporary;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: c.sunken,
        borderRadius: BorderRadius.circular(size * 0.24),
      ),
      alignment: Alignment.center,
      child: Icon(
        iconFor(entry),
        size: size * 0.5,
        color: quiet ? c.inkSubtle : c.ink,
      ),
    );
  }

  static IconData iconFor(FileEntry entry) {
    if (entry.isDirectory) return Symbols.folder_rounded;
    return switch (entry.category) {
      FileCategory.images => Symbols.image_rounded,
      FileCategory.animatedImages => Symbols.gif_box_rounded,
      FileCategory.videos => Symbols.movie_rounded,
      FileCategory.documents => Symbols.description_rounded,
      FileCategory.spreadsheets => Symbols.table_chart_rounded,
      FileCategory.presentations => Symbols.slideshow_rounded,
      FileCategory.plainText => Symbols.article_rounded,
      FileCategory.codeAndText => Symbols.code_rounded,
      FileCategory.audio => Symbols.music_note_rounded,
      FileCategory.archives => Symbols.folder_zip_rounded,
      FileCategory.ebooks => Symbols.menu_book_rounded,
      FileCategory.appPackages => Symbols.android_rounded,
      FileCategory.subtitles => Symbols.subtitles_rounded,
      FileCategory.fonts => Symbols.font_download_rounded,
      FileCategory.databases => Symbols.database_rounded,
      FileCategory.backups => Symbols.backup_rounded,
      FileCategory.diskImages => Symbols.album_rounded,
      FileCategory.temporary => Symbols.hourglass_empty_rounded,
      FileCategory.other => Symbols.draft_rounded,
    };
  }
}
