import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Parsed semantic version matching `tool/release.dart`'s 1,000-slot
/// `versionCode` formula (`major * 1_000_000 + minor * 1_000 + patch`).
@immutable
class SemVer implements Comparable<SemVer> {
  const SemVer({required this.major, required this.minor, required this.patch});

  final int major;
  final int minor;
  final int patch;

  String get name => '$major.$minor.$patch';
  String get tag => 'v$name';
  int get code => major * 1000000 + minor * 1000 + patch;

  static SemVer? tryParse(String raw) {
    final cleaned = raw.trim().split('+').first.trim();
    final m = RegExp(
      r'^v?(0|[1-9]\d{0,3})\.(0|[1-9]\d{0,2})\.(0|[1-9]\d{0,2})$',
    ).firstMatch(cleaned);
    if (m == null) return null;
    final major = int.parse(m.group(1)!);
    final minor = int.parse(m.group(2)!);
    final patch = int.parse(m.group(3)!);
    if (major > 2146 || minor > 999 || patch > 999) return null;
    final v = SemVer(major: major, minor: minor, patch: patch);
    return v.code > 0 ? v : null;
  }

  @override
  int compareTo(SemVer other) => code.compareTo(other.code);

  @override
  bool operator ==(Object other) =>
      other is SemVer &&
      other.major == major &&
      other.minor == minor &&
      other.patch == patch;

  @override
  int get hashCode => Object.hash(major, minor, patch);

  @override
  String toString() => tag;
}

@immutable
class AppVersionInfo {
  const AppVersionInfo({required this.versionName, required this.versionCode});

  final String versionName;
  final int versionCode;

  SemVer? get semVer => SemVer.tryParse(versionName);
  String get displayTag =>
      versionName.startsWith('v') ? versionName : 'v$versionName';
}

@immutable
class ReleaseUpdateInfo {
  const ReleaseUpdateInfo({
    required this.tagName,
    required this.version,
    required this.releaseNotes,
    required this.apkUrl,
    required this.apkName,
    required this.apkSizeBytes,
    this.publishedAt,
  });

  final String tagName;
  final SemVer version;
  final String releaseNotes;
  final Uri apkUrl;
  final String apkName;
  final int apkSizeBytes;
  final DateTime? publishedAt;
}

enum UpdateCheckStatus { upToDate, available, error }

@immutable
class UpdateCheckResult {
  const UpdateCheckResult._({
    required this.status,
    required this.currentVersion,
    this.release,
    this.errorMessage,
  });

  factory UpdateCheckResult.upToDate(AppVersionInfo current) =>
      UpdateCheckResult._(
        status: UpdateCheckStatus.upToDate,
        currentVersion: current,
      );

  factory UpdateCheckResult.available(
    AppVersionInfo current,
    ReleaseUpdateInfo release,
  ) => UpdateCheckResult._(
    status: UpdateCheckStatus.available,
    currentVersion: current,
    release: release,
  );

  factory UpdateCheckResult.error(AppVersionInfo current, String message) =>
      UpdateCheckResult._(
        status: UpdateCheckStatus.error,
        currentVersion: current,
        errorMessage: message,
      );

  final UpdateCheckStatus status;
  final AppVersionInfo currentVersion;
  final ReleaseUpdateInfo? release;
  final String? errorMessage;
}

enum ApkInstallStatus { launched, permissionRequired, failed }

@immutable
class ApkInstallResult {
  const ApkInstallResult({required this.status, this.message});

  final ApkInstallStatus status;
  final String? message;
}

class UpdateDownloadCancelled implements Exception {
  const UpdateDownloadCancelled();
}

/// Strictly on-demand GitHub Releases updater. Never performs background checks
/// or touches the network unless [checkForUpdate] or [downloadReleaseApk] is
/// explicitly invoked by the user from Settings.
class AppUpdater {
  AppUpdater({
    this.repoSlug = defaultRepoSlug,
    this.httpClientFactory,
    this.apiBaseUri,
  });

  static const String defaultRepoSlug = 'serogee/Whittle';
  static const String fallbackVersionName = '0.1.0';
  static const int fallbackVersionCode = 1000;

  static const MethodChannel _channel = MethodChannel('dev.whittle/updates');

  final String repoSlug;
  final HttpClient Function()? httpClientFactory;
  final Uri? apiBaseUri;

