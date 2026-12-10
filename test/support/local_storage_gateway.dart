import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:whittle/data/storage_gateway.dart';
import 'package:whittle/domain/file_classifier.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/state/whittle_app_state.dart';

import 'test_media.dart';

/// Test-only local filesystem gateway with generated PNGs, an animated GIF,
/// text/code/CSV/SRT documents, exact duplicates across folders, and a local
/// Trash directory for unit and widget tests.
class LocalTestStorageGateway extends StorageGateway {
  LocalTestStorageGateway({Directory? customRoot, bool? compact})
    : _rootOverride = customRoot,
      compact = compact ?? true;

  final Directory? _rootOverride;

  /// Small images and no size padding (tests).
  final bool compact;
  late Directory _rootDir;
  late Directory _trashDir;
  bool _initialized = false;

  String get rootPath => _rootDir.path;

  @override
  Future<void> initialize() async {
    if (_initialized) return;
    if (_rootOverride != null) {
      _rootDir = _rootOverride;
    } else {
      _rootDir = await Directory.systemTemp.createTemp('whittle_test_storage_');
    }
    _trashDir = Directory(p.join(_rootDir.path, '.whittle_trash'));
    final marker = File(p.join(_rootDir.path, '.whittle_seed'));
    final current =
        await marker.exists() &&
        (await marker.readAsString()).trim() == '$_seedVersion';
    if (!current) {
      if (await _rootDir.exists()) await _rootDir.delete(recursive: true);
      await _rootDir.create(recursive: true);
      await _seedFixtureFiles();
    }
    if (!await _trashDir.exists()) {
      await _trashDir.create(recursive: true);
    }
    _initialized = true;
  }

  static const _seedVersion = 2;

