import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import '../support/local_storage_gateway.dart';

import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/domain/suggestion_rules.dart';
import 'package:whittle/state/library_index.dart';

const _mb = 1024 * 1024;

FileEntry _file(
  String parent,
  String name,
  FileCategory category, {
  int size = 1000,
  required DateTime modified,
}) {
  final uri = 'content://test/$parent/$name';
  return FileEntry(
    id: uri,
    uri: uri,
    physicalKey: uri,
    name: name,
    extension: name.split('.').last,
    parentPath: parent,
    parentName: parent.split('/').last,
    sizeBytes: size,
    modifiedAt: modified,
    category: category,
    previewCapability: PreviewCapability.metadataCard,
    sourceType: FileSourceType.mediaStore,
    isDirectory: false,
    isAccessible: true,
    isProtectedOrHighRisk: false,
    safetyWarning: SafetyWarningLevel.none,
  );
}

void main() {
  final now = DateTime(2026, 12, 6, 12);

  test('hasSegment matches whole folder names only', () {
    expect(
      SuggestionRules.hasSegment('DCIM/Screenshots', {'screenshots'}),
      isTrue,
    );
    expect(
      SuggestionRules.hasSegment('Pictures/screenshots/2026', {'screenshots'}),
      isTrue,
    );
    expect(
      SuggestionRules.hasSegment('Pictures/MyScreenshotsBackup', {
        'screenshots',
      }),
      isFalse,
    );
    expect(SuggestionRules.hasSegment('Download', {'download'}), isTrue);
  });

  test('SQL and Dart agree for every rule on a varied library', () async {
    final rng = Random(7);
    const parents = [
      'DCIM/Screenshots',
      'Pictures/Screenshots',
      'Pictures/ScreenshotsOld',
      'DCIM/Camera',
      'Download',
      'Downloads/apks',
      'Documents',
      'Movies/Screen recordings',
    ];
    const kinds = [
      (FileCategory.images, 'png'),
      (FileCategory.animatedImages, 'gif'),
      (FileCategory.videos, 'mp4'),
      (FileCategory.documents, 'pdf'),
      (FileCategory.appPackages, 'apk'),
    ];
    final files = <FileEntry>[];
    for (var i = 0; i < 400; i++) {
      final parent = parents[rng.nextInt(parents.length)];
      final kind = kinds[rng.nextInt(kinds.length)];
      files.add(
        _file(
          parent,
          'f$i.${kind.$2}',
          kind.$1,
          size: rng.nextBool()
              ? rng.nextInt(5 * _mb)
              : 40 * _mb + rng.nextInt(30 * _mb),
          modified: now.subtract(Duration(days: rng.nextInt(400))),
        ),
      );
    }
    // Exact boundary cases.
    files.add(
      _file(
        'Download',
        'edge.pdf',
        FileCategory.documents,
        modified: now.subtract(SuggestionRules.oldDownloadAge),
      ),
    );
    files.add(
      _file(
        'Documents',
        'exact.bin',
        FileCategory.other,
        size: SuggestionRules.largeFileBytes,
        modified: now,
      ),
    );

    final db = WhittleDatabase(inMemory: true);
    addTearDown(db.close);
    await db.replaceLibrary(files, now);

    for (final rule in SuggestionRules.all) {
      final sql = await db.libraryFiles(
        where: rule.where(now),
        args: rule.whereArgs(now),
      );
      final dart = files.where((f) => rule.matches(f, now)).toList();
      expect(
        sql.map((f) => f.uri).toSet(),
        dart.map((f) => f.uri).toSet(),
        reason: rule.id,
      );
      final agg = await db.libraryAggregate(
        rule.where(now),
        rule.whereArgs(now),
      );
      expect(agg.count, dart.length, reason: rule.id);
      expect(
        agg.bytes,
        dart.fold<int>(0, (s, f) => s + f.sizeBytes),
        reason: rule.id,
      );
    }
  });

  group('LibraryIndex on sample files', () {
    late Directory tempDir;
    late WhittleDatabase db;
    late LibraryIndex index;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('whittle_index_test_');
      await tempDir.delete(recursive: true);
      final gateway = LocalTestStorageGateway(customRoot: tempDir);
      await gateway.initialize();
      db = WhittleDatabase(inMemory: true);
      index = LibraryIndex(db: db, gateway: () => gateway);
    });

    tearDown(() async {
      index.dispose();
      await db.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('first load scans, then suggestions come from the cache', () async {
      expect(index.status, LibraryStatus.empty);
      await index.load();
      expect(index.status, LibraryStatus.ready);
      expect(index.totalCount, greaterThan(0));

      final shots = index.suggestions.firstWhere(
        (s) => s.rule.id == SuggestionRules.screenshots.id,
      );
      final files = await index.filesFor(shots.rule);
      expect(files, hasLength(shots.count));
      expect(
        files.every((f) => f.parentPath.toLowerCase().contains('screenshots')),
        isTrue,
      );

      // A second index over the same DB shows numbers without rescanning.
      final cached = LibraryIndex(
        db: db,
        gateway: () => throw StateError('should not rescan'),
      );
      addTearDown(cached.dispose);
      await cached.load();
      expect(cached.status, LibraryStatus.ready);
      expect(cached.totalCount, index.totalCount);
    });

    test('removeUris drops applied files from the counts', () async {
      await index.load();
      final shots = index.suggestions.firstWhere(
        (s) => s.rule.id == SuggestionRules.screenshots.id,
      );
      final files = await index.filesFor(shots.rule);
      await index.removeUris([files.first.uri]);
      final after = index.suggestions.where(
        (s) => s.rule.id == SuggestionRules.screenshots.id,
      );
      expect(after.isEmpty ? 0 : after.first.count, shots.count - 1);
    });

    test('concurrent refreshes share one scan', () async {
      await Future.wait([index.refresh(), index.refresh(), index.refresh()]);
      expect(index.status, LibraryStatus.ready);
    });
  });
}
