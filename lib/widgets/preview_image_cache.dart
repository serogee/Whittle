import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/storage_gateway.dart';
import '../domain/models/file_entry.dart';
import 'file_thumbnail.dart';

/// Screen-bounded preview image resolver and LRU cache.
///
/// Static local images decode directly via [FileImage] wrapped in [ResizeImage]
/// with [ResizeImagePolicy.fit] (zero MethodChannel byte copy and never
/// upscaling small images). `content://` and SAF images request a native
/// screen-sized downscale through [StorageGateway.getThumbnail] before falling
/// back to full bytes. Animated images stay unresized so animation frames remain
/// intact.
abstract final class PreviewImageCache {
  static const int _maxEntries = 18;
  static final LinkedHashMap<String, Uint8List> _bytesCache = LinkedHashMap();

  /// Computes a bounded physical pixel target from the active viewport so
  /// 12-50 MP photos decode at screen size rather than full sensor resolution.
  static ({int width, int height}) targetPreviewSize(
    BuildContext context, {
    bool interactive = false,
  }) {
    final size = MediaQuery.sizeOf(context);
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 3.5);
    final maxDim = interactive ? 2400 : 1600;
    final minDim = interactive ? 720 : 360;
    final w = (size.width * dpr).round().clamp(minDim, maxDim);
    final h = (size.height * dpr).round().clamp(minDim, maxDim);
    return (width: w, height: h);
  }

  static String _cacheKey(FileEntry file, int maxWidth, int maxHeight) =>
      '${file.uri}:${file.modifiedAt.millisecondsSinceEpoch}:$maxWidth:$maxHeight';

  static Uint8List? _getCachedBytes(String key) {
    final hit = _bytesCache.remove(key);
    if (hit != null) {
      _bytesCache[key] = hit;
    }
    return hit;
  }

  static void _putCachedBytes(String key, Uint8List bytes) {
    _bytesCache.remove(key);
    if (_bytesCache.length >= _maxEntries) {
      _bytesCache.remove(_bytesCache.keys.first);
    }
    _bytesCache[key] = bytes;
  }

  /// Synchronous direct-file [ImageProvider] for static local images, avoiding
  /// any MethodChannel copy while bounding decoded bitmap size without upscaling.
  static ImageProvider? directFileProvider(
    FileEntry file, {
    required int maxWidth,
    required int maxHeight,
  }) {
    if (file.previewCapability != PreviewCapability.image) return null;
    final path = file.localPath;
    if (path == null || path.isEmpty) return null;
    final diskFile = File(path);
    if (!diskFile.existsSync()) return null;
    return ResizeImage(
      FileImage(diskFile),
      width: maxWidth,
      height: maxHeight,
      policy: ResizeImagePolicy.fit,
    );
  }

  /// The provider [resolvePreviewProvider] gives for a picture whose bytes
  /// are cached already, at once. The same provider finds the decoded image
  /// that [prefetch] warmed, so the card shows without a loading step.
  static ImageProvider? cachedProvider(
    FileEntry file, {
    required int maxWidth,
    required int maxHeight,
  }) {
    if (file.previewCapability != PreviewCapability.image) return null;
    final cached = _getCachedBytes(_cacheKey(file, maxWidth, maxHeight));
    if (cached == null) return null;
    return ResizeImage(
      MemoryImage(cached),
      width: maxWidth,
      height: maxHeight,
      policy: ResizeImagePolicy.fit,
    );
  }

  /// The still frame of a video card when it is cached already.
  static Uint8List? cachedStillFrame(
    FileEntry file, {
    required int maxWidth,
    required int maxHeight,
  }) => file.previewCapability == PreviewCapability.video
      ? _getCachedBytes(_cacheKey(file, maxWidth, maxHeight))
      : null;

  /// Resolves an [ImageProvider] for [file] bounded to [maxWidth] x [maxHeight].
  static Future<ImageProvider?> resolvePreviewProvider(
    FileEntry file,
    StorageGateway gateway, {
    required int maxWidth,
    required int maxHeight,
  }) async {
    if (!file.isAccessible) return null;

    if (file.previewCapability == PreviewCapability.animatedImage) {
      final path = file.localPath;
      if (path != null && path.isNotEmpty) {
        final diskFile = File(path);
        if (diskFile.existsSync()) {
          return FileImage(diskFile);
        }
      }
      final bytes = await gateway.readImageBytes(file);
      if (bytes == null || bytes.isEmpty) return null;
      return MemoryImage(bytes);
    }

    if (file.previewCapability != PreviewCapability.image) return null;

    final direct = directFileProvider(
      file,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
    );
    if (direct != null) return direct;

    final key = _cacheKey(file, maxWidth, maxHeight);
    final cached = _getCachedBytes(key);
    if (cached != null) {
      return ResizeImage(
        MemoryImage(cached),
        width: maxWidth,
        height: maxHeight,
        policy: ResizeImagePolicy.fit,
      );
    }

    var bytes = await gateway.getThumbnail(
      file,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
    );
    if (bytes == null || bytes.isEmpty) {
      bytes = await gateway.readImageBytes(file);
    }
    if (bytes == null || bytes.isEmpty) return null;

    _putCachedBytes(key, bytes);
    FileThumbnail.primeCache(file, bytes);
    return ResizeImage(
      MemoryImage(bytes),
      width: maxWidth,
      height: maxHeight,
      policy: ResizeImagePolicy.fit,
    );
  }

  /// Resolves a screen-bounded still frame for a video card without starting
  /// a platform video player.
  static Future<Uint8List?> resolveVideoStillFrame(
    FileEntry file,
    StorageGateway gateway, {
    required int maxWidth,
    required int maxHeight,
  }) async {
    if (!file.isAccessible ||
        file.previewCapability != PreviewCapability.video) {
      return null;
    }
    final key = _cacheKey(file, maxWidth, maxHeight);
    final cached = _getCachedBytes(key);
    if (cached != null) return cached;

    final bytes = await gateway.getThumbnail(
      file,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
    );
    if (bytes != null && bytes.isNotEmpty) {
      _putCachedBytes(key, bytes);
      FileThumbnail.primeCache(file, bytes);
      return bytes;
    }
    return FileThumbnail.cachedBytesFor(file);
  }

  /// Warms the decoded preview for an upcoming review card so advancing feels
  /// instant. Never spins up a video player offscreen.
  static Future<void> prefetch(
    BuildContext context,
    FileEntry file,
    StorageGateway gateway,
  ) async {
    if (!file.isAccessible || !context.mounted) return;
    final target = targetPreviewSize(context, interactive: false);
    try {
      if (file.previewCapability == PreviewCapability.image ||
          file.previewCapability == PreviewCapability.animatedImage) {
        final provider = await resolvePreviewProvider(
          file,
          gateway,
          maxWidth: target.width,
          maxHeight: target.height,
        );
        if (provider != null && context.mounted) {
          await precacheImage(
            provider,
            context,
            onError: (Object error, StackTrace? stackTrace) {},
          );
        }
      } else if (file.previewCapability == PreviewCapability.video) {
        await resolveVideoStillFrame(
          file,
          gateway,
          maxWidth: target.width,
          maxHeight: target.height,
        );
      }
    } catch (_) {
      // Prefetch is best-effort; corrupt or unavailable files surface on display.
    }
  }

  /// Clears cached preview bytes (for isolated tests).
  static void clearForTests() => _bytesCache.clear();
}
