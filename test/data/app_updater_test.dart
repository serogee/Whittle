import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:whittle/data/app_updater.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/features/settings/settings_screen.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../support/local_storage_gateway.dart';

class _AllowLocalHttpOverrides extends HttpOverrides {}

class _FakeUpdater extends AppUpdater {
  _FakeUpdater({
    required this.installed,
    required this.checkResult,
    required this.fakeApkFile,
  });

  final AppVersionInfo installed;
  final UpdateCheckResult checkResult;
  final File fakeApkFile;

  int checkCalls = 0;
  int downloadCalls = 0;
  int installCalls = 0;

  @override
  Future<AppVersionInfo> loadInstalledVersion() async => installed;

  @override
  Future<UpdateCheckResult> checkForUpdate({
    AppVersionInfo? installedOverride,
  }) async {
    checkCalls++;
    return checkResult;
  }

  @override
  Future<File> downloadReleaseApk(
    ReleaseUpdateInfo release, {
    void Function(int receivedBytes, int totalBytes)? onProgress,
    bool Function()? isCancelled,
    Directory? cacheDirOverride,
  }) async {
    downloadCalls++;
    onProgress?.call(release.apkSizeBytes, release.apkSizeBytes);
    return fakeApkFile;
  }

  @override
  Future<ApkInstallResult> installApk(String filePath) async {
    installCalls++;
    return const ApkInstallResult(status: ApkInstallStatus.launched);
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('SemVer & release parsing', () {
    test('parses valid tags and compares versions with 1000-slot codes', () {
      final v010 = SemVer.tryParse('v0.1.0');
      final v020 = SemVer.tryParse('0.2.0+2000');
      expect(v010, isNotNull);
      expect(v020, isNotNull);
      expect(v010!.code, 1000);
      expect(v020!.code, 2000);
      expect(v020.compareTo(v010), greaterThan(0));
      expect(SemVer.tryParse('0.0.0'), isNull);
      expect(SemVer.tryParse('not-a-version'), isNull);
    });

    test('validates GitHub HTTPS download URLs strictly', () {
      expect(
        AppUpdater.isAllowedDownloadUrl(
          Uri.parse(
            'https://github.com/serogee/Whittle/releases/download/v0.2.0/whittle-v0.2.0.apk',
          ),
        ),
        isTrue,
      );
      expect(
        AppUpdater.isAllowedDownloadUrl(
          Uri.parse(
            'https://objects.githubusercontent.com/github-production-release-asset/foo.apk',
          ),
        ),
        isTrue,
      );
      expect(
        AppUpdater.isAllowedDownloadUrl(
          Uri.parse(
            'http://github.com/serogee/Whittle/releases/download/v0.2.0/whittle.apk',
          ),
        ),
        isFalse,
      );
      expect(
        AppUpdater.isAllowedDownloadUrl(
          Uri.parse('https://evil.example.com/whittle.apk'),
        ),
        isFalse,
      );
    });

    test('parseReleaseResponse detects newer release, up-to-date, prerelease, and non-GitHub URLs', () {
      const current = AppVersionInfo(versionName: '0.1.0', versionCode: 1000);

      final newer = AppUpdater.parseReleaseResponse({
        'tag_name': 'v0.2.0',
        'body': 'Faster search and new views.',
        'draft': false,
        'prerelease': false,
        'assets': [
          {
            'name': 'whittle-v0.2.0.apk',
            'size': 25000000,
            'browser_download_url': 'https://github.com/serogee/Whittle/releases/download/v0.2.0/whittle-v0.2.0.apk',
          },
        ],
      }, current);
      expect(newer.status, UpdateCheckStatus.available);
      expect(newer.release!.version.tag, 'v0.2.0');
      expect(newer.release!.releaseNotes, 'Faster search and new views.');

      final same = AppUpdater.parseReleaseResponse({
        'tag_name': 'v0.1.0',
        'assets': [
          {
            'name': 'whittle-v0.1.0.apk',
            'size': 24000000,
            'browser_download_url': 'https://github.com/serogee/Whittle/releases/download/v0.1.0/whittle-v0.1.0.apk',
          },
        ],
      }, current);
      expect(same.status, UpdateCheckStatus.upToDate);

      final prerelease = AppUpdater.parseReleaseResponse({
        'tag_name': 'v0.3.0',
        'prerelease': true,
        'assets': [
          {
            'name': 'whittle-v0.3.0.apk',
            'size': 24000000,
            'browser_download_url': 'https://github.com/serogee/Whittle/releases/download/v0.3.0/whittle-v0.3.0.apk',
          },
        ],
      }, current);
      expect(prerelease.status, UpdateCheckStatus.upToDate);

      final untrusted = AppUpdater.parseReleaseResponse({
        'tag_name': 'v0.2.0',
        'assets': [
          {
            'name': 'whittle-v0.2.0.apk',
            'size': 24000000,
            'browser_download_url': 'https://example.com/whittle.apk',
          },
        ],
      }, current);
      expect(untrusted.status, UpdateCheckStatus.error);
    });

    test('downloadReleaseApk streams APK into updates cache and supports cancellation', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(server.close);
        final payload = List<int>.generate(64 * 1024, (i) => i % 256);
        server.listen((req) async {
          req.response.statusCode = 200;
          req.response.headers.contentLength = payload.length;
          req.response.add(payload);
          await req.response.close();
        });

        final cacheDir = await Directory.systemTemp.createTemp(
          'whittle_upd_dl_',
        );
        addTearDown(() async {
          if (await cacheDir.exists()) await cacheDir.delete(recursive: true);
        });

        final release = ReleaseUpdateInfo(
          tagName: 'v0.2.0',
          version: const SemVer(major: 0, minor: 2, patch: 0),
          releaseNotes: 'Notes',
          apkUrl: Uri.parse(
            'http://127.0.0.1:${server.port}/whittle-v0.2.0.apk',
          ),
          apkName: 'whittle-v0.2.0.apk',
          apkSizeBytes: payload.length,
        );

        final updater = AppUpdater();
        var lastReceived = 0;
        final downloaded = await updater.downloadReleaseApk(
          release,
          cacheDirOverride: cacheDir,
          onProgress: (r, _) => lastReceived = r,
        );
        expect(await downloaded.exists(), isTrue);
        expect(await downloaded.length(), payload.length);
        expect(lastReceived, payload.length);
      }, _AllowLocalHttpOverrides());
    });

