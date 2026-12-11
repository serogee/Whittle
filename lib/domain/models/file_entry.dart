import 'package:flutter/foundation.dart';

enum FileCategory {
  images('Images'),
  animatedImages('Animated images'),
  videos('Videos'),
  documents('Documents'),
  spreadsheets('Spreadsheets'),
  presentations('Presentations'),
  plainText('Plain text'),
  codeAndText('Code & text'),
  audio('Audio & music'),
  archives('Archives'),
  ebooks('E-books'),
  appPackages('App packages'),
  subtitles('Subtitles'),
  fonts('Fonts'),
  databases('Databases'),
  backups('Backups'),
  diskImages('Disk images & binary'),
  temporary('Temporary & empty'),
  other('Other files');

  const FileCategory(this.label);
  final String label;

  static FileCategory fromName(String value) {
    return FileCategory.values.firstWhere(
      (e) => e.name == value,
      orElse: () => FileCategory.other,
    );
  }
}

enum PreviewCapability {
  image,
  animatedImage,
  video,
  textExcerpt,
  metadataCard;

  static PreviewCapability fromName(String value) {
    return PreviewCapability.values.firstWhere(
      (e) => e.name == value,
      orElse: () => PreviewCapability.metadataCard,
    );
  }
}

enum SafetyWarningLevel {
  none,
  database,
  backup,
  appRelated,
  temporaryNotice;

  static SafetyWarningLevel fromName(String value) {
    return SafetyWarningLevel.values.firstWhere(
      (e) => e.name == value,
      orElse: () => SafetyWarningLevel.none,
    );
  }

  bool get requiresExtraWarning =>
      this == database || this == backup || this == appRelated;

  String? get warningTitle {
    switch (this) {
      case SafetyWarningLevel.database:
        return 'Important database file';
      case SafetyWarningLevel.backup:
        return 'Backup recovery file';
      case SafetyWarningLevel.appRelated:
        return 'Application package or data';
      case SafetyWarningLevel.temporaryNotice:
        return 'Temporary or empty file';
      case SafetyWarningLevel.none:
        return null;
    }
  }

  String? get warningBody {
    switch (this) {
      case SafetyWarningLevel.database:
        return 'Deleting database files can permanently remove app records or structured data.';
      case SafetyWarningLevel.backup:
        return 'Deleting backup files may remove your ability to recover older data.';
      case SafetyWarningLevel.appRelated:
        return 'Verify this package or app file is no longer needed before deleting it.';
      case SafetyWarningLevel.temporaryNotice:
        return 'Temporary or zero-byte files are not automatically assumed safe to delete.';
      case SafetyWarningLevel.none:
        return null;
    }
  }
}

enum FileSourceType {
  mediaStore,
  saf,
  directFile;

  static FileSourceType fromName(String value) {
    return FileSourceType.values.firstWhere(
      (e) => e.name == value,
      orElse: () => FileSourceType.directFile,
    );
  }
}

@immutable
class FileEntry {
  const FileEntry({
    required this.id,
    required this.uri,
    required this.physicalKey,
    required this.name,
    required this.extension,
    required this.parentPath,
    required this.parentName,
    required this.sizeBytes,
    required this.modifiedAt,
    required this.category,
    required this.previewCapability,
    required this.sourceType,
    this.isDirectory = false,
    this.isAccessible = true,
    this.isProtectedOrHighRisk = false,
    this.safetyWarning = SafetyWarningLevel.none,
    this.durationMs,
    this.mimeType,
    this.localPath,
    this.extraMeta,
    this.childCount,
    this.takenAt,
  });

  final String id;
  final String uri;
  final String physicalKey;
  final String name;
  final String extension;
  final String parentPath;
  final String parentName;
  final int sizeBytes;
  final DateTime modifiedAt;
  final FileCategory category;
  final PreviewCapability previewCapability;
  final FileSourceType sourceType;
  final bool isDirectory;
  final bool isAccessible;
  final bool isProtectedOrHighRisk;
  final SafetyWarningLevel safetyWarning;
  final int? durationMs;
  final String? mimeType;
  final String? localPath;
  final Map<String, String>? extraMeta;
  final int? childCount;

  /// When a photo or video was taken, if the phone knows. Only for showing
  /// and grouping: [modifiedAt] is what identifies a file.
  final DateTime? takenAt;