  Future<void> _seedFixtureFiles() async {
    final full = !compact;
    final images = await Isolate.run(() => _renderSamples(full: full));

    final now = DateTime.now();
    const mb = 1024 * 1024;

    // Empty folders the sample Quick Move destinations point at.
    for (final name in [
      'Receipts',
      'Study Notes',
      'Archive',
      'Reference',
      'Finished',
      'Reactions',
    ]) {
      await Directory(p.join(_rootDir.path, name)).create(recursive: true);
    }

    Future<void> write(
      String folder,
      String name,
      List<int> bytes,
      Duration age, {
      int? padTo,
    }) async {
      final d = Directory(p.join(_rootDir.path, folder));
      await d.create(recursive: true);
      final f = File(p.join(d.path, name));
      await f.writeAsBytes(bytes, flush: true);
      if (padTo != null && full) await SampleMedia.padTo(f, padTo);
      await f.setLastModified(now.subtract(age));
    }

    Future<void> text(String folder, String name, String body, Duration age) =>
        write(folder, name, utf8.encode(body), age);

    Future<void> poster(String videoName, Uint8List png) async {
      final d = Directory(p.join(_rootDir.path, '.whittle_posters'));
      await d.create(recursive: true);
      await File(p.join(d.path, '$videoName.png')).writeAsBytes(png);
    }

    // Screenshots: the classic "only useful for a day" pile.
    await write(
      'Screenshots',
      'Class_Schedule_Fall.png',
      images['schedule']!,
      const Duration(hours: 3),
    );
    await write(
      'Screenshots',
      'Screenshot_20261205_Chat.png',
      images['chat']!,
      const Duration(days: 1),
    );
    await write(
      'Screenshots',
      'Receipt_Coffee_Nov.png',
      images['receipt']!,
      const Duration(days: 6),
    );
    await write(
      'Screenshots',
      'Screenshot_DarkMode_Settings.png',
      images['settings']!,
      const Duration(days: 9),
    );
    await write(
      'Screenshots',
      'Screenshot_20261021_Directions.png',
      images['map']!,
      const Duration(days: 46),
    );
    await write(
      'Screenshots',
      'UI_Motion_Loop.gif',
      _buildSampleAnimatedGif(),
      const Duration(days: 4),
    );

    // Camera, with an exact copy under a different name.
    await write(
      'Camera',
      'IMG_20261118_Sunset.png',
      images['sunset']!,
      const Duration(days: 18),
    );
    await write(
      'Camera',
      'IMG_20261118_Sunset_Copy.png',
      images['sunset']!,
      const Duration(days: 18),
    );
    await write(
      'Camera',
      'IMG_20261112_Trail.png',
      images['trail']!,
      const Duration(days: 24),
    );
    await write(
      'Camera',
      'IMG_20261030_Lake.png',
      images['lake']!,
      const Duration(days: 37),
    );
    await write(
      'Camera',
      'IMG_20260702_Ridge.png',
      images['ridge']!,
      const Duration(days: 157),
    );
    await write(
      'Camera',
      'VID_20261101_Concert.mp4',
      _mp4Header,
      const Duration(days: 35),
      padTo: 284 * mb,
    );
    await poster('VID_20261101_Concert.mp4', images['concert']!);

    // Downloads: a copy of the schedule, installers, a big old archive.
    await write(
      'Downloads',
      'schedule_export_final.png',
      images['schedule']!,
      const Duration(days: 1),
    );
    await text(
      'Downloads',
      'expenses_2026.csv',
      'date,category,merchant,amount\n'
          '2026-11-01,Coffee,Corner Cafe,5.75\n'
          '2026-11-04,Books,Campus Store,42.00\n'
          '2026-11-10,Transit,Metro Pass,28.50\n'
          '2026-11-18,Groceries,Market,64.20\n',
      const Duration(days: 3),
    );
    await text(
      'Downloads',
      'lecture_07_subtitles.srt',
      '1\n00:00:01,000 --> 00:00:04,500\nWelcome back to Interaction Design.\n\n'
          '2\n00:00:05,000 --> 00:00:09,200\nToday: spring physics and gestures.\n',
      const Duration(days: 12),
    );
    await write(
      'Downloads',
      'Lecture_07_Recording.mp4',
      _mp4Header,
      const Duration(days: 210),
      padTo: 512 * mb,
    );
    await poster('Lecture_07_Recording.mp4', images['lecture']!);
    await write(
      'Downloads',
      'course_slides_pack.zip',
      utf8.encode('PK\x03\x04whittle-sample-archive'),
      const Duration(days: 200),
      padTo: 146 * mb,
    );
    await write(
      'Downloads',
      'old_installer_v2.apk',
      utf8.encode('PK\x03\x04whittle-sample-apk'),
      const Duration(days: 240),
      padTo: 87 * mb,
    );
    await write(
      'Downloads',
      'photo_editor_3.1.apk',
      utf8.encode('PK\x03\x04whittle-sample-apk-2'),
      const Duration(days: 20),
      padTo: 64 * mb,
    );
    await write(
      'Downloads',
      'empty_scratch.tmp',
      const [],
      const Duration(days: 100),
    );

    // Documents.
    await text(
      'Documents',
      'Reading_Notes.md',
      '# Design Engineering Notes\n\n'
          '- Favor strong ease-out curves.\n'
          '- Keep UI transitions under 300ms.\n'
          '- Add subtle press feedback on buttons.\n',
      const Duration(days: 1),
    );
    await text(
      'Documents',
      'spring_curve.ts',
      'export const swipeSpring = { stiffness: 360, damping: 28, mass: 1 };\n',
      const Duration(days: 6),
    );
    await write(
      'Documents',
      'Syllabus_CS304.pdf',
      utf8.encode('%PDF-1.4\n% Whittle sample PDF\n'),
      const Duration(days: 22),
      padTo: 2 * mb,
    );

    // Backups: these trigger the "this may matter" warning.
    await write(
      'Backups',
      'messages_local.sqlite',
      utf8.encode('SQLite format 3\x00whittle-sample-db'),
      const Duration(days: 35),
      padTo: 18 * mb,
    );
    await write(
      'Backups',
      'contacts_2026_10.bak',
      utf8.encode('WHITTLE_BACKUP_HEADER_V1'),
      const Duration(days: 40),
    );

    await File(p.join(_rootDir.path, '.whittle_seed'))
        .writeAsString('$_seedVersion');
  }

