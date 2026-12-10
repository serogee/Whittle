import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/domain/cleanup_grouping.dart';
import 'package:whittle/domain/library_reviews.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/domain/search_query.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../support/local_storage_gateway.dart';

FileEntry _file({
  required String name,
  required String parentPath,
  required int sizeBytes,
  required DateTime modifiedAt,
  String? uriOverride,
  String? physicalKeyOverride,
  String mimeType = 'image/jpeg',
  FileCategory category = FileCategory.images,
  FileSourceType sourceType = FileSourceType.directFile,
}) {
  final uri = uriOverride ?? '/storage/emulated/0/$parentPath/$name';
  final dot = name.lastIndexOf('.');
  final ext = dot >= 0 ? name.substring(dot + 1).toLowerCase() : '';
  final parentName = parentPath.split('/').last;
  return FileEntry(
    id: uri,
    uri: uri,
    physicalKey: physicalKeyOverride ?? uri.toLowerCase(),
    name: name,
    extension: ext,
    parentName: parentName,
    sizeBytes: sizeBytes,
    mimeType: mimeType,
    modifiedAt: modifiedAt,
    parentPath: 'Internal Storage/$parentPath',
    category: category,
    previewCapability: category == FileCategory.images
        ? PreviewCapability.image
        : PreviewCapability.metadataCard,
    sourceType: sourceType,
  );
}

class _TrackingGateway extends LocalTestStorageGateway {
  _TrackingGateway({super.customRoot});

  int cancelCalls = 0;
  final List<List<String>> measureCalls = [];

  @override
  Future<void> cancelFolderSizeMeasurement() async {
    cancelCalls++;
  }