  /// When this was taken, or last changed if the phone does not know. A date
  /// in the future comes from a camera with a wrong clock.
  DateTime takenOrModified(DateTime now) {
    final taken = takenAt;
    return taken == null ||
            taken.millisecondsSinceEpoch <= 0 ||
            taken.isAfter(now)
        ? modifiedAt
        : taken;
  }

  /// What identifies this file across cleanups. Files opened by path and the
  /// same files in the media library share their [physicalKey].
  Set<String> get reviewKeys => {?uriKey, ?pathKey};

  /// The two [reviewKeys]. At least one is always there.
  String? get uriKey =>
      uri.startsWith('content://media/') || physicalKey.isEmpty ? uri : null;
  String? get pathKey => physicalKey.isEmpty ? null : physicalKey.toLowerCase();

  String get fullLocation =>
      parentPath.endsWith('/') ? '$parentPath$name' : '$parentPath/$name';

  String get displayExtension => extension.isEmpty
      ? (isDirectory ? 'FOLDER' : 'FILE')
      : extension.toUpperCase();

  bool get isTrashSupported {
    if (sourceType == FileSourceType.mediaStore) {
      return true;
    }
    if (sourceType == FileSourceType.directFile) {
      return category == FileCategory.images ||
          category == FileCategory.animatedImages ||
          category == FileCategory.videos ||
          category == FileCategory.audio;
    }
    return false;
  }

  /// The same file with other contents. [physicalKey] ends with the size, so
  /// it changes too.
  FileEntry edited({required int sizeBytes, required DateTime modifiedAt}) {
    final old = ':${this.sizeBytes}';
    return copyWith(
      sizeBytes: sizeBytes,
      modifiedAt: modifiedAt,
      physicalKey: physicalKey.endsWith(old)
          ? '${physicalKey.substring(0, physicalKey.length - old.length)}'
                ':$sizeBytes'
          : physicalKey,
    );
  }

  FileEntry copyWith({
    String? id,
    String? uri,
    String? physicalKey,
    String? name,
    String? extension,
    String? parentPath,
    String? parentName,
    int? sizeBytes,
    DateTime? modifiedAt,
    FileCategory? category,
    PreviewCapability? previewCapability,
    FileSourceType? sourceType,
    bool? isDirectory,
    bool? isAccessible,
    bool? isProtectedOrHighRisk,
    SafetyWarningLevel? safetyWarning,
    int? durationMs,
    String? mimeType,
    String? localPath,
    Map<String, String>? extraMeta,
    int? childCount,
    DateTime? takenAt,
  }) {
    return FileEntry(
      id: id ?? this.id,
      uri: uri ?? this.uri,
      physicalKey: physicalKey ?? this.physicalKey,
      name: name ?? this.name,
      extension: extension ?? this.extension,
      parentPath: parentPath ?? this.parentPath,
      parentName: parentName ?? this.parentName,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      modifiedAt: modifiedAt ?? this.modifiedAt,
      category: category ?? this.category,
      previewCapability: previewCapability ?? this.previewCapability,
      sourceType: sourceType ?? this.sourceType,
      isDirectory: isDirectory ?? this.isDirectory,
      isAccessible: isAccessible ?? this.isAccessible,
      isProtectedOrHighRisk:
          isProtectedOrHighRisk ?? this.isProtectedOrHighRisk,
      safetyWarning: safetyWarning ?? this.safetyWarning,
      durationMs: durationMs ?? this.durationMs,
      mimeType: mimeType ?? this.mimeType,
      localPath: localPath ?? this.localPath,
      extraMeta: extraMeta ?? this.extraMeta,
      childCount: childCount ?? this.childCount,
      takenAt: takenAt ?? this.takenAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'uri': uri,
    'physicalKey': physicalKey,
    'name': name,
    'extension': extension,
    'parentPath': parentPath,
    'parentName': parentName,
    'sizeBytes': sizeBytes,
    'modifiedAt': modifiedAt.millisecondsSinceEpoch,
    'category': category.name,
    'previewCapability': previewCapability.name,
    'sourceType': sourceType.name,
    'isDirectory': isDirectory,
    'isAccessible': isAccessible,
    'isProtectedOrHighRisk': isProtectedOrHighRisk,
    'safetyWarning': safetyWarning.name,
    'durationMs': durationMs,
    'mimeType': mimeType,
    'localPath': localPath,
    'extraMeta': extraMeta,
    'childCount': childCount,
    'takenAt': ?takenAt?.millisecondsSinceEpoch,
  };

  factory FileEntry.fromJson(Map<String, dynamic> json) {
    final rawMeta = json['extraMeta'];
    final takenAt = (json['takenAt'] as num?)?.toInt();
    return FileEntry(
      id: json['id'] as String,
      uri: json['uri'] as String,
      physicalKey: (json['physicalKey'] as String?) ?? (json['uri'] as String),
      name: json['name'] as String,
      extension: (json['extension'] as String?) ?? '',
      parentPath: (json['parentPath'] as String?) ?? '',
      parentName: (json['parentName'] as String?) ?? '',
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      modifiedAt: DateTime.fromMillisecondsSinceEpoch(
        (json['modifiedAt'] as num?)?.toInt() ?? 0,
      ),
      category: FileCategory.fromName((json['category'] as String?) ?? 'other'),
      previewCapability: PreviewCapability.fromName(
        (json['previewCapability'] as String?) ?? 'metadataCard',
      ),
      sourceType: FileSourceType.fromName(
        (json['sourceType'] as String?) ?? 'directFile',
      ),
      isDirectory: (json['isDirectory'] as bool?) ?? false,
      isAccessible: (json['isAccessible'] as bool?) ?? true,
      isProtectedOrHighRisk: (json['isProtectedOrHighRisk'] as bool?) ?? false,
      safetyWarning: SafetyWarningLevel.fromName(
        (json['safetyWarning'] as String?) ?? 'none',
      ),
      durationMs: (json['durationMs'] as num?)?.toInt(),
      mimeType: json['mimeType'] as String?,
      localPath: json['localPath'] as String?,
      extraMeta: rawMeta is Map
          ? rawMeta.map((k, v) => MapEntry(k.toString(), v.toString()))
          : null,
      childCount: (json['childCount'] as num?)?.toInt(),
      takenAt: takenAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(takenAt),
    );
  }
}

@immutable
class StorageLocation {
  const StorageLocation({
    required this.id,
    required this.label,
    required this.uri,
    required this.displayPath,
    required this.sourceType,
    this.isConnected = true,
    this.isWritable = true,
    this.itemCountHint,
  });

