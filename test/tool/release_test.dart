import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/common.dart';
import '../../tool/release.dart';

void main() {
  group('parseReleaseVersion', () {
    test('parses valid versions and computes 1,000-slot versionCode', () {
      final v1 = parseReleaseVersion('1.0.0');
      expect(v1, isNotNull);
      expect(v1!.name, '1.0.0');
      expect(v1.tag, 'v1.0.0');
      expect(v1.code, 1000000);

      final v2 = parseReleaseVersion('v1.2.3');
      expect(v2, isNotNull);
      expect(v2!.name, '1.2.3');
      expect(v2.tag, 'v1.2.3');
      expect(v2.code, 1002003);

      final vMin = parseReleaseVersion('0.0.1');
      expect(vMin, isNotNull);
      expect(vMin!.code, 1);

      final vMax = parseReleaseVersion('2146.999.999');
      expect(vMax, isNotNull);
      expect(vMax!.code, 2146999999);
      expect(vMax.code, lessThanOrEqualTo(2147483647));
    });

    test('rejects invalid letters, zero version, and out-of-range slots', () {
      const invalid = [
        '',
        'abc',
        '1.a.0',
        'v1.0.b',
        '0.0.0',
        'v0.0.0',
        '1.0',
        '1.0.0.0',
        '01.0.0',
        '1.01.0',
        '1.0.01',
        '1.1000.0',
        '1.0.1000',
        '2147.0.0',
        'vv1.0.0',
        '-1.0.0',
      ];
      for (final input in invalid) {
        expect(
          parseReleaseVersion(input),
          isNull,
          reason: '"$input" should be rejected',
        );
      }
    });

    test('requireReleaseVersion throws ScriptFailure on invalid input', () {
      expect(() => requireReleaseVersion('abc'), throwsA(isA<ScriptFailure>()));
      expect(
        () => requireReleaseVersion('0.0.0'),
        throwsA(isA<ScriptFailure>()),
      );
    });
  });

  group('version ordering against tags', () {
    test('finds latest valid tag and ignores non-semver tags', () {
      final latest = findLatestReleaseVersion([
        'v0.9.0',
        'v1.2.0',
        'v1.10.0',
        'v1.2.999',
        'experimental',
        'v0.0.0',
      ]);
      expect(latest, const ReleaseVersion(major: 1, minor: 10, patch: 0));
    });

    test('rejects equal or earlier versions and accepts strictly higher', () {
      const existing = ['v1.0.0', 'v1.2.5'];

      expect(
        () => ensureVersionIsNewer(requireReleaseVersion('1.2.5'), existing),
        throwsA(isA<ScriptFailure>()),
      );
      expect(
        () => ensureVersionIsNewer(requireReleaseVersion('1.1.999'), existing),
        throwsA(isA<ScriptFailure>()),
      );
      expect(
        () => ensureVersionIsNewer(requireReleaseVersion('0.9.9'), existing),
        throwsA(isA<ScriptFailure>()),
      );

      final previous = ensureVersionIsNewer(
        requireReleaseVersion('1.2.6'),
        existing,
      );
      expect(previous, const ReleaseVersion(major: 1, minor: 2, patch: 5));
    });
  });

  group('parseReleaseArgs', () {
    test('parses online, offline, setup-key, and help flags', () {
      final online = parseReleaseArgs(['1.0.0']);
      expect(online.versionInput, '1.0.0');
      expect(online.offline, isFalse);
      expect(online.setupKey, isFalse);

      final offlineAfter = parseReleaseArgs(['v1.0.0', '--offline']);
      expect(offlineAfter.versionInput, 'v1.0.0');
      expect(offlineAfter.offline, isTrue);

      final offlineBefore = parseReleaseArgs(['--offline', '1.0.0']);
      expect(offlineBefore.versionInput, '1.0.0');
      expect(offlineBefore.offline, isTrue);

      final setup = parseReleaseArgs(['--setup-key']);
      expect(setup.setupKey, isTrue);

      final help = parseReleaseArgs(['--help']);
      expect(help.showHelp, isTrue);
    });

    test('rejects invalid flag combinations and missing version', () {
      expect(() => parseReleaseArgs([]), throwsA(isA<ScriptFailure>()));
      expect(
        () => parseReleaseArgs(['--offline']),
        throwsA(isA<ScriptFailure>()),
      );
      expect(
        () => parseReleaseArgs(['--setup-key', '1.0.0']),
        throwsA(isA<ScriptFailure>()),
      );
      expect(
        () => parseReleaseArgs(['--setup-key', '--offline']),
        throwsA(isA<ScriptFailure>()),
      );
      expect(
        () => parseReleaseArgs(['--unknown']),
        throwsA(isA<ScriptFailure>()),
      );
      expect(
        () => parseReleaseArgs(['1.0.0', '2.0.0']),
        throwsA(isA<ScriptFailure>()),
      );
    });
  });

  group('requireReleaseNotesFile', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('whittle_release_test_');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('requires non-empty release notes and prefers v-prefixed name', () {
      final version = requireReleaseVersion('1.2.0');

      expect(
        () => requireReleaseNotesFile(tempRoot, version),
        throwsA(isA<ScriptFailure>()),
      );

      final releasesDir = Directory(joinPath([tempRoot.path, 'releases']))
        ..createSync(recursive: true);
      final plainFile = File(joinPath([releasesDir.path, '1.2.0.md']))
        ..writeAsStringSync('   \n\t  ');
      expect(
        () => requireReleaseNotesFile(tempRoot, version),
        throwsA(isA<ScriptFailure>()),
      );

      plainFile.writeAsStringSync('- Initial release.');
      expect(requireReleaseNotesFile(tempRoot, version).path, plainFile.path);

      final vFile = File(joinPath([releasesDir.path, 'v1.2.0.md']))
        ..writeAsStringSync('- Preferred notes.');
      expect(requireReleaseNotesFile(tempRoot, version).path, vFile.path);
    });
  });

  group('parseProperties and parseKeytoolOutput', () {
    test('parses properties including equals signs in values', () {
      final props = parseProperties('''
# comment
! another comment
storeFile=C:/Users/me/.android/whittle-release.jks
storePassword = abc=123==
keyAlias=whittle
keyPassword=xyz=789
''');
      expect(props['storeFile'], 'C:/Users/me/.android/whittle-release.jks');
      expect(props['storePassword'], 'abc=123==');
      expect(props['keyAlias'], 'whittle');
      expect(props['keyPassword'], 'xyz=789');
    });

    test('extracts fingerprints and PrivateKeyEntry from keytool output', () {
      const sample = '''
Alias name: whittle
Entry type: PrivateKeyEntry
Certificate fingerprints:
         SHA1: AA:BB:CC:DD
         SHA256: 11:22:33:44:55
''';
      final parsed = parseKeytoolOutput(sample);
      expect(parsed.hasPrivateKey, isTrue);
      expect(parsed.sha1, 'AA:BB:CC:DD');
      expect(parsed.sha256, '11:22:33:44:55');
    });
  });
}
