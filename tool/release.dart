import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'common.dart';

const _signingKeys = ['storeFile', 'storePassword', 'keyAlias', 'keyPassword'];

const _writePermissions = {'ADMIN', 'MAINTAIN', 'WRITE'};

/// Parsed semantic version with a 1,000-slot Android `versionCode`.
class ReleaseVersion {
  const ReleaseVersion({
    required this.major,
    required this.minor,
    required this.patch,
  });

  final int major;
  final int minor;
  final int patch;

  String get name => '$major.$minor.$patch';
  String get tag => 'v$name';

  /// Unique monotonic code: `major * 1_000_000 + minor * 1_000 + patch`.
  int get code => major * 1000000 + minor * 1000 + patch;

  @override
  bool operator ==(Object other) =>
      other is ReleaseVersion &&
      other.major == major &&
      other.minor == minor &&
      other.patch == patch;

  @override
  int get hashCode => Object.hash(major, minor, patch);

  @override
  String toString() => '$tag ($code)';
}

/// Parsed CLI options for `tool/release.dart`.
class ReleaseArgs {
  const ReleaseArgs({
    this.showHelp = false,
    this.setupKey = false,
    this.offline = false,
    this.versionInput,
  });

  final bool showHelp;
  final bool setupKey;
  final bool offline;
  final String? versionInput;
}

/// Cryptographic fingerprints extracted from `keytool -list -v`.
class SigningKeyInfo {
  const SigningKeyInfo({
    required this.storePath,
    required this.alias,
    this.sha1,
    this.sha256,
  });

  final String storePath;
  final String alias;
  final String? sha1;
  final String? sha256;
}

/// Parses CLI arguments for the release script.
ReleaseArgs parseReleaseArgs(List<String> args) {
  var showHelp = false;
  var setupKey = false;
  var offline = false;
  String? versionInput;

  for (final arg in args) {
    switch (arg) {
      case '-h':
      case '--help':
        showHelp = true;
      case '--setup-key':
        setupKey = true;
      case '--offline':
        offline = true;
      default:
        if (arg.startsWith('-')) {
          throw ScriptFailure(
            'Unknown option: $arg. Run "dart run :release --help" for usage.',
          );
        }
        if (versionInput != null) {
          throw ScriptFailure(
            'Unexpected extra argument: $arg. Give only one version.',
          );
        }
        versionInput = arg;
    }
  }

  if (showHelp) {
    return const ReleaseArgs(showHelp: true);
  }

  if (setupKey && (offline || versionInput != null)) {
    throw const ScriptFailure(
      'Do not combine --setup-key with a version or --offline.',
    );
  }

  if (!setupKey && versionInput == null) {
    throw const ScriptFailure(
      'Give a version such as 1.0.0 (or v1.0.0), or run "dart run :release --setup-key".',
    );
  }

  return ReleaseArgs(
    setupKey: setupKey,
    offline: offline,
    versionInput: versionInput,
  );
}

/// Parses `1.0.0` or `v1.0.0` into a [ReleaseVersion], or returns `null` if
/// invalid.
///
/// Allows `major` 0–2146, `minor` 0–999, `patch` 0–999, and requires `> 0.0.0`
/// so `versionCode` stays collision-free within Android's 32-bit int limit.
ReleaseVersion? parseReleaseVersion(String input) {
  final trimmed = input.trim();
  final match = RegExp(
    r'^v?(0|[1-9]\d{0,3})\.(0|[1-9]\d{0,2})\.(0|[1-9]\d{0,2})$',
  ).firstMatch(trimmed);
  if (match == null) {
    return null;
  }

  final major = int.parse(match.group(1)!);
  final minor = int.parse(match.group(2)!);
  final patch = int.parse(match.group(3)!);

  if (major > 2146 || minor > 999 || patch > 999) {
    return null;
  }

  final version = ReleaseVersion(major: major, minor: minor, patch: patch);
  if (version.code < 1) {
    return null;
  }
  return version;
}

/// Parses [input] or throws a descriptive [ScriptFailure].
ReleaseVersion requireReleaseVersion(String input) {
  final version = parseReleaseVersion(input);
  if (version == null) {
    throw ScriptFailure(
      '"$input" is not a valid version. Use major.minor.patch (e.g. 1.0.0 or v1.0.0), '
      'above 0.0.0, with major up to 2146 and minor/patch up to 999.',
    );
  }
  return version;
}

