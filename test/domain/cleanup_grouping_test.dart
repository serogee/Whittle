import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/domain/cleanup_grouping.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/models/file_entry.dart';

void main() {
  FileEntry makeFile({
    required String id,
    required String name,
    required String parentPath,
    required int sizeBytes,
    required DateTime modifiedAt,
    FileCategory category = FileCategory.images,
    String ext = 'jpg',
  }) {
    return FileEntry(
      id: id,
      uri: 'content://media/external/images/media/$id',
      physicalKey: 'primary/$parentPath/$name:$sizeBytes',
      name: name,
      extension: ext,
      parentPath: parentPath,
      parentName: parentPath.split('/').last,
      sizeBytes: sizeBytes,
      modifiedAt: modifiedAt,
      category: category,
      previewCapability: PreviewCapability.image,
      safetyWarning: SafetyWarningLevel.none,
      sourceType: FileSourceType.mediaStore,
    );
  }

  final files = [
    makeFile(
      id: '1',
      name: 'a.jpg',
      parentPath: 'Internal Storage/DCIM/Camera',
      sizeBytes: 3000,
      modifiedAt: DateTime(2026, 11, 20),
    ),
    makeFile(
      id: '2',
      name: 'b.png',
      parentPath: 'Internal Storage/DCIM/Screenshots',
      sizeBytes: 1000,
      modifiedAt: DateTime(2026, 11, 10),
      ext: 'png',
    ),
    makeFile(
      id: '3',
      name: 'clip.mp4',
      parentPath: 'Internal Storage/Downloads',
      sizeBytes: 8000,
      modifiedAt: DateTime(2026, 10, 5),
      category: FileCategory.videos,
      ext: 'mp4',
    ),
    makeFile(
      id: '4',
      name: 'doc.pdf',
      parentPath: 'Internal Storage/Downloads',
      sizeBytes: 500,
      modifiedAt: DateTime(2026, 9, 1),
      category: FileCategory.documents,
      ext: 'pdf',
    ),
  ];

  test(
    'groups by folder respecting This folder only vs Include subfolders',
    () {
      final flat = buildCleanupGroups(
        files: files,
        groupBy: CleanupGroupBy.folder,
        filterSelection: FilterSelection.all(),
        sort: CleanupGroupSort.alphaAsc,
        includeSubfolders: false,
      );
      expect(flat.map((g) => g.title).toList(), [
        'Camera',
        'Downloads',
        'Screenshots',
      ]);

      final rolledUp = buildCleanupGroups(
        files: files,
        groupBy: CleanupGroupBy.folder,
        filterSelection: FilterSelection.all(),
        sort: CleanupGroupSort.alphaAsc,
        includeSubfolders: true,
      );
      expect(rolledUp.map((g) => g.title).toList(), ['DCIM', 'Downloads']);
      expect(rolledUp.first.totalCount, 2);
    },
  );

  test(
    'grouping switches preserve active FilterSelection (Simple and Advanced)',
    () {
      // Advanced format filter: only .jpg from images and .pdf from documents.
      final customFilter = FilterSelection.none()
          .toggleFormat(FileCategory.images, 'jpg')
          .toggleFormat(FileCategory.documents, 'pdf');

      final byType = buildCleanupGroups(
        files: files,
        groupBy: CleanupGroupBy.fileType,
        filterSelection: customFilter,
        sort: CleanupGroupSort.alphaAsc,
      );
      expect(byType.map((g) => g.title).toList(), ['Documents', 'Images']);
      expect(byType.last.totalCount, 1);

      final byDate = buildCleanupGroups(
        files: files,
        groupBy: CleanupGroupBy.dateRange,
        filterSelection: customFilter,
        sort: CleanupGroupSort.newest,
      );
      expect(byDate.map((g) => g.title).toList(), [
        'November 2026',
        'September 2026',
      ]);
    },
  );

  test('all 9 sort options order groups deterministically', () {
    final applied = {WhittleDatabase.reviewedFileKey(files[0])};

    List<String> titlesFor(CleanupGroupSort sort) => buildCleanupGroups(
      files: files,
      groupBy: CleanupGroupBy.folder,
      filterSelection: FilterSelection.all(),
      sort: sort,
      appliedKeys: applied,
    ).map((g) => g.title).toList();

    expect(titlesFor(CleanupGroupSort.alphaAsc), [
      'Camera',
      'Downloads',
      'Screenshots',
    ]);
    expect(titlesFor(CleanupGroupSort.alphaDesc), [
      'Screenshots',
      'Downloads',
      'Camera',
    ]);
    expect(titlesFor(CleanupGroupSort.mostFiles).first, 'Downloads');
    expect(titlesFor(CleanupGroupSort.fewestFiles).last, 'Downloads');
    expect(titlesFor(CleanupGroupSort.largestSize), [
      'Downloads',
      'Camera',
      'Screenshots',
    ]);
    expect(titlesFor(CleanupGroupSort.smallestSize), [
      'Screenshots',
      'Camera',
      'Downloads',
    ]);
    expect(titlesFor(CleanupGroupSort.newest).first, 'Camera');
    expect(titlesFor(CleanupGroupSort.oldest).first, 'Downloads');
    // Camera is 1/1 reviewed (1.0); Downloads and Screenshots are 0.0 -> Camera last.
    expect(titlesFor(CleanupGroupSort.leastReviewed).last, 'Camera');
  });

  test(
    'strikethrough activates only for applied decisions, never pending ones',
    () {
      final cameraKey = WhittleDatabase.reviewedFileKey(files[0]);

      final withPendingOnly = buildCleanupGroups(
        files: files,
        groupBy: CleanupGroupBy.folder,
        filterSelection: FilterSelection.all(),
        sort: CleanupGroupSort.alphaAsc,
        pendingKeys: {cameraKey},
      );
      final camPending = withPendingOnly.firstWhere((g) => g.title == 'Camera');
      expect(camPending.reviewedCount, 1);
      expect(camPending.isCompleted, isFalse);

      final withApplied = buildCleanupGroups(
        files: files,
        groupBy: CleanupGroupBy.folder,
        filterSelection: FilterSelection.all(),
        sort: CleanupGroupSort.alphaAsc,
        appliedKeys: {cameraKey},
      );
      final camApplied = withApplied.firstWhere((g) => g.title == 'Camera');
      expect(camApplied.reviewedCount, 1);
      expect(camApplied.isCompleted, isTrue);
    },
  );

  test('filesForSession applies item count limit newest first', () {
    final many = [
      for (var i = 0; i < 65; i++)
        makeFile(
          id: 'm$i',
          name: 'img_$i.jpg',
          parentPath: 'Internal Storage/DCIM/Camera',
          sizeBytes: 1000,
          modifiedAt: DateTime(2026, 1, 1).add(Duration(days: i)),
        ),
    ];
    final group = buildCleanupGroups(
      files: many,
      groupBy: CleanupGroupBy.folder,
      filterSelection: FilterSelection.all(),
      sort: CleanupGroupSort.alphaAsc,
    ).single;

    final capped = group.filesForSession(CleanupItemLimit.newest50);
    expect(capped, hasLength(50));
    expect(capped.first.name, 'img_64.jpg');
    expect(capped.last.name, 'img_15.jpg');
  });

  test(
    'reviewed progress matches photos kept in Files against MediaStore entries',
    () async {
      final db = WhittleDatabase(inMemory: true);
      try {
        final plainPhoto = FileEntry(
          id: '/storage/emulated/0/DCIM/Camera/IMG_1.jpg',
          uri: '/storage/emulated/0/DCIM/Camera/IMG_1.jpg',
          physicalKey: 'primary/dcim/camera/img_1.jpg:4096',
          name: 'IMG_1.jpg',
          extension: 'jpg',
          parentPath: 'Internal Storage/DCIM/Camera',
          parentName: 'Camera',
          sizeBytes: 4096,
          modifiedAt: DateTime(2026, 3, 1),
          category: FileCategory.images,
          previewCapability: PreviewCapability.image,
          safetyWarning: SafetyWarningLevel.none,
          sourceType: FileSourceType.directFile,
        );
        final mediaStorePhoto = FileEntry(
          id: 'content://media/external/images/media/77',
          uri: 'content://media/external/images/media/77',
          physicalKey: 'primary/dcim/camera/img_1.jpg:4096',
          name: 'IMG_1.jpg',
          extension: 'jpg',
          parentPath: 'DCIM/Camera',
          parentName: 'Camera',
          sizeBytes: 4096,
          modifiedAt: DateTime(2026, 3, 1),
          category: FileCategory.images,
          previewCapability: PreviewCapability.image,
          safetyWarning: SafetyWarningLevel.none,
          sourceType: FileSourceType.mediaStore,
        );

        await db.markFilesAppliedReviewed([plainPhoto]);
        final progress = await db.loadReviewedProgressKeys();

        final groups = buildCleanupGroups(
          files: [mediaStorePhoto],
          groupBy: CleanupGroupBy.folder,
          filterSelection: FilterSelection.all(),
          sort: CleanupGroupSort.alphaAsc,
          appliedKeys: progress.appliedKeys,
          pendingKeys: progress.pendingKeys,
        );
        expect(groups, hasLength(1));
        expect(groups.single.reviewedCount, 1);
        expect(groups.single.appliedCount, 1);
        expect(groups.single.isCompleted, isTrue);
      } finally {
        await db.close();
      }
    },
  );
}
