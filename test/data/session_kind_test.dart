import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/domain/models/file_entry.dart';

FileEntry _file(String uri) => FileEntry(
      id: uri,
      uri: uri,
      physicalKey: uri,
      name: uri.split('/').last,
      extension: 'png',
      parentPath: 'x',
      parentName: 'x',
      sizeBytes: 10,
      modifiedAt: DateTime(2026),
      category: FileCategory.images,
      previewCapability: PreviewCapability.metadataCard,
      sourceType: FileSourceType.demo,
      isDirectory: false,
      isAccessible: true,
      isProtectedOrHighRisk: false,
      safetyWarning: SafetyWarningLevel.none,
    );

void main() {
  test('sample and real sessions are listed apart', () async {
    final db = WhittleDatabase(inMemory: true);
    await db.createSession(
        id: 'a', title: 'A', subtitle: '', files: [_file('/demo/a.png')], kind: 'sample');
    await db.createSession(
        id: 'b', title: 'B', subtitle: '', files: [_file('content://media/1')], kind: 'real');
    // Untagged sessions are inferred from their file URIs.
    await db.createSession(id: 'c', title: 'C', subtitle: '', files: [_file('/demo/c.png')]);
    await db.createSession(
        id: 'd', title: 'D', subtitle: '', files: [_file('content://media/2')]);

    final sample = await db.loadSessionSummaries(kind: 'sample');
    final real = await db.loadSessionSummaries(kind: 'real');
    expect(sample.map((s) => s.id).toSet(), {'a', 'c'});
    expect(real.map((s) => s.id).toSet(), {'b', 'd'});
    expect(await db.loadSessionSummaries(), hasLength(4));
    await db.close();
  });
}