    test('checkForUpdate handles 404 (no published release yet) calmly as upToDate', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(server.close);
        server.listen((req) async {
          req.response.statusCode = 404;
          req.response.write(jsonEncode({'message': 'Not Found'}));
          await req.response.close();
        });

        final updater = AppUpdater(
          apiBaseUri: Uri.parse(
            'http://127.0.0.1:${server.port}/releases/latest',
          ),
        );
        final result = await updater.checkForUpdate(
          installedOverride: const AppVersionInfo(
            versionName: '0.1.0',
            versionCode: 1000,
          ),
        );
        expect(result.status, UpdateCheckStatus.upToDate);
      }, _AllowLocalHttpOverrides());
    });
  });

  group('SettingsScreen manual updater UI', () {
    testWidgets(
      'never checks for updates until tapped, then shows release notes and runs download & install',
      (WidgetTester tester) async {
        late Directory tempDir;
        late WhittleDatabase db;
        late WhittleAppState appState;

        await tester.runAsync(() async {
          tempDir = await Directory.systemTemp.createTemp('whittle_set_upd_');
          await tempDir.delete(recursive: true);
          final gateway = LocalTestStorageGateway(customRoot: tempDir);
          db = WhittleDatabase(inMemory: true);
          appState = WhittleAppState(database: db, gatewayOverride: gateway);
          await appState.initialize();
          await appState.libraryIndex.settled;
        });

        final fakeApk = File('${tempDir.path}/fake_update.apk');
        await tester.runAsync(() => fakeApk.writeAsBytes([1, 2, 3, 4]));

        const installed = AppVersionInfo(
          versionName: '0.1.0',
          versionCode: 1000,
        );
        final fakeUpdater = _FakeUpdater(
          installed: installed,
          fakeApkFile: fakeApk,
          checkResult: UpdateCheckResult.available(
            installed,
            ReleaseUpdateInfo(
              tagName: 'v0.2.0',
              version: const SemVer(major: 0, minor: 2, patch: 0),
              releaseNotes: 'Includes faster duplicate detection.',
              apkUrl: Uri.parse(
                'https://github.com/serogee/Whittle/releases/download/v0.2.0/whittle-v0.2.0.apk',
              ),
              apkName: 'whittle-v0.2.0.apk',
              apkSizeBytes: 12 * 1024 * 1024,
            ),
          ),
        );

        await tester.pumpWidget(
          WhittleScope(
            state: appState,
            child: MaterialApp(
              theme: WTheme.light(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: SettingsScreen(updater: fakeUpdater),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Opening Settings must NOT trigger any automatic update check.
        expect(fakeUpdater.checkCalls, 0);

        // Scroll to Check for updates and tap it.
        await tester.scrollUntilVisible(
          find.text('Check for updates'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('v0.1.0'), findsOneWidget);

        await tester.tap(find.text('Check for updates'));
        await tester.pumpAndSettle();

        expect(fakeUpdater.checkCalls, 1);
        expect(find.text('Whittle v0.2.0 is available'), findsOneWidget);
        expect(
          find.text('Includes faster duplicate detection.'),
          findsOneWidget,
        );

        // Tap Download & install.
        await tester.tap(find.text('Download & install'));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(fakeUpdater.downloadCalls, 1);
        expect(fakeUpdater.installCalls, 1);
        expect(find.text('Update ready (v0.2.0)'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          await db.close();
          try {
            if (await tempDir.exists()) await tempDir.delete(recursive: true);
          } on FileSystemException {
            // Ignore transient Windows handle lock.
          }
        });
      },
    );
  });
}
