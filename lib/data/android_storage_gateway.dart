import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/services.dart';

import '../domain/file_classifier.dart';
import '../domain/models/file_entry.dart';
import 'storage_gateway.dart';

class AndroidStorageGateway extends StorageGateway {
  static const MethodChannel _channel = MethodChannel('dev.whittle/storage');

  int _sdkInt = 0;

  @override
  int get sdkInt => _sdkInt;

  @override
  Future<void> initialize() async {
    try {
      _sdkInt = await _channel.invokeMethod<int>('sdkInt') ?? 0;
    } catch (_) {
      _sdkInt = 0;
    }
  }

  /// Android 11+ can trash/delete many media files behind one consent dialog,
  /// including plain-path media files resolved through MediaStore.
  @override
  bool usesMediaBatch(FileEntry file) =>
      _sdkInt >= 30 &&
      (file.uri.startsWith('content://media/') ||
          (file.sourceType == FileSourceType.directFile &&
              file.isTrashSupported));

  @override
  Future<MediaBatchResult> mediaBatch(
    MediaBatchOp op,
    List<String> uris,
  ) async {
    final map = await _channel.invokeMapMethod<String, dynamic>('mediaBatch', {
      'op': op.name,
      'uris': uris,
    });
    final raw = Map<String, dynamic>.from(
      (map?['outcomes'] as Map?) ?? const <String, dynamic>{},
    );
    return MediaBatchResult(
      consentGiven: (map?['consent'] as bool?) ?? false,
      outcomes: {
        for (final u in uris)
          u: _parseOp(
            raw[u] is Map ? Map<String, dynamic>.from(raw[u] as Map) : null,
          ),
      },
    );
  }

  @override
  Future<AccessStatus> getAccessStatus() async {
    final map = await _channel.invokeMapMethod<String, dynamic>(
      'getAccessStatus',
    );
    final hasMedia = (map?['hasMediaAccess'] as bool?) ?? false;
    final hasAllFiles = (map?['hasAllFilesAccess'] as bool?) ?? false;
    final rawLocs = (map?['locations'] as List<dynamic>?) ?? const [];
    final locations = rawLocs
        .whereType<Map>()
        .map((m) => _mapToLocation(Map<String, dynamic>.from(m)))
        .toList();
    return AccessStatus(
      hasMediaAccess: hasMedia,
      hasAllFilesAccess: hasAllFiles,
      locations: locations,
    );
  }

  @override
  Future<bool> requestMediaPermissions() async {
    final ok = await _channel.invokeMethod<bool>('requestMediaPermissions');
    return ok ?? false;
  }

  @override
  Future<bool> requestAllFilesAccess() async {
    final ok = await _channel.invokeMethod<bool>('requestAllFilesAccess');
    return ok ?? false;
  }

  @override
  Future<FileOperationResult> recreateFolder(String pathOrUri) async {
    final map = await _channel.invokeMapMethod<String, dynamic>(
      'recreateFolder',
      {'uri': pathOrUri},
    );
    return _parseOp(map);
  }

