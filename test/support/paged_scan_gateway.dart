import 'dart:async';

import 'package:whittle/domain/models/file_entry.dart';

import 'local_storage_gateway.dart';

/// Lists files only when the test sends them, so a scan can be held halfway,
/// fail, or finish on demand.
class PagedScanGateway extends LocalTestStorageGateway {
  PagedScanGateway({super.customRoot});

  @override
  String get internalStorageRoot => '/storage/emulated/0';

  StreamController<List<FileEntry>> _pages = StreamController();

  /// The app is waiting for the next page.
  bool get isScanning => _pages.hasListener;

  void send(List<FileEntry> page) => _pages.add(page);

  void fail() {
    _pages.addError(Exception('storage went away'));
    finish();
  }

  void finish() {
    _pages.close();
  }

  @override
  Stream<List<FileEntry>> scanFiles({
    Future<Map<String, FileEntry>> Function(List<String> uris)? savedFiles,
  }) async* {
    try {
      yield* _pages.stream;
    } finally {
      _pages = StreamController();
    }
  }
}

/// A photo the media library knows about, always the same for one [name].
FileEntry photo(String name, {String folder = 'DCIM'}) => FileEntry(
  id: 'content://media/external/images/media/$name',
  uri: 'content://media/external/images/media/$name',
  physicalKey: 'primary/${folder.toLowerCase()}/$name.jpg:100',
  name: '$name.jpg',
  extension: 'jpg',
  parentPath: folder,
  parentName: folder.split('/').last,
  sizeBytes: 100,
  modifiedAt: DateTime(2026, 3, 1, 12),
  category: FileCategory.images,
  previewCapability: PreviewCapability.image,
  sourceType: FileSourceType.mediaStore,
);