  static const List<int> _mp4Header = [
    0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70, 0x6D, 0x70, 0x34, 0x32, //
    0, 0, 0, 0, 0x6D, 0x70, 0x34, 0x32, 0x69, 0x73, 0x6F, 0x6D,
  ];

  /// Runs in a background isolate: draws every sample image.
  static Map<String, Uint8List> _renderSamples({required bool full}) {
    // Tests use small images; the app uses phone-sized ones.
    final shotW = full ? 720 : 90;
    final shotH = full ? 1600 : 200;
    final photoW = full ? 1200 : 120;
    final photoH = full ? 900 : 90;
    ScreenSpec shot(ScreenKind k, int seed, {bool dark = false, int? accent}) =>
        ScreenSpec(
          kind: k,
          seed: seed,
          dark: dark,
          accent: accent ?? 0xFF2F6FDE,
          width: shotW,
          height: shotH,
        );
    LandscapeSpec land(
      int seed,
      int top,
      int bottom,
      int sun,
      List<int> ridges,
      int ground, {
      double sunX = 0.7,
      double sunY = 0.75,
      bool lake = false,
      bool trees = false,
    }) => LandscapeSpec(
      seed: seed,
      skyTop: top,
      skyBottom: bottom,
      sun: sun,
      ridges: ridges,
      ground: ground,
      sunX: sunX,
      sunY: sunY,
      lake: lake,
      trees: trees,
      width: photoW,
      height: photoH,
    );
    return {
      'schedule': SampleMedia.screenshot(shot(ScreenKind.schedule, 4)),
      'chat': SampleMedia.screenshot(shot(ScreenKind.chat, 3)),
      'receipt': SampleMedia.screenshot(shot(ScreenKind.receipt, 5)),
      'settings': SampleMedia.screenshot(
        shot(ScreenKind.settings, 6, dark: true),
      ),
      'map': SampleMedia.screenshot(
        shot(ScreenKind.map, 7, accent: 0xFFE0703A),
      ),
      'sunset': SampleMedia.landscape(
        land(
          1,
          0xFF2B3A67,
          0xFFF6A15B,
          0xFFFFE2A8,
          const [0xFF6B4E71, 0xFF3E2C4A, 0xFF1E1526],
          0xFF1E1526,
          sunY: 0.6,
          lake: true,
        ),
      ),
      'trail': SampleMedia.landscape(
        land(
          2,
          0xFF7DB4E6,
          0xFFDCEBF5,
          0xFFFFFFFF,
          const [0xFF7A9BB0, 0xFF4F7A5A, 0xFF2F5A3A],
          0xFF3F6B3A,
          sunX: 0.2,
          sunY: 0.3,
          trees: true,
        ),
      ),
      'lake': SampleMedia.landscape(
        land(
          8,
          0xFF9CC3D9,
          0xFFF3E6D3,
          0xFFFFF4DD,
          const [0xFFA7B7C4, 0xFF7E93A6],
          0xFF5D7488,
          sunX: 0.35,
          sunY: 0.55,
          lake: true,
        ),
      ),
      'ridge': SampleMedia.landscape(
        land(
          9,
          0xFF3D5A80,
          0xFFE0C9A6,
          0xFFFFD58A,
          const [0xFF98A6B5, 0xFF6C7A89, 0xFF46505C, 0xFF2A3038],
          0xFF2A3038,
          sunX: 0.5,
          sunY: 0.9,
        ),
      ),
      'concert': SampleMedia.landscape(
        land(
          10,
          0xFF0B0B1A,
          0xFF3A1550,
          0xFFFF5AA5,
          const [0xFF201030, 0xFF0D0716],
          0xFF0D0716,
          sunX: 0.5,
          sunY: 0.45,
        ),
      ),
      'lecture': SampleMedia.screenshot(
        ScreenSpec(
          kind: ScreenKind.settings,
          seed: 11,
          width: photoW,
          height: photoH,
        ),
      ),
    };
  }