/// Returns the highest valid [ReleaseVersion] from [tags], or `null` if none.
ReleaseVersion? findLatestReleaseVersion(Iterable<String> tags) {
  ReleaseVersion? latest;
  for (final tag in tags) {
    final parsed = parseReleaseVersion(tag);
    if (parsed == null) {
      continue;
    }
    if (latest == null || parsed.code > latest.code) {
      latest = parsed;
    }
  }
  return latest;
}

/// Ensures [version] does not exist in [tags] and is strictly higher than the
/// latest release tag.
ReleaseVersion? ensureVersionIsNewer(
  ReleaseVersion version,
  Iterable<String> tags,
) {
  final tagSet = tags.map((t) => t.trim()).where((t) => t.isNotEmpty).toSet();
  if (tagSet.contains(version.tag)) {
    throw ScriptFailure('Tag ${version.tag} already exists.');
  }
  final latest = findLatestReleaseVersion(tagSet);
  if (latest != null && version.code <= latest.code) {
    throw ScriptFailure(
      '${version.tag} is not higher than the latest release, ${latest.tag}.',
    );
  }
  return latest;
}

/// Finds and validates required release notes at `releases/v<n.n.n>.md`
/// (or fallback `releases/<n.n.n>.md`).
File requireReleaseNotesFile(Directory root, ReleaseVersion version) {
  final preferred = File(
    joinPath([root.path, 'releases', '${version.tag}.md']),
  );
  final fallback = File(
    joinPath([root.path, 'releases', '${version.name}.md']),
  );

  final file = preferred.existsSync()
      ? preferred
      : fallback.existsSync()
      ? fallback
      : null;

  if (file == null) {
    throw ScriptFailure(
      'Missing release notes: create and commit releases/${version.tag}.md before publishing.',
    );
  }

  if (file.readAsStringSync().trim().isEmpty) {
    throw ScriptFailure(
      'Release notes file ${file.path} is empty. Write release notes before publishing.',
    );
  }

  return file;
}

/// Extracts SHA-1 and SHA-256 fingerprints from `keytool -list -v` output.
({String? sha1, String? sha256, bool hasPrivateKey}) parseKeytoolOutput(
  String output,
) {
  final sha1Match = RegExp(r'SHA1:\s*([0-9A-Fa-f:]+)').firstMatch(output);
  final sha256Match = RegExp(r'SHA256:\s*([0-9A-Fa-f:]+)').firstMatch(output);
  final hasPrivateKey = output.contains('PrivateKeyEntry');
  return (
    sha1: sha1Match?.group(1),
    sha256: sha256Match?.group(1),
    hasPrivateKey: hasPrivateKey,
  );
}

Future<void> main(List<String> args) async {
  await runScript((root) async {
    final parsed = parseReleaseArgs(args);
    if (parsed.showHelp) {
      _printUsage();
      return;
    }

    if (parsed.setupKey) {
      await _setupSigningKey(root);
      return;
    }

    final version = requireReleaseVersion(parsed.versionInput!);
    if (parsed.offline) {
      await _buildOfflineRelease(root, version);
    } else {
      await _publishOnlineRelease(root, version);
    }
  });
}

String _userHome() {
  final home =
      Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'];
  if (home == null || home.isEmpty) {
    throw const ScriptFailure(
      'Could not determine user home directory (USERPROFILE/HOME is not set).',
    );
  }
  return home;
}

File _keyPropertiesFile(Directory root) =>
    File(joinPath([root.path, 'android', 'key.properties']));

