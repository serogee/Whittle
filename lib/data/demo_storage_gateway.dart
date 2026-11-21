import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../domain/file_classifier.dart';
import '../domain/models/file_entry.dart';
import 'storage_gateway.dart';

/// Built-in offline sandbox filesystem with real generated PNGs, an animated
/// GIF, text/code/CSV/SRT documents, exact byte-identical duplicates across
/// folders, backups/databases for safety warning checks, and a real local Trash.
class DemoStorageGateway implements StorageGateway {
  DemoStorageGateway({Directory? customRoot}) : _rootOverride = customRoot;

  final Directory? _rootOverride;
  late Directory _rootDir;
  late Directory _trashDir;
  bool _initialized = false;

  @override
  bool get isDemoMode => true;

  String get rootPath => _rootDir.path;

  @override
  Future<void> initialize() async {
    if (_initialized) return;
    if (_rootOverride != null) {
      _rootDir = _rootOverride;
    } else {
      final base = await getApplicationSupportDirectory();
      _rootDir = Directory(p.join(base.path, 'whittle_demo_storage'));
    }
    _trashDir = Directory(p.join(_rootDir.path, '.whittle_trash'));
    if (!await _rootDir.exists()) {
      await _rootDir.create(recursive: true);
      await _seedDemoFiles();
    }
    if (!await _trashDir.exists()) {
      await _trashDir.create(recursive: true);
    }
    _initialized = true;
  }

  Future<void> _seedDemoFiles() async {
    final screenshots = Directory(p.join(_rootDir.path, 'Screenshots'));
    final downloads = Directory(p.join(_rootDir.path, 'Downloads'));
    final documents = Directory(p.join(_rootDir.path, 'Documents'));
    final camera = Directory(p.join(_rootDir.path, 'Camera'));
    final backups = Directory(p.join(_rootDir.path, 'Backups'));
    final receipts = Directory(p.join(_rootDir.path, 'Receipts'));
    final studyNotes = Directory(p.join(_rootDir.path, 'Study Notes'));
    final archive = Directory(p.join(_rootDir.path, 'Archive'));

    for (final d in [
      screenshots,
      downloads,
      documents,
      camera,
      backups,
      receipts,
      studyNotes,
      archive,
    ]) {
      await d.create(recursive: true);
    }

    // Generate crisp real PNGs (solid / gradient bitmaps encoded as valid PNG)
    final schedulePng = _buildSamplePng(320, 240, 0xFF007AFF, 0xFF5AC8FA);
    final sunsetPng = _buildSamplePng(320, 240, 0xFFFF9500, 0xFFFF3B30);
    final forestPng = _buildSamplePng(320, 240, 0xFF28A745, 0xFF34C759);
    final receiptPng = _buildSamplePng(280, 360, 0xFF5856D6, 0xFFAF52DE);
    final slatePng = _buildSamplePng(320, 240, 0xFF1D1D1F, 0xFF6E6E73);
    final animGif = _buildSampleAnimatedGif();

    final now = DateTime.now();

    Future<void> writeBytes(
      Directory dir,
      String name,
      List<int> bytes,
      Duration age,
    ) async {
      final f = File(p.join(dir.path, name));
      await f.writeAsBytes(bytes, flush: true);
      await f.setLastModified(now.subtract(age));
    }

    Future<void> writeText(
      Directory dir,
      String name,
      String content,
      Duration age,
    ) async {
      await writeBytes(dir, name, utf8.encode(content), age);
    }

    // Screenshots (includes exact duplicate with Downloads + animated GIF)
    await writeBytes(
      screenshots,
      'Class_Schedule_Fall.png',
      schedulePng,
      const Duration(hours: 3),
    );
    await writeBytes(
      screenshots,
      'Receipt_Coffee_Nov.png',
      receiptPng,
      const Duration(days: 2),
    );
    await writeBytes(
      screenshots,
      'UI_Motion_Loop.gif',
      animGif,
      const Duration(days: 4),
    );
    await writeBytes(
      screenshots,
      'Screenshot_DarkMode.png',
      slatePng,
      const Duration(days: 9),
    );

    // Camera (includes exact duplicate with different filename!)
    await writeBytes(
      camera,
      'IMG_20261118_Sunset.png',
      sunsetPng,
      const Duration(days: 5),
    );
    await writeBytes(
      camera,
      'IMG_20261112_Trail.png',
      forestPng,
      const Duration(days: 14),
    );
    await writeBytes(
      camera,
      'IMG_20261118_Sunset_Copy.png',
      sunsetPng,
      const Duration(days: 5),
    );

    // Downloads (exact copy of schedule under different filename + archives/APK/temp)
    await writeBytes(
      downloads,
      'schedule_export_final.png',
      schedulePng,
      const Duration(days: 1),
    );
    await writeText(
      downloads,
      'expenses_2026.csv',
      'date,category,merchant,amount\n'
          '2026-11-01,Coffee,Blue Bottle,5.75\n'
          '2026-11-04,Books,Campus Store,42.00\n'
          '2026-11-10,Transit,Metro Pass,28.50\n'
          '2026-11-18,Groceries,Trader Joes,64.20\n',
      const Duration(days: 3),
    );
    await writeText(
      downloads,
      'lecture_07_subtitles.srt',
      '1\n00:00:01,000 --> 00:00:04,500\nWelcome back to Interaction Design.\n\n'
          '2\n00:00:05,000 --> 00:00:09,200\nToday we look at spring physics and interruptible gestures.\n',
      const Duration(days: 12),
    );
    await writeBytes(
      downloads,
      'course_slides_pack.zip',
      utf8.encode('PK\x03\x04whittle-demo-archive-placeholder'),
      const Duration(days: 45),
    );
    await writeBytes(
      downloads,
      'old_installer_v2.apk',
      utf8.encode('PK\x03\x04whittle-demo-apk-placeholder'),
      const Duration(days: 60),
    );
    await writeBytes(
      downloads,
      'empty_scratch.tmp',
      const [],
      const Duration(days: 100),
    );

    // Documents (text, code, TypeScript .ts, PDF card)
    await writeText(
      documents,
      'Reading_Notes.md',
      '# Design Engineering Notes\n\n'
          '- Favor custom ease-out curves like cubic-bezier(0.23, 1, 0.32, 1).\n'
          '- Keep UI transitions under 300ms.\n'
          '- Add subtle scale(0.97) press feedback on buttons.\n'
          '- Never animate entries from scale(0).\n',
      const Duration(days: 1),
    );
    await writeText(
      documents,
      'spring_curve.ts',
      'export interface SpringConfig {\n'
          '  stiffness: number;\n'
          '  damping: number;\n'
          '  mass: number;\n'
          '}\n\n'
          'export const swipeSpring: SpringConfig = {\n'
          '  stiffness: 360,\n'
          '  damping: 28,\n'
          '  mass: 1,\n'
          '};\n',
      const Duration(days: 6),
    );
    await writeBytes(
      documents,
      'Syllabus_CS304.pdf',
      utf8.encode('%PDF-1.4\n% Whittle demo PDF metadata card\n'),
      const Duration(days: 22),
    );

    // Backups (tests important-file & recovery deletion warnings)
    await writeBytes(
      backups,
      'messages_local.sqlite',
      utf8.encode('SQLite format 3\x00whittle-demo-db'),
      const Duration(days: 35),
    );
    await writeBytes(
      backups,
      'contacts_2026_10.bak',
      utf8.encode('WHITTLE_BACKUP_HEADER_V1'),
      const Duration(days: 40),
    );
  }