  final String id;
  final String label;
  final String uri;
  final String displayPath;
  final FileSourceType sourceType;
  final bool isConnected;
  final bool isWritable;
  final int? itemCountHint;

  StorageLocation copyWith({
    String? id,
    String? label,
    String? uri,
    String? displayPath,
    FileSourceType? sourceType,
    bool? isConnected,
    bool? isWritable,
    int? itemCountHint,
  }) {
    return StorageLocation(
      id: id ?? this.id,
      label: label ?? this.label,
      uri: uri ?? this.uri,
      displayPath: displayPath ?? this.displayPath,
      sourceType: sourceType ?? this.sourceType,
      isConnected: isConnected ?? this.isConnected,
      isWritable: isWritable ?? this.isWritable,
      itemCountHint: itemCountHint ?? this.itemCountHint,
    );
  }
}

String formatBytes(int bytes) {
  if (bytes < 0) return 'Unknown size';
  if (bytes == 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  double value = bytes.toDouble();
  int unitIndex = 0;
  while (value >= 1024 && unitIndex < units.length - 1) {
    value /= 1024;
    unitIndex++;
  }
  if (unitIndex == 0) return '$bytes B';
  return value >= 100
      ? '${value.toStringAsFixed(0)} ${units[unitIndex]}'
      : '${value.toStringAsFixed(1)} ${units[unitIndex]}';
}

/// A file that was renamed or moved: how it was, and how it is now.
typedef MovedFile = ({FileEntry from, FileEntry to});

/// "12,400"
String formatCount(int n) =>
    n.toString().replaceAllMapped(RegExp(r'(?<=\d)(?=(\d{3})+$)'), (_) => ',');

String formatDurationMs(int ms) {
  final totalSeconds = (ms / 1000).round();
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }
  return '$minutes:${seconds.toString().padLeft(2, '0')}';
}

String formatShortDate(DateTime dt) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final now = DateTime.now();
  if (dt.year == now.year && dt.month == now.month && dt.day == now.day) {
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return 'Today, $hh:$mm';
  }
  if (dt.year == now.year) {
    return '${months[dt.month - 1]} ${dt.day}';
  }
  return '${months[dt.month - 1]} ${dt.day}, ${dt.year}';
}