Future<void> _setupSigningKey(Directory root) async {
  final keytool = await findKeytool();
  final propsFile = _keyPropertiesFile(root);
  final existing = readProperties(propsFile);
  for (final key in _signingKeys) {
    if ((existing[key] ?? '').isNotEmpty) {
      throw ScriptFailure(
        'Signing settings already exist in ${propsFile.path}. '
        'Restore your existing keystore instead of creating a new one, because '
        'a new key cannot update already installed copies of Whittle.',
      );
    }
  }

  final keystore = File(
    joinPath([_userHome(), '.android', 'whittle-release.jks']),
  );
  if (keystore.existsSync()) {
    throw ScriptFailure(
      '${keystore.path} already exists, so it was not replaced. '
      'Back up or restore it in android/key.properties instead.',
    );
  }

  keystore.parent.createSync(recursive: true);
  propsFile.parent.createSync(recursive: true);

  final random = Random.secure();
  final password = List.generate(
    24,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  const alias = 'whittle';

  writeStep('Generating release signing key');
  await runStreaming(
    keytool,
    [
      '-genkeypair',
      '-keystore',
      keystore.path,
      '-storetype',
      'PKCS12',
      '-alias',
      alias,
      '-keyalg',
      'RSA',
      '-keysize',
      '4096',
      '-validity',
      '10000',
      '-dname',
      'CN=Whittle',
      '-storepass:env',
      'WHITTLE_KEY_PASS',
      '-keypass:env',
      'WHITTLE_KEY_PASS',
    ],
    environment: {'WHITTLE_KEY_PASS': password},
    failureMessage: 'keytool could not create the signing key.',
  );

  final normalizedStorePath = keystore.path.replaceAll(r'\', '/');
  final content = [
    '# Signs Whittle releases. Keep this file private (git-ignored).',
    'storeFile=$normalizedStorePath',
    'storePassword=$password',
    'keyAlias=$alias',
    'keyPassword=$password',
    '',
  ].join('\n');
  propsFile.writeAsStringSync(content);

  final info = await _validateSigningKey(root);

  stdout.writeln('');
  writeSuccess('Release signing key created and verified.');
  stdout.writeln('Keystore:   ${info.storePath}');
  stdout.writeln('Properties: ${propsFile.path}');
  if (info.sha1 != null) {
    stdout.writeln('SHA-1:      ${info.sha1}');
  }
  if (info.sha256 != null) {
    stdout.writeln('SHA-256:    ${info.sha256}');
  }
  stdout.writeln('');
  writeNotice(
    'Back up both files in a password manager. Only run --setup-key once for '
    'the project lifetime; without this key, future releases cannot update '
    'installed copies of Whittle.',
  );
}

Future<SigningKeyInfo> _validateSigningKey(Directory root) async {
  final propsFile = _keyPropertiesFile(root);
  if (!propsFile.existsSync()) {
    throw const ScriptFailure(
      'Signing key is not configured (android/key.properties is missing). '
      'Run "dart run :release --setup-key" once, or restore your backup.',
    );
  }

  final props = readProperties(propsFile);
  for (final key in _signingKeys) {
    if ((props[key] ?? '').isEmpty) {
      throw ScriptFailure(
        'Missing "$key" in ${propsFile.path}. '
        'Run "dart run :release --setup-key" once, or restore your backup.',
      );
    }
  }

  final rawStorePath = props['storeFile']!;
  var storeFile = File(rawStorePath);
  if (!storeFile.isAbsolute) {
    storeFile = File(joinPath([root.path, 'android', rawStorePath]));
  }
  if (!storeFile.existsSync()) {
    throw ScriptFailure(
      'Signing keystore is missing: ${storeFile.path}. Restore it from your backup.',
    );
  }

  final alias = props['keyAlias']!;
  final storePassword = props['storePassword']!;
  final keytool = await findKeytool();

  final result = await runCaptured(
    keytool,
    [
      '-list',
      '-v',
      '-keystore',
      storeFile.path,
      '-alias',
      alias,
      '-storepass:env',
      'WHITTLE_STORE_PASS',
    ],
    environment: {'WHITTLE_STORE_PASS': storePassword},
  );
  if (result.exitCode != 0) {
    throw ScriptFailure(
      'Signing key validation failed for ${storeFile.path} (alias "$alias"). '
      'Check your keystore password, alias, and file integrity.',
    );
  }

  final parsed = parseKeytoolOutput(result.stdout as String);
  if (!parsed.hasPrivateKey) {
    throw ScriptFailure(
      'Keystore entry "$alias" in ${storeFile.path} is not a PrivateKeyEntry.',
    );
  }

  return SigningKeyInfo(
    storePath: storeFile.path,
    alias: alias,
    sha1: parsed.sha1,
    sha256: parsed.sha256,
  );
}

Future<void> _checkGitHubAccess() async {
  if (!await commandExists('gh')) {
    throw const ScriptFailure(
      'GitHub CLI (gh) was not found. Install it from https://cli.github.com.',
    );
  }

  final auth = await runCaptured('gh', ['auth', 'status']);
  if (auth.exitCode != 0) {
    throw const ScriptFailure(
      'GitHub CLI is not signed in. Run "gh auth login".',
    );
  }

  final repoResult = await runCaptured('gh', [
    'repo',
    'view',
    '--json',
    'viewerPermission',
  ]);
  if (repoResult.exitCode != 0) {
    final err = (repoResult.stderr as String).trim();
    throw ScriptFailure(
      'Could not verify GitHub repository access'
      '${err.isEmpty ? '' : ': $err'}.',
    );
  }

  final decoded = jsonDecode(repoResult.stdout as String);
  final permission = decoded is Map<String, dynamic>
      ? (decoded['viewerPermission'] as String? ?? 'NONE')
      : 'NONE';
  if (!_writePermissions.contains(permission)) {
    throw ScriptFailure(
      'Your GitHub account does not have write access to publish releases '
      '(permission: $permission).',
    );
  }
}

Future<File> _buildSignedApk(Directory root, ReleaseVersion version) async {
  writeStep('Running flutter analyze');
  await runStreaming('flutter', [
    'analyze',
  ], failureMessage: 'flutter analyze failed.');

  writeStep('Running unit and widget tests');
  await runStreaming('flutter', [
    'test',
  ], failureMessage: 'flutter test failed.');

  writeStep('Building signed release APK for ${version.tag}');
  await runStreaming('flutter', [
    'build',
    'apk',
    '--release',
    '--build-name=${version.name}',
    '--build-number=${version.code}',
  ], failureMessage: 'flutter build apk --release failed.');

  final built = File(
    joinPath([
      root.path,
      'build',
      'app',
      'outputs',
      'flutter-apk',
      'app-release.apk',
    ]),
  );
  if (!built.existsSync()) {
    throw ScriptFailure(
      'Flutter build finished, but no APK was found at ${built.path}.',
    );
  }

  final releaseDir = Directory(joinPath([root.path, 'build', 'release']));
  releaseDir.createSync(recursive: true);
  final outputApk = File(
    joinPath([releaseDir.path, 'whittle-${version.tag}.apk']),
  );
  built.copySync(outputApk.path);
  return outputApk;
}

Future<void> _buildOfflineRelease(
  Directory root,
  ReleaseVersion version,
) async {
  writeStep('Checking signing key (offline mode)');
  final keyInfo = await _validateSigningKey(root);

  final branchResult = await runCaptured('git', ['branch', '--show-current']);
  if (branchResult.exitCode == 0) {
    final branch = (branchResult.stdout as String).trim();
    if (branch.isNotEmpty && branch != 'main') {
      writeNotice('Building offline release from branch "$branch" (not main).');
    }
  }

  final statusResult = await runCaptured('git', ['status', '--porcelain']);
  if (statusResult.exitCode == 0 &&
      (statusResult.stdout as String).trim().isNotEmpty) {
    writeNotice('Working tree has uncommitted changes.');
  }

  final tagsResult = await runCaptured('git', ['tag', '--list', 'v*']);
  if (tagsResult.exitCode == 0) {
    final tags = const LineSplitter().convert(tagsResult.stdout as String);
    final latest = findLatestReleaseVersion(tags);
    if (latest != null && version.code <= latest.code) {
      writeNotice('${version.tag} is not higher than local tag ${latest.tag}.');
    }
  }

  final apk = await _buildSignedApk(root, version);
  final size = formatMb(apk.lengthSync());

  stdout.writeln('');
  writeSuccess('Offline signed release built: ${version.tag}');
  stdout.writeln('Version code: ${version.code}');
  stdout.writeln('APK:          ${apk.path} ($size)');
  if (keyInfo.sha256 != null) {
    stdout.writeln('Key SHA-256:  ${keyInfo.sha256}');
  }
}

Future<void> _publishOnlineRelease(
  Directory root,
  ReleaseVersion version,
) async {
  writeStep('Running pre-flight checks for ${version.tag}');

  final notesFile = requireReleaseNotesFile(root, version);
  await _checkGitHubAccess();
  final keyInfo = await _validateSigningKey(root);

  final branchLines = await readLines('git', [
    'branch',
    '--show-current',
  ], failureMessage: 'Could not read current git branch.');
  final branch = branchLines.isEmpty ? '' : branchLines.first.trim();
  if (branch != 'main') {
    throw ScriptFailure(
      'Online releases must be made from main, but current branch is "$branch".',
    );
  }

  final statusLines = await readLines('git', [
    'status',
    '--porcelain',
  ], failureMessage: 'Could not check git working tree status.');
  if (statusLines.any((line) => line.trim().isNotEmpty)) {
    throw const ScriptFailure(
      'Working tree has uncommitted changes. Commit or clean them before publishing.',
    );
  }

  await runStreaming('git', [
    'fetch',
    '--quiet',
    '--tags',
    'origin',
    'main',
  ], failureMessage: 'Could not fetch origin/main and tags from GitHub.');

  final head = (await readLines('git', [
    'rev-parse',
    'HEAD',
  ], failureMessage: 'Could not read HEAD commit.')).first.trim();
  final remote = (await readLines('git', [
    'rev-parse',
    'FETCH_HEAD',
  ], failureMessage: 'Could not read origin/main commit.')).first.trim();
  if (head != remote) {
    throw const ScriptFailure(
      'main and origin/main do not match. Pull or push before publishing.',
    );
  }

  final tags = await readLines('git', [
    'tag',
    '--list',
    'v*',
  ], failureMessage: 'Could not list existing git tags.');
  final latest = ensureVersionIsNewer(version, tags);

  final apk = await _buildSignedApk(root, version);
  final size = formatMb(apk.lengthSync());
  final notesText = notesFile.readAsStringSync().trim();

  writeStep('Ready to publish ${version.tag}');
  stdout.writeln('Commit:       ${head.substring(0, 7)} on main');
  stdout.writeln('Tag & title:  ${version.tag}');
  stdout.writeln('Version code: ${version.code}');
  stdout.writeln('Last release: ${latest?.tag ?? 'none'}');
  stdout.writeln('APK:          ${apk.path} ($size)');
  if (keyInfo.sha256 != null) {
    stdout.writeln('Key SHA-256:  ${keyInfo.sha256}');
  }
  stdout.writeln('Notes file:   ${notesFile.path}');
  stdout.writeln('');
  stdout.writeln('--- Release notes ---');
  stdout.writeln(notesText);
  stdout.writeln('---------------------');
  stdout.writeln('');
  stdout.write(
    'Push tag ${version.tag} and publish GitHub Release ${version.tag}? (y/n) ',
  );
  final answer = (stdin.readLineSync() ?? '').trim().toLowerCase();
  if (answer != 'y' && answer != 'yes') {
    stdout.writeln('Nothing was published.');
    return;
  }

  writeStep('Creating and pushing tag ${version.tag}');
  await runStreaming('git', [
    'tag',
    '-a',
    version.tag,
    '-m',
    version.tag,
  ], failureMessage: 'Could not create tag ${version.tag}.');
  try {
    await runStreaming('git', [
      'push',
      'origin',
      'refs/tags/${version.tag}',
    ], failureMessage: 'Could not push tag ${version.tag}.');
  } catch (_) {
    await runCaptured('git', ['tag', '-d', version.tag]);
    rethrow;
  }

  writeStep('Publishing GitHub Release ${version.tag}');
  await runStreaming(
    'gh',
    [
      'release',
      'create',
      version.tag,
      apk.path,
      '--verify-tag',
      '--title',
      version.tag,
      '--notes-file',
      notesFile.path,
    ],
    failureMessage:
        'Tag ${version.tag} is pushed, but creating the GitHub Release failed. '
        'Retry with: gh release create ${version.tag} "${apk.path}" '
        '--verify-tag --title ${version.tag} --notes-file "${notesFile.path}"',
  );

  stdout.writeln('');
  writeSuccess('Published GitHub Release ${version.tag}.');
}

void _printUsage() {
  stdout.writeln('Usage:');
  stdout.writeln(
    '  dart run :release <version>            Publish a signed GitHub Release',
  );
  stdout.writeln(
    '  dart run :release <version> --offline  Build a signed APK locally',
  );
  stdout.writeln(
    '  dart run :release --setup-key          Generate the release signing key once',
  );
  stdout.writeln('');
  stdout.writeln('Version format:');
  stdout.writeln(
    '  major.minor.patch (or vmajor.minor.patch), e.g. 1.0.0 or v1.0.0.',
  );
  stdout.writeln('  major: 0-2146, minor: 0-999, patch: 0-999, above 0.0.0.');
  stdout.writeln('  versionCode = major * 1_000_000 + minor * 1_000 + patch.');
  stdout.writeln('');
  stdout.writeln(
    'Online releases require non-empty notes in releases/v<n.n.n>.md.',
  );
}