  @override
  Future<Map<String, ({int totalBytes, int itemCount})>> measureFolderSizes(
    List<String> folderPaths,
  ) async {
    measureCalls.add(List<String>.from(folderPaths));
    return super.measureFolderSizes(folderPaths);
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('SearchMatcher', () {
    test('matches multi-word tokens in any order (case-insensitive)', () {
      final matcher = SearchMatcher.parse('receipt dec');
      expect(matcher.isEmpty, isFalse);
      expect(matcher.hasError, isFalse);
      expect(matcher.matches('Dec_2025_Receipt_01.pdf'), isTrue);
      expect(matcher.matches('receipt_november.pdf'), isFalse);
      expect(matcher.sqlLiteralTokens, containsAll(['receipt', 'dec']));
      expect(matcher.sqlLikePatterns, equals(['%receipt%', '%dec%']));
    });

    test('supports glob wildcards * and ? and translates them to SQL LIKE', () {
      final glob = SearchMatcher.parse('img_??.png');
      expect(glob.matches('IMG_01.png'), isTrue);
      expect(glob.matches('IMG_123.png'), isFalse);
      expect(glob.sqlLikePatterns, equals([r'img\___.png']));

      final extGlob = SearchMatcher.parse('*.pdf');
      expect(extGlob.matches('invoice_2025.pdf'), isTrue);
      expect(extGlob.matches('invoice_2025.pdf.bak'), isFalse);
      expect(extGlob.sqlLikePatterns, equals(['%.pdf']));
    });

    test(
      'supports safe regex and rejects invalid or catastrophic ReDoS patterns',
      () {
        final valid = SearchMatcher.parse(
          r'^IMG_\d{4}\.(jpg|png)$',
          useRegex: true,
        );
        expect(valid.hasError, isFalse);
        expect(valid.matches('img_2025.jpg'), isTrue);
        expect(valid.matches('img_25.jpg'), isFalse);

        final invalid = SearchMatcher.parse('[unclosed', useRegex: true);
        expect(invalid.hasError, isTrue);
        expect(invalid.regexError, isNotNull);
        expect(invalid.matches('anything.jpg'), isFalse);

        // Catastrophic backtracking patterns are rejected immediately.
        for (final dangerous in [
          r'(a+)+$',
          r'(a*)*',
          r'([a-z]+){2,}',
          r'(a|aa)+',
          'a' * 201,
        ]) {
          final blocked = SearchMatcher.parse(dangerous, useRegex: true);
          expect(blocked.hasError, isTrue, reason: 'Should reject $dangerous');
          expect(blocked.matches('aaaaaaaaaaaaaaaaaaaaaaaaaaaa!'), isFalse);
        }
      },
    );

    test('scores exact and prefix matches above substring matches', () {
      final matcher = SearchMatcher.parse('report');
      final exact = matcher.relevanceScore('report');
      final prefix = matcher.relevanceScore('report_final.pdf');
      final word = matcher.relevanceScore('annual_report_2025.pdf');
      final sub = matcher.relevanceScore('prereporting.pdf');
      expect(exact, greaterThan(prefix));
      expect(prefix, greaterThan(word));
      expect(word, greaterThan(sub));
    });

    test('computes merged highlight ranges for multi-token matches', () {
      final matcher = SearchMatcher.parse('dec receipt');
      final ranges = matcher.highlightRanges('Dec_Receipt_2025.pdf');
      expect(ranges, equals([(start: 0, end: 3), (start: 4, end: 11)]));
    });
  });

  group('Library index deduplication (Bug 1)', () {
    test(
      'replaceLibrary keeps one entry per physicalKey, preferring MediaStore',
      () async {
        final db = WhittleDatabase(inMemory: true);
        addTearDown(db.close);

        const physKey = 'primary/dcim/camera/img_01.jpg:5000';
        final mediaEntry = _file(
          name: 'IMG_01.jpg',
          parentPath: 'DCIM/Camera',
          sizeBytes: 5000,
          modifiedAt: DateTime(2026, 12, 7),
          uriOverride: 'content://media/external/images/media/42',
          physicalKeyOverride: physKey,
          sourceType: FileSourceType.mediaStore,
        );
        final directEntry = _file(
          name: 'IMG_01.jpg',
          parentPath: 'DCIM/Camera',
          sizeBytes: 5000,
          modifiedAt: DateTime(2026, 12, 7),
          uriOverride: '/storage/emulated/0/DCIM/Camera/IMG_01.jpg',
          physicalKeyOverride: physKey,
          sourceType: FileSourceType.directFile,
        );
        final safEntry = _file(
          name: 'IMG_01.jpg',
          parentPath: 'DCIM/Camera',
          sizeBytes: 5000,
          modifiedAt: DateTime(2026, 12, 7),
          uriOverride: 'content://com.android.externalstorage.documents/document/primary%3ADCIM%2FCamera%2FIMG_01.jpg',
          physicalKeyOverride: physKey,
          sourceType: FileSourceType.saf,
        );

        // Even if directFile/SAF arrive before MediaStore, MediaStore wins.
        await db.replaceLibrary([
          directEntry,
          safEntry,
          mediaEntry,
        ], DateTime(2026, 12, 7));

        final stored = await db.libraryFiles();
        expect(stored, hasLength(1));
        expect(
          stored.single.uri,
          equals('content://media/external/images/media/42'),
        );
        expect(stored.single.sourceType, equals(FileSourceType.mediaStore));
      },
    );

    test('v8 -> v9 migration deduplicates existing library_files and backfills parent_rel', () async {
      final dir = await Directory.systemTemp.createTemp('whittle_mig_v9_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final path = p.join(dir.path, 'whittle_v8.db');
      final v8 = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 8,
          onCreate: (db, _) => WhittleDatabase.createV8SchemaForTest(db),
        ),
      );

      const physKey = 'primary/pictures/photo.jpg:2048';
      final mediaEntry = _file(
        name: 'photo.jpg',
        parentPath: 'Pictures',
        sizeBytes: 2048,
        modifiedAt: DateTime(2026, 12, 7),
        uriOverride: 'content://media/external/images/media/99',
        physicalKeyOverride: physKey,
        sourceType: FileSourceType.mediaStore,
      );
      final directEntry = _file(
        name: 'photo.jpg',
        parentPath: 'Pictures',
        sizeBytes: 2048,
        modifiedAt: DateTime(2026, 12, 7),
        uriOverride: '/storage/emulated/0/Pictures/photo.jpg',
        physicalKeyOverride: physKey,
        sourceType: FileSourceType.directFile,
      );
      for (final f in [directEntry, mediaEntry]) {
        await v8.insert('library_files', {
          'uri': f.uri,
          'name': f.name,
          'ext': f.extension,
          'parent_path': f.parentPath,
          'size_bytes': f.sizeBytes,
          'modified_at': f.modifiedAt.millisecondsSinceEpoch,
          'category': f.category.name,
          'file_json': jsonEncode(f.toJson()),
        });
      }
      await v8.close();

      final db = WhittleDatabase(pathOverride: path);
      final files = await db.libraryFiles();
      expect(files, hasLength(1));
      expect(
        files.single.uri,
        equals('content://media/external/images/media/99'),
      );

      final scoped = await db.searchLibraryFiles(
        matcher: SearchMatcher.parse('photo'),
        scopeFolderPath: '/storage/emulated/0/Pictures',
      );
      expect(
        scoped.map((f) => f.uri),
        equals(['content://media/external/images/media/99']),
      );
      await db.close();
    });
  });