  /// Valid minimal 2-frame looping GIF89a (blue ↔ green pulse).
  static Uint8List _buildSampleAnimatedGif() {
    return Uint8List.fromList(const [
      // Header GIF89a
      0x47, 0x49, 0x46, 0x38, 0x39, 0x61,
      // Logical Screen Descriptor 4x4
      0x04, 0x00, 0x04, 0x00, 0x80, 0x00, 0x00,
      // Global Color Table: index 0 = #007AFF, index 1 = #30D158
      0x00, 0x7A, 0xFF, 0x30, 0xD1, 0x58,
      // NETSCAPE2.0 loop extension
      0x21, 0xFF, 0x0B,
      0x4E, 0x45, 0x54, 0x53, 0x43, 0x41, 0x50, 0x45, 0x32, 0x2E, 0x30,
      0x03, 0x01, 0x00, 0x00, 0x00,
      // Frame 1 (delay 600ms)
      0x21, 0xF9, 0x04, 0x04, 0x3C, 0x00, 0x00, 0x00,
      0x2C, 0x00, 0x00, 0x00, 0x00, 0x04, 0x00, 0x04, 0x00, 0x00,
      0x02, 0x04, 0x84, 0x8F, 0xA9, 0x05, 0x00,
      // Frame 2 (delay 600ms)
      0x21, 0xF9, 0x04, 0x04, 0x3C, 0x00, 0x00, 0x00,
      0x2C, 0x00, 0x00, 0x00, 0x00, 0x04, 0x00, 0x04, 0x00, 0x00,
      0x02, 0x04, 0x8C, 0x8F, 0xA9, 0x05, 0x00,
      // Trailer
      0x3B,
    ]);
  }

  String _relativeDisplayPath(String fullPath) {
    final rel = p.relative(fullPath, from: _rootDir.path).replaceAll('\\', '/');
    if (rel == '.' || rel.isEmpty) return 'Internal Storage';
    return 'Internal Storage/$rel';
  }

  Future<FileEntry> _toEntry(FileSystemEntity entity) async {
    final stat = await entity.stat();
    final isDir = stat.type == FileSystemEntityType.directory;
    final name = p.basename(entity.path);
    final parentFull = p.dirname(entity.path);
    final parentDisplay = _relativeDisplayPath(parentFull);
    final parentName = parentDisplay.split('/').last;

    if (isDir) {
      int? childCount;
      try {
        childCount = await Directory(entity.path)
            .list()
            .where((e) => !p.basename(e.path).startsWith('.'))
            .length;
      } catch (_) {}
      return FileEntry(
        id: entity.path,
        uri: entity.path,
        physicalKey: entity.path.toLowerCase(),
        name: name,
        extension: '',
        parentPath: parentDisplay,
        parentName: parentName,
        sizeBytes: 0,
        modifiedAt: stat.modified,
        category: FileCategory.other,
        previewCapability: PreviewCapability.metadataCard,
        sourceType: FileSourceType.directFile,
        isDirectory: true,
        localPath: entity.path,
        childCount: childCount,
      );
    }

    Uint8List? header;
    final ext = FileClassifier.extractExtension(name);
    if ((ext == 'ts' || ext == 'webp') && stat.size > 0) {
      header = await _readRangeFromFile(File(entity.path), 0, 400);
    }

    final classified = FileClassifier.classify(
      filename: name,
      sizeBytes: stat.size,
      parentPath: parentDisplay,
      headerBytes: header,
    );

    return FileEntry(
      id: entity.path,
      uri: entity.path,
      physicalKey: File(entity.path).absolute.path.toLowerCase(),
      name: name,
      extension: classified.extension,
      parentPath: parentDisplay,
      parentName: parentName,
      sizeBytes: stat.size,
      modifiedAt: stat.modified,
      category: classified.category,
      previewCapability: classified.previewCapability,
      sourceType: FileSourceType.directFile,
      isDirectory: false,
      safetyWarning: classified.safetyWarning,
      localPath: entity.path,
    );
  }

  @override
  String get internalStorageRoot => _rootDir.path;

