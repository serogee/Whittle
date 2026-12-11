import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/state/library_index.dart';

import '../support/paged_scan_gateway.dart';

void main() {
  late WhittleDatabase db;
  late PagedScanGateway gateway;
  late LibraryIndex index;

  setUp(() {
    db = WhittleDatabase(inMemory: true);
    gateway = PagedScanGateway();
    index = LibraryIndex(db: db, gateway: () => gateway);
  });
  tearDown(() => db.close());

  Future<List<String>> names() async =>
      [for (final f in await index.allFiles()) f.name]..sort();

  Future<void> scanAll(List<FileEntry> files) async {
    final done = index.refresh();
    gateway
      ..send(files)
      ..finish();
    await done;
  }

  Future<void> until(bool Function() ready) async {
    while (!ready()) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  test('a first scan shows its files before it ends', () async {
    final done = index.load();
    await until(() => gateway.isScanning);
    gateway.send([photo('a'), photo('b')]);
    await until(() => index.isPartial);

    expect(index.status, LibraryStatus.scanning);
    expect(index.totalCount, 2);
    expect(await names(), ['a.jpg', 'b.jpg']);

    gateway
      ..send([photo('c')])
      ..finish();
    await done;
    expect(index.status, LibraryStatus.ready);
    expect(index.totalCount, 3);
  });

  test('saved files can be read while a scan runs', () async {
    await scanAll([photo('a'), photo('b')]);
    final done = index.refresh();
    await until(() => gateway.isScanning);

    await index.saved;
    expect(await names(), ['a.jpg', 'b.jpg']);
    expect(index.status, LibraryStatus.ready);
    expect(index.totalCount, 2);

    gateway
      ..send([photo('a')])
      ..finish();
    await done;
    expect(await names(), ['a.jpg'], reason: 'a full scan drops missing files');
  });

  test('a scan that fails halfway removes nothing', () async {
    await scanAll([photo('a'), photo('b'), photo('c')]);
    final done = index.refresh();
    gateway
      ..send([photo('a'), photo('d')])
      ..fail();
    await done;

    expect(await names(), ['a.jpg', 'b.jpg', 'c.jpg', 'd.jpg']);
    expect(index.status, LibraryStatus.ready);
    expect(index.lastError, isNotNull);
  });

  test('a scan cut short leaves its files for the next start', () async {
    unawaited(index.refresh());
    gateway.send([photo('a')]);
    await until(() => index.isPartial);

    final gateway2 = PagedScanGateway();
    final restarted = LibraryIndex(db: db, gateway: () => gateway2);
    final done = restarted.load();
    await until(() => restarted.isPartial);
    expect(restarted.totalCount, 1);
    gateway2
      ..send([photo('b')])
      ..finish();
    await done;
    expect(await names(), ['b.jpg']);
  });

  test('a file deleted during a scan does not come back', () async {
    await scanAll([photo('a'), photo('b')]);
    final done = index.refresh();
    await until(() => gateway.isScanning);

    await index.removeFiles([photo('b')]);
    expect(await names(), ['a.jpg']);

    // The phone had already listed it when it was deleted.
    gateway
      ..send([photo('a'), photo('b')])
      ..finish();
    await done;
    expect(await names(), ['a.jpg']);

    // The next scan is free to list a new file there.
    await scanAll([photo('a'), photo('b')]);
    expect(await names(), ['a.jpg', 'b.jpg']);
  });

  test('a deleted file leaves, also when a cleanup knew it by path', () async {
    FileEntry byPath(FileEntry f) => f.copyWith(
      id: '/storage/emulated/0/DCIM/${f.name}',
      uri: '/storage/emulated/0/DCIM/${f.name}',
      sourceType: FileSourceType.directFile,
    );
    await scanAll([photo('a'), photo('b'), photo('c')]);
    await index.removeFiles([byPath(photo('b'))]);
    expect(await names(), ['a.jpg', 'c.jpg']);
    expect(index.totalCount, 2);

    final done = index.refresh();
    await until(() => gateway.isScanning);
    await index.removeFiles([byPath(photo('c'))]);
    gateway
      ..send([photo('a'), photo('c')])
      ..finish();
    await done;
    expect(await names(), ['a.jpg']);
  });

  test('a changed file is saved again, and the date taken is kept', () async {
    await scanAll([photo('a'), photo('b')]);
    final taken = DateTime(2020, 8, 4, 10);
    await scanAll([
      photo('a').copyWith(takenAt: taken),
      photo('b').copyWith(sizeBytes: 9),
    ]);

    final files = {for (final f in await index.allFiles()) f.name: f};
    expect(files['a.jpg']!.takenAt, taken);
    expect(files['a.jpg']!.modifiedAt, photo('a').modifiedAt);
    expect(files['b.jpg']!.sizeBytes, 9);
  });

  test('the same file from two sources on two pages is saved once', () async {
    final byMediaStore = photo('a');
    final byFolder = photo('a').copyWith(
      id: '/storage/emulated/0/DCIM/a.jpg',
      uri: '/storage/emulated/0/DCIM/a.jpg',
      sourceType: FileSourceType.directFile,
    );
    for (final pages in [
      [byMediaStore, byFolder],
      [byFolder, byMediaStore],
    ]) {
      final done = index.refresh();
      for (final f in pages) {
        gateway.send([f]);
      }
      gateway.finish();
      await done;
      final files = await index.allFiles();
      expect(files.single.sourceType, FileSourceType.mediaStore);
    }

    // Without media access only the folder still lists it.
    await scanAll([byFolder]);
    expect((await index.allFiles()).single.uri, byFolder.uri);
  });

  test(
    'more files than one database statement can hold are all saved',
    () async {
      await scanAll([for (var i = 0; i < 1300; i++) photo('f$i')]);
      expect(index.totalCount, 1300);
      await scanAll([for (var i = 100; i < 1300; i++) photo('f$i')]);
      expect(index.totalCount, 1200);
    },
  );
}
