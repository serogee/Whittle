import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/android_storage_gateway.dart';
import 'package:whittle/domain/models/file_entry.dart';

/// The messages between the app and Android during a scan.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.whittle/storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<String> calls;
  late List<String> headersRead;

  Map<String, Object?> file(String name, {int size = 10, int? takenAt}) => {
    'uri': 'content://media/external/images/media/$name',
    'physicalKey': 'primary/dcim/$name:$size',
    'name': name,
    'parentPath': 'DCIM',
    'sizeBytes': size,
    'modifiedAt': 1000,
    'takenAt': takenAt,
    'sourceType': 'mediaStore',
  };

  /// Answers like Android would, with [pages] and then the end or [error].
  void answer(List<List<Map<String, Object?>>> pages, {bool error = false}) {
    calls = [];
    headersRead = [];
    var next = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'startScan':
          return 7;
        case 'nextScanPage':
          expect((call.arguments as Map)['scan'], 7);
          if (next < pages.length) return pages[next++];
          if (error) throw PlatformException(code: 'WHITTLE_IO');
          return null;
        case 'readHeaders':
          final uris = ((call.arguments as Map)['uris'] as List).cast<String>();
          headersRead.addAll(uris);
          // An MPEG transport stream repeats this byte every 188 bytes.
          return [
            for (final _ in uris)
              Uint8List(400)
                ..[0] = 0x47
                ..[188] = 0x47
                ..[376] = 0x47,
          ];
      }
      return null;
    });
  }

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('a few files of a folder are asked for by themselves', () async {
    final asked = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      asked.add(call);
      return [file('a.jpg')];
    });
    final found = await AndroidStorageGateway().entriesIn('content://tree', [
      (uri: 'content://tree/a.jpg', name: 'a.jpg'),
      (uri: null, name: 'b.jpg'),
    ]);
    expect(found.single.name, 'a.jpg');
    expect(asked.single.method, 'entriesIn');
    expect(asked.single.arguments, {
      'folder': 'content://tree',
      'files': [
        {'uri': 'content://tree/a.jpg', 'name': 'a.jpg'},
        {'uri': null, 'name': 'b.jpg'},
      ],
    });
  });

  test('pages arrive one by one, and the scan is closed', () async {
    answer([
      [file('a.jpg', takenAt: 500), file('b.jpg', takenAt: 0)],
      [file('c.jpg')],
    ]);
    final pages = await AndroidStorageGateway().scanFiles().toList();
    expect(
      [
        for (final p in pages) [for (final f in p) f.name],
      ],
      [
        ['a.jpg', 'b.jpg'],
        ['c.jpg'],
      ],
    );
    expect(pages.first[0].takenAt, DateTime.fromMillisecondsSinceEpoch(500));
    expect(pages.first[1].takenAt, isNull);
    expect(calls.last, 'endScan');
  });

  test('a scan that fails reports it, and is closed', () async {
    answer([
      [file('a.jpg')],
    ], error: true);
    await expectLater(
      AndroidStorageGateway().scanFiles(),
      emitsInOrder([hasLength(1), emitsError(isA<PlatformException>())]),
    );
    expect(calls.last, 'endScan');
  });

  test('only new and changed files are opened to tell what they are', () async {
    answer([
      [file('same.ts'), file('changed.ts', size: 99), file('new.ts')],
    ]);
    FileEntry saved(String name) => FileEntry.fromJson({
      'id': name,
      'uri': 'content://media/external/images/media/$name',
      'name': name,
      'extension': 'ts',
      'sizeBytes': 10,
      'modifiedAt': 1000,
      'category': 'codeAndText',
      'previewCapability': 'textExcerpt',
    });
    final files =
        (await AndroidStorageGateway()
                .scanFiles(
                  savedFiles: (uris) async => {
                    for (final f in [saved('same.ts'), saved('changed.ts')])
                      f.uri: f,
                  },
                )
                .toList())
            .single;

    expect(
      [for (final u in headersRead) u.split('/').last],
      ['changed.ts', 'new.ts'],
    );
    expect(
      [for (final f in files) f.category],
      [FileCategory.codeAndText, FileCategory.videos, FileCategory.videos],
    );
  });
}