  group('WhittleDatabase indexed search & folder rollups (Bug 2)', () {
    late WhittleDatabase db;

    setUp(() async {
      db = WhittleDatabase(inMemory: true);
      await db.replaceLibrary([
        _file(
          name: 'Dec_Receipt_01.pdf',
          parentPath: 'Downloads/Receipts',
          sizeBytes: 2 * 1024 * 1024,
          modifiedAt: DateTime(2025, 12, 5),
          mimeType: 'application/pdf',
          category: FileCategory.documents,
        ),
        _file(
          name: 'Dec_Unrelated_Copy.pdf',
          parentPath: 'Backup/Downloads',
          sizeBytes: 2 * 1024 * 1024,
          modifiedAt: DateTime(2025, 12, 6),
          mimeType: 'application/pdf',
          category: FileCategory.documents,
        ),
        _file(
          name: 'Dec_Photo_02.jpg',
          parentPath: 'Pictures/Trips/Japan',
          sizeBytes: 5 * 1024 * 1024,
          modifiedAt: DateTime(2025, 12, 10),
        ),
        _file(
          name: 'Old_Photo_01.jpg',
          parentPath: 'Pictures/Trips',
          sizeBytes: 3 * 1024 * 1024,
          modifiedAt: DateTime(2025, 11, 1),
        ),
        _file(
          name: 'Small_Note.txt',
          parentPath: 'Downloads',
          sizeBytes: 512,
          modifiedAt: DateTime(2025, 12, 1),
          mimeType: 'text/plain',
          category: FileCategory.documents,
        ),
      ], DateTime(2025, 12, 10));
    });

    tearDown(() async {
      await db.close();
    });

    test(
      'searchLibraryFiles uses exact folder prefix and filters by type/size',
      () async {
        final allDec = await db.searchLibraryFiles(
          matcher: SearchMatcher.parse('dec'),
          storageRoot: '/storage/emulated/0',
        );
        expect(
          allDec.map((e) => e.name),
          containsAll([
            'Dec_Receipt_01.pdf',
            'Dec_Unrelated_Copy.pdf',
            'Dec_Photo_02.jpg',
          ]),
        );

        // Exact prefix excludes Backup/Downloads even though it contains "Downloads".
        final downloadsOnly = await db.searchLibraryFiles(
          matcher: SearchMatcher.parse('dec'),
          scopeFolderPath: '/storage/emulated/0/Downloads',
          storageRoot: '/storage/emulated/0',
        );
        expect(
          downloadsOnly.map((e) => e.name),
          equals(['Dec_Receipt_01.pdf']),
        );

        final largeDocs = await db.searchLibraryFiles(
          matcher: SearchMatcher.empty,
          storageRoot: '/storage/emulated/0',
          categories: {FileCategory.documents},
          minBytes: 1024 * 1024,
        );
        expect(
          largeDocs.map((e) => e.name),
          containsAll(['Dec_Receipt_01.pdf', 'Dec_Unrelated_Copy.pdf']),
        );
      },
    );

    test('wildcard, exact-match, and paged regex searches find old files past 2000 newer rows', () async {
      final largeDb = WhittleDatabase(inMemory: true);
      addTearDown(largeDb.close);

      final baseTime = DateTime(2026, 12, 1);
      final entries = <FileEntry>[
        // One very old exact-match PDF buried beneath 2,150 newer files.
        _file(
          name: 'target.pdf',
          parentPath: 'Documents',
          sizeBytes: 4096,
          modifiedAt: DateTime(2020, 1, 1),
          mimeType: 'application/pdf',
          category: FileCategory.documents,
        ),
        for (var i = 0; i < 2150; i++)
          _file(
            name: 'newer_target_copy_$i.jpg',
            parentPath: 'Pictures',
            sizeBytes: 1024,
            modifiedAt: baseTime.add(Duration(seconds: i)),
          ),
      ];
      await largeDb.replaceLibrary(entries, DateTime(2026, 12, 7));

      // Wildcard pushdown finds *.pdf past 2,150 newer JPGs.
      final pdfHits = await largeDb.searchLibraryFiles(
        matcher: SearchMatcher.parse('*.pdf'),
        limit: 50,
      );
      expect(pdfHits.map((e) => e.name), equals(['target.pdf']));

      // Plain search ranks exact match target.pdf first even past 2,150 newer matches.
      final exactHits = await largeDb.searchLibraryFiles(
        matcher: SearchMatcher.parse('target.pdf'),
        limit: 20,
      );
      expect(exactHits.first.name, equals('target.pdf'));

      // Paged regex finds old match past page 1 (2,000+ rows) and reports progress.
      final progressLog = <({int scanned, int matches})>[];
      final regexHits = await largeDb.searchLibraryFiles(
        matcher: SearchMatcher.parse(r'^target\.pdf$', useRegex: true),
        limit: 20,
        onProgress: (scanned, matches) =>
            progressLog.add((scanned: scanned, matches: matches)),
      );
      expect(regexHits.map((e) => e.name), equals(['target.pdf']));
      expect(progressLog.length, greaterThanOrEqualTo(2));
      expect(progressLog.last.scanned, equals(2151));
      expect(progressLog.last.matches, equals(1));

      // Cancellation aborts paged regex early without scanning remaining pages.
      var pagesSeen = 0;
      final cancelled = await largeDb.searchLibraryFiles(
        matcher: SearchMatcher.parse(r'^target\.pdf$', useRegex: true),
        limit: 20,
        isCancelled: () => pagesSeen >= 1,
        onProgress: (_, _) => pagesSeen++,
      );
      expect(cancelled, isEmpty);
      expect(pagesSeen, equals(1));
    });

    test('loadChildFolderMetrics rolls up recursive bytes, counts, and newest media preview', () async {
      final picturesDir = FileEntry(
        id: '/storage/emulated/0/Pictures',
        uri: '/storage/emulated/0/Pictures',
        physicalKey: '/storage/emulated/0/Pictures',
        name: 'Pictures',
        extension: '',
        parentName: 'Internal Storage',
        sizeBytes: 0,
        mimeType: 'vnd.android.document/directory',
        modifiedAt: DateTime(2025, 12, 10),
        parentPath: 'Internal Storage',
        category: FileCategory.other,
        previewCapability: PreviewCapability.metadataCard,
        sourceType: FileSourceType.directFile,
        isDirectory: true,
      );
      final downloadsDir = FileEntry(
        id: '/storage/emulated/0/Downloads',
        uri: '/storage/emulated/0/Downloads',
        physicalKey: '/storage/emulated/0/Downloads',
        name: 'Downloads',
        extension: '',
        parentName: 'Internal Storage',
        sizeBytes: 0,
        mimeType: 'vnd.android.document/directory',
        modifiedAt: DateTime(2025, 12, 5),
        parentPath: 'Internal Storage',
        category: FileCategory.other,
        previewCapability: PreviewCapability.metadataCard,
        sourceType: FileSourceType.directFile,
        isDirectory: true,
      );

      final metrics = await db.loadChildFolderMetrics(
        parentPath: '/storage/emulated/0',
        storageRoot: '/storage/emulated/0',
        childFolders: [picturesDir, downloadsDir],
      );

      final picMetrics = metrics[picturesDir.uri]!;
      expect(picMetrics.totalBytes, equals(8 * 1024 * 1024));
      expect(picMetrics.recursiveItemCount, equals(2));
      expect(picMetrics.previewFile?.name, equals('Dec_Photo_02.jpg'));

      final dlMetrics = metrics[downloadsDir.uri]!;
      expect(dlMetrics.totalBytes, equals(2 * 1024 * 1024 + 512));
      expect(dlMetrics.recursiveItemCount, equals(2));
      expect(dlMetrics.previewFile, isNull);
    });
  });