  /// Minimal valid uncompressed-IDAT (zlib-stored) 24-bit RGB PNG generator.
  static Uint8List _buildSamplePng(
    int width,
    int height,
    int topArgb,
    int bottomArgb,
  ) {
    final r1 = (topArgb >> 16) & 0xFF;
    final g1 = (topArgb >> 8) & 0xFF;
    final b1 = topArgb & 0xFF;
    final r2 = (bottomArgb >> 16) & 0xFF;
    final g2 = (bottomArgb >> 8) & 0xFF;
    final b2 = bottomArgb & 0xFF;

    final raw = BytesBuilder();
    for (int y = 0; y < height; y++) {
      raw.addByte(0); // filter type 0
      final t = y / (height - 1);
      final r = (r1 + (r2 - r1) * t).round().clamp(0, 255);
      final g = (g1 + (g2 - g1) * t).round().clamp(0, 255);
      final b = (b1 + (b2 - b1) * t).round().clamp(0, 255);
      for (int x = 0; x < width; x++) {
        // Subtle geometric band so image looks crisp & authentic
        final band = ((x - width ~/ 2).abs() < width ~/ 6 &&
                (y - height ~/ 2).abs() < height ~/ 10)
            ? 24
            : 0;
        raw.addByte((r + band).clamp(0, 255));
        raw.addByte((g + band).clamp(0, 255));
        raw.addByte((b + band).clamp(0, 255));
      }
    }

    final compressed = zlib.encode(raw.toBytes());

    Uint8List chunk(String type, List<int> data) {
      final typeBytes = ascii.encode(type);
      final b = BytesBuilder();
      b.add(_u32be(data.length));
      b.add(typeBytes);
      b.add(data);
      final crcInput = Uint8List(typeBytes.length + data.length)
        ..setRange(0, typeBytes.length, typeBytes)
        ..setRange(typeBytes.length, typeBytes.length + data.length, data);
      b.add(_u32be(_crc32(crcInput)));
      return b.toBytes();
    }

    final ihdr = BytesBuilder()
      ..add(_u32be(width))
      ..add(_u32be(height))
      ..addByte(8) // bit depth
      ..addByte(2) // RGB
      ..addByte(0)
      ..addByte(0)
      ..addByte(0);

    final out = BytesBuilder()
      ..add(const [137, 80, 78, 71, 13, 10, 26, 10])
      ..add(chunk('IHDR', ihdr.toBytes()))
      ..add(chunk('IDAT', compressed))
      ..add(chunk('IEND', const []));
    return out.toBytes();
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

  static List<int> _u32be(int v) => [
        (v >> 24) & 0xFF,
        (v >> 16) & 0xFF,
        (v >> 8) & 0xFF,
        v & 0xFF,
      ];

  static int _crc32(Uint8List data) {
    int crc = 0xFFFFFFFF;
    for (final b in data) {
      crc ^= b;
      for (int i = 0; i < 8; i++) {
        if ((crc & 1) != 0) {
          crc = (crc >>> 1) ^ 0xEDB88320;
        } else {
          crc = crc >>> 1;
        }
      }
    }
    return crc ^ 0xFFFFFFFF;
  }

  String _relativeDisplayPath(String fullPath) {
    final rel = p.relative(fullPath, from: _rootDir.path).replaceAll('\\', '/');
    if (rel == '.' || rel.isEmpty) return 'Demo Storage';
    return 'Demo Storage/$rel';
  }

  Future<FileEntry> _toEntry(FileSystemEntity entity) async {
    final stat = await entity.stat();
    final isDir = stat.type == FileSystemEntityType.directory;
    final name = p.basename(entity.path);
    final parentFull = p.dirname(entity.path);
    final parentDisplay = _relativeDisplayPath(parentFull);
    final parentName = parentDisplay.split('/').last;

    if (isDir) {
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
        sourceType: FileSourceType.demo,
        isDirectory: true,
        localPath: entity.path,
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
      sourceType: FileSourceType.demo,
      isDirectory: false,
      safetyWarning: classified.safetyWarning,
      localPath: entity.path,
    );
  }

  @override
  Future<AccessStatus> getAccessStatus() async {
    await initialize();
    final locs = await listAccessibleLocations();
    return AccessStatus(
      hasMediaAccess: true,
      locations: locs,
      isDemoMode: true,
    );
  }

  @override
  Future<bool> requestMediaPermissions() async {
    await initialize();
    return true;
  }

  @override
  Future<StorageLocation?> pickFolderTree() async {
    await initialize();
    final newFolder = Directory(
      p.join(_rootDir.path, 'Folder_${DateTime.now().millisecondsSinceEpoch % 1000}'),
    );
    await newFolder.create(recursive: true);
    return StorageLocation(
      id: newFolder.path,
      label: p.basename(newFolder.path),
      uri: newFolder.path,
      displayPath: _relativeDisplayPath(newFolder.path),
      sourceType: FileSourceType.demo,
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
    final dirs = entries
        .whereType<Directory>()
        .where((d) => !p.basename(d.path).startsWith('.'))
        .toList()
      ..sort((a, b) => p.basename(a.path).compareTo(p.basename(b.path)));

    final locs = <StorageLocation>[
      StorageLocation(
        id: _rootDir.path,
        label: 'Demo Storage',
        uri: _rootDir.path,
        displayPath: 'Demo Storage',
        sourceType: FileSourceType.demo,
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
          sourceType: FileSourceType.demo,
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
      if (baseName.startsWith('.whittle_trash') ||
          entity.path.contains('.whittle_trash')) {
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
    final diffMs = (stat.modified.millisecondsSinceEpoch -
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
            message: '${source.name} already exists in ${p.basename(destDir.path)}.',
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
    // In Demo mode on desktop/test, opening externally is simulated cleanly.
    return File(entry.uri).exists();
  }

  @override
  Future<List<FileEntry>> listTrashItems() async {
    await initialize();
    if (!await _trashDir.exists()) return const [];
    final items = <FileEntry>[];
    await for (final entity in _trashDir.list()) {
      if (entity is File && !entity.path.endsWith('.meta.json')) {
        items.add(await _toEntry(entity));
      }
    }
    return items;
  }

  @override
  Future<bool> restoreFromTrash(FileEntry entry) async {
    final f = File(entry.uri);
    final meta = File('${f.path}.meta.json');
    if (!await f.exists()) return false;
    String restorePath = p.join(_rootDir.path, 'Restored_${entry.name}');
    if (await meta.exists()) {
      final json = jsonDecode(await meta.readAsString()) as Map<String, dynamic>;
      final orig = json['originalPath'] as String?;
      if (orig != null) restorePath = orig;
    }
    await Directory(p.dirname(restorePath)).create(recursive: true);
    await f.copy(restorePath);
    await f.delete();
    if (await meta.exists()) await meta.delete();
    return true;
  }

  @override
  Future<List<StorageLocation>> defaultPresetCandidates() async {
    await initialize();
    final names = ['Receipts', 'Study Notes', 'Archive'];
    return names.map((name) {
      final path = p.join(_rootDir.path, name);
      return StorageLocation(
        id: path,
        label: name,
        uri: path,
        displayPath: _relativeDisplayPath(path),
        sourceType: FileSourceType.demo,
        isConnected: true,
        isWritable: true,
      );
    }).toList();
  }
}
