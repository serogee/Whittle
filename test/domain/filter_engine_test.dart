import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/domain/filter_engine.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/models/file_entry.dart';

FileEntry _makeFile(
  String name,
  String ext,
  FileCategory cat,
  DateTime modified,
) {
  return FileEntry(
    id: name,
    uri: '/demo/$name',
    physicalKey: '/demo/$name',
    name: name,
    extension: ext,
    parentPath: '/demo',
    parentName: 'demo',
    sizeBytes: 1024,
    modifiedAt: modified,
    category: cat,
    previewCapability: PreviewCapability.metadataCard,
    sourceType: FileSourceType.directFile,
  );
}

void main() {
  group('FilterSelection & FilterEngine', () {
    test(
      'Simple and Advanced modes share one state and reflect partial selection',
      () {
        var sel = FilterSelection.none();
        sel = sel.toggleFormat(FileCategory.images, 'png');
        sel = sel.toggleFormat(FileCategory.videos, 'mp4');

        expect(
          sel.stateForCategory(FileCategory.images),
          CategorySelectionState.partial,
        );
        expect(
          sel.stateForCategory(FileCategory.videos),
          CategorySelectionState.partial,
        );
        expect(
          sel.stateForCategory(FileCategory.documents),
          CategorySelectionState.none,
        );

        // Toggling a partially selected category in Simple mode selects all of it.
        sel = sel.toggleCategory(FileCategory.images);
        expect(
          sel.stateForCategory(FileCategory.images),
          CategorySelectionState.all,
        );
        expect(sel.isFormatSelected(FileCategory.images, 'jpg'), isTrue);
        expect(sel.isFormatSelected(FileCategory.images, 'png'), isTrue);

        // Toggling again deselects the whole category.
        sel = sel.toggleCategory(FileCategory.images);
        expect(
          sel.stateForCategory(FileCategory.images),
          CategorySelectionState.none,
        );
      },
    );

    test('applies date range and post-filter item limit newest first', () {
      final now = DateTime(2026, 11, 21, 12, 0);
      final files = [
        _makeFile(
          'old.png',
          'png',
          FileCategory.images,
          now.subtract(const Duration(days: 60)),
        ),
        _makeFile(
          'mid.png',
          'png',
          FileCategory.images,
          now.subtract(const Duration(days: 5)),
        ),
        _makeFile(
          'newest.mp4',
          'mp4',
          FileCategory.videos,
          now.subtract(const Duration(hours: 2)),
        ),
        _makeFile(
          'doc.pdf',
          'pdf',
          FileCategory.documents,
          now.subtract(const Duration(hours: 1)),
        ),
      ];

      var sel = FilterSelection.none()
          .toggleCategory(FileCategory.images)
          .toggleCategory(FileCategory.videos);

      final result = FilterEngine.apply(
        files,
        FastCleanupQuery(
          grouping: CleanupGrouping.itemCount,
          filterSelection: sel,
          datePreset: DateRangePreset.last30Days,
          itemLimit: 2,
        ),
        now: now,
      );

      // doc.pdf excluded by type, old.png excluded by date; remaining sorted newest first.
      expect(result.map((f) => f.name).toList(), ['newest.mp4', 'mid.png']);
    });
  });
}