  @override
  Future<Map<String, ({int totalBytes, int itemCount})>> measureFolderSizes(
    List<String> folderPaths,
  ) async {
    final out = <String, ({int totalBytes, int itemCount})>{};
    for (final folderPath in folderPaths) {
      final dir = Directory(folderPath);
      if (!await dir.exists()) continue;
      var bytes = 0;
      var count = 0;
      try {
        await for (final entity in dir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (p.basename(entity.path).startsWith('.')) continue;
          if (entity is File) {
            count++;
            final sz = await entity.length();
            if (sz > 0) bytes += sz;
          }
        }
      } catch (_) {}
      out[folderPath] = (totalBytes: bytes, itemCount: count);
    }
    return out;
  }

  @override
  Future<AccessStatus> getAccessStatus() async {
    await initialize();
    final locs = await listAccessibleLocations();
    return AccessStatus(
      hasMediaAccess: true,
      hasAllFilesAccess: true,
      locations: locs,
    );
  }

  @override
  Future<bool> requestMediaPermissions() async {
    await initialize();
    return true;
  }

  @override
  Future<bool> requestAllFilesAccess() async {
    await initialize();
    return true;
  }

  @override
  Future<FileOperationResult> recreateFolder(String pathOrUri) async {
    try {
      final dir = Directory(pathOrUri);
      await dir.create(recursive: true);
      return FileOperationResult(
        outcome: FileOpOutcome.succeeded,
        resultUri: dir.path,
        resultName: p.basename(dir.path),
      );
    } catch (e) {
      return FileOperationResult(
        outcome: FileOpOutcome.failed,
        message: 'Could not recreate folder: $e',
      );
    }
  }

  @override
  Future<StorageLocation?> pickFolderTree() async {
    await initialize();
    final newFolder = Directory(
      p.join(
        _rootDir.path,
        'Folder_${DateTime.now().millisecondsSinceEpoch % 1000}',
      ),
    );
    await newFolder.create(recursive: true);
    return StorageLocation(
      id: newFolder.path,
      label: p.basename(newFolder.path),
      uri: newFolder.path,
      displayPath: _relativeDisplayPath(newFolder.path),
      sourceType: FileSourceType.directFile,
      isConnected: true,
      isWritable: true,
    );
  }

  @override
  Future<void> releaseFolderTree(String uri) async {}