  group('buildCleanupGroups smart search (Bug 3)', () {
    final f1 = _file(
      name: 'Dec_Receipt_01.pdf',
      parentPath: 'Downloads',
      sizeBytes: 1000,
      modifiedAt: DateTime(2025, 12, 5),
      mimeType: 'application/pdf',
      category: FileCategory.documents,
    );
    final f2 = _file(
      name: 'Random_Meme.jpg',
      parentPath: 'Downloads',
      sizeBytes: 2000,
      modifiedAt: DateTime(2025, 12, 4),
    );
    final files = [f1, f2];

    test('picks matching groups by filename while keeping whole-group files, size, and completion state', () {
      final groups = buildCleanupGroups(
        files: files,
        groupBy: CleanupGroupBy.folder,
        filterSelection: FilterSelection.all(),
        sort: CleanupGroupSort.mostFiles,
        searchQuery: 'receipt dec',
        reviews: LibraryReviews(keptAt: {f1.uri: DateTime(2026)}),
      );
      expect(groups, hasLength(1));
      expect(groups.single.title, equals('Downloads'));
      // Whole group stays intact so session and strikethrough are never misleading.
      expect(groups.single.files, hasLength(2));
      expect(groups.single.totalBytes, equals(3000));
      expect(groups.single.left, [f2]);
      expect(groups.single.isCompleted, isFalse);
    });

    test('keeps all files when the group title matches', () {
      final groups = buildCleanupGroups(
        files: files,
        groupBy: CleanupGroupBy.folder,
        filterSelection: FilterSelection.all(),
        sort: CleanupGroupSort.mostFiles,
        searchQuery: 'downloads',
      );
      expect(groups, hasLength(1));
      expect(groups.single.files, hasLength(2));
    });
  });