  /// Only allows HTTPS downloads hosted on GitHub release domains.
  static bool isAllowedDownloadUrl(Uri uri) {
    if (uri.scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    return host == 'github.com' ||
        host == 'objects.githubusercontent.com' ||
        host == 'release-assets.githubusercontent.com' ||
        host.endsWith('.githubusercontent.com');
  }

  /// Reads the installed app version locally from Android `PackageManager`.
  /// Performs no network requests.
  Future<AppVersionInfo> loadInstalledVersion() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'getAppVersion',
      );
      final name = (raw?['versionName'] as String?)?.trim();
      final code = (raw?['versionCode'] as num?)?.toInt();
      if (name != null && name.isNotEmpty && name != '0.0.0') {
        return AppVersionInfo(
          versionName: name,
          versionCode: code ?? (SemVer.tryParse(name)?.code ?? 0),
        );
      }
    } catch (_) {
      // Host tests or platforms without the Android bridge fall back below.
    }
    return const AppVersionInfo(
      versionName: fallbackVersionName,
      versionCode: fallbackVersionCode,
    );
  }

  /// Manually checks GitHub Releases for a newer signed APK.
  Future<UpdateCheckResult> checkForUpdate({
    AppVersionInfo? installedOverride,
  }) async {
    final current = installedOverride ?? await loadInstalledVersion();
    final endpoint =
        apiBaseUri ??
        Uri.parse('https://api.github.com/repos/$repoSlug/releases/latest');

    final client = (httpClientFactory ?? HttpClient.new)();
    client.connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.getUrl(endpoint);
      req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Whittle/${current.versionName}',
      );
      final res = await req.close().timeout(const Duration(seconds: 15));
      final body = await res.transform(utf8.decoder).join();

      if (res.statusCode == 404) {
        return UpdateCheckResult.upToDate(current);
      }
      if (res.statusCode == 403 || res.statusCode == 429) {
        return UpdateCheckResult.error(
          current,
          'GitHub rate limit reached. Try again in a few minutes.',
        );
      }
      if (res.statusCode != 200) {
        return UpdateCheckResult.error(
          current,
          'GitHub returned status ${res.statusCode}. Try again later.',
        );
      }

      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        return UpdateCheckResult.error(
          current,
          'Received an unexpected response from GitHub.',
        );
      }
      return parseReleaseResponse(decoded, current);
    } on SocketException {
      return UpdateCheckResult.error(
        current,
        "Couldn't reach GitHub. Check your internet connection.",
      );
    } on TimeoutException {
      return UpdateCheckResult.error(
        current,
        'Update check timed out. Try again when your connection is stronger.',
      );
    } on FormatException {
      return UpdateCheckResult.error(
        current,
        'Received an unexpected response from GitHub.',
      );
    } catch (_) {
      return UpdateCheckResult.error(
        current,
        "Couldn't check for updates right now.",
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Pure parser for a GitHub `/releases/latest` JSON payload.
  @visibleForTesting
  static UpdateCheckResult parseReleaseResponse(
    Map<String, dynamic> json,
    AppVersionInfo current, {
    bool allowLocalhostForTest = false,
  }) {
    if (json['draft'] == true || json['prerelease'] == true) {
      return UpdateCheckResult.upToDate(current);
    }
    final tagName = (json['tag_name'] as String?)?.trim() ?? '';
    final remoteVer = SemVer.tryParse(tagName);
    if (remoteVer == null) {
      return UpdateCheckResult.upToDate(current);
    }

    final currentVer = current.semVer;
    final isNewer = currentVer != null
        ? remoteVer.code > currentVer.code
        : remoteVer.code > current.versionCode;
    if (!isNewer) {
      return UpdateCheckResult.upToDate(current);
    }

    final assets = json['assets'];
    if (assets is! List) {
      return UpdateCheckResult.upToDate(current);
    }
    Map<String, dynamic>? apkAsset;
    for (final raw in assets) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final name = (map['name'] as String?)?.toLowerCase() ?? '';
      if (name.endsWith('.apk')) {
        apkAsset = map;
        break;
      }
    }
    if (apkAsset == null) {
      return UpdateCheckResult.upToDate(current);
    }

    final rawUrl = (apkAsset['browser_download_url'] as String?)?.trim() ?? '';
    final uri = Uri.tryParse(rawUrl);
    final allowed =
        uri != null &&
        (isAllowedDownloadUrl(uri) ||
            (allowLocalhostForTest &&
                (uri.host == '127.0.0.1' || uri.host == 'localhost')));
    if (!allowed) {
      return UpdateCheckResult.error(
        current,
        'Release download link is not from GitHub.',
      );
    }

    final notes = ((json['body'] as String?) ?? '').trim();
    final publishedRaw = json['published_at'] as String?;
    return UpdateCheckResult.available(
      current,
      ReleaseUpdateInfo(
        tagName: tagName,
        version: remoteVer,
        releaseNotes: notes,
        apkUrl: uri,
        apkName: (apkAsset['name'] as String?) ?? 'whittle-$tagName.apk',
        apkSizeBytes: (apkAsset['size'] as num?)?.toInt() ?? 0,
        publishedAt: publishedRaw == null
            ? null
            : DateTime.tryParse(publishedRaw),
      ),
    );
  }

  /// Downloads [release]'s APK into the app's cache `updates/` directory with
  /// streaming progress and cancellation support.
  Future<File> downloadReleaseApk(
    ReleaseUpdateInfo release, {
    void Function(int receivedBytes, int totalBytes)? onProgress,
    bool Function()? isCancelled,
    Directory? cacheDirOverride,
  }) async {
    final cacheRoot = cacheDirOverride ?? await getTemporaryDirectory();
    final updatesDir = Directory(p.join(cacheRoot.path, 'updates'));
    if (!await updatesDir.exists()) {
      await updatesDir.create(recursive: true);
    } else {
      // Clear previous downloaded APKs so cache never accumulates old builds.
      await for (final entity in updatesDir.list()) {
        if (entity is File) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    }

    final safeName = release.apkName.replaceAll(
      RegExp(r'[^A-Za-z0-9._-]'),
      '_',
    );
    final finalFile = File(p.join(updatesDir.path, safeName));
    final partFile = File('${finalFile.path}.part');

    final client = (httpClientFactory ?? HttpClient.new)();
    client.connectionTimeout = const Duration(seconds: 20);
    IOSink? sink;
    var completed = false;
    try {
      final req = await client.getUrl(release.apkUrl);
      req.headers.set(HttpHeaders.userAgentHeader, 'Whittle');
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) {
        throw HttpException(
          'Download failed with status ${res.statusCode}.',
          uri: release.apkUrl,
        );
      }

      final totalBytes = res.contentLength > 0
          ? res.contentLength
          : release.apkSizeBytes;
      var received = 0;
      sink = partFile.openWrite();

      await for (final chunk in res) {
        if (isCancelled?.call() == true) {
          throw const UpdateDownloadCancelled();
        }
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, totalBytes);
      }
      await sink.flush();
      await sink.close();
      sink = null;

      if (isCancelled?.call() == true) {
        throw const UpdateDownloadCancelled();
      }
      if (await finalFile.exists()) {
        await finalFile.delete();
      }
      await partFile.rename(finalFile.path);
      completed = true;
      return finalFile;
    } finally {
      if (sink != null) {
        try {
          await sink.close();
        } catch (_) {}
      }
      client.close(force: true);
      if (!completed && await partFile.exists()) {
        try {
          await partFile.delete();
        } catch (_) {}
      }
    }
  }

  Future<bool> canInstallPackages() async {
    try {
      return (await _channel.invokeMethod<bool>('canInstallPackages')) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> openInstallPackagesSettings() async {
    try {
      return (await _channel.invokeMethod<bool>(
            'openInstallPackagesSettings',
          )) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<ApkInstallResult> installApk(String filePath) async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'installApk',
        {'path': filePath},
      );
      final status = raw?['status'] as String?;
      final message = raw?['message'] as String?;
      return switch (status) {
        'launched' => const ApkInstallResult(status: ApkInstallStatus.launched),
        'permissionRequired' => const ApkInstallResult(
          status: ApkInstallStatus.permissionRequired,
        ),
        _ => ApkInstallResult(
          status: ApkInstallStatus.failed,
          message: message ?? 'Could not open Android installer.',
        ),
      };
    } catch (_) {
      return const ApkInstallResult(
        status: ApkInstallStatus.failed,
        message: 'Installing APK updates is only available on Android.',
      );
    }
  }
}
