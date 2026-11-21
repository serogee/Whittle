import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/storage_gateway.dart';
import '../domain/models/file_entry.dart';
import '../theme/whittle_tokens.dart';
import 'whittle_primitives.dart';

class _ThumbCache {
  static final Map<String, Uint8List?> _cache = {};
  static const int _maxEntries = 220;

  static bool contains(String key) => _cache.containsKey(key);
  static Uint8List? get(String key) => _cache[key];

  static void put(String key, Uint8List? value) {
    if (_cache.length >= _maxEntries) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = value;
  }
}

class FileThumbnail extends StatefulWidget {
  const FileThumbnail({
    super.key,
    required this.entry,
    required this.gateway,
    this.size = 48,
    this.borderRadius = WhittleRadii.sm,
    this.fit = BoxFit.cover,
  });

  final FileEntry entry;
  final StorageGateway gateway;
  final double? size;
  final double borderRadius;
  final BoxFit fit;

  @override
  State<FileThumbnail> createState() => _FileThumbnailState();
}

class _FileThumbnailState extends State<FileThumbnail> {
  Uint8List? _bytes;
  bool _loaded = false;

  bool get _canThumb =>
      !widget.entry.isDirectory &&
      widget.entry.isAccessible &&
      (widget.entry.category == FileCategory.images ||
          widget.entry.category == FileCategory.animatedImages ||
          widget.entry.category == FileCategory.videos);

  String get _cacheKey =>
      '${widget.entry.uri}:${widget.entry.modifiedAt.millisecondsSinceEpoch}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant FileThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry.uri != widget.entry.uri ||
        oldWidget.entry.modifiedAt != widget.entry.modifiedAt) {
      _load();
    }
  }

  Future<void> _load() async {
    if (!_canThumb) {
      setState(() {
        _bytes = null;
        _loaded = true;
      });
      return;
    }
    if (_ThumbCache.contains(_cacheKey)) {
      setState(() {
        _bytes = _ThumbCache.get(_cacheKey);
        _loaded = true;
      });
      return;
    }
    try {
      final data = await widget.gateway.getThumbnail(widget.entry);
      _ThumbCache.put(_cacheKey, data);
      if (mounted) {
        setState(() {
          _bytes = data;
          _loaded = true;
        });
      }
    } catch (_) {
      _ThumbCache.put(_cacheKey, null);
      if (mounted) {
        setState(() {
          _bytes = null;
          _loaded = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.whittle;
    final box = ClipRRect(
      borderRadius: BorderRadius.circular(widget.borderRadius),
      child: Stack(
        fit: widget.size == null ? StackFit.expand : StackFit.passthrough,
        children: [
          if (_loaded && _bytes != null && _bytes!.isNotEmpty)
            Image.memory(
              _bytes!,
              width: widget.size,
              height: widget.size,
              fit: widget.fit,
              gaplessPlayback: true,
              errorBuilder: (context, error, stack) => _fallback(p),
            )
          else
            _fallback(p),
          if (widget.entry.category == FileCategory.videos &&
              widget.entry.durationMs != null &&
              widget.entry.durationMs! > 0)
            Positioned(
              right: 5,
              bottom: 5,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.68),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(
                  formatDurationMs(widget.entry.durationMs!),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    fontFeatures: WhittleTextStyles.tabular,
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    if (widget.size != null) {
      return SizedBox(width: widget.size, height: widget.size, child: box);
    }
    return box;
  }

  Widget _fallback(WhittlePalette p) {
    if (widget.size != null) {
      return WhittleFileTypeIcon(entry: widget.entry, size: widget.size!);
    }
    return Container(
      color: p.surfaceSecondary,
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          WhittleFileTypeIcon(entry: widget.entry, size: 42),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              widget.entry.displayExtension,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: WhittleTextStyles.caption(p),
            ),
          ),
        ],
      ),
    );
  }
}
