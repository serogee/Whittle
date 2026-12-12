import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:whittle/data/storage_gateway.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/widgets/file_preview_surface.dart';
import 'package:whittle/widgets/file_thumbnail.dart';
import 'package:whittle/widgets/preview_image_cache.dart';
import 'package:whittle/widgets/tab_visibility.dart';

import '../support/fake_video_platform.dart';

// 1x1 transparent PNG (valid decodable image bytes).
final Uint8List _tinyPng = Uint8List.fromList([
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
]);

class _SpyStorageGateway extends StorageGateway {
  int readImageBytesCalls = 0;
  int getThumbnailCalls = 0;
  int? lastThumbMaxW;
  int? lastThumbMaxH;
  Uint8List? thumbnailResult;
  Uint8List? rawImageResult;

  @override
  Future<void> initialize() async {}

  @override
  Future<AccessStatus> getAccessStatus() async =>
      const AccessStatus(hasMediaAccess: true, locations: []);

  @override
  Future<bool> requestMediaPermissions() async => true;

  @override
  Future<StorageLocation?> pickFolderTree() async => null;

  @override
  Future<void> releaseFolderTree(String uri) async {}

  @override
  Future<List<StorageLocation>> listAccessibleLocations() async => const [];

  @override
  Future<List<FileEntry>> listDirectory(
    String directoryUri, {
    bool recursive = false,
    bool excludeProtected = true,
  }) async => const [];

  @override
  Future<List<FileEntry>> listAllAccessibleFiles({
    bool excludeProtected = true,
  }) async => const [];

  @override
  Future<Uint8List?> getThumbnail(
    FileEntry file, {
    int maxWidth = 360,
    int maxHeight = 360,
  }) async {
    getThumbnailCalls++;
    lastThumbMaxW = maxWidth;
    lastThumbMaxH = maxHeight;
    return thumbnailResult;
  }

  @override
  Future<Uint8List?> readImageBytes(FileEntry file) async {
    readImageBytesCalls++;
    return rawImageResult;
  }

  @override
  Future<TextExcerptPage> readTextExcerpt(
    FileEntry file, {
    int offset = 0,
    int maxBytes = 24576,
  }) async => const TextExcerptPage(
    text: '',
    nextOffset: 0,
    hasMore: false,
    totalBytes: 0,
  );

  @override
  Future<Uint8List?> readByteRange(
    FileEntry file, {
    required int offset,
    required int length,
  }) async => null;

  @override
  Future<IdentityCheckResult> verifyFileIdentity(FileEntry file) async =>
      IdentityCheckResult(state: IdentityState.verified, refreshedFile: file);

  @override
  Future<bool> checkDestinationAvailable(String destinationUri) async => true;

  @override
  Future<FileOperationResult> createFolder(
    String parentUri,
    String folderName,
  ) async => const FileOperationResult(outcome: FileOpOutcome.succeeded);

  @override
  Future<FileOperationResult> renameEntry(
    FileEntry entry,
    String newName,
  ) async => const FileOperationResult(outcome: FileOpOutcome.succeeded);

  @override
  Future<FileOperationResult> moveEntry(
    FileEntry source,
    String destinationFolderUri, {
    ConflictStrategy conflict = ConflictStrategy.ask,
  }) async => const FileOperationResult(outcome: FileOpOutcome.succeeded);

  @override
  Future<FileOperationResult> copyEntry(
    FileEntry source,
    String destinationFolderUri, {
    ConflictStrategy conflict = ConflictStrategy.ask,
  }) async => const FileOperationResult(outcome: FileOpOutcome.succeeded);

  @override
  Future<FileOperationResult> trashEntry(FileEntry entry) async =>
      const FileOperationResult(outcome: FileOpOutcome.succeeded);

  @override
  Future<FileOperationResult> deleteEntryPermanently(FileEntry entry) async =>
      const FileOperationResult(outcome: FileOpOutcome.succeeded);

  @override
  Future<bool> openWith(FileEntry entry) async => true;
}

