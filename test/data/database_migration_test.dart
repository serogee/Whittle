import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/models/file_entry.dart';

void main() {
  late Directory dir;

  setUpAll(sqfliteFfiInit);
  setUp(() async => dir = await Directory.systemTemp.createTemp('whittle_mig_'));
  tearDown(() async => dir.delete(recursive: true));

  test('v1 database upgrades to the latest version keeping data, backfilling sizes', () async {
    final path = p.join(dir.path, 'whittle.db');
    final v1 = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) => WhittleDatabase.createV1SchemaForTest(db),
      ),
    );
    await v1.insert('sessions', {
      'id': 's1', 'title': 'Old', 'subtitle': '', 'created_at': 1,
      'updated_at': 2, 'current_index': 0, 'recursive': 0,
    });
    final fileJson = jsonEncode({
      'id': 'f1', 'uri': 'content://x/1', 'name': 'a.jpg', 'extension': 'jpg',
      'sizeBytes': 4096, 'modifiedAt': 1, 'parentPath': 'Pictures',
      'fullLocation': 'Pictures/a.jpg', 'sourceType': 'mediaStore',
      'isDirectory': false,
    });
    await v1.insert('session_items', {
      'item_id': 'i1', 'session_id': 's1', 'order_index': 0,
      'file_json': fileJson, 'decision': 'discard',
    });
    await v1.insert('undo_entries', {
      'session_id': 's1', 'item_id': 'i1', 'previous_decision': 'unmarked',
      'previous_position': 0, 'retired': 1,
    });
    await v1.insert('undo_entries', {
      'session_id': 's1', 'item_id': 'i1', 'previous_decision': 'keep',
      'previous_position': 0, 'retired': 0,
    });
    await v1.close();

    final db = WhittleDatabase(pathOverride: path);
    final raw = await db.database;
    expect(await raw.getVersion(), WhittleDatabase.schemaVersion);

    final summaries = await db.loadSessionSummaries();
    expect(summaries, hasLength(1));
    expect(summaries.single.discardCount, 1);
    expect(summaries.single.discardBytes, 4096);

    final undo = await raw.query('undo_entries');
    expect(undo, hasLength(1), reason: 'retired rows are pruned');
    final idx = await raw.rawQuery("PRAGMA index_list('undo_entries')");
    expect(idx.map((r) => r['name']), contains('idx_undo_item'));
    final fk = await raw.rawQuery('PRAGMA foreign_keys');
    expect(fk.first.values.first, 1);
    // v3: the library index exists and starts empty.
    expect(await raw.query('library_files'), isEmpty);
    expect(await db.libraryIndexedAt(), isNull);
    await db.close();
  });

  test('summaries count decisions, sizes and previews per session', () async {
    final db = WhittleDatabase(inMemory: true);
    FileEntry f(int i, int size) => FileEntry.fromJson({
          'id': 'f$i', 'uri': 'content://x/$i', 'name': 'f$i.jpg',
          'sizeBytes': size, 'modifiedAt': 1,
        });
    final s = await db.createSession(
      id: 's2',
      title: 'Fresh',
      subtitle: '',
      files: [f(1, 100), f(2, 250), f(3, 50), f(4, 10)],
    );
    Future<void> mark(int i, DecisionType d) => db.recordDecisionAtomic(
          sessionId: s.id,
          previousItem: s.items[i],
          newDecision: d,
          previousPosition: 0,
          newPosition: i,
        );
    await mark(0, DecisionType.discard);
    await mark(1, DecisionType.discard);
    await mark(2, DecisionType.keep);

    final sum = (await db.loadSessionSummaries()).single;
    expect(sum.totalCount, 4);
    expect(sum.reviewedCount, 3);
    expect(sum.discardCount, 2);
    expect(sum.discardBytes, 350);
    expect(sum.keepCount, 1);
    expect(sum.pendingCount, 3);
    expect(sum.previewFiles, hasLength(3));
    await db.close();
  });
}
