import 'dart:math' show min;

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../data/storage_gateway.dart';
import '../design/design.dart';
import '../domain/models/file_entry.dart';
import 'file_thumbnail.dart';

/// The picture of a cleanup: the first of [files] with a preview that loads.
/// Shows a file type icon only when none of them has one.
class CleanupThumbnail extends StatefulWidget {
  const CleanupThumbnail({
    super.key,
    required this.files,
    required this.gateway,
    required this.size,
    this.progress,
  });

  /// Candidates, best first. See [pick].
  final List<FileEntry> files;
  final StorageGateway gateway;
  final double size;

  /// 0 to 1 draws a [WProgressOutline] inside [size].
  final double? progress;

  static const int _candidates = 5;

  /// The files of [from] worth trying, or the first one for its icon.
  static List<FileEntry> pick(Iterable<FileEntry> from) {
    final media = from
        .where(FileThumbnail.canPreview)
        .take(_candidates)
        .toList();
    return media.isEmpty ? from.take(1).toList() : media;
  }

  @override
  State<CleanupThumbnail> createState() => _CleanupThumbnailState();
}

class _CleanupThumbnailState extends State<CleanupThumbnail> {
  FileEntry? _shown;
  int _search = 0;

  @override
  void initState() {
    super.initState();
    _find();
  }

  @override
  void didUpdateWidget(CleanupThumbnail old) {
    super.didUpdateWidget(old);
    final same =
        old.files.length == widget.files.length &&
        Iterable<int>.generate(min(old.files.length, widget.files.length))
            .every((i) => old.files[i].uri == widget.files[i].uri);
    if (!same) _find();
  }

  Future<void> _find() async {
    final search = ++_search;
    final files = widget.files;
    for (final file in files.where(FileThumbnail.canPreview)) {
      // Cached ones are shown in this same frame.
      final bytes = FileThumbnail.isCached(file)
          ? FileThumbnail.cachedBytesFor(file)
          : await FileThumbnail.load(file, widget.gateway);
      if (!mounted || search != _search) return;
      if (bytes != null && bytes.isNotEmpty) return _show(file);
    }
    _show(files.firstOrNull);
  }

  void _show(FileEntry? file) {
    if (!mounted || _shown?.uri == file?.uri) return;
    setState(() => _shown = file);
  }

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final value = widget.progress;
    final size = value == null
        ? widget.size
        : WProgressOutline.childSize(widget.size);
    final file = _shown;
    final picture = ColoredBox(
      color: c.sunken,
      child: SizedBox.square(
        dimension: size,
        child: file != null
            ? FileThumbnail(
                key: ValueKey(file.uri),
                entry: file,
                gateway: widget.gateway,
                size: size,
                borderRadius: 0,
              )
            : widget.files.isEmpty
            ? Icon(Symbols.folder_rounded, size: size / 2, color: c.inkMuted)
            : null,
      ),
    );
    return value == null
        ? ClipRRect(
            borderRadius: widget.size >= 64 ? WRadius.mdAll : WRadius.smAll,
            child: picture,
          )
        : WProgressOutline(value: value, size: widget.size, child: picture);
  }
}
