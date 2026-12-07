import 'dart:convert';
import 'dart:io';

/// Thrown when a script encounters an expected error and should stop cleanly.
class ScriptFailure implements Exception {
  const ScriptFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Runs [body] from the repository root and converts [ScriptFailure] into a
/// clean error message with exit code 1.
Future<void> runScript(Future<void> Function(Directory root) body) async {
  final previousDir = Directory.current;
  try {
    final root = findRepoRoot();
    Directory.current = root;
    await body(root);
  } on ScriptFailure catch (error) {
    stderr.writeln('');
    writeError('Stopped: ${error.message}');
    exitCode = 1;
  } finally {
    Directory.current = previousDir;
  }
}

/// Walks upward from the current working directory until `pubspec.yaml` is found.
Directory findRepoRoot() {
  var current = Directory.current.absolute;
  while (true) {
    final pubspec = File(
      '${current.path}${Platform.pathSeparator}pubspec.yaml',
    );
    if (pubspec.existsSync()) {
      return current;
    }
    final parent = current.parent;
    if (parent.path == current.path) {
      throw const ScriptFailure(
        'Could not find pubspec.yaml. Run this command inside the Whittle repository.',
      );
    }
    current = parent;
  }
}

bool get _ansi => stdout.supportsAnsiEscapes;

void writeStep(String text) {
  stdout.writeln('');
  stdout.writeln(_ansi ? '\x1B[33m== $text\x1B[0m' : '== $text');
}

void writeSuccess(String text) {
  stdout.writeln(_ansi ? '\x1B[32m$text\x1B[0m' : text);
}

void writeNotice(String text) {
  stdout.writeln(_ansi ? '\x1B[33mNote: $text\x1B[0m' : 'Note: $text');
}

void writeError(String text) {
  final useAnsi = stderr.supportsAnsiEscapes;
  stderr.writeln(useAnsi ? '\x1B[31m$text\x1B[0m' : text);
}

bool _needsShell(String program) =>
    Platform.isWindows && (program == 'flutter' || program == 'dart');

/// Runs [program] streaming directly to the current terminal, throwing
/// [ScriptFailure] on non-zero exit.
Future<void> runStreaming(
  String program,
  List<String> arguments, {
  required String failureMessage,
  Map<String, String>? environment,
  Directory? workingDirectory,
}) async {
  try {
    final process = await Process.start(
      program,
      arguments,
      mode: ProcessStartMode.inheritStdio,
      runInShell: _needsShell(program),
      environment: environment,
      workingDirectory: workingDirectory?.path,
    );
    final code = await process.exitCode;
    if (code != 0) {
      throw ScriptFailure('$failureMessage (exit code $code)');
    }
  } on ProcessException catch (error) {
    throw ScriptFailure('$failureMessage (${error.message})');
  }
}

/// Runs [program] and captures stdout/stderr without throwing on non-zero exit.
Future<ProcessResult> runCaptured(
  String program,
  List<String> arguments, {
  Map<String, String>? environment,
  Directory? workingDirectory,
}) {
  return Process.run(
    program,
    arguments,
    runInShell: _needsShell(program),
    environment: environment,
    workingDirectory: workingDirectory?.path,
  );
}

/// Runs [program] and returns its trimmed stdout lines, throwing [ScriptFailure]
/// if it fails.
Future<List<String>> readLines(
  String program,
  List<String> arguments, {
  required String failureMessage,
  Map<String, String>? environment,
  Directory? workingDirectory,
}) async {
  try {
    final result = await runCaptured(
      program,
      arguments,
      environment: environment,
      workingDirectory: workingDirectory,
    );
    if (result.exitCode != 0) {
      final err = (result.stderr as String).trim();
      final suffix = err.isEmpty ? 'exit code ${result.exitCode}' : err;
      throw ScriptFailure('$failureMessage ($suffix)');
    }
    final text = result.stdout as String;
    if (text.trim().isEmpty) {
      return const [];
    }
    return const LineSplitter().convert(text);
  } on ProcessException catch (error) {
    throw ScriptFailure('$failureMessage (${error.message})');
  }
}

/// Returns whether [program] is available on PATH.
Future<bool> commandExists(String program) async {
  final locator = Platform.isWindows ? 'where' : 'which';
  try {
    final result = await Process.run(locator, [program]);
    return result.exitCode == 0;
  } on ProcessException {
    return false;
  }
}

/// Finds `keytool` from `JAVA_HOME` or PATH.
Future<String> findKeytool() async {
  final javaHome = Platform.environment['JAVA_HOME'];
  if (javaHome != null && javaHome.isNotEmpty) {
    final exe = Platform.isWindows ? 'keytool.exe' : 'keytool';
    final candidate = File(
      '$javaHome${Platform.pathSeparator}bin${Platform.pathSeparator}$exe',
    );
    if (candidate.existsSync()) {
      return candidate.path;
    }
  }
  if (await commandExists('keytool')) {
    return 'keytool';
  }
  throw const ScriptFailure(
    'keytool was not found. Install a JDK or set JAVA_HOME.',
  );
}

/// Parses a Java `.properties` file content into a key/value map.
Map<String, String> parseProperties(String content) {
  final values = <String, String>{};
  for (final rawLine in const LineSplitter().convert(content)) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#') || line.startsWith('!')) {
      continue;
    }
    final separatorIndex = line.indexOf('=');
    if (separatorIndex <= 0) {
      continue;
    }
    final key = line.substring(0, separatorIndex).trim();
    final value = line.substring(separatorIndex + 1).trim();
    if (key.isNotEmpty) {
      values[key] = value;
    }
  }
  return values;
}

/// Reads a Java `.properties` file if it exists, or returns an empty map.
Map<String, String> readProperties(File file) {
  if (!file.existsSync()) {
    return <String, String>{};
  }
  return parseProperties(file.readAsStringSync());
}

/// Formats a byte count in megabytes with one decimal place.
String formatMb(int bytes) =>
    '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

/// Joins path segments with the platform separator.
String joinPath(List<String> parts) => parts.join(Platform.pathSeparator);
