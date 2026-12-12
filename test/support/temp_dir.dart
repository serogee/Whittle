import 'dart:io';

/// Deletes a test folder. Windows refuses while a thumbnail is still being
/// read from it, and a leftover temporary folder is no reason to fail.
Future<void> deleteTempDir(Directory dir) async {
  try {
    if (await dir.exists()) await dir.delete(recursive: true);
  } on FileSystemException catch (_) {}
}