FileEntry _makeEntry({
  required String id,
  required String uri,
  required String name,
  required String extension,
  required FileCategory category,
  required PreviewCapability previewCapability,
  String? localPath,
  int? durationMs,
}) {
  return FileEntry(
    id: id,
    uri: uri,
    physicalKey: 'dcim/camera/$name',
    localPath: localPath,
    name: name,
    extension: extension,
    parentPath: 'DCIM/Camera',
    parentName: 'Camera',
    sizeBytes: _tinyPng.length,
    modifiedAt: DateTime(2026, 12, 1),
    durationMs: durationMs,
    category: category,
    previewCapability: previewCapability,
    safetyWarning: SafetyWarningLevel.none,
    sourceType: localPath != null
        ? FileSourceType.directFile
        : FileSourceType.mediaStore,
    isAccessible: true,
  );
}

void main() {
  late Directory tempDir;

  setUpAll(() {
    tempDir = Directory.systemTemp.createTempSync('whittle_preview_test_');
  });

  tearDownAll(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  setUp(() {
    PreviewImageCache.clearForTests();
    FileThumbnail.clearCacheForTests();
  });

  tearDown(() {
    PreviewImageCache.clearForTests();
    FileThumbnail.clearCacheForTests();
  });

  testWidgets(
    'static local image decodes directly via ResizeImagePolicy.fit with zero gateway byte copy',
    (WidgetTester tester) async {
      final imgFile = File('${tempDir.path}/photo.png')
        ..writeAsBytesSync(_tinyPng, flush: true);
      final gateway = _SpyStorageGateway();

      final entry = _makeEntry(
        id: 'local_1',
        uri: 'content://media/external/images/media/1',
        localPath: imgFile.path,
        name: 'photo.png',
        extension: 'png',
        category: FileCategory.images,
        previewCapability: PreviewCapability.image,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: WTheme.light(),
          home: Scaffold(
            body: FilePreviewSurface(file: entry, gateway: gateway),
          ),
        ),
      );
      await tester.pump();

      expect(gateway.readImageBytesCalls, 0);
      expect(gateway.getThumbnailCalls, 0);

      final imageWidget = tester.widget<Image>(find.byType(Image));
      expect(imageWidget.image, isA<ResizeImage>());
      final resized = imageWidget.image as ResizeImage;
      expect(resized.policy, ResizeImagePolicy.fit);
      expect(resized.width, isNotNull);
      expect(resized.height, isNotNull);
      expect(resized.imageProvider, isA<FileImage>());
    },
  );

  testWidgets(
    'content:// static image requests screen-bounded getThumbnail instead of full readImageBytes',
    (WidgetTester tester) async {
      final gateway = _SpyStorageGateway()..thumbnailResult = _tinyPng;

      final entry = _makeEntry(
        id: 'media_2',
        uri: 'content://media/external/images/media/2',
        name: 'camera.jpg',
        extension: 'jpg',
        category: FileCategory.images,
        previewCapability: PreviewCapability.image,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: WTheme.light(),
          home: Scaffold(
            body: FilePreviewSurface(file: entry, gateway: gateway),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(gateway.getThumbnailCalls, 1);
      expect(gateway.readImageBytesCalls, 0);
      expect(gateway.lastThumbMaxW, greaterThanOrEqualTo(360));
      expect(gateway.lastThumbMaxH, greaterThanOrEqualTo(360));

      final imageWidget = tester.widget<Image>(find.byType(Image));
      expect(imageWidget.image, isA<ResizeImage>());
      final resized = imageWidget.image as ResizeImage;
      expect(resized.policy, ResizeImagePolicy.fit);
      expect(resized.imageProvider, isA<MemoryImage>());
    },
  );

  testWidgets(
    'animated local image stays unresized so animation frames are preserved',
    (WidgetTester tester) async {
      final gifFile = File('${tempDir.path}/anim.gif')
        ..writeAsBytesSync(_tinyPng, flush: true);
      final gateway = _SpyStorageGateway();

      final entry = _makeEntry(
        id: 'gif_3',
        uri: gifFile.path,
        localPath: gifFile.path,
        name: 'anim.gif',
        extension: 'gif',
        category: FileCategory.animatedImages,
        previewCapability: PreviewCapability.animatedImage,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: WTheme.light(),
          home: Scaffold(
            body: FilePreviewSurface(file: entry, gateway: gateway),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(gateway.readImageBytesCalls, 0);
      final imageWidget = tester.widget<Image>(find.byType(Image));
      expect(imageWidget.image, isA<FileImage>());
      expect(imageWidget.image, isNot(isA<ResizeImage>()));
    },
  );

  testWidgets(
    'video shows still frame immediately and avoids initializing player when inactive',
    (WidgetTester tester) async {
      final gateway = _SpyStorageGateway()..thumbnailResult = _tinyPng;

      final entry = _makeEntry(
        id: 'vid_4',
        uri: 'content://media/external/video/media/4',
        name: 'clip.mp4',
        extension: 'mp4',
        category: FileCategory.videos,
        previewCapability: PreviewCapability.video,
        durationMs: 12000,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: WTheme.light(),
          home: Scaffold(
            body: FilePreviewSurface(
              file: entry,
              gateway: gateway,
              isActive: false,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(gateway.getThumbnailCalls, 1);
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('0:12'), findsOneWidget);
    },
  );

  testWidgets(
    'PreviewImageCache.prefetch warms lookahead image and video still frame safely',
    (WidgetTester tester) async {
      final gateway = _SpyStorageGateway()..thumbnailResult = _tinyPng;
      final imgEntry = _makeEntry(
        id: 'prefetch_img',
        uri: 'content://media/external/images/media/9',
        name: 'next.jpg',
        extension: 'jpg',
        category: FileCategory.images,
        previewCapability: PreviewCapability.image,
      );
      final vidEntry = _makeEntry(
        id: 'prefetch_vid',
        uri: 'content://media/external/video/media/10',
        name: 'next.mp4',
        extension: 'mp4',
        category: FileCategory.videos,
        previewCapability: PreviewCapability.video,
      );

      late BuildContext capturedContext;
      await tester.pumpWidget(
        MaterialApp(
          theme: WTheme.light(),
          home: Builder(
            builder: (ctx) {
              capturedContext = ctx;
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      await tester.runAsync(() async {
        await PreviewImageCache.prefetch(capturedContext, imgEntry, gateway);
        await PreviewImageCache.prefetch(capturedContext, vidEntry, gateway);
      });

      expect(gateway.getThumbnailCalls, 2);
      expect(FileThumbnail.cachedBytesFor(imgEntry), isNotNull);
      expect(FileThumbnail.cachedBytesFor(vidEntry), isNotNull);
    },
  );

  testWidgets('a warmed content:// image shows in its first frame', (
    WidgetTester tester,
  ) async {
    final gateway = _SpyStorageGateway()..thumbnailResult = _tinyPng;
    final entry = _makeEntry(
      id: 'warm_img',
      uri: 'content://media/external/images/media/11',
      name: 'warm.jpg',
      extension: 'jpg',
      category: FileCategory.images,
      previewCapability: PreviewCapability.image,
    );
    late BuildContext capturedContext;
    await tester.pumpWidget(
      MaterialApp(
        theme: WTheme.light(),
        home: Builder(
          builder: (ctx) {
            capturedContext = ctx;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    await tester.runAsync(
      () => PreviewImageCache.prefetch(capturedContext, entry, gateway),
    );
    expect(gateway.getThumbnailCalls, 1);

    await tester.pumpWidget(
      MaterialApp(
        theme: WTheme.light(),
        home: Scaffold(
          body: FilePreviewSurface(file: entry, gateway: gateway),
        ),
      ),
    );

    // No second frame and no second request: it came from the cache.
    expect(find.byType(CircularProgressIndicator), findsNothing);
    final image = tester.widget<Image>(find.byType(Image).first);
    expect(image.image, isA<ResizeImage>());
    expect((image.image as ResizeImage).imageProvider, isA<MemoryImage>());
    expect(gateway.getThumbnailCalls, 1);
  });

  group('video players', () {
    late FakeVideoPlatform platform;
    late _SpyStorageGateway gateway;

    setUp(() {
      platform = FakeVideoPlatform.install();
      gateway = _SpyStorageGateway()..thumbnailResult = _tinyPng;
    });

    FileEntry clip(int n) => _makeEntry(
      id: 'clip_$n',
      uri: 'content://media/external/video/media/$n',
      name: 'clip_$n.mp4',
      extension: 'mp4',
      category: FileCategory.videos,
      previewCapability: PreviewCapability.video,
    );

    Future<void> show(
      WidgetTester tester,
      FileEntry file, {
      bool active = true,
      bool tabActive = true,
    }) => tester.pumpWidget(
      MaterialApp(
        theme: WTheme.light(),
        home: Scaffold(
          body: AppTabVisibility(
            isActive: tabActive,
            child: FilePreviewSurface(
              file: file,
              gateway: gateway,
              isActive: active,
            ),
          ),
        ),
      ),
    );

    /// Past the settle delay, and through every pending platform reply.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Finder playing() => find.byTooltip('Play');

    testWidgets('never overlap when swiping through several videos', (
      tester,
    ) async {
      platform.releaseDelay = const Duration(milliseconds: 250);
      for (var n = 0; n < 5; n++) {
        await show(tester, clip(n));
        // Long enough to start opening, shorter than a release.
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump(const Duration(milliseconds: 1));
      }
      await settle(tester);

      expect(platform.mostAlive, 1);
      expect(platform.alive, hasLength(1));
      expect(platform.openedUris.last, endsWith('/4'));
      expect(playing(), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await settle(tester);
      expect(platform.alive, isEmpty);
    });

    testWidgets('a card left while opening plays when it returns', (
      tester,
    ) async {
      platform.holdOpening = true;
      await show(tester, clip(1));
      await tester.pump(const Duration(milliseconds: 200));
      expect(platform.alive, hasLength(1));

      await show(tester, clip(1), active: false);
      await settle(tester);
      expect(platform.alive, isEmpty);

      platform.holdOpening = false;
      await show(tester, clip(1));
      await settle(tester);
      expect(platform.alive, hasLength(1));
      expect(playing(), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await settle(tester);
    });

    testWidgets('a hidden tab releases it and reopens at the same place', (
      tester,
    ) async {
      await show(tester, clip(1));
      await settle(tester);
      tester.widget<Slider>(find.byType(Slider)).onChanged!(
        const Duration(seconds: 7).inMilliseconds.toDouble(),
      );
      await settle(tester);

      await show(tester, clip(1), tabActive: false);
      await settle(tester);
      expect(platform.alive, isEmpty);

      await show(tester, clip(1));
      await settle(tester);
      expect(platform.alive, hasLength(1));
      expect(platform.positions[platform.alive.single], 7000);
      await tester.pumpWidget(const SizedBox.shrink());
      await settle(tester);
    });

    testWidgets('leaving the app releases it, coming back reopens it', (
      tester,
    ) async {
      await show(tester, clip(1));
      await settle(tester);
      final binding = tester.binding;

      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await settle(tester);
      expect(platform.alive, hasLength(1), reason: 'still on screen');

      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await settle(tester);
      expect(platform.alive, isEmpty);

      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);
      expect(platform.alive, hasLength(1));
      await tester.pumpWidget(const SizedBox.shrink());
      await settle(tester);
    });

    testWidgets('a video that cannot open shows it once, and the next plays', (
      tester,
    ) async {
      platform.failToCreate = true;
      await show(tester, clip(1));
      await settle(tester);
      expect(find.byIcon(Symbols.play_arrow_rounded), findsOneWidget);
      expect(playing(), findsNothing);

      platform.failToCreate = false;
      await show(tester, clip(2));
      await settle(tester);
      expect(playing(), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await settle(tester);
    });
  });
}
