import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/domain/cleanup_grouping.dart';
import 'package:whittle/domain/library_reviews.dart';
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
        groupBy: CleanupGroupBy.month,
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
    final reviews = LibraryReviews(keptAt: {files[0].uri: DateTime(2026, 12)});

    List<String> titlesFor(CleanupGroupSort sort) => buildCleanupGroups(
      files: files,
      groupBy: CleanupGroupBy.folder,
      filterSelection: FilterSelection.all(),
      sort: sort,
      reviews: reviews,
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
    // Two files left, then one, then none.
    expect(titlesFor(CleanupGroupSort.mostLeft), [
      'Downloads',
      'Screenshots',
      'Camera',
    ]);
  });

  group('what is left in a group', () {
    final camera = [
      for (var day = 1; day <= 4; day++)
        makeFile(
          id: 'c$day',
          name: 'img_$day.jpg',
          parentPath: 'DCIM/Camera',
          sizeBytes: 1000,
          modifiedAt: DateTime(2026, 11, day),
        ),
    ];

    CleanupGroup groupWith({
      List<int> kept = const [],
      List<int> marked = const [],
      DateTime? keptAt,
    }) => buildCleanupGroups(
      files: camera,
      groupBy: CleanupGroupBy.folder,
      filterSelection: FilterSelection.all(),
      sort: CleanupGroupSort.alphaAsc,
      reviews: LibraryReviews(
        keptAt: {
          for (final day in kept)
            camera[day - 1].uri: keptAt ?? DateTime(2026, 12),
        },
        markedKeys: {for (final day in marked) ...camera[day - 1].reviewKeys},
      ),
    ).single;

    test('kept files and files marked elsewhere do not count', () {
      final group = groupWith(kept: [1], marked: [2]);
      expect(group.totalCount, 4);
      expect(group.left.map((f) => f.name), ['img_4.jpg', 'img_3.jpg']);
      expect(group.statusLabel, '2 left to review');
      expect(group.isCompleted, isFalse);
    });

    test('only newer files left are called new', () {
      final lastReview = DateTime(2026, 11, 2, 12);
      expect(groupWith(kept: [1, 2], keptAt: lastReview).statusLabel, '2 new');
      expect(
        groupWith(kept: [1, 3], keptAt: lastReview).statusLabel,
        '2 left to review',
        reason: 'the photo of day 2 was already there',
      );
    });

    test('marks that are not applied never complete a group', () {
      final marked = groupWith(kept: [1, 2], marked: [3, 4]);
      expect(marked.isCompleted, isFalse);
      expect(marked.statusLabel, 'All marked, not applied yet');

      final kept = groupWith(kept: [1, 2, 3, 4]);
      expect(kept.isCompleted, isTrue);
      expect(kept.statusLabel, 'All reviewed');
    });
  });

  group('months', () {
    final now = DateTime(2026, 12, 11);
    FileEntry at(String id, DateTime modified, [DateTime? taken]) => makeFile(
      id: id,
      name: '$id.jpg',
      parentPath: 'DCIM',
      sizeBytes: 1000,
      modifiedAt: modified,
    ).copyWith(takenAt: taken);

    List<CleanupGroup> months(
      List<FileEntry> files, {
      CleanupGroupSort sort = CleanupGroupSort.newest,
      CleanupAgeFilter age = CleanupAgeFilter.any,
    }) => buildCleanupGroups(
      files: files,
      groupBy: CleanupGroupBy.month,
      filterSelection: FilterSelection.all(),
      sort: sort,
      ageFilter: age,
      now: now,
    );

    test('use the date taken, unless it cannot be right', () {
      final copied = DateTime(2026, 12, 1);
      final groups = months([
        at('old', copied, DateTime(2020, 8, 3)),
        at('none', copied),
        at('zero', copied, DateTime.fromMillisecondsSinceEpoch(0)),
        at('future', copied, DateTime(2031, 1, 1)),
      ]);
      expect(
        [for (final g in groups) g.title],
        ['December 2026', 'August 2020'],
      );
      expect(groups.first.totalCount, 3);
    });

    test('the age filter and the order use the same date', () {
      final files = [
        at('a', DateTime(2026, 12, 1), DateTime(2020, 8, 3)),
        at('b', DateTime(2026, 12, 2), DateTime(2020, 8, 9)),
        at('c', DateTime(2026, 12, 3)),
      ];
      final old = months(files, age: CleanupAgeFilter.year1).single;
      expect(old.title, 'August 2020');
      expect([for (final f in old.files) f.name], ['b.jpg', 'a.jpg']);
    });

    test('follow the calendar, not the alphabet', () {
      final files = [
        at('a', DateTime(2026, 4, 1)),
        at('b', DateTime(2025, 4, 1)),
        at('c', DateTime(2025, 12, 1)),
      ];
      List<String> titles(CleanupGroupSort sort) => [
        for (final g in months(files, sort: sort)) g.title,
      ];
      const ascending = ['April 2025', 'December 2025', 'April 2026'];
      expect(titles(CleanupGroupSort.alphaAsc), ascending);
      expect(titles(CleanupGroupSort.alphaDesc), ascending.reversed);
    });
  });

  test('filters are the same only when they cover the same files', () {
    String? key({
      FilterSelection? types,
      CleanupAgeFilter age = CleanupAgeFilter.any,
      CleanupMinSizeFilter size = CleanupMinSizeFilter.any,
      CleanupItemLimit limit = CleanupItemLimit.all,
    }) => cleanupFilterKey(
      filterSelection: types ?? FilterSelection.all(),
      ageFilter: age,
      minSizeFilter: size,
      itemLimit: limit,
    );
    final images = FilterSelection.none().toggleCategory(FileCategory.images);
    final onlyJpg = FilterSelection(
      selectedFormats: {FilterSelection.formatKey(FileCategory.images, 'jpg')},
      includeOtherCategory: false,
      allTypesSelected: false,
    );
    expect(key(), isNull);
    // Both are shown as "Images".
    expect(key(types: onlyJpg), isNot(key(types: images)));
    expect(
      key(types: images),
      key(types: FilterSelection.none().toggleCategory(FileCategory.images)),
    );
    final all = {
      key(types: images),
      key(types: images, age: CleanupAgeFilter.year1),
      key(types: images, size: CleanupMinSizeFilter.mb50),
      key(types: images, limit: CleanupItemLimit.newest50),
      key(age: CleanupAgeFilter.year1),
    };
    expect(all, hasLength(5));
  });

  test('a search also tells which files of a group it found', () {
    final files = [
      for (final (i, name) in ['beach_1.jpg', 'beach_2.jpg', 'dog.jpg'].indexed)
        makeFile(
          id: name,
          name: name,
          parentPath: 'DCIM/Camera',
          sizeBytes: 10,
          modifiedAt: DateTime(2026, 11, 1 + i),
        ),
    ];
    List<CleanupGroup> search(String query) => buildCleanupGroups(
      files: files,
      groupBy: CleanupGroupBy.folder,
      filterSelection: FilterSelection.all(),
      sort: CleanupGroupSort.alphaAsc,
      searchQuery: query,
    );
    List<String>? found(String query) =>
        search(query).single.matching?.map((f) => f.name).toList();

    expect(found('beach'), ['beach_2.jpg', 'beach_1.jpg']);
    expect(search('beach').single.files, hasLength(3));
    expect(found(''), isNull);
    expect(found('camera'), isNull, reason: 'it found the folder');
    expect(found('jpg'), isNull, reason: 'it found every file');
    expect(search('cat'), isEmpty);
    expect(found('camera dog'), ['dog.jpg'], reason: 'words can be anywhere');
    expect(found('b*_2.jpg'), ['beach_2.jpg']);
    expect(search('camera cat'), isEmpty);

    // Searching again gives the same as grouping again.
    final groups = search('');
    for (final query in [
      'beach',
      'camera dog',
      'b*_2.jpg',
      'cat',
      'DCIM jpg',
    ]) {
      expect(
        [
          for (final g in searchCleanupGroups(groups, query))
            g.matching?.map((f) => f.name),
        ],
        [for (final g in search(query)) g.matching?.map((f) => f.name)],
      );
    }
  });

  test('filters are described in one short line', () {
    String? describe({
      FilterSelection? types,
      CleanupAgeFilter age = CleanupAgeFilter.any,
      CleanupMinSizeFilter size = CleanupMinSizeFilter.any,
      CleanupItemLimit limit = CleanupItemLimit.all,
    }) => describeCleanupFilters(
      filterSelection: types ?? FilterSelection.all(),
      ageFilter: age,
      minSizeFilter: size,
      itemLimit: limit,
    );
    final videos = FilterSelection.none().toggleCategory(FileCategory.videos);

    expect(describe(), isNull);
    expect(
      describe(types: videos, size: CleanupMinSizeFilter.mb50),
      'Videos, over 50 MB',
    );
    expect(
      describe(age: CleanupAgeFilter.year1, limit: CleanupItemLimit.newest50),
      'Older than 1 year, newest 50',
    );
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
        await db.replaceLibrary([mediaStorePhoto], DateTime(2026, 3, 2));

        final groups = buildCleanupGroups(
          files: [mediaStorePhoto],
          groupBy: CleanupGroupBy.folder,
          filterSelection: FilterSelection.all(),
          sort: CleanupGroupSort.alphaAsc,
          reviews: await db.loadLibraryReviews(),
        );
        expect(groups, hasLength(1));
        expect(groups.single.left, isEmpty);
        expect(groups.single.isCompleted, isTrue);
      } finally {
        await db.close();
      }
    },
  );
}
