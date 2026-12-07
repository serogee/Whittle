import 'dart:io';

import 'common.dart';

const _formatTargets = ['lib', 'test', 'integration_test', 'tool', 'bin'];

Future<void> main(List<String> args) async {
  await runScript((_) async {
    var autoFormat = false;
    var checkFormat = false;
    var runIntegration = false;

    for (final arg in args) {
      switch (arg) {
        case '-h':
        case '--help':
          _printUsage();
          return;
        case '--format':
          autoFormat = true;
        case '--check-format':
          checkFormat = true;
        case '--integration':
          runIntegration = true;
        default:
          throw ScriptFailure(
            'Unknown option: $arg. Run "dart run :check --help" for usage.',
          );
      }
    }

    await runChecks(
      autoFormat: autoFormat,
      checkFormat: checkFormat,
      runIntegration: runIntegration,
    );
  });
}

/// Runs static analysis, unit/widget tests, and optional formatting or
/// on-device integration checks.
Future<void> runChecks({
  bool autoFormat = false,
  bool checkFormat = false,
  bool runIntegration = false,
}) async {
  final targets = _formatTargets
      .where((dir) => Directory(dir).existsSync())
      .toList();

  if (targets.isNotEmpty) {
    if (autoFormat) {
      writeStep('Formatting Dart files');
      await runStreaming('dart', [
        'format',
        ...targets,
      ], failureMessage: 'dart format failed.');
    } else if (checkFormat) {
      writeStep('Checking Dart formatting');
      await runStreaming(
        'dart',
        ['format', '--output=none', '--set-exit-if-changed', ...targets],
        failureMessage:
            'Formatting check failed. Run "dart run :check --format" to fix.',
      );
    }
  }

  writeStep('Running flutter analyze');
  await runStreaming('flutter', [
    'analyze',
  ], failureMessage: 'flutter analyze failed.');

  writeStep('Running unit and widget tests');
  await runStreaming('flutter', [
    'test',
  ], failureMessage: 'flutter test failed.');

  if (runIntegration) {
    writeStep('Running integration test on connected device');
    await runStreaming('flutter', [
      'test',
      'integration_test/cleanup_flow_test.dart',
    ], failureMessage: 'Integration test failed.');
  }

  stdout.writeln('');
  writeSuccess('All checks passed.');
}

void _printUsage() {
  stdout.writeln('Usage: dart run :check [options]');
  stdout.writeln('');
  stdout.writeln('Runs flutter analyze and flutter test.');
  stdout.writeln('');
  stdout.writeln('Options:');
  stdout.writeln('  --format        Format Dart files in place before checks.');
  stdout.writeln(
    '  --check-format  Verify Dart formatting without modifying files.',
  );
  stdout.writeln(
    '  --integration   Also run integration_test/cleanup_flow_test.dart on a device.',
  );
  stdout.writeln('  -h, --help      Show this help message.');
}