  group('Folder metrics root walk guard and cancellation (Bug 4)', () {
    test('skips whole-phone Tier 2 walk at storage root when index is ready and cancels on navigation', () async {
      final tempDir = await Directory.systemTemp.createTemp('whittle_metrics_');
      addTearDown(() async {
        try {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        } on FileSystemException {
          // Ignore transient Windows handle locks.
        }
      });
      await tempDir.delete(recursive: true);

      final gateway = _TrackingGateway(customRoot: tempDir);
      final db = WhittleDatabase(inMemory: true);
      addTearDown(db.close);
      final appState = WhittleAppState(database: db, gatewayOverride: gateway);
      await appState.initialize();
      await appState.libraryIndex.settled;

      // Switch to Detailed view at storage root: SQLite rollup covers indexed folders,
      // so native walk does NOT scan indexed folders like Screenshots/Downloads/Camera.
      gateway.measureCalls.clear();
      appState.setTabViewMode(appState.activeTabIndex, FolderViewMode.detailed);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      final rootMeasured = [for (final batch in gateway.measureCalls) ...batch];
      expect(rootMeasured.any((p) => p.endsWith('Screenshots')), isFalse);
      expect(rootMeasured.any((p) => p.endsWith('Camera')), isFalse);

      // Navigating into a folder cancels any in-flight native walk.
      final firstFolder = appState.activeTab!.entries.firstWhere(
        (e) => e.isDirectory,
      );
      final cancelsBefore = gateway.cancelCalls;
      await appState.navigateTabInto(
        appState.activeTabIndex,
        uri: firstFolder.uri,
        title: firstFolder.name,
        displayPath: firstFolder.fullLocation,
      );
      expect(gateway.cancelCalls, greaterThan(cancelsBefore));
    });
  });
}
