import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/local_storage_gateway.dart';

import 'package:whittle/domain/duplicate_scanner.dart';
import 'package:whittle/domain/models/file_entry.dart';

void main() {
  test('DuplicateScanner finds byte-identical images across folders & different filenames', () async {
    final tempDir = await Directory.systemTemp.createTemp('whittle_dup_test_');
    await tempDir.delete(recursive: true);

    try {
      final gateway = LocalTestStorageGateway(customRoot: tempDir);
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

  test(
    'A second scan reuses cached hashes and finds the same copies',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'whittle_dup_cache_',
      );
      await tempDir.delete(recursive: true);
      try {
        final gateway = _CountingGateway(customRoot: tempDir);
        await gateway.initialize();
        final files = await gateway.listAllAccessibleFiles();
        final cache = _MemoryCache();

        final first = await DuplicateScanner(
          gateway,
          cache: cache,
        ).scan(candidates: files, cancelToken: DuplicateScanToken());
        final hashedFirst = gateway.hashed;
        expect(hashedFirst, greaterThan(0));
        expect(cache.store, isNotEmpty);

        final second = await DuplicateScanner(
          gateway,
          cache: cache,
        ).scan(candidates: files, cancelToken: DuplicateScanToken());
        expect(gateway.hashed, hashedFirst, reason: 'nothing re-hashed');
        expect(second.length, first.length);
      } finally {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      }
    },
  );

  test('A stopped scan returns nothing', () async {
    final tempDir = await Directory.systemTemp.createTemp('whittle_dup_stop_');
    await tempDir.delete(recursive: true);
    try {
      final gateway = LocalTestStorageGateway(customRoot: tempDir);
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

  test(
    'typeFilter scans documents, archives, and allFiles independently',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'whittle_dup_types_',
      );
      await tempDir.delete(recursive: true);
      try {
        final gateway = LocalTestStorageGateway(customRoot: tempDir);
        await gateway.initialize();
        final sub = await Directory('${tempDir.path}/custom_types').create();
        await File('${sub.path}/notes_a.pdf')
            .writeAsBytes(List.filled(2048, 7));
        await File('${sub.path}/notes_b.pdf')
            .writeAsBytes(List.filled(2048, 7));
        await File('${sub.path}/backup_a.zip')
            .writeAsBytes(List.filled(4096, 9));
        await File('${sub.path}/backup_b.zip')
            .writeAsBytes(List.filled(4096, 9));

        final candidates = await gateway.listDirectory(
          sub.path,
          recursive: false,
          excludeProtected: false,
        );

        final photos = await DuplicateScanner(gateway).scan(
          candidates: candidates,
          cancelToken: DuplicateScanToken(),
          typeFilter: DuplicateTypeFilter.photos,
        );
        expect(photos, isEmpty);

        final docs = await DuplicateScanner(gateway).scan(
          candidates: candidates,
          cancelToken: DuplicateScanToken(),
          typeFilter: DuplicateTypeFilter.documents,
        );
        expect(docs, hasLength(1));
        expect(
          docs.first.files.map((f) => f.name),
          containsAll(['notes_a.pdf', 'notes_b.pdf']),
        );

        final archives = await DuplicateScanner(gateway).scan(
          candidates: candidates,
          cancelToken: DuplicateScanToken(),
          typeFilter: DuplicateTypeFilter.archives,
        );
        expect(archives, hasLength(1));
        expect(
          archives.first.files.map((f) => f.name),
          containsAll(['backup_a.zip', 'backup_b.zip']),
        );

        final all = await DuplicateScanner(gateway).scan(
          candidates: candidates,
          cancelToken: DuplicateScanToken(),
          typeFilter: DuplicateTypeFilter.allFiles,
        );
        expect(all, hasLength(2));
      } finally {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      }
    },
  );

  test(
    'head-tail 64 KB pre-hash skips full sha256 on mismatched large files',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'whittle_dup_prehash_',
      );
      await tempDir.delete(recursive: true);
      try {
        final gateway = _CountingGateway(customRoot: tempDir);
        await gateway.initialize();
        final sub = await Directory('${tempDir.path}/custom_big').create();

        const size = 320 * 1024; // > 256 KB threshold
        final bytesA = List<int>.filled(size, 1);
        final bytesB = List<int>.filled(size, 1)..[size - 10] = 2;
        final bytesC = List<int>.filled(size, 1);

        await File('${sub.path}/big_a.mp4').writeAsBytes(bytesA);
        await File('${sub.path}/big_b.mp4').writeAsBytes(bytesB);
        await File('${sub.path}/big_c.mp4').writeAsBytes(bytesC);

        final candidates = await gateway.listDirectory(
          sub.path,
          recursive: false,
          excludeProtected: false,
        );

        final groups = await DuplicateScanner(gateway).scan(
          candidates: candidates,
          cancelToken: DuplicateScanToken(),
          typeFilter: DuplicateTypeFilter.videos,
        );
        expect(groups, hasLength(1));
        expect(
          groups.first.files.map((f) => f.name),
          containsAll(['big_a.mp4', 'big_c.mp4']),
        );
        // Only the two matching large files (big_a, big_c) needed full sha256.
        expect(gateway.hashed, 2);
      } finally {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      }
    },
  );

  test('groupsLosingLastCopy catches externally deleted original copy', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'whittle_dup_lastcopy_',
    );
    await tempDir.delete(recursive: true);
    try {
      final gateway = LocalTestStorageGateway(customRoot: tempDir);
      await gateway.initialize();
      final sub = await Directory('${tempDir.path}/custom_last').create();
      final orig = File('${sub.path}/orig.jpg');
      final copy = File('${sub.path}/copy.jpg');
      await orig.writeAsBytes(List.filled(1024, 42));
      await copy.writeAsBytes(List.filled(1024, 42));

      final candidates = await gateway.listDirectory(
        sub.path,
        recursive: false,
        excludeProtected: false,
      );
      final groups = await DuplicateScanner(gateway).scan(
        candidates: candidates,
        cancelToken: DuplicateScanToken(),
        typeFilter: DuplicateTypeFilter.photos,
      );
      expect(groups, hasLength(1));

      final copyEntry = groups.first.files.firstWhere(
        (f) => f.name == 'copy.jpg',
      );
      // Initially original survives, so deleting only copy is safe.
      final beforeDelete = await DuplicateScanner.groupsLosingLastCopy(
        gateway: gateway,
        groups: groups,
        selectedIds: {copyEntry.id},
      );
      expect(beforeDelete, isEmpty);

      // Delete original externally; deleting copy would now leave zero copies.
      await orig.delete();
      final afterDelete = await DuplicateScanner.groupsLosingLastCopy(
        gateway: gateway,
        groups: groups,
        selectedIds: {copyEntry.id},
      );
      expect(afterDelete, hasLength(1));
    } finally {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    }
  });
}

class _CountingGateway extends LocalTestStorageGateway {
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
