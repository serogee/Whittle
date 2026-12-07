import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/domain/cleanup_grouping.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/domain/search_query.dart';

FileEntry _file({
  required String name,
  required String parentPath,
  required int sizeBytes,
  required DateTime modifiedAt,
  String mimeType = 'image/jpeg',
  FileCategory category = FileCategory.images,
}) {
  final uri = '/storage/emulated/0/$parentPath/$name';
  final dot = name.lastIndexOf('.');
  final ext = dot >= 0 ? name.substring(dot + 1).toLowerCase() : '';
  final parentName = parentPath.split('/').last;
  return FileEntry(
    id: uri,
    uri: uri,
    physicalKey: uri,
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
    sourceType: FileSourceType.directFile,
  );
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
    });

    test('supports glob wildcards * and ?', () {
      final glob = SearchMatcher.parse('img_??.png');
      expect(glob.matches('IMG_01.png'), isTrue);
      expect(glob.matches('IMG_123.png'), isFalse);

      final extGlob = SearchMatcher.parse('*.pdf');
      expect(extGlob.matches('invoice_2025.pdf'), isTrue);
      expect(extGlob.matches('invoice_2025.pdf.bak'), isFalse);
    });

    test('supports regex mode and handles invalid patterns gracefully', () {
      final valid = SearchMatcher.parse(r'^IMG_\d{4}\.jpg$', useRegex: true);
      expect(valid.hasError, isFalse);
      expect(valid.matches('img_2025.jpg'), isTrue);
      expect(valid.matches('img_25.jpg'), isFalse);

      final invalid = SearchMatcher.parse('[unclosed', useRegex: true);
      expect(invalid.hasError, isTrue);
      expect(invalid.regexError, isNotNull);
      expect(invalid.matches('anything.jpg'), isFalse);
    });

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

  group('WhittleDatabase indexed search & folder rollups', () {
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
      'searchLibraryFiles scopes to subfolders and filters by type/size',
      () async {
        final allDec = await db.searchLibraryFiles(
          matcher: SearchMatcher.parse('dec'),
          storageRoot: '/storage/emulated/0',
        );
        expect(
          allDec.map((e) => e.name),
          containsAll(['Dec_Receipt_01.pdf', 'Dec_Photo_02.jpg']),
        );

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
        expect(largeDocs.map((e) => e.name), equals(['Dec_Receipt_01.pdf']));
      },
    );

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

  group('buildCleanupGroups smart search', () {
    final files = [
      _file(
        name: 'Dec_Receipt_01.pdf',
        parentPath: 'Downloads',
        sizeBytes: 1000,
        modifiedAt: DateTime(2025, 12, 5),
        mimeType: 'application/pdf',
        category: FileCategory.documents,
      ),
      _file(
        name: 'Random_Meme.jpg',
        parentPath: 'Downloads',
        sizeBytes: 2000,
        modifiedAt: DateTime(2025, 12, 4),
      ),
    ];

    test('narrows matched files inside a group when searching by filename', () {
      final groups = buildCleanupGroups(
        files: files,
        groupBy: CleanupGroupBy.folder,
        filterSelection: FilterSelection.all(),
        sort: CleanupGroupSort.mostFiles,
        searchQuery: 'receipt dec',
      );
      expect(groups, hasLength(1));
      expect(groups.single.title, equals('Downloads'));
      expect(
        groups.single.files.map((f) => f.name),
        equals(['Dec_Receipt_01.pdf']),
      );
      expect(groups.single.totalBytes, equals(1000));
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
}