  @override
  Future<Map<String, ({int totalBytes, int itemCount})>> measureFolderSizes(
    List<String> folderPaths,
  ) async {
    if (folderPaths.isEmpty) return const {};
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'measureFolderSizes',
        {'paths': folderPaths},
      );
      if (raw == null) return const {};
      final out = <String, ({int totalBytes, int itemCount})>{};
      raw.forEach((key, value) {
        if (value is Map) {
          final bytes = (value['totalBytes'] as num?)?.toInt() ?? 0;
          final count = (value['itemCount'] as num?)?.toInt() ?? 0;
          out[key] = (totalBytes: bytes, itemCount: count);
        }
      });
      return out;
    } catch (_) {
      return const {};
    }
  }

  @override
  Future<void> cancelFolderSizeMeasurement() async {
    try {
      await _channel.invokeMethod<void>('cancelFolderSizes');
    } catch (_) {}
  }

  @override
  Future<StorageLocation?> pickFolderTree() async {
    final map = await _channel.invokeMapMethod<String, dynamic>(
      'pickFolderTree',
    );
    if (map == null) return null;
    return _mapToLocation(map);
  }

  @override
  Future<void> releaseFolderTree(String uri) async {
    await _channel.invokeMethod<void>('releaseFolderTree', {'uri': uri});
  }

  @override
  Future<List<StorageLocation>> listAccessibleLocations() async {
    final status = await getAccessStatus();
    return status.locations;
  }

  @override
  Future<List<FileEntry>> listDirectory(
    String directoryUri, {
    bool recursive = false,
    bool excludeProtected = true,
  }) async {
    final raw = await _channel.invokeListMethod<dynamic>('listDirectory', {
      'uri': directoryUri,
      'recursive': recursive,
    });
    return _parsePage(
      raw ?? const [],
      known: const {},
      excludeProtected: excludeProtected,
      supportsAvif: _sdkInt >= 31,
    );
  }

  @override
  Future<List<FileEntry>> entriesIn(
    String folderUri,
    Iterable<({String? uri, String? name})> files,
  ) async {
    final raw = await _channel.invokeListMethod<dynamic>('entriesIn', {
      'folder': folderUri,
      'files': [
        for (final f in files) {'uri': f.uri, 'name': f.name},
      ],
    });
    return _parsePage(
      raw ?? const [],
      known: const {},
      excludeProtected: false,
      supportsAvif: _sdkInt >= 31,
    );
  }

  @override
  Future<List<FileEntry>> listAllAccessibleFiles({
    bool excludeProtected = true,
  }) async {
    return [
      await for (final page in _scan(excludeProtected: excludeProtected))
        ...page,
    ];
  }

  @override
  Stream<List<FileEntry>> scanFiles({
    Future<Map<String, FileEntry>> Function(List<String> uris)? savedFiles,
  }) => _scan(excludeProtected: true, savedFiles: savedFiles);

  Stream<List<FileEntry>> _scan({
    required bool excludeProtected,
    Future<Map<String, FileEntry>> Function(List<String> uris)? savedFiles,
  }) async* {
    final scan = await _channel.invokeMethod<int>('startScan');
    try {
      while (true) {
        final raw = await _channel.invokeListMethod<dynamic>('nextScanPage', {
          'scan': scan,
        });
        if (raw == null) return;
        final known = await _addHeaders(raw, savedFiles);
        yield await _parsePage(
          raw,
          known: known,
          excludeProtected: excludeProtected,
          supportsAvif: _sdkInt >= 31,
        );
      }
    } finally {
      await _channel.invokeMethod<void>('endScan', {'scan': scan});
    }
  }

  /// A `.ts` or `.webp` file needs its first bytes to tell what it is. Reads
  /// them only for new and changed files, and returns the saved entries of
  /// the others.
  Future<Map<String, FileEntry>> _addHeaders(
    List<dynamic> raw,
    Future<Map<String, FileEntry>> Function(List<String> uris)? savedFiles,
  ) async {
    final byUri = <String, Map<dynamic, dynamic>>{
      for (final m in raw.whereType<Map<dynamic, dynamic>>())
        if (_needsHeader(m['name'] as String? ?? '')) m['uri'] as String: m,
    };
    if (byUri.isEmpty) return const {};
    final known = <String, FileEntry>{
      ...?await savedFiles?.call(byUri.keys.toList()),
    };
    known.removeWhere((uri, f) {
      final m = byUri[uri]!;
      return f.name != m['name'] ||
          f.sizeBytes != m['sizeBytes'] ||
          f.modifiedAt.millisecondsSinceEpoch != m['modifiedAt'];
    });
    final unread = [
      for (final uri in byUri.keys)
        if (!known.containsKey(uri)) uri,
    ];
    if (unread.isEmpty) return known;
    final headers = await _channel.invokeListMethod<Uint8List?>('readHeaders', {
      'uris': unread,
    });
    for (final (i, uri) in unread.indexed) {
      byUri[uri]!['headerBytes'] = headers?[i];
    }
    return known;
  }

  static bool _needsHeader(String name) {
    final lower = name.toLowerCase();
    return lower.endsWith('.ts') || lower.endsWith('.webp');
  }

  /// Parses a page in another isolate, unless it is too small to matter.
  static Future<List<FileEntry>> _parsePage(
    List<dynamic> raw, {
    required Map<String, FileEntry> known,
    required bool excludeProtected,
    required bool supportsAvif,
  }) async {
    List<FileEntry> parse() => _parseEntries(
      raw,
      known: known,
      excludeProtected: excludeProtected,
      supportsAvif: supportsAvif,
    );
    return raw.length < 100 ? parse() : await Isolate.run(parse);
  }

  static List<FileEntry> _parseEntries(
    List<dynamic> raw, {
    required bool excludeProtected,
    required bool supportsAvif,
    Map<String, FileEntry> known = const {},
  }) {
    final entries = <FileEntry>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final m = Map<String, dynamic>.from(item);
      final name = (m['name'] as String?) ?? 'Unnamed';
      final parentPath = (m['parentPath'] as String?) ?? '';
      final fullPath = '$parentPath/$name';
      final isProtected = FileClassifier.isProtectedOrHighRiskPath(fullPath);
      if (excludeProtected && isProtected) continue;

      final isDir = (m['isDirectory'] as bool?) ?? false;
      final sizeBytes = (m['sizeBytes'] as num?)?.toInt() ?? 0;
      final header = m['headerBytes'] as Uint8List?;
      final mime = m['mimeType'] as String?;

      final saved = known[m['uri']];
      final classification = isDir
          ? const ClassificationResult(
              category: FileCategory.other,
              previewCapability: PreviewCapability.metadataCard,
              safetyWarning: SafetyWarningLevel.none,
              extension: '',
            )
          : saved != null
          ? ClassificationResult(
              category: saved.category,
              previewCapability: saved.previewCapability,
              safetyWarning: saved.safetyWarning,
              extension: saved.extension,
            )
          : FileClassifier.classify(
              filename: name,
              sizeBytes: sizeBytes,
              parentPath: parentPath,
              headerBytes: header,
              mimeType: mime,
              supportsAvif: supportsAvif,
            );

      final takenAt = (m['takenAt'] as num?)?.toInt() ?? 0;
      Map<String, String>? extraMeta;
      final rawMeta = m['extraMeta'];
      if (rawMeta is Map) {
        extraMeta = {
          for (final entry in rawMeta.entries)
            if (entry.key != null && entry.value != null)
              entry.key.toString(): entry.value.toString(),
        };
        if (extraMeta.isEmpty) extraMeta = null;
      }

      entries.add(
        FileEntry(
          id: (m['id'] as String?) ?? (m['uri'] as String),
          uri: m['uri'] as String,
          physicalKey: (m['physicalKey'] as String?) ?? (m['uri'] as String),
          name: name,
          extension: classification.extension,
          parentPath: parentPath,
          parentName: (m['parentName'] as String?) ?? '',
          sizeBytes: sizeBytes,
          modifiedAt: DateTime.fromMillisecondsSinceEpoch(
            (m['modifiedAt'] as num?)?.toInt() ?? 0,
          ),
          category: classification.category,
          previewCapability: classification.previewCapability,
          sourceType: FileSourceType.fromName(
            (m['sourceType'] as String?) ?? 'saf',
          ),
          isDirectory: isDir,
          isAccessible: (m['isAccessible'] as bool?) ?? true,
          isProtectedOrHighRisk: isProtected,
          safetyWarning: classification.safetyWarning,
          durationMs: (m['durationMs'] as num?)?.toInt(),
          mimeType: mime,
          localPath: m['localPath'] as String?,
          extraMeta: extraMeta,
          childCount: (m['childCount'] as num?)?.toInt(),
          takenAt: takenAt > 0
              ? DateTime.fromMillisecondsSinceEpoch(takenAt)
              : null,
        ),
      );
    }
    return entries;
  }

  StorageLocation _mapToLocation(Map<String, dynamic> m) {
    return StorageLocation(
      id: (m['id'] as String?) ?? (m['uri'] as String),
      label: (m['label'] as String?) ?? 'Folder',
      uri: m['uri'] as String,
      displayPath: (m['displayPath'] as String?) ?? (m['uri'] as String),
      sourceType: FileSourceType.fromName(
        (m['sourceType'] as String?) ?? 'saf',
      ),
      isConnected: (m['isConnected'] as bool?) ?? true,
      isWritable: (m['isWritable'] as bool?) ?? false,
    );
  }

  @override
  Future<Uint8List?> getThumbnail(
    FileEntry file, {
    int maxWidth = 360,
    int maxHeight = 360,
  }) async {
    return _channel.invokeMethod<Uint8List>('getThumbnail', {
      'uri': file.uri,
      'isVideo': file.category == FileCategory.videos,
      'maxWidth': maxWidth,
      'maxHeight': maxHeight,
    });
  }

  @override
  Future<FileMetadata> loadFileMetadata(FileEntry file) async {
    if (file.durationMs != null &&
        (file.category != FileCategory.appPackages || file.extraMeta != null)) {
      return FileMetadata(
        durationMs: file.durationMs,
        extraMeta: file.extraMeta,
      );
    }
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>(
        'getFileMetadata',
        {'uri': file.uri, 'name': file.name, 'mimeType': file.mimeType},
      );
      if (map == null) {
        return FileMetadata(
          durationMs: file.durationMs,
          extraMeta: file.extraMeta,
        );
      }
      final durationMs =
          (map['durationMs'] as num?)?.toInt() ?? file.durationMs;
      Map<String, String>? extraMeta = file.extraMeta;
      final rawMeta = map['extraMeta'];
      if (rawMeta is Map) {
        final parsed = {
          for (final e in rawMeta.entries)
            if (e.key != null && e.value != null)
              e.key.toString(): e.value.toString(),
        };
        if (parsed.isNotEmpty) extraMeta = parsed;
      }
      return FileMetadata(durationMs: durationMs, extraMeta: extraMeta);
    } catch (_) {
      return FileMetadata(
        durationMs: file.durationMs,
        extraMeta: file.extraMeta,
      );
    }
  }

  @override
  Future<Uint8List?> readImageBytes(FileEntry file) async {
    return _channel.invokeMethod<Uint8List>('readFullImage', {'uri': file.uri});
  }

  @override
  Future<TextExcerptPage> readTextExcerpt(
    FileEntry file, {
    int offset = 0,
    int maxBytes = 24576,
  }) async {
    final bytes = await readByteRange(file, offset: offset, length: maxBytes);
    if (bytes == null || bytes.isEmpty) {
      return TextExcerptPage(
        text: '',
        nextOffset: offset,
        hasMore: false,
        totalBytes: file.sizeBytes,
      );
    }
    final decoded = utf8.decode(bytes, allowMalformed: true);
    final nextOffset = offset + bytes.length;
    return TextExcerptPage(
      text: decoded,
      nextOffset: nextOffset,
      hasMore: nextOffset < file.sizeBytes,
      totalBytes: file.sizeBytes,
    );
  }

  @override
  Future<String?> sha256Of(FileEntry file) async {
    try {
      return await _channel.invokeMethod<String>('sha256', {'uri': file.uri});
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<bool> sameBytes(FileEntry a, FileEntry b) async {
    if (a.sizeBytes != b.sizeBytes) return false;
    try {
      return await _channel.invokeMethod<bool>('sameBytes', {
            'a': a.uri,
            'b': b.uri,
          }) ??
          false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<Uint8List?> readByteRange(
    FileEntry file, {
    required int offset,
    required int length,
  }) async {
    return _channel.invokeMethod<Uint8List>('readBytes', {
      'uri': file.uri,
      'offset': offset,
      'length': length,
    });
  }

  @override
  Future<IdentityCheckResult> verifyFileIdentity(FileEntry file) async {
    final map = await _channel.invokeMapMethod<String, dynamic>(
      'verifyFileIdentity',
      {
        'uri': file.uri,
        'sizeBytes': file.sizeBytes,
        'modifiedAt': file.modifiedAt.millisecondsSinceEpoch,
        'expectedName': file.name,
        'expectedParentPath': file.parentPath,
      },
    );
    final stateName = (map?['state'] as String?) ?? 'unavailable';
    final reason = map?['reason'] as String?;
    switch (stateName) {
      case 'verified':
        return const IdentityCheckResult(state: IdentityState.verified);
      case 'relocated':
        final newName = (map?['name'] as String?) ?? file.name;
        final newParentPath =
            (map?['parentPath'] as String?) ?? file.parentPath;
        final newParentName =
            (map?['parentName'] as String?) ?? file.parentName;
        return IdentityCheckResult(
          state: IdentityState.relocated,
          refreshedFile: file.copyWith(
            name: newName,
            parentPath: newParentPath,
            parentName: newParentName,
            physicalKey: file.physicalKey.isEmpty
                ? null
                : '${file.physicalKey.split('/').first}/'
                          '$newParentPath/$newName:${file.sizeBytes}'
                      .toLowerCase(),
          ),
        );
      case 'changed':
        return IdentityCheckResult(
          state: IdentityState.changed,
          refreshedFile: file.edited(
            sizeBytes: (map?['sizeBytes'] as num?)?.toInt() ?? file.sizeBytes,
            modifiedAt: switch ((map?['modifiedAt'] as num?)?.toInt()) {
              final int at when at > 0 => DateTime.fromMillisecondsSinceEpoch(
                at,
              ),
              _ => file.modifiedAt,
            },
          ),
        );
      case 'accessLost':
        return IdentityCheckResult(
          state: IdentityState.accessLost,
          reason: reason ?? 'Permission was lost.',
        );
      default:
        return IdentityCheckResult(
          state: IdentityState.unavailable,
          reason: reason ?? 'File unavailable.',
        );
    }
  }

  @override
  Future<Set<String>> missingFiles(List<FileEntry> files) async {
    final uris = await _channel.invokeListMethod<String>('missingFiles', {
      'files': [
        for (final f in files) {'uri': f.uri, 'physicalKey': f.physicalKey},
      ],
    });
    return {...?uris};
  }

  @override
  Future<bool> checkDestinationAvailable(String destinationUri) async {
    final ok = await _channel.invokeMethod<bool>('checkDestinationAvailable', {
      'uri': destinationUri,
    });
    return ok ?? false;
  }

  @override
  Future<FileOperationResult> createFolder(
    String parentUri,
    String folderName,
  ) async {
    final map = await _channel.invokeMapMethod<String, dynamic>(
      'createFolder',
      {'parentUri': parentUri, 'name': folderName},
    );
    return _parseOp(map);
  }

  @override
  Future<FileOperationResult> renameEntry(
    FileEntry entry,
    String newName,
  ) async {
    final map = await _channel.invokeMapMethod<String, dynamic>('renameEntry', {
      'uri': entry.uri,
      'newName': newName,
    });
    return _parseOp(map);
  }

  @override
  Future<FileOperationResult> copyEntry(
    FileEntry source,
    String destinationFolderUri, {
    ConflictStrategy conflict = ConflictStrategy.ask,
  }) async {
    final map = await _channel.invokeMapMethod<String, dynamic>('copyEntry', {
      'sourceUri': source.uri,
      'destinationUri': destinationFolderUri,
      'conflict': conflict.name,
    });
    return _parseOp(map);
  }

  @override
  Future<FileOperationResult> moveEntry(
    FileEntry source,
    String destinationFolderUri, {
    ConflictStrategy conflict = ConflictStrategy.ask,
  }) async {
    final map = await _channel.invokeMapMethod<String, dynamic>('moveEntry', {
      'sourceUri': source.uri,
      'destinationUri': destinationFolderUri,
      'conflict': conflict.name,
    });
    return _parseOp(map);
  }

  @override
  Future<FileOperationResult> trashEntry(FileEntry entry) async {
    final map = await _channel.invokeMapMethod<String, dynamic>('trashEntry', {
      'uri': entry.uri,
    });
    return _parseOp(map);
  }

  @override
  Future<FileOperationResult> deleteEntryPermanently(FileEntry entry) async {
    final map = await _channel.invokeMapMethod<String, dynamic>(
      'deleteEntryPermanently',
      {'uri': entry.uri},
    );
    return _parseOp(map);
  }

  @override
  Future<bool> openWith(FileEntry entry) async {
    final ok = await _channel.invokeMethod<bool>('openWith', {
      'uri': entry.uri,
      'mimeType': entry.mimeType,
    });
    return ok ?? false;
  }

  FileOperationResult _parseOp(Map<String, dynamic>? map) {
    final outcomeName = (map?['outcome'] as String?) ?? 'failed';
    final outcome = FileOpOutcome.values.firstWhere(
      (e) => e.name == outcomeName,
      orElse: () => FileOpOutcome.failed,
    );
    return FileOperationResult(
      outcome: outcome,
      message: map?['message'] as String?,
      resultUri: map?['resultUri'] as String?,
      resultName: map?['resultName'] as String?,
    );
  }
}
