import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/demo_storage_gateway.dart';
import 'package:whittle/domain/duplicate_scanner.dart';
import 'package:whittle/domain/models/file_entry.dart';

void main() {
  test('DuplicateScanner finds byte-identical images across folders & different filenames', () async {
    final tempDir = await Directory.systemTemp.createTemp('whittle_dup_test_');
    await tempDir.delete(recursive: true);

    try {
      final gateway = DemoStorageGateway(customRoot: tempDir);
      await gateway.initialize();
      final allFiles = await gateway.listAllAccessibleFiles();

      // Add a duplicate reference to the same physical file to verify
      // physicalKey deduplication counts each physical file only once.
      final withDupRef = [...allFiles, allFiles.first];

      final scanner = DuplicateScanner(gateway);
      final token = DuplicateScanToken();
      final groups = await scanner.scan(
        candidates: withDupRef,
        cancelToken: token,
      );

      // Demo seed contains 2 exact duplicate pairs:
      // 1) Class_Schedule_Fall.png & schedule_export_final.png
      // 2) IMG_20261118_Sunset.png & IMG_20261118_Sunset_Copy.png
      expect(groups.length, 2);
      for (final g in groups) {
        expect(g.files.length, 2);
      }
      final allNames = groups.expand((g) => g.files.map((f) => f.name)).toSet();
      expect(
        allNames,
        containsAll([
          'Class_Schedule_Fall.png',
          'schedule_export_final.png',
          'IMG_20261118_Sunset.png',
          'IMG_20261118_Sunset_Copy.png',
        ]),
      );
    } finally {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  });

  test('A second scan reuses cached hashes and finds the same copies',
      () async {
    final tempDir = await Directory.systemTemp.createTemp('whittle_dup_cache_');
    await tempDir.delete(recursive: true);
    try {
      final gateway = _CountingGateway(customRoot: tempDir);
      await gateway.initialize();
      final files = await gateway.listAllAccessibleFiles();
      final cache = _MemoryCache();

      final first = await DuplicateScanner(gateway, cache: cache)
          .scan(candidates: files, cancelToken: DuplicateScanToken());
      final hashedFirst = gateway.hashed;
      expect(hashedFirst, greaterThan(0));
      expect(cache.store, isNotEmpty);

      final second = await DuplicateScanner(gateway, cache: cache)
          .scan(candidates: files, cancelToken: DuplicateScanToken());
      expect(gateway.hashed, hashedFirst, reason: 'nothing re-hashed');
      expect(second.length, first.length);
    } finally {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    }
  });

  test('A stopped scan returns nothing', () async {
    final tempDir = await Directory.systemTemp.createTemp('whittle_dup_stop_');
    await tempDir.delete(recursive: true);
    try {
      final gateway = DemoStorageGateway(customRoot: tempDir);
      await gateway.initialize();
      final token = DuplicateScanToken()..cancel();
      final groups = await DuplicateScanner(gateway).scan(
        candidates: await gateway.listAllAccessibleFiles(),
        cancelToken: token,
      );
      expect(groups, isEmpty);
    } finally {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    }
  });
}

class _CountingGateway extends DemoStorageGateway {
  _CountingGateway({super.customRoot});
  int hashed = 0;

  @override
  Future<String?> sha256Of(FileEntry file) {
    hashed++;
    return super.sha256Of(file);
  }
}

class _MemoryCache implements FileHashCache {
  final store = <String, String>{};

  @override
  Future<Map<String, String>> loadFileHashes(List<FileEntry> files) async => {
        for (final f in files)
          if (store[f.uri] != null) f.uri: store[f.uri]!,
      };

  @override
  Future<void> saveFileHashes(Map<FileEntry, String> hashes) async =>
      hashes.forEach((f, h) => store[f.uri] = h);
}
