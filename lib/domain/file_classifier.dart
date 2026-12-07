import 'dart:typed_data';

import 'models/file_entry.dart';

class ClassificationResult {
  const ClassificationResult({
    required this.category,
    required this.previewCapability,
    required this.safetyWarning,
    required this.extension,
  });

  final FileCategory category;
  final PreviewCapability previewCapability;
  final SafetyWarningLevel safetyWarning;
  final String extension;
}

class FileClassifier {
  static const Map<FileCategory, List<String>> categoryExtensions = {
    FileCategory.images: [
      'jpg',
      'jpeg',
      'png',
      'webp',
      'heic',
      'heif',
      'avif',
      'bmp',
      'tiff',
      'tif',
      'svg',
      'dng',
    ],
    FileCategory.animatedImages: ['gif', 'apng'],
    FileCategory.videos: [
      'mp4',
      'webm',
      '3gp',
      'mkv',
      'mov',
      'avi',
      'm4v',
      'ts',
    ],
    FileCategory.documents: ['pdf', 'doc', 'docx', 'odt', 'rtf'],
    FileCategory.spreadsheets: ['xls', 'xlsx', 'ods', 'csv'],
    FileCategory.presentations: ['ppt', 'pptx', 'odp'],
    FileCategory.plainText: ['txt', 'md', 'log', 'ini', 'cfg', 'conf'],
    FileCategory.codeAndText: [
      'json',
      'xml',
      'yaml',
      'yml',
      'html',
      'css',
      'js',
      'ts',
      'py',
      'java',
      'kt',
      'sql',
    ],
    FileCategory.audio: [
      'mp3',
      'm4a',
      'wav',
      'ogg',
      'flac',
      'aac',
      'opus',
      'amr',
      'midi',
      'mid',
      'wma',
    ],
    FileCategory.archives: [
      'zip',
      '7z',
      'rar',
      'tar',
      'gz',
      'bz2',
      'xz',
      'zst',
    ],
    FileCategory.ebooks: ['epub', 'mobi', 'azw3', 'fb2'],
    FileCategory.appPackages: ['apk', 'xapk', 'apks', 'aab'],
    FileCategory.subtitles: ['srt', 'vtt', 'ass', 'ssa'],
    FileCategory.fonts: ['ttf', 'otf', 'woff', 'woff2'],
    FileCategory.databases: ['db', 'sqlite', 'sqlite3', 'mdb', 'accdb'],
    FileCategory.backups: ['bak', 'backup', 'ab'],
    FileCategory.diskImages: ['iso', 'img', 'bin', 'dat'],
    FileCategory.temporary: ['tmp', 'temp'],
    FileCategory.other: [],
  };

  static const Set<String> _inAppImageDecodable = {
    'jpg',
    'jpeg',
    'png',
    'webp',
    'bmp',
    'heic',
    'heif',
  };

  static String extractExtension(String filename) {
    final dot = filename.lastIndexOf('.');
    if (dot <= 0 || dot == filename.length - 1) return '';
    return filename.substring(dot + 1).toLowerCase();
  }

  /// Sniffs `.ts` files to distinguish MPEG transport streams (video) from
  /// TypeScript source text.
  static bool isMpegTransportStream(Uint8List? headerBytes) {
    if (headerBytes == null || headerBytes.isEmpty) return false;
    // MPEG-TS packets are 188 bytes starting with sync byte 0x47 ('G').
    if (headerBytes.length >= 377) {
      if (headerBytes[0] == 0x47 &&
          headerBytes[188] == 0x47 &&
          headerBytes[376] == 0x47) {
        return true;
      }
    } else if (headerBytes.length >= 189) {
      if (headerBytes[0] == 0x47 && headerBytes[188] == 0x47) {
        return true;
      }
    }
    // Check for binary NUL bytes which indicate binary transport stream rather
    // than UTF-8 TypeScript code.
    final checkLen = headerBytes.length < 256 ? headerBytes.length : 256;
    int nonTextCount = 0;
    for (int i = 0; i < checkLen; i++) {
      final b = headerBytes[i];
      if (b == 0) return true;
      if (b < 0x09 || (b > 0x0D && b < 0x20)) {
        nonTextCount++;
      }
    }
    return nonTextCount > checkLen * 0.15;
  }

  /// Detects animated WebP via VP8X/ANIM chunks in RIFF header.
  static bool isAnimatedWebp(Uint8List? headerBytes) {
    if (headerBytes == null || headerBytes.length < 30) return false;
    // 'RIFF' ... 'WEBP' ... 'ANIM'
    final text = String.fromCharCodes(headerBytes.take(64));
    return text.startsWith('RIFF') &&
        text.contains('WEBP') &&
        text.contains('ANIM');
  }

