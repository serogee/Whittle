import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/storage_gateway.dart';
import '../domain/models/file_entry.dart';
import '../design/design.dart';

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
    this.borderRadius = WRadius.sm,
    this.fit = BoxFit.cover,
  });

  static String cacheKeyFor(FileEntry entry) =>
      '${entry.uri}:${entry.modifiedAt.millisecondsSinceEpoch}';

  /// Returns cached thumbnail bytes synchronously if already loaded, so full
  /// previews can paint an instant placeholder while resolving screen resolution.
  static Uint8List? cachedBytesFor(FileEntry entry) =>
      _ThumbCache.get(cacheKeyFor(entry));

  /// Already loaded, or known to have no preview.
  static bool isCached(FileEntry entry) =>
      _ThumbCache.contains(cacheKeyFor(entry));

  /// Photos and videos have a preview; other files show their type icon.
  static bool canPreview(FileEntry entry) =>
      !entry.isDirectory &&
      entry.isAccessible &&
      (entry.category == FileCategory.images ||
          entry.category == FileCategory.animatedImages ||
          entry.category == FileCategory.videos);

  /// Loads the thumbnail into the shared cache. Null when there is none.
  static Future<Uint8List?> load(
    FileEntry entry,
    StorageGateway gateway,
  ) async {
    Uint8List? bytes;
    try {
      bytes = await gateway.getThumbnail(entry);
    } catch (_) {
      // No preview, the same as a file without one.
    }
    _ThumbCache.put(cacheKeyFor(entry), bytes);
    return bytes;
  }

  /// Stores thumbnail bytes in the shared thumbnail LRU if not already cached.
  static void primeCache(FileEntry entry, Uint8List? bytes) {
    final key = cacheKeyFor(entry);
    if (!_ThumbCache.contains(key)) {
      _ThumbCache.put(key, bytes);
    }
  }

  /// Clears the thumbnail cache (for isolated tests).
  static void clearCacheForTests() => _ThumbCache._cache.clear();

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

  String get _cacheKey => FileThumbnail.cacheKeyFor(widget.entry);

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
    if (!FileThumbnail.canPreview(widget.entry)) {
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
    final data = await FileThumbnail.load(widget.entry, widget.gateway);
    if (!mounted) return;
    setState(() {
      _bytes = data;
      _loaded = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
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
              errorBuilder: (context, error, stack) => _fallback(c),
            )
          else
            _fallback(c),
          // The length badge only where there's room to read it.
          if ((widget.size == null || widget.size! >= 56) &&
              widget.entry.category == FileCategory.videos &&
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
                  style: WType.figures(WType.caption)
                      .copyWith(color: Colors.white, fontSize: 11),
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

  Widget _fallback(WColors c) {
    if (widget.size != null) {
      return WFileTypeIcon(entry: widget.entry, size: widget.size!);
    }
    return Container(
      color: c.sunken,
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          WFileTypeIcon(entry: widget.entry, size: 48),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              widget.entry.displayExtension,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: WType.caption.copyWith(color: c.inkMuted),
            ),
          ),
        ],
      ),
    );
  }
}
