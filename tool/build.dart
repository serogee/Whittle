import 'dart:io';

import 'check.dart';
import 'common.dart';

Future<void> main(List<String> args) async {
  await runScript((root) async {
    var release = false;
    var skipCheck = false;

    for (final arg in args) {
      switch (arg) {
        case '-h':
        case '--help':
          _printUsage();
          return;
        case '--release':
          release = true;
        case '--skip-check':
          skipCheck = true;
        default:
          throw ScriptFailure(
            'Unknown option: $arg. Run "dart run :build --help" for usage.',
          );
      }
    }

    if (!skipCheck) {
      await runChecks();
    }

    final mode = release ? 'release' : 'debug';
    writeStep('Building $mode APK');
    await runStreaming('flutter', [
      'build',
      'apk',
      '--$mode',
    ], failureMessage: 'flutter build apk --$mode failed.');

    final apk = File(
      joinPath([
        root.path,
        'build',
        'app',
        'outputs',
        'flutter-apk',
        'app-$mode.apk',
      ]),
    );
    if (!apk.existsSync()) {
      throw ScriptFailure(
        'Flutter build finished, but no APK was found at ${apk.path}.',
      );
    }

    final size = formatMb(apk.lengthSync());
    stdout.writeln('');
    writeSuccess('APK ready: ${apk.path} ($size)');
  });
}

void _printUsage() {
  stdout.writeln('Usage: dart run :build [options]');
  stdout.writeln('');
  stdout.writeln('Runs checks and builds an Android APK.');
  stdout.writeln('');
  stdout.writeln('Options:');
  stdout.writeln('  --release     Build a release APK instead of debug.');
  stdout.writeln('  --skip-check  Skip analyze and test checks.');
  stdout.writeln('  -h, --help    Show this help message.');
}
