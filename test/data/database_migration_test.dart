import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/domain/models/cleanup_history.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/models/file_entry.dart';

void main() {
  late Directory dir;

  setUpAll(sqfliteFfiInit);
  setUp(
    () async => dir = await Directory.systemTemp.createTemp('whittle_mig_'),
  );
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
      'id': 's1',
      'title': 'Old',
      'subtitle': '',
      'created_at': 1,
      'updated_at': 2,
      'current_index': 0,
      'recursive': 0,
    });
    final fileJson = jsonEncode({
      'id': 'f1',
      'uri': 'content://x/1',
      'name': 'a.jpg',
      'extension': 'jpg',
      'sizeBytes': 4096,
      'modifiedAt': 1,
      'parentPath': 'Pictures',
      'fullLocation': 'Pictures/a.jpg',
      'sourceType': 'mediaStore',
      'isDirectory': false,
    });
    await v1.insert('session_items', {
      'item_id': 'i1',
      'session_id': 's1',
      'order_index': 0,
      'file_json': fileJson,
      'decision': 'discard',
    });
    await v1.insert('undo_entries', {
      'session_id': 's1',
      'item_id': 'i1',
      'previous_decision': 'unmarked',
      'previous_position': 0,
      'retired': 1,
    });
    await v1.insert('undo_entries', {
      'session_id': 's1',
      'item_id': 'i1',
      'previous_decision': 'keep',
      'previous_position': 0,
      'retired': 0,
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
      'id': 'f$i',
      'uri': 'content://x/$i',
      'name': 'f$i.jpg',
      'sizeBytes': size,
      'modifiedAt': 1,
    });
    final s = await db.createSession(
      id: 's2',
      title: 'Fresh',
      subtitle: '',
      files: [f(1, 100), f(2, 250), f(3, 50), f(4, 10)],
    );
    Future<void> mark(int i, DecisionType d) => db.recordDecisionAtomic(
      sessionId: s.id,
      itemId: s.items[i].itemId,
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
    expect(sum.percent, 75);
    expect(sum.skippedCount, 0);
    await db.recordDecisionAtomic(
      sessionId: s.id,
      itemId: s.items[3].itemId,
      newDecision: DecisionType.unmarked,
      previousPosition: 0,
      newPosition: 3,
      skipped: true,
    );
    final skipped = (await db.loadSessionSummaries()).single;
    expect(skipped.skippedCount, 1);
    expect(skipped.reviewedCount, 3, reason: 'a skipped file is not decided');
    expect(skipped.isComplete, isFalse);
    expect(sum.previewFiles, hasLength(4));
    await db.close();
  });

  test('100% only ever means every file', () {
    expect(percentOf(999, 1000), 99);
    expect(percentOf(1000, 1000), 100);
    expect(percentOf(0, 0), 0);
  });

  test('only sessions with nothing left to do are cleaned up', () async {
    final db = WhittleDatabase(inMemory: true);
    FileEntry f(String name) => FileEntry.fromJson({
      'id': name,
      'uri': 'content://x/$name',
      'name': '$name.jpg',
      'sizeBytes': 1,
      'modifiedAt': 1,
    });
    Future<void> session(String id, int files, {required int applied}) async {
      final s = await db.createSession(
        id: id,
        title: id,
        subtitle: '',
        files: [for (var i = 0; i < files; i++) f('$id$i')],
      );
      for (final item in s.items.take(applied)) {
        await db.updateItemExecution(
          itemId: item.itemId,
          status: ExecutionStatus.succeeded,
          applied: true,
        );
      }
    }

    await session('done', 2, applied: 2);
    await session('empty', 0, applied: 0);
    await session('half', 2, applied: 1);
    await session('new', 1, applied: 0);

    await db.deleteFinishedSessions();
    final left = [for (final s in await db.loadSessionSummaries()) s.id];
    expect(left, unorderedEquals(['half', 'new']));
    final raw = await db.database;
    expect(
      await raw.query('session_items', where: "session_id = 'done'"),
      isEmpty,
    );
    await db.close();
  });

  test('v4 database upgrades to v5 preserving move_presets IDs for pending moves and undo', () async {
    final path = p.join(dir.path, 'whittle_v4.db');
    final v4 = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 4,
        onCreate: (db, _) => WhittleDatabase.createV4SchemaForTest(db),
      ),
    );
    await v4.insert('move_presets', {
      'id': 'legacy_receipts_id',
      'label': 'Receipts',
      'uri': 'content://tree/receipts',
      'display_path': 'Internal Storage/Receipts',
      'visible_in_review': 1,
      'sort_order': 0,
    });
    await v4.insert('move_presets', {
      'id': 'legacy_archive_id',
      'label': 'Archive',
      'uri': 'content://tree/archive',
      'display_path': 'Internal Storage/Archive',
      'visible_in_review': 1,
      'sort_order': 1,
    });
    await v4.insert('sessions', {
      'id': 's_v4',
      'title': 'Legacy Session',
      'subtitle': '',
      'created_at': 10,
      'updated_at': 20,
      'current_index': 0,
      'recursive': 0,
    });
    final fileJson = jsonEncode({
      'id': 'f1',
      'uri': 'content://x/1',
      'name': 'receipt.jpg',
      'extension': 'jpg',
      'sizeBytes': 2048,
      'modifiedAt': 10,
      'parentPath': 'Pictures',
      'sourceType': 'mediaStore',
      'isDirectory': false,
    });
    await v4.insert('session_items', {
      'item_id': 'item_v4',
      'session_id': 's_v4',
      'order_index': 0,
      'file_json': fileJson,
      'size_bytes': 2048,
      'decision': 'move',
      'destination_preset_id': 'legacy_archive_id',
      'destination_label': 'Archive',
      'destination_uri': 'content://tree/archive',
    });
    await v4.insert('undo_entries', {
      'session_id': 's_v4',
      'item_id': 'item_v4',
      'previous_decision': 'move',
      'previous_dest_preset_id': 'legacy_receipts_id',
      'previous_dest_label': 'Receipts',
      'previous_dest_uri': 'content://tree/receipts',
      'previous_position': 0,
      'retired': 0,
    });
    await v4.close();

    final db = WhittleDatabase(pathOverride: path);
    final raw = await db.database;
    expect(await raw.getVersion(), WhittleDatabase.schemaVersion);

    final presets = await db.loadQuickMovePresets();
    expect(presets, hasLength(1));
    expect(presets.single.id, QuickMovePreset.defaultPresetId);
    expect(presets.single.name, 'General');
    expect(presets.single.folders.map((f) => f.id).toList(), [
      'legacy_receipts_id',
      'legacy_archive_id',
    ]);

    final loaded = await db.loadSession('s_v4');
    expect(loaded, isNotNull);
    expect(loaded!.items.single.destinationPresetId, 'legacy_archive_id');

    final popped = await db.popUndoAtomic('s_v4');
    expect(popped, isNotNull);
    expect(popped!.previousDestPresetId, 'legacy_receipts_id');

    final afterUndo = await db.loadSession('s_v4');
    expect(afterUndo!.items.single.decision, DecisionType.move);
    expect(afterUndo.items.single.destinationPresetId, 'legacy_receipts_id');
    expect(afterUndo.items.single.destinationLabel, 'Receipts');
    await db.close();
  });

  test('v9 database upgrades keeping sessions, marks and undo', () async {
    final path = p.join(dir.path, 'whittle_v9.db');
    final v9 = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 9,
        onCreate: (db, _) => WhittleDatabase.createV9SchemaForTest(db),
      ),
    );
    final file = FileEntry.fromJson({
      'id': 'f1',
      'uri': 'content://media/external/images/media/1',
      'physicalKey': 'primary/dcim/a.jpg:4096',
      'name': 'a.jpg',
      'sizeBytes': 4096,
      'modifiedAt': 1000,
    });
    await v9.insert('sessions', {
      'id': 's9',
      'title': 'Camera',
      'subtitle': '',
      'created_at': 1,
      'updated_at': 2,
      'current_index': 0,
      'recursive': 0,
    });
    await v9.insert('session_items', {
      'item_id': 'i1',
      'session_id': 's9',
      'order_index': 0,
      'file_json': jsonEncode(file.toJson()),
      'size_bytes': 4096,
      'decision': 'discard',
    });
    await v9.insert('undo_entries', {
      'session_id': 's9',
      'item_id': 'i1',
      'previous_decision': 'unmarked',
      'previous_position': 0,
      'retired': 0,
    });
    await v9.insert('library_files', {
      'uri': file.uri,
      'name': file.name,
      'ext': 'jpg',
      'parent_path': 'DCIM',
      'parent_rel': 'dcim',
      'physical_key': file.physicalKey,
      'size_bytes': 4096,
      'modified_at': 1000,
      'category': 'images',
      'file_json': jsonEncode(file.toJson()),
    });
    await v9.insert('library_meta', {'key': 'indexed_at', 'value': '5000'});
    await v9.close();

    final db = WhittleDatabase(pathOverride: path);
    final raw = await db.database;
    expect(await raw.getVersion(), WhittleDatabase.schemaVersion);
    final session = (await db.loadSession('s9'))!;
    expect(session.items.single.decision, DecisionType.discard);
    expect(session.activeUndoCount, 1);
    expect((await raw.query('session_items')).single['skipped'], 0);
    expect((await raw.query('sessions')).single['source_key'], isNull);
    // The saved files still show until the next scan ends.
    expect(await db.libraryFiles(), hasLength(1));
    expect(await db.libraryIndexedAt(), isNotNull);
    expect(await db.nextLibraryScanId(), 1);
    await db.close();
  });

  test('v10 database upgrades to v11 keeping marks and kept files', () async {
    final path = p.join(dir.path, 'whittle_v10.db');
    final v10 = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 10,
        onCreate: (db, _) => WhittleDatabase.createV10SchemaForTest(db),
      ),
    );
    final file = FileEntry.fromJson({
      'id': 'f1',
      'uri': 'content://media/external/images/media/1',
      'physicalKey': 'primary/dcim/a.jpg:4096',
      'name': 'a.jpg',
      'sizeBytes': 4096,
      'modifiedAt': 1000,
    });
    await v10.insert('sessions', {
      'id': 's10',
      'title': 'Camera',
      'subtitle': '',
      'created_at': 1,
      'updated_at': 2,
      'current_index': 0,
      'recursive': 0,
      'source_key': 'folder:DCIM',
      'source_filter': 'Videos',
    });
    await v10.insert('session_items', {
      'item_id': 'i1',
      'session_id': 's10',
      'order_index': 0,
      'file_json': jsonEncode(file.toJson()),
      'size_bytes': 4096,
      'decision': 'discard',
    });
    await v10.insert('undo_entries', {
      'session_id': 's10',
      'item_id': 'i1',
      'previous_decision': 'unmarked',
      'previous_position': 0,
      'retired': 0,
    });
    await v10.insert('applied_reviewed_files', {
      'file_key': file.uri,
      'applied_at': 2000,
    });
    await v10.close();

    final db = WhittleDatabase(pathOverride: path);
    final raw = await db.database;
    expect(await raw.getVersion(), WhittleDatabase.schemaVersion);
    final session = (await db.loadSession('s10'))!;
    expect(session.items.single.decision, DecisionType.discard);
    // Not known, so a kept file asks before it is discarded.
    expect(session.items.single.decidedAt, isNull);
    expect(session.activeUndoCount, 1);
    expect((await raw.query('sessions')).single['source_filter'], 'Videos');
    expect((await raw.query('sessions')).single['filter_key'], isNull);
    expect(
      (await db.keptTimes([file])).values.single,
      DateTime.fromMillisecondsSinceEpoch(2000),
    );
    await db.close();
  });

  test('v11 database upgrades to v12 keeping marks and their time', () async {
    final path = p.join(dir.path, 'whittle_v11.db');
    final v11 = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 11,
        onCreate: (db, _) => WhittleDatabase.createV11SchemaForTest(db),
      ),
    );
    await v11.insert('sessions', {
      'id': 's11',
      'title': 'Camera',
      'subtitle': '',
      'created_at': 1,
      'updated_at': 2,
      'current_index': 0,
      'recursive': 0,
    });
    await v11.insert('session_items', {
      'item_id': 'i1',
      'session_id': 's11',
      'order_index': 0,
      'file_json': jsonEncode({
        'id': 'f1',
        'uri': 'content://media/external/images/media/1',
        'physicalKey': 'primary/dcim/a.jpg:4096',
        'name': 'a.jpg',
        'sizeBytes': 4096,
        'modifiedAt': 1000,
      }),
      'size_bytes': 4096,
      'decision': 'discard',
      'decided_at': 3000,
    });
    await v11.close();

    final db = WhittleDatabase(pathOverride: path);
    expect(
      await (await db.database).getVersion(),
      WhittleDatabase.schemaVersion,
    );
    final item = (await db.loadSession('s11'))!.items.single;
    expect(item.decision, DecisionType.discard);
    expect(item.decidedAt, DateTime.fromMillisecondsSinceEpoch(3000));
    expect(item.movedAt, isNull);
    await db.close();
  });

  test('v13 database upgrades to v14 without changes to cleanups', () async {
    final path = p.join(dir.path, 'whittle_v13.db');
    final v13 = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 13,
        onCreate: (db, _) => WhittleDatabase.createV13SchemaForTest(db),
      ),
    );
    await v13.insert('sessions', {
      'id': 's',
      'title': 'Camera',
      'subtitle': '',
      'created_at': 1,
      'updated_at': 2,
      'current_index': 0,
      'recursive': 0,
    });
    for (final (i, (decision, applied)) in const [
      ('keep', 1),
      ('discard', 0),
    ].indexed) {
      await v13.insert('session_items', {
        'item_id': 'i$i',
        'session_id': 's',
        'order_index': i,
        'file_json': jsonEncode({
          'id': '$i',
          'uri': '/x/$i.jpg',
          'name': '$i.jpg',
          'sizeBytes': 1,
        }),
        'uri_key': '/x/$i.jpg',
        'size_bytes': 1,
        'decision': decision,
        'applied': applied,
      });
    }
    await v13.close();

    final db = WhittleDatabase(pathOverride: path);
    var items = (await db.loadSession('s'))!.items;
    expect([for (final i in items) i.applied], [true, false]);
    // A file that was kept before can be marked again too.
    await db.recordDecisionAtomic(
      sessionId: 's',
      itemId: 'i0',
      newDecision: DecisionType.discard,
      previousPosition: 0,
      newPosition: 0,
    );
    await db.popUndoAtomic('s');
    items = (await db.loadSession('s'))!.items;
    expect(items[0].applied, isTrue);
    expect(items[0].decision, DecisionType.keep);
    await db.close();
  });

  test('v12 files kept since a cleanup started are done after v13', () async {
    final path = p.join(dir.path, 'whittle_v12_kept.db');
    final v12 = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 12,
        onCreate: (db, _) => WhittleDatabase.createV12SchemaForTest(db),
      ),
    );
    await v12.insert('sessions', {
      'id': 's',
      'title': 'Camera',
      'subtitle': '',
      'created_at': 5000,
      'updated_at': 5000,
      'current_index': 0,
      'recursive': 0,
    });
    for (final (i, (name, modified, at, added)) in const [
      ('kept', 1000, 6000, null),
      ('keptBefore', 1000, 4000, null),
      ('editedAfter', 7000, 6000, null),
      ('joinedAfter', 1000, 6000, 6500),
      ('open', 1000, null, null),
    ].indexed) {
      await v12.insert('session_items', {
        'item_id': name,
        'session_id': 's',
        'order_index': i,
        'file_json': jsonEncode({
          'id': name,
          'uri': '/storage/emulated/0/DCIM/$name.jpg',
          'physicalKey': 'primary/DCIM/$name.jpg:1',
          'name': '$name.jpg',
          'sizeBytes': 1,
          'modifiedAt': modified,
        }),
        'size_bytes': 1,
        'decision': 'unmarked',
        'added_at': added,
      });
      if (at == null) continue;
      await v12.insert('applied_reviewed_files', {
        'file_key': 'primary/dcim/${name.toLowerCase()}.jpg:1',
        'applied_at': at,
      });
    }
    await v12.close();

    final db = WhittleDatabase(pathOverride: path);
    final items = (await db.loadSession('s'))!.items;
    expect(
      [
        for (final i in items)
          if (i.applied) i.itemId,
      ],
      ['kept'],
    );
    expect(items.first.decision, DecisionType.keep);
    await db.close();
  });

  test('v12 database upgrades to v13 sharing marks that agree', () async {
    final path = p.join(dir.path, 'whittle_v12.db');
    final v12 = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 12,
        onCreate: (db, _) => WhittleDatabase.createV12SchemaForTest(db),
      ),
    );
    Map<String, Object?> file(String name, {bool byPath = false}) => {
      'id': name,
      'uri': byPath
          ? '/storage/emulated/0/DCIM/$name.jpg'
          : 'content://media/external/images/media/$name',
      'physicalKey': 'primary/DCIM/$name.jpg:4096',
      'name': '$name.jpg',
      'sizeBytes': 4096,
      'modifiedAt': 1000,
    };
    final batch = v12.batch();
    Future<void> session(
      String id,
      List<(Map<String, Object?>, String)> files,
    ) async {
      batch.insert('sessions', {
        'id': id,
        'title': id,
        'subtitle': '',
        'created_at': 1,
        'updated_at': 2,
        'current_index': 0,
        'recursive': 0,
      });
      for (final (i, (file, decision)) in files.indexed) {
        batch.insert('session_items', {
          'item_id': '$id $i',
          'session_id': id,
          'order_index': i,
          'file_json': jsonEncode(file),
          'size_bytes': 4096,
          'decision': decision,
        });
      }
    }

    const unmarked = 'unmarked';
    await session('A', [
      (file('agreed'), 'discard'),
      (file('differs'), 'keep'),
      (file('open'), unmarked),
      for (var i = 0; i < 2500; i++) (file('a$i'), unmarked),
    ]);
    await session('B', [
      (file('agreed', byPath: true), unmarked),
      (file('differs'), 'discard'),
      (file('open'), unmarked),
      for (var i = 0; i < 2500; i++) (file('a$i', byPath: true), unmarked),
    ]);
    await session('C', [
      (file('differs'), unmarked),
      for (var i = 2400; i < 2500; i++) (file('a$i'), 'keep'),
    ]);
    batch.insert('undo_entries', {
      'session_id': 'A',
      'item_id': 'A 0',
      'previous_decision': 'unmarked',
      'previous_position': 0,
      'retired': 0,
    });
    await batch.commit(noResult: true);
    await v12.close();

    final db = WhittleDatabase(pathOverride: path);
    expect(
      await (await db.database).getVersion(),
      WhittleDatabase.schemaVersion,
    );
    Future<List<SessionItem>> items(String id) async =>
        (await db.loadSession(id))!.items;
    final [a, b, c] = [await items('A'), await items('B'), await items('C')];
    expect(b.first.decision, DecisionType.discard);
    expect(b.first.markedIn, 'A');
    expect(a.first.markedElsewhere, isFalse);
    // Nobody knows which of two marks is the right one.
    expect(a[1].decision, DecisionType.keep);
    expect(b[1].decision, DecisionType.discard);
    expect(c.first.decision, DecisionType.unmarked);
    expect(a[2].decision, DecisionType.unmarked);
    // All of a large cleanup is done.
    expect(a.last.decision, DecisionType.keep);
    expect(b.last.markedIn, 'C');

    // Undo still works, and takes the shared mark back too.
    await db.popUndoAtomic('A');
    expect((await items('B')).first.decision, DecisionType.unmarked);
    await db.close();
  });

  test('proceedInTopBar defaults to false and persists in settings', () async {
    final db = WhittleDatabase(inMemory: true);
    final initial = await db.loadSettings();
    expect(initial.proceedInTopBar, isFalse);

    await db.saveSetting('proceed_in_top_bar', 'true');
    final updated = await db.loadSettings();
    expect(updated.proceedInTopBar, isTrue);
    await db.close();
  });

  test('v5 database upgrades to v6 creating applied_reviewed_files and keeping presets', () async {
    final path = p.join(dir.path, 'whittle_v5.db');
    final v5 = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 5,
        onCreate: (db, _) => WhittleDatabase.createV5SchemaForTest(db),
      ),
    );
    await v5.insert('quick_move_presets', {
      'id': 'preset_default',
      'name': 'General',
      'sort_order': 0,
    });
    await v5.insert('quick_move_folders', {
      'id': 'folder_1',
      'preset_id': 'preset_default',
      'label': 'Receipts',
      'uri': 'content://tree/receipts',
      'display_path': 'Receipts',
      'visible_in_review': 1,
      'sort_order': 0,
    });
    await v5.close();

    final db = WhittleDatabase(pathOverride: path);
    final raw = await db.database;
    expect(await raw.getVersion(), WhittleDatabase.schemaVersion);
    expect(await raw.query('applied_reviewed_files'), isEmpty);
    final presets = await db.loadQuickMovePresets();
    expect(presets, hasLength(1));
    expect(presets.single.folders.single.id, 'folder_1');
    await db.close();
  });

  test('reviewed progress stays drift-free across undo, item remove, session delete, and applied Keep', () async {
    final db = WhittleDatabase(inMemory: true);
    final f1 = FileEntry.fromJson({
      'id': 'm1',
      'uri': 'content://media/external/images/media/101',
      'physicalKey': 'primary/dcim/a.jpg:100',
      'name': 'a.jpg',
      'sizeBytes': 100,
      'modifiedAt': 1,
    });
    final f2 = FileEntry.fromJson({
      'id': 'm2',
      'uri': 'content://media/external/images/media/102',
      'physicalKey': 'primary/dcim/b.jpg:200',
      'name': 'b.jpg',
      'sizeBytes': 200,
      'modifiedAt': 2,
    });

    final s = await db.createSession(
      id: 's_rev',
      title: 'Camera',
      subtitle: '',
      files: [f1, f2],
      kind: 'real',
    );

    await db.replaceLibrary([f1, f2], DateTime(2026));

    // Marks count as marked, not as kept.
    await db.recordDecisionAtomic(
      sessionId: s.id,
      itemId: s.items[0].itemId,
      newDecision: DecisionType.keep,
      previousPosition: 0,
      newPosition: 1,
    );
    await db.recordDecisionAtomic(
      sessionId: s.id,
      itemId: s.items[1].itemId,
      newDecision: DecisionType.discard,
      previousPosition: 1,
      newPosition: 1,
    );
    var reviews = await db.loadLibraryReviews();
    expect(reviews.keptAt, isEmpty);
    expect(reviews.markedKeys, {...f1.reviewKeys, ...f2.reviewKeys});
    expect(reviews.isMarked(f2), isTrue);

    // Undo clears the mark right away.
    await db.popUndoAtomic(s.id);
    reviews = await db.loadLibraryReviews();
    expect(reviews.markedKeys, f1.reviewKeys);

    // So does removing the file from the session.
    await db.removeItemFromSession(s.id, s.items[0].itemId);
    reviews = await db.loadLibraryReviews();
    expect(reviews.markedKeys, isEmpty);

    // A Keep in an abandoned session was never applied.
    await db.recordDecisionAtomic(
      sessionId: s.id,
      itemId: s.items[1].itemId,
      newDecision: DecisionType.keep,
      previousPosition: 0,
      newPosition: 0,
    );
    await db.deleteSession(s.id);
    reviews = await db.loadLibraryReviews();
    expect(reviews.markedKeys, isEmpty);
    expect(reviews.keptAt, isEmpty);

    // An applied Keep outlives its session.
    await db.markFilesAppliedReviewed([f1]);
    reviews = await db.loadLibraryReviews();
    expect(reviews.keptAt.keys, [f1.uri]);
    await db.close();
  });

  test('v6 database upgrades to v7 and supports history persistence with optional lifetime reset', () async {
    final path = p.join(dir.path, 'whittle_v6.db');
    final v6 = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 6,
        onCreate: (db, _) async {
          await WhittleDatabase.createV1SchemaForTest(db);
          await db.execute(
            'ALTER TABLE session_items ADD COLUMN size_bytes INTEGER NOT NULL DEFAULT 0',
          );
          await db.execute('ALTER TABLE sessions ADD COLUMN kind TEXT');
          await db.execute('ALTER TABLE sessions ADD COLUMN query_json TEXT');
          await db.execute('''
              CREATE TABLE IF NOT EXISTS library_files (
                uri TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                ext TEXT NOT NULL,
                parent_path TEXT NOT NULL,
                size_bytes INTEGER NOT NULL,
                modified_at INTEGER NOT NULL,
                category TEXT NOT NULL,
                file_json TEXT NOT NULL
              )
            ''');
          await db.execute('''
              CREATE TABLE IF NOT EXISTS library_meta (
                key TEXT PRIMARY KEY,
                value TEXT
              )
            ''');
          await db.execute('''
              CREATE TABLE IF NOT EXISTS file_hashes (
                uri TEXT PRIMARY KEY,
                size_bytes INTEGER NOT NULL,
                modified_at INTEGER NOT NULL,
                sha256 TEXT NOT NULL
              )
            ''');
          await db.execute('''
              CREATE TABLE IF NOT EXISTS quick_move_presets (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                sort_order INTEGER NOT NULL DEFAULT 0
              )
            ''');
          await db.execute('''
              CREATE TABLE IF NOT EXISTS quick_move_folders (
                id TEXT PRIMARY KEY,
                preset_id TEXT NOT NULL,
                label TEXT NOT NULL,
                uri TEXT NOT NULL,
                display_path TEXT NOT NULL,
                visible_in_review INTEGER NOT NULL DEFAULT 1,
                sort_order INTEGER NOT NULL DEFAULT 0
              )
            ''');
          await db.execute('''
              CREATE TABLE IF NOT EXISTS applied_reviewed_files (
                file_key TEXT PRIMARY KEY,
                applied_at INTEGER NOT NULL
              )
            ''');
        },
      ),
    );
    await v6.insert('applied_reviewed_files', {
      'file_key': 'content://media/external/images/media/42',
      'applied_at': 1000,
    });
    await v6.close();

    final db = WhittleDatabase(pathOverride: path);
    final kept = FileEntry.fromJson({
      'id': 'm42',
      'uri': 'content://media/external/images/media/42',
      'name': 'a.jpg',
      'sizeBytes': 100,
      'modifiedAt': 1000,
    });
    await db.replaceLibrary([kept], DateTime(2026));
    expect((await db.loadLibraryReviews()).isKept(kept), isTrue);

    final batch = HistoryBatch(
      id: 'hist_1',
      sessionId: 'sess_1',
      title: 'Screenshots',
      sourceKind: CleanupSourceKind.groupCleanup,
      sourceLabel: 'Group cleanup',
      appliedAt: DateTime(2026, 12, 7, 21, 0),
      reviewDurationMs: 60000,
      discardedCount: 2,
      trashCount: 1,
      permanentCount: 1,
      movedCount: 1,
      keptCount: 1,
      failedCount: 0,
      freedBytes: 5000,
      movedBytes: 1200,
      isDuplicateBatch: false,
    );
    final items = [
      const HistoryItem(
        id: 'hist_1_0',
        batchId: 'hist_1',
        fileName: 'Screenshot_01.png',
        category: 'screenshots',
        sizeBytes: 3000,
        parentFolder: 'Pictures/Screenshots',
        decision: DecisionType.discard,
        deletionMode: DeletionMode.trash,
        succeeded: true,
      ),
      const HistoryItem(
        id: 'hist_1_1',
        batchId: 'hist_1',
        fileName: 'old.apk',
        category: 'installers',
        sizeBytes: 2000,
        parentFolder: 'Downloads',
        decision: DecisionType.discard,
        deletionMode: DeletionMode.permanent,
        succeeded: true,
      ),
      const HistoryItem(
        id: 'hist_1_2',
        batchId: 'hist_1',
        fileName: 'receipt.png',
        category: 'images',
        sizeBytes: 1200,
        parentFolder: 'Pictures/Screenshots',
        decision: DecisionType.move,
        destinationLabel: 'Receipts',
        destinationUri: '/storage/emulated/0/Receipts',
        succeeded: true,
      ),
    ];

    await db.recordAppliedBatchAtomic(batch, items);
    final loaded = await db.loadHistoryBatches();
    expect(loaded.length, 1);
    expect(loaded.first.items.length, 3);
    expect(loaded.first.deletionMode, BatchDeletionMode.mixed);

    var lifetime = await db.loadLifetimeStats();
    expect(lifetime.freedBytes, 5000);
    expect(lifetime.filesSorted, 4);
    expect(lifetime.trashCount, 1);
    expect(lifetime.permanentCount, 1);
    expect(lifetime.destinationMoveCounts['Receipts'], 1);

    // Clearing history without resetting keeps all-time lifetime stats.
    await db.clearHistory(resetLifetimeStats: false);
    expect(await db.loadHistoryBatches(), isEmpty);
    lifetime = await db.loadLifetimeStats();
    expect(lifetime.freedBytes, 5000);
    expect(lifetime.filesSorted, 4);

    // Clearing with resetLifetimeStats zeroes lifetime stats too.
    await db.clearHistory(resetLifetimeStats: true);
    lifetime = await db.loadLifetimeStats();
    expect(lifetime.isEmpty, isTrue);

    await db.close();
  });
}