  static ClassificationResult classify({
    required String filename,
    required int sizeBytes,
    String parentPath = '',
    Uint8List? headerBytes,
    String? mimeType,
    bool supportsAvif = false,
  }) {
    final ext = extractExtension(filename);

    // Special disambiguation for .ts (MPEG-TS video vs TypeScript source)
    if (ext == 'ts') {
      final isVideo =
          (mimeType?.startsWith('video/') ?? false) ||
          isMpegTransportStream(headerBytes);
      if (isVideo) {
        return ClassificationResult(
          category: FileCategory.videos,
          previewCapability: PreviewCapability.video,
          safetyWarning: SafetyWarningLevel.none,
          extension: ext,
        );
      }
      return ClassificationResult(
        category: FileCategory.codeAndText,
        previewCapability: PreviewCapability.textExcerpt,
        safetyWarning: SafetyWarningLevel.none,
        extension: ext,
      );
    }

    // Animated WebP check
    if (ext == 'webp' && isAnimatedWebp(headerBytes)) {
      return const ClassificationResult(
        category: FileCategory.animatedImages,
        previewCapability: PreviewCapability.animatedImage,
        safetyWarning: SafetyWarningLevel.none,
        extension: 'webp',
      );
    }

    FileCategory category = FileCategory.other;
    for (final entry in categoryExtensions.entries) {
      if (entry.value.contains(ext)) {
        category = entry.key;
        break;
      }
    }

    // Zero-byte files without a stronger specialized category are classified as
    // temporary/empty, while never assuming they are safe to delete.
    if (sizeBytes == 0 && category == FileCategory.other) {
      category = FileCategory.temporary;
    }

    final preview = _previewFor(category, ext, supportsAvif: supportsAvif);
    final warning = detectSafetyWarning(
      category: category,
      filename: filename,
      parentPath: parentPath,
      sizeBytes: sizeBytes,
    );

    return ClassificationResult(
      category: category,
      previewCapability: preview,
      safetyWarning: warning,
      extension: ext,
    );
  }

  static PreviewCapability _previewFor(
    FileCategory category,
    String ext, {
    bool supportsAvif = false,
  }) {
    switch (category) {
      case FileCategory.images:
        if (ext == 'avif') {
          return supportsAvif
              ? PreviewCapability.image
              : PreviewCapability.metadataCard;
        }
        return _inAppImageDecodable.contains(ext)
            ? PreviewCapability.image
            : PreviewCapability.metadataCard;
      case FileCategory.animatedImages:
        return PreviewCapability.animatedImage;
      case FileCategory.videos:
        return PreviewCapability.video;
      case FileCategory.plainText:
      case FileCategory.codeAndText:
      case FileCategory.subtitles:
        return PreviewCapability.textExcerpt;
      case FileCategory.spreadsheets:
        return ext == 'csv'
            ? PreviewCapability.textExcerpt
            : PreviewCapability.metadataCard;
      default:
        return PreviewCapability.metadataCard;
    }
  }

  static SafetyWarningLevel detectSafetyWarning({
    required FileCategory category,
    required String filename,
    required String parentPath,
    required int sizeBytes,
  }) {
    final lowerName = filename.toLowerCase();
    final lowerPath = parentPath.toLowerCase();

    if (category == FileCategory.databases) {
      return SafetyWarningLevel.database;
    }
    if (category == FileCategory.backups ||
        lowerName.contains('backup') ||
        lowerPath.contains('/backup')) {
      return SafetyWarningLevel.backup;
    }
    if (category == FileCategory.appPackages ||
        _isAndroidRestrictedPath(lowerPath)) {
      return SafetyWarningLevel.appRelated;
    }
    if (category == FileCategory.temporary || sizeBytes == 0) {
      return SafetyWarningLevel.temporaryNotice;
    }
    return SafetyWarningLevel.none;
  }

  static bool _isAndroidRestrictedPath(String normalizedPath) {
    final segments = normalizedPath
        .replaceAll('\\', '/')
        .toLowerCase()
        .split('/')
        .where((s) => s.isNotEmpty)
        .toList();
    if (segments.length < 2) return false;

    // Strip known storage root prefixes so we match exact Android/data and
    // Android/obb directories under a storage volume, not arbitrary sibling
    // folders such as Android/data_backup.
    int start = 0;
    if (segments.length >= 3 &&
        segments[0] == 'storage' &&
        segments[1] == 'emulated') {
      start = 3; // /storage/emulated/<user>/...
    } else if (segments.length >= 2 && segments[0] == 'storage') {
      start = 2; // /storage/<volume>/...
    } else if (segments[0] == 'internal storage' ||
        segments[0] == 'demo storage') {
      start = 1;
    }
    if (segments.length - start < 2) return false;
    return segments[start] == 'android' &&
        (segments[start + 1] == 'data' || segments[start + 1] == 'obb');
  }

  static bool isProtectedOrHighRiskPath(String fullPath) {
    final normalized = fullPath
        .replaceAll('\\', '/')
        .replaceAll(RegExp(r'/+$'), '')
        .toLowerCase();
    const blockedRoots = ['/system', '/proc', '/sys', '/vendor', '/data/data'];
    for (final root in blockedRoots) {
      if (normalized == root || normalized.startsWith('$root/')) {
        return true;
      }
    }
    if (_isAndroidRestrictedPath(normalized)) {
      return true;
    }
    final segments = normalized.split('/').where((s) => s.isNotEmpty);
    if (segments.contains('.thumbnails')) {
      return true;
    }
    return false;
  }

  /// All selectable format keys across categories (`category:ext` or `ext`).
  static List<String> allKnownExtensions() {
    final seen = <String>{};
    final result = <String>[];
    for (final list in categoryExtensions.values) {
      for (final ext in list) {
        if (seen.add(ext)) result.add(ext);
      }
    }
    return result;
  }
}