  @override
  Future<List<StorageLocation>> listAccessibleLocations() async {
    await initialize();
    final entries = await _rootDir.list().toList();
    final dirs =
        entries
            .whereType<Directory>()
            .where((d) => !p.basename(d.path).startsWith('.'))
            .toList()
          ..sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));

    final locs = <StorageLocation>[
      StorageLocation(
        id: _rootDir.path,
        label: 'Internal Storage',
        uri: _rootDir.path,
        displayPath: 'Internal Storage',
        sourceType: FileSourceType.directFile,
        isConnected: true,
        isWritable: true,
      ),
    ];

    for (final d in dirs) {
      locs.add(
        StorageLocation(
          id: d.path,
          label: p.basename(d.path),
          uri: d.path,
          displayPath: _relativeDisplayPath(d.path),
          sourceType: FileSourceType.directFile,
          isConnected: true,
          isWritable: true,
        ),
      );
    }
    return locs;
  }

  @override
  Future<List<FileEntry>> listDirectory(
    String directoryUri, {
    bool recursive = false,
    bool excludeProtected = true,
  }) async {
    await initialize();
    final dir = Directory(directoryUri.isEmpty ? _rootDir.path : directoryUri);
    if (!await dir.exists()) return const [];

    final results = <FileEntry>[];
    await for (final entity in dir.list(recursive: recursive)) {
      final baseName = p.basename(entity.path);
      // Trash, posters and the seed marker are Whittle's own.
      if (baseName.startsWith('.whittle_') ||
          entity.path.contains('${p.separator}.whittle_')) {
        continue;
      }
      if (recursive && entity is Directory) continue;
      if (excludeProtected &&
          FileClassifier.isProtectedOrHighRiskPath(entity.path)) {
        continue;
      }
      results.add(await _toEntry(entity));
    }
    return results;
  }

  @override
  Future<List<FileEntry>> listAllAccessibleFiles({
    bool excludeProtected = true,
  }) async {
    await initialize();
    return listDirectory(
      _rootDir.path,
      recursive: true,
      excludeProtected: excludeProtected,
    );
  }

  @override
  Future<Uint8List?> getThumbnail(
    FileEntry file, {
    int maxWidth = 360,
    int maxHeight = 360,
  }) async {
    if (file.previewCapability == PreviewCapability.video) {
      final poster = File(
        p.join(
          _rootDir.path,
          '.whittle_posters',
          '${p.basename(file.uri)}.png',
        ),
      );
      return await poster.exists() ? poster.readAsBytes() : null;
    }
    if (file.previewCapability != PreviewCapability.image &&
        file.previewCapability != PreviewCapability.animatedImage) {
      return null;
    }
    return readImageBytes(file);
  }

  @override
  Future<Uint8List?> readImageBytes(FileEntry file) async {
    final f = File(file.uri);
    if (!await f.exists()) return null;
    return f.readAsBytes();
  }

  @override
  Future<TextExcerptPage> readTextExcerpt(
    FileEntry file, {
    int offset = 0,
    int maxBytes = 24576,
  }) async {
    final f = File(file.uri);
    if (!await f.exists()) {
      return const TextExcerptPage(
        text: '',
        nextOffset: 0,
        hasMore: false,
        totalBytes: 0,
      );
    }
    final total = await f.length();
    final bytes = await _readRangeFromFile(f, offset, maxBytes);
    final nextOffset = offset + (bytes?.length ?? 0);
    return TextExcerptPage(
      text: bytes == null ? '' : utf8.decode(bytes, allowMalformed: true),
      nextOffset: nextOffset,
      hasMore: nextOffset < total,
      totalBytes: total,
    );
  }

  @override
  Future<Uint8List?> readByteRange(
    FileEntry file, {
    required int offset,
    required int length,
  }) async {
    final f = File(file.uri);
    if (!await f.exists()) return null;
    return _readRangeFromFile(f, offset, length);
  }

  @override
  Future<String?> sha256Of(FileEntry file) async {
    final path = file.uri;
    try {
      return await Isolate.run(() async {
        final f = File(path);
        if (!f.existsSync()) return null;
        return (await sha256.bind(f.openRead()).first).toString();
      });
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> sameBytes(FileEntry a, FileEntry b) async {
    if (a.sizeBytes != b.sizeBytes) return false;
    final pa = a.uri, pb = b.uri;
    try {
      return await Isolate.run(() {
        final x = File(pa).readAsBytesSync();
        final y = File(pb).readAsBytesSync();
        if (x.length != y.length) return false;
        for (var i = 0; i < x.length; i++) {
          if (x[i] != y[i]) return false;
        }
        return true;
      });
    } catch (_) {
      return false;
    }
  }

  Future<Uint8List?> _readRangeFromFile(File f, int offset, int length) async {
    final raf = await f.open();
    try {
      final total = await raf.length();
      if (offset >= total) return Uint8List(0);
      await raf.setPosition(offset);
      final toRead = (offset + length > total) ? (total - offset) : length;
      return await raf.read(toRead);
    } finally {
      await raf.close();
    }
  }

  @override
  Future<IdentityCheckResult> verifyFileIdentity(FileEntry file) async {
    final f = File(file.uri);
    if (!await f.exists()) {
      return const IdentityCheckResult(
        state: IdentityState.unavailable,
        reason: 'File is no longer at its last known path.',
      );
    }
    final stat = await f.stat();
    if (stat.size != file.sizeBytes) {
      return const IdentityCheckResult(
        state: IdentityState.unavailable,
        reason: 'File size changed since it was queued.',
      );
    }
    final diffMs =
        (stat.modified.millisecondsSinceEpoch -
                file.modifiedAt.millisecondsSinceEpoch)
            .abs();
    if (diffMs > 2000) {
      return const IdentityCheckResult(
        state: IdentityState.unavailable,
        reason: 'File was modified externally.',
      );
    }
    return const IdentityCheckResult(state: IdentityState.verified);
  }

  @override
  Future<Set<String>> missingFiles(List<FileEntry> files) async => {
    for (final f in files)
      // Files of the media library are made up by tests, not on disk.
      if (!f.uri.startsWith('content://') && !await File(f.uri).exists()) f.uri,
  };

  @override
  Future<bool> checkDestinationAvailable(String destinationUri) async {
    return Directory(destinationUri).exists();
  }

  @override
  Future<FileOperationResult> createFolder(
    String parentUri,
    String folderName,
  ) async {
    final target = Directory(p.join(parentUri, folderName));
    if (await target.exists()) {
      return const FileOperationResult(
        outcome: FileOpOutcome.nameConflict,
        message: 'A folder with that name already exists.',
      );
    }
    await target.create(recursive: true);
    return FileOperationResult(
      outcome: FileOpOutcome.succeeded,
      resultUri: target.path,
      resultName: folderName,
    );
  }

  @override
  Future<FileOperationResult> renameEntry(
    FileEntry entry,
    String newName,
  ) async {
    final parent = p.dirname(entry.uri);
    final nextPath = p.join(parent, newName);
    if (await File(nextPath).exists() || await Directory(nextPath).exists()) {
      return const FileOperationResult(
        outcome: FileOpOutcome.nameConflict,
        message: 'An item with that name already exists.',
      );
    }
    if (entry.isDirectory) {
      await Directory(entry.uri).rename(nextPath);
    } else {
      await File(entry.uri).rename(nextPath);
    }
    return FileOperationResult(
      outcome: FileOpOutcome.succeeded,
      resultUri: nextPath,
      resultName: newName,
    );
  }

  @override
  Future<FileOperationResult> copyEntry(
    FileEntry source,
    String destinationFolderUri, {
    ConflictStrategy conflict = ConflictStrategy.ask,
  }) async {
    return _copyOrMove(
      source,
      destinationFolderUri,
      deleteSource: false,
      conflict: conflict,
    );
  }

  @override
  Future<FileOperationResult> moveEntry(
    FileEntry source,
    String destinationFolderUri, {
    ConflictStrategy conflict = ConflictStrategy.ask,
  }) async {
    return _copyOrMove(
      source,
      destinationFolderUri,
      deleteSource: true,
      conflict: conflict,
    );
  }

  Future<FileOperationResult> _copyOrMove(
    FileEntry source,
    String destinationFolderUri, {
    required bool deleteSource,
    required ConflictStrategy conflict,
  }) async {
    final destDir = Directory(destinationFolderUri);
    if (!await destDir.exists()) {
      return const FileOperationResult(
        outcome: FileOpOutcome.destinationUnavailable,
        message: 'Destination folder does not exist.',
      );
    }

    final srcFile = File(source.uri);
    if (!await srcFile.exists()) {
      return const FileOperationResult(
        outcome: FileOpOutcome.failed,
        message: 'Source file is missing.',
      );
    }

    String targetName = source.name;
    var destFile = File(p.join(destDir.path, targetName));
    if (await destFile.exists()) {
      if (destFile.path.toLowerCase() == srcFile.path.toLowerCase()) {
        return FileOperationResult(
          outcome: FileOpOutcome.succeeded,
          resultUri: destFile.path,
          resultName: targetName,
        );
      }
      switch (conflict) {
        case ConflictStrategy.ask:
          return FileOperationResult(
            outcome: FileOpOutcome.nameConflict,
            message:
                '${source.name} already exists in ${p.basename(destDir.path)}.',
          );
        case ConflictStrategy.skip:
          return FileOperationResult(
            outcome: FileOpOutcome.succeeded,
            resultUri: srcFile.path,
            resultName: source.name,
          );
        case ConflictStrategy.replace:
          await destFile.delete();
          break;
        case ConflictStrategy.keepBoth:
          targetName = _uniqueFilename(destDir.path, source.name);
          destFile = File(p.join(destDir.path, targetName));
          break;
      }
    }

    final bytes = await srcFile.readAsBytes();
    final srcHash = sha256.convert(bytes).toString();
    await destFile.writeAsBytes(bytes, flush: true);
    final dstHash = sha256.convert(await destFile.readAsBytes()).toString();
    if (srcHash != dstHash) {
      await destFile.delete();
      return const FileOperationResult(
        outcome: FileOpOutcome.failed,
        message: 'Copy verification failed; original kept intact.',
      );
    }
    if (deleteSource) {
      await srcFile.delete();
    }
    return FileOperationResult(
      outcome: FileOpOutcome.succeeded,
      resultUri: destFile.path,
      resultName: targetName,
    );
  }

  String _uniqueFilename(String dirPath, String name) {
    final stem = p.basenameWithoutExtension(name);
    final ext = p.extension(name);
    int idx = 1;
    while (idx < 1000) {
      final candidate = '$stem ($idx)$ext';
      if (!File(p.join(dirPath, candidate)).existsSync()) return candidate;
      idx++;
    }
    return '${stem}_${DateTime.now().millisecondsSinceEpoch}$ext';
  }

  @override
  Future<FileOperationResult> trashEntry(FileEntry entry) async {
    await initialize();
    final src = File(entry.uri);
    if (!await src.exists()) {
      return const FileOperationResult(
        outcome: FileOpOutcome.failed,
        message: 'File is missing.',
      );
    }
    final trashedName =
        '${DateTime.now().millisecondsSinceEpoch}__${entry.name}';
    final trashedFile = File(p.join(_trashDir.path, trashedName));
    final metaFile = File('${trashedFile.path}.meta.json');
    await src.copy(trashedFile.path);
    await metaFile.writeAsString(jsonEncode({'originalPath': src.path}));
    await src.delete();
    return FileOperationResult(
      outcome: FileOpOutcome.succeeded,
      resultUri: trashedFile.path,
      resultName: entry.name,
    );
  }

  @override
  Future<FileOperationResult> deleteEntryPermanently(FileEntry entry) async {
    final src = File(entry.uri);
    if (!await src.exists()) {
      return const FileOperationResult(
        outcome: FileOpOutcome.failed,
        message: 'File is already missing.',
      );
    }
    await src.delete();
    return const FileOperationResult(outcome: FileOpOutcome.succeeded);
  }

  @override
  Future<bool> openWith(FileEntry entry) async {
    return File(entry.uri).exists();
  }

  Future<List<StorageLocation>> defaultPresetCandidates() async {
    await initialize();
    final names = [
      'Receipts',
      'Study Notes',
      'Archive',
      'Reference',
      'Finished',
      'Reactions',
    ];
    for (final name in names) {
      await Directory(p.join(_rootDir.path, name)).create(recursive: true);
    }
    return names.map((name) {
      final path = p.join(_rootDir.path, name);
      return StorageLocation(
        id: path,
        label: name,
        uri: path,
        displayPath: _relativeDisplayPath(path),
        sourceType: FileSourceType.directFile,
        isConnected: true,
        isWritable: true,
      );
    }).toList();
  }

  /// Seeds default General and Study Quick Move presets for widget tests.
  Future<void> seedTestPresets(WhittleAppState state) async {
    final defaults = await defaultPresetCandidates();
    const general = QuickMovePreset(
      id: QuickMovePreset.defaultPresetId,
      name: 'General',
      sortOrder: 0,
    );
    await state.db.upsertQuickMovePreset(general);
    for (var i = 0; i < defaults.length; i++) {
      final d = defaults[i];
      await state.db.upsertQuickMoveFolder(
        QuickMoveFolder(
          id: 'preset_test_$i',
          presetId: general.id,
          label: d.label,
          uri: d.uri,
          displayPath: d.displayPath,
          visibleInReview: true,
          sortOrder: i,
        ),
      );
    }
    const study = QuickMovePreset(
      id: 'preset_group_study',
      name: 'Study',
      sortOrder: 1,
    );
    await state.db.upsertQuickMovePreset(study);
    final studyOrder = defaults.reversed.take(5).toList();
    for (var i = 0; i < studyOrder.length; i++) {
      final d = studyOrder[i];
      await state.db.upsertQuickMoveFolder(
        QuickMoveFolder(
          id: 'preset_test_study_$i',
          presetId: study.id,
          label: d.label,
          uri: d.uri,
          displayPath: d.displayPath,
          visibleInReview: true,
          sortOrder: i,
        ),
      );
    }
    await state.refreshAccessAndData();
  }
}
