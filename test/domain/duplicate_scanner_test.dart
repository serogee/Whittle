import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/demo_storage_gateway.dart';
import 'package:whittle/domain/duplicate_scanner.dart';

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
}
