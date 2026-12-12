import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' show max, min;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../domain/duplicate_scanner.dart' show FileHashCache;
import '../domain/library_reviews.dart';
import '../domain/models/cleanup_history.dart';
import '../domain/models/cleanup_session.dart';
import '../domain/models/file_entry.dart';
import '../domain/search_query.dart';

class WhittleSettingsData {
  const WhittleSettingsData({
    this.sortField = SortField.dateModified,
    this.sortAscending = false,
    this.galleryDensity = GalleryDensity.standard,
    this.deletionPreference = DeletionPreference.trashWhenAvailable,
    this.themeMode = 'system',
    this.onboardingCompleted = false,
    this.proceedInTopBar = false,
    this.swipeAnimationsEnabled = true,
    this.activeQuickMovePresetId,
    this.appWideTabs = true,
    this.hideTabsInIndividualReview = true,
    this.savedWorkspaceTabsJson,
    this.activeWorkspaceTabId,
  });

  final SortField sortField;
  final bool sortAscending;
  final GalleryDensity galleryDensity;
  final DeletionPreference deletionPreference;
  final String themeMode;
  final bool onboardingCompleted;
  final bool proceedInTopBar;
  final bool swipeAnimationsEnabled;
  final String? activeQuickMovePresetId;
  final bool appWideTabs;
  final bool hideTabsInIndividualReview;
  final String? savedWorkspaceTabsJson;
  final String? activeWorkspaceTabId;

  WhittleSettingsData copyWith({
    SortField? sortField,
    bool? sortAscending,
    GalleryDensity? galleryDensity,
    DeletionPreference? deletionPreference,
    String? themeMode,
    bool? onboardingCompleted,
    bool? proceedInTopBar,
    bool? swipeAnimationsEnabled,
    String? activeQuickMovePresetId,
    bool? appWideTabs,
    bool? hideTabsInIndividualReview,
    String? savedWorkspaceTabsJson,
    String? activeWorkspaceTabId,
  }) {
    return WhittleSettingsData(
      sortField: sortField ?? this.sortField,
      sortAscending: sortAscending ?? this.sortAscending,
      galleryDensity: galleryDensity ?? this.galleryDensity,
      deletionPreference: deletionPreference ?? this.deletionPreference,
      themeMode: themeMode ?? this.themeMode,
      onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
      proceedInTopBar: proceedInTopBar ?? this.proceedInTopBar,
      swipeAnimationsEnabled:
          swipeAnimationsEnabled ?? this.swipeAnimationsEnabled,
      activeQuickMovePresetId:
          activeQuickMovePresetId ?? this.activeQuickMovePresetId,
      appWideTabs: appWideTabs ?? this.appWideTabs,
      hideTabsInIndividualReview:
          hideTabsInIndividualReview ?? this.hideTabsInIndividualReview,
      savedWorkspaceTabsJson:
          savedWorkspaceTabsJson ?? this.savedWorkspaceTabsJson,
      activeWorkspaceTabId: activeWorkspaceTabId ?? this.activeWorkspaceTabId,
    );
  }
}

class WhittleDatabase implements FileHashCache {
  WhittleDatabase({this.inMemory = false, this.pathOverride});

  final bool inMemory;

  /// Test hook: open this file instead of the app documents database.
  final String? pathOverride;
  Database? _db;

  static bool _ffiInitialized = false;

  Future<Database> get database async {
    if (_db != null) return _db!;
    _db = await _open();
    return _db!;
  }

  Future<Database> _open() async {
    // Desktop (and host-side tests) use the FFI build; on a phone the
    // platform sqflite handles in-memory and custom paths itself.
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      if (!_ffiInitialized) {
        sqfliteFfiInit();
        _ffiInitialized = true;
      }
      databaseFactory = databaseFactoryFfi;
    }

    final dbPath = inMemory
        ? inMemoryDatabasePath
        : pathOverride != null
        ? pathOverride!
        : p.join((await getApplicationDocumentsDirectory()).path, 'whittle.db');

    return openDatabase(
      dbPath,
      version: schemaVersion,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) async {
        await _createV1(db);
        await _upgradeToV2(db);
        await _upgradeToV3(db);
        await _upgradeToV4(db);
        await _upgradeToV5(db);
        await _upgradeToV6(db);
        await _upgradeToV7(db);
        await _upgradeToV8(db);
        await _upgradeToV9(db);
        await _upgradeToV10(db);
        await _upgradeToV11(db);
        await _upgradeToV12(db);
        await _upgradeToV13(db);
        await _upgradeToV14(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) await _upgradeToV2(db);
        if (oldVersion < 3) await _upgradeToV3(db);
        if (oldVersion < 4) await _upgradeToV4(db);
        if (oldVersion < 5) await _upgradeToV5(db);
        if (oldVersion < 6) await _upgradeToV6(db);
        if (oldVersion < 7) await _upgradeToV7(db);
        if (oldVersion < 8) await _upgradeToV8(db);
        if (oldVersion < 9) await _upgradeToV9(db);
        if (oldVersion < 10) await _upgradeToV10(db);
        if (oldVersion < 11) await _upgradeToV11(db);
        if (oldVersion < 12) await _upgradeToV12(db);
        if (oldVersion < 13) await _upgradeToV13(db);
        if (oldVersion < 14) await _upgradeToV14(db);
      },
    );
  }

  static const int schemaVersion = 14;

  @visibleForTesting
  static Future<void> createV1SchemaForTest(Database db) =>
      WhittleDatabase()._createV1(db);

  @visibleForTesting
  static Future<void> createV4SchemaForTest(Database db) async {
    final helper = WhittleDatabase();
    await helper._createV1(db);
    await helper._upgradeToV2(db);
    await helper._upgradeToV3(db);
    await helper._upgradeToV4(db);
  }

  @visibleForTesting
  static Future<void> createV5SchemaForTest(Database db) async {
    final helper = WhittleDatabase();
    await helper._createV1(db);
    await helper._upgradeToV2(db);
    await helper._upgradeToV3(db);
    await helper._upgradeToV4(db);
    await helper._upgradeToV5(db);
  }

  @visibleForTesting
  static Future<void> createV7SchemaForTest(Database db) async {
    final helper = WhittleDatabase();
    await helper._createV1(db);
    await helper._upgradeToV2(db);
    await helper._upgradeToV3(db);
    await helper._upgradeToV4(db);
    await helper._upgradeToV5(db);
    await helper._upgradeToV6(db);
    await helper._upgradeToV7(db);
  }

  @visibleForTesting
  static Future<void> createV8SchemaForTest(Database db) async {
    final helper = WhittleDatabase();
    await helper._createV1(db);
    await helper._upgradeToV2(db);
    await helper._upgradeToV3(db);
    await helper._upgradeToV4(db);
    await helper._upgradeToV5(db);
    await helper._upgradeToV6(db);
    await helper._upgradeToV7(db);
    await helper._upgradeToV8(db);
  }

  @visibleForTesting
  static Future<void> createV9SchemaForTest(Database db) async {
    await createV8SchemaForTest(db);
    await WhittleDatabase()._upgradeToV9(db);
  }

  @visibleForTesting
  static Future<void> createV10SchemaForTest(Database db) async {
    await createV9SchemaForTest(db);
    await WhittleDatabase()._upgradeToV10(db);
  }

  @visibleForTesting
  static Future<void> createV11SchemaForTest(Database db) async {
    await createV10SchemaForTest(db);
    await WhittleDatabase()._upgradeToV11(db);
  }

  @visibleForTesting
  static Future<void> createV12SchemaForTest(Database db) async {
    await createV11SchemaForTest(db);
    await WhittleDatabase()._upgradeToV12(db);
  }

  @visibleForTesting
  static Future<void> createV13SchemaForTest(Database db) async {
    await createV12SchemaForTest(db);
    await WhittleDatabase()._upgradeToV13(db);
  }

  Future<void> _createV1(Database db) async {
    {
      await db.execute('''
          CREATE TABLE sessions (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            subtitle TEXT NOT NULL,
            created_at INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            current_index INTEGER NOT NULL DEFAULT 0,
            origin_tab_id TEXT,
            recursive INTEGER NOT NULL DEFAULT 0
          )
        ''');

      await db.execute('''
          CREATE TABLE session_items (
            item_id TEXT PRIMARY KEY,
            session_id TEXT NOT NULL,
            order_index INTEGER NOT NULL,
            file_json TEXT NOT NULL,
            decision TEXT NOT NULL DEFAULT 'unmarked',
            destination_preset_id TEXT,
            destination_label TEXT,
            destination_uri TEXT,
            execution_status TEXT NOT NULL DEFAULT 'pending',
            last_error TEXT,
            conflict_resolution TEXT,
            applied INTEGER NOT NULL DEFAULT 0,
            FOREIGN KEY(session_id) REFERENCES sessions(id) ON DELETE CASCADE
          )
        ''');

      await db.execute('''
          CREATE INDEX idx_session_items_session
          ON session_items(session_id, order_index)
        ''');

      await db.execute('''
          CREATE TABLE undo_entries (
            seq INTEGER PRIMARY KEY AUTOINCREMENT,
            session_id TEXT NOT NULL,
            item_id TEXT NOT NULL,
            previous_decision TEXT NOT NULL,
            previous_dest_preset_id TEXT,
            previous_dest_label TEXT,
            previous_dest_uri TEXT,
            previous_position INTEGER NOT NULL,
            retired INTEGER NOT NULL DEFAULT 0,
            FOREIGN KEY(session_id) REFERENCES sessions(id) ON DELETE CASCADE
          )
        ''');

      await db.execute('''
          CREATE INDEX idx_undo_session
          ON undo_entries(session_id, retired, seq DESC)
        ''');

      await db.execute('''
          CREATE TABLE move_presets (
            id TEXT PRIMARY KEY,
            label TEXT NOT NULL,
            uri TEXT NOT NULL,
            display_path TEXT NOT NULL,
            visible_in_review INTEGER NOT NULL DEFAULT 1,
            sort_order INTEGER NOT NULL DEFAULT 0
          )
        ''');

      await db.execute('''
          CREATE TABLE settings (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
          )
        ''');
    }
  }

  /// v2: indexes for undo and summary queries, a size column so summaries never
  /// decode file JSON, room for a session's origin, and pruning of retired
  /// undo rows (they can never be popped again).
  Future<void> _upgradeToV2(Database db) async {
    await db.transaction((txn) async {
      await txn.execute(
        'ALTER TABLE session_items ADD COLUMN size_bytes INTEGER NOT NULL DEFAULT 0',
      );
      await txn.execute('ALTER TABLE sessions ADD COLUMN kind TEXT');
      await txn.execute('ALTER TABLE sessions ADD COLUMN query_json TEXT');
      await txn.execute(
        'CREATE INDEX IF NOT EXISTS idx_undo_item ON undo_entries(item_id)',
      );
      await txn.execute(
        'CREATE INDEX IF NOT EXISTS idx_items_state '
        'ON session_items(session_id, applied, decision)',
      );
      await txn.delete('undo_entries', where: 'retired = 1');
      await txn.execute(
        'DELETE FROM undo_entries WHERE session_id NOT IN (SELECT id FROM sessions)',
      );
      await txn.execute(
        'DELETE FROM session_items WHERE session_id NOT IN (SELECT id FROM sessions)',
      );

      // Backfill sizes from the stored file snapshots.
      final rows = await txn.query(
        'session_items',
        columns: ['item_id', 'file_json'],
      );
      final batch = txn.batch();
      for (final row in rows) {
        var size = 0;
        try {
          final map =
              jsonDecode(row['file_json'] as String) as Map<String, dynamic>;
          size = (map['sizeBytes'] as num?)?.toInt() ?? 0;
        } catch (_) {}
        batch.update(
          'session_items',
          {'size_bytes': size < 0 ? 0 : size},
          where: 'item_id = ?',
          whereArgs: [row['item_id']],
        );
      }
      await batch.commit(noResult: true);
    });
  }

  /// v3: a cached index of every accessible file, so Home can show
  /// suggestion counts instantly instead of rescanning storage.
  Future<void> _upgradeToV3(Database db) async {
    await db.transaction((txn) async {
      await txn.execute('''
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
      await txn.execute(
        'CREATE INDEX IF NOT EXISTS idx_library_category ON library_files(category)',
      );
      await txn.execute(
        'CREATE INDEX IF NOT EXISTS idx_library_modified ON library_files(modified_at)',
      );
      await txn.execute('''
        CREATE TABLE IF NOT EXISTS library_meta (
          key TEXT PRIMARY KEY,
          value TEXT
        )
      ''');
    });
  }

  /// v4: a cache of whole-file hashes, so a second duplicate scan only
  /// reads files that changed.
  Future<void> _upgradeToV4(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS file_hashes (
        uri TEXT PRIMARY KEY,
        size_bytes INTEGER NOT NULL,
        modified_at INTEGER NOT NULL,
        sha256 TEXT NOT NULL
      )
    ''');
  }

  /// v5: two-level Quick Move presets (named groups of folders). Existing
  /// `move_presets` rows migrate into the default "General" preset reusing
  /// their exact IDs so pending moves and undo entries stay valid.
  Future<void> _upgradeToV5(Database db) async {
    await db.transaction((txn) async {
      await txn.execute('''
        CREATE TABLE IF NOT EXISTS quick_move_presets (
          id TEXT PRIMARY KEY,
          name TEXT NOT NULL,
          sort_order INTEGER NOT NULL DEFAULT 0
        )
      ''');
      await txn.execute('''
        CREATE TABLE IF NOT EXISTS quick_move_folders (
          id TEXT PRIMARY KEY,
          preset_id TEXT NOT NULL,
          label TEXT NOT NULL,
          uri TEXT NOT NULL,
          display_path TEXT NOT NULL,
          visible_in_review INTEGER NOT NULL DEFAULT 1,
          sort_order INTEGER NOT NULL DEFAULT 0,
          FOREIGN KEY(preset_id) REFERENCES quick_move_presets(id) ON DELETE CASCADE
        )
      ''');
      await txn.execute(
        'CREATE INDEX IF NOT EXISTS idx_quick_move_folders_preset '
        'ON quick_move_folders(preset_id, sort_order)',
      );

      final legacy = await txn.query('move_presets', orderBy: 'sort_order ASC');
      if (legacy.isNotEmpty) {
        await txn.insert('quick_move_presets', {
          'id': QuickMovePreset.defaultPresetId,
          'name': 'General',
          'sort_order': 0,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        for (final row in legacy) {
          await txn.insert('quick_move_folders', {
            'id': row['id'],
            'preset_id': QuickMovePreset.defaultPresetId,
            'label': row['label'],
            'uri': row['uri'],
            'display_path': row['display_path'],
            'visible_in_review': row['visible_in_review'],
            'sort_order': row['sort_order'],
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
      }
    });
  }

  /// v6: compact table recording files whose Keep decision was actually
  /// applied, surviving session deletion without duplicating pending decisions.
  Future<void> _upgradeToV6(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS applied_reviewed_files (
        file_key TEXT PRIMARY KEY,
        applied_at INTEGER NOT NULL
      )
    ''');
  }

  /// v7: applied batch audit history, per-file outcome rows, cumulative
  /// lifetime statistics (survives history clear unless reset), and session
  /// provenance / active review time columns.
  Future<void> _upgradeToV7(Database db) async {
    await db.transaction((txn) async {
      await txn.execute('ALTER TABLE sessions ADD COLUMN source_kind TEXT');
      await txn.execute('ALTER TABLE sessions ADD COLUMN source_label TEXT');
      await txn.execute(
        'ALTER TABLE sessions ADD COLUMN active_review_ms INTEGER NOT NULL DEFAULT 0',
      );
      await txn.execute('''
        CREATE TABLE IF NOT EXISTS cleanup_history_batches (
          id TEXT PRIMARY KEY,
          session_id TEXT NOT NULL,
          title TEXT NOT NULL,
          source_kind TEXT NOT NULL,
          source_label TEXT NOT NULL,
          applied_at_ms INTEGER NOT NULL,
          review_duration_ms INTEGER NOT NULL DEFAULT 0,
          discarded_count INTEGER NOT NULL DEFAULT 0,
          trash_count INTEGER NOT NULL DEFAULT 0,
          permanent_count INTEGER NOT NULL DEFAULT 0,
          moved_count INTEGER NOT NULL DEFAULT 0,
          kept_count INTEGER NOT NULL DEFAULT 0,
          failed_count INTEGER NOT NULL DEFAULT 0,
          freed_bytes INTEGER NOT NULL DEFAULT 0,
          moved_bytes INTEGER NOT NULL DEFAULT 0,
          is_duplicate_batch INTEGER NOT NULL DEFAULT 0
        )
      ''');
      await txn.execute(
        'CREATE INDEX IF NOT EXISTS idx_history_batches_applied '
        'ON cleanup_history_batches(applied_at_ms DESC)',
      );
      await txn.execute('''
        CREATE TABLE IF NOT EXISTS cleanup_history_items (
          id TEXT PRIMARY KEY,
          batch_id TEXT NOT NULL,
          file_name TEXT NOT NULL,
          category TEXT NOT NULL,
          size_bytes INTEGER NOT NULL DEFAULT 0,
          parent_folder TEXT NOT NULL DEFAULT '',
          decision TEXT NOT NULL,
          deletion_mode TEXT,
          destination_label TEXT,
          destination_uri TEXT,
          outcome_status TEXT NOT NULL,
          error_message TEXT,
          FOREIGN KEY(batch_id) REFERENCES cleanup_history_batches(id) ON DELETE CASCADE
        )
      ''');
      await txn.execute(
        'CREATE INDEX IF NOT EXISTS idx_history_items_batch '
        'ON cleanup_history_items(batch_id)',
      );
      await txn.execute('''
        CREATE TABLE IF NOT EXISTS lifetime_stats_summary (
          id INTEGER PRIMARY KEY CHECK (id = 1),
          freed_bytes INTEGER NOT NULL DEFAULT 0,
          files_sorted INTEGER NOT NULL DEFAULT 0,
          discarded_count INTEGER NOT NULL DEFAULT 0,
          trash_count INTEGER NOT NULL DEFAULT 0,
          permanent_count INTEGER NOT NULL DEFAULT 0,
          moved_count INTEGER NOT NULL DEFAULT 0,
          moved_bytes INTEGER NOT NULL DEFAULT 0,
          kept_count INTEGER NOT NULL DEFAULT 0,
          sessions_completed INTEGER NOT NULL DEFAULT 0,
          duplicates_removed INTEGER NOT NULL DEFAULT 0,
          duplicate_bytes_freed INTEGER NOT NULL DEFAULT 0,
          active_review_ms INTEGER NOT NULL DEFAULT 0,
          active_days_json TEXT NOT NULL DEFAULT '[]',
          category_freed_json TEXT NOT NULL DEFAULT '{}',
          folder_freed_json TEXT NOT NULL DEFAULT '{}',
          destination_counts_json TEXT NOT NULL DEFAULT '{}'
        )
      ''');
    });
  }

  /// v8: remove leftover sample Quick Move destinations, Study sample preset,
  /// and old sample sessions; track delta review duration and one-time session
  /// completion; persist destination display paths and monthly lifetime charts.
  Future<void> _upgradeToV8(Database db) async {
    await db.transaction((txn) async {
      // 1. Remove leftover sample Quick Move folders pointing at private demo
      //    storage or seeded with preset_demo_* IDs.
      await txn.delete(
        'quick_move_folders',
        where:
            "id LIKE 'preset_demo_%' "
            "OR LOWER(uri) LIKE '%/whittle_demo_storage%' "
            r"OR LOWER(uri) LIKE '%\whittle_demo_storage%'",
      );
      await txn.delete(
        'move_presets',
        where:
            "id LIKE 'preset_demo_%' "
            "OR LOWER(uri) LIKE '%/whittle_demo_storage%' "
            r"OR LOWER(uri) LIKE '%\whittle_demo_storage%'",
      );

      // Delete the old sample "Study" preset if it no longer has real folders.
      final deletedStudy = await txn.rawDelete('''
        DELETE FROM quick_move_presets
        WHERE id = 'preset_group_study'
          AND NOT EXISTS (
            SELECT 1 FROM quick_move_folders WHERE preset_id = 'preset_group_study'
          )
      ''');
      if (deletedStudy > 0) {
        await txn.delete(
          'settings',
          where: "key = 'active_quick_move_preset_id' AND value = ?",
          whereArgs: ['preset_group_study'],
        );
      }

      // Delete old sample sessions (marked kind='sample' or pointing at
      // whittle_demo_storage) along with their items and undo rows.
      final sampleSessionRows = await txn.rawQuery('''
        SELECT id FROM sessions
        WHERE kind = 'sample'
           OR EXISTS (
             SELECT 1 FROM session_items si
             WHERE si.session_id = sessions.id
               AND (
                 LOWER(si.file_json) LIKE '%whittle_demo_storage%'
                 OR LOWER(COALESCE(si.destination_uri, '')) LIKE '%whittle_demo_storage%'
               )
           )
      ''');
      for (final row in sampleSessionRows) {
        final sid = row['id'] as String;
        await txn.delete(
          'undo_entries',
          where: 'session_id = ?',
          whereArgs: [sid],
        );
        await txn.delete(
          'session_items',
          where: 'session_id = ?',
          whereArgs: [sid],
        );
        await txn.delete('sessions', where: 'id = ?', whereArgs: [sid]);
      }

      // Remove obsolete sample-mode setting key.
      await txn.delete('settings', where: 'key = ?', whereArgs: ['demo_mode']);

      // 2. Add v8 columns for accurate review time, session completion,
      //    human-readable destination paths, and persistent monthly charts.
      await txn.execute(
        'ALTER TABLE sessions ADD COLUMN applied_review_ms INTEGER NOT NULL DEFAULT 0',
      );
      await txn.execute(
        'ALTER TABLE sessions ADD COLUMN completed_counted INTEGER NOT NULL DEFAULT 0',
      );
      await txn.execute(
        'ALTER TABLE cleanup_history_batches ADD COLUMN session_completed INTEGER NOT NULL DEFAULT 0',
      );
      await txn.execute(
        'ALTER TABLE cleanup_history_items ADD COLUMN destination_display_path TEXT',
      );
      await txn.execute(
        "ALTER TABLE lifetime_stats_summary ADD COLUMN monthly_freed_json TEXT NOT NULL DEFAULT '{}'",
      );
      await txn.execute(
        "ALTER TABLE lifetime_stats_summary ADD COLUMN monthly_files_json TEXT NOT NULL DEFAULT '{}'",
      );

      // 3. Backfill sessions that already have applied history so future
      //    retries do not recount prior review time or completion.
      await txn.execute('''
        UPDATE sessions
        SET applied_review_ms = active_review_ms
        WHERE EXISTS (
          SELECT 1 FROM cleanup_history_batches b
          WHERE b.session_id = sessions.id
        )
      ''');

      // Mark the latest applied batch per finished session as session_completed.
      final batchRows = await txn.query(
        'cleanup_history_batches',
        columns: [
          'id',
          'session_id',
          'applied_at_ms',
          'discarded_count',
          'moved_count',
          'kept_count',
          'freed_bytes',
        ],
        orderBy: 'applied_at_ms DESC',
      );
      final unfinishedSessionRows = await txn.rawQuery('''
        SELECT DISTINCT session_id FROM session_items WHERE applied = 0
      ''');
      final unfinishedSessions = {
        for (final r in unfinishedSessionRows) r['session_id'] as String,
      };
      final seenCompletedSessions = <String>{};
      final monthlyFreed = <String, int>{};
      final monthlyFiles = <String, int>{};

      for (final b in batchRows) {
        final bid = b['id'] as String;
        final sid = b['session_id'] as String;
        final appliedAtMs = (b['applied_at_ms'] as num?)?.toInt() ?? 0;
        final appliedCount =
            ((b['discarded_count'] as num?)?.toInt() ?? 0) +
            ((b['moved_count'] as num?)?.toInt() ?? 0) +
            ((b['kept_count'] as num?)?.toInt() ?? 0);
        final freedBytes = (b['freed_bytes'] as num?)?.toInt() ?? 0;

        final monthKey = localMonthKey(
          DateTime.fromMillisecondsSinceEpoch(appliedAtMs),
        );
        if (freedBytes > 0) {
          monthlyFreed[monthKey] = (monthlyFreed[monthKey] ?? 0) + freedBytes;
        }
        if (appliedCount > 0) {
          monthlyFiles[monthKey] = (monthlyFiles[monthKey] ?? 0) + appliedCount;
        }

        if (appliedCount > 0 &&
            !unfinishedSessions.contains(sid) &&
            seenCompletedSessions.add(sid)) {
          await txn.update(
            'cleanup_history_batches',
            {'session_completed': 1},
            where: 'id = ?',
            whereArgs: [bid],
          );
          await txn.update(
            'sessions',
            {'completed_counted': 1},
            where: 'id = ?',
            whereArgs: [sid],
          );
        }
      }

      if (monthlyFreed.isNotEmpty || monthlyFiles.isNotEmpty) {
        await txn.update('lifetime_stats_summary', {
          'monthly_freed_json': jsonEncode(monthlyFreed),
          'monthly_files_json': jsonEncode(monthlyFiles),
        }, where: 'id = 1');
      }
    });
  }

  /// v9: deduplicate existing `library_files` entries per physical file
  /// (preferring MediaStore so Trash keeps working) and add indexed
  /// `parent_rel` + `physical_key` columns for exact subfolder search prefixes.
  Future<void> _upgradeToV9(Database db) async {
    await db.transaction((txn) async {
      await txn.execute(
        "ALTER TABLE library_files ADD COLUMN parent_rel TEXT NOT NULL DEFAULT ''",
      );
      await txn.execute(
        "ALTER TABLE library_files ADD COLUMN physical_key TEXT NOT NULL DEFAULT ''",
      );
      await txn.execute(
        'CREATE INDEX IF NOT EXISTS idx_library_parent_rel ON library_files(parent_rel)',
      );
      await txn.execute(
        'CREATE INDEX IF NOT EXISTS idx_library_physical_key ON library_files(physical_key)',
      );

      final rows = await txn.query(
        'library_files',
        columns: ['uri', 'parent_path', 'file_json'],
      );
      if (rows.isEmpty) return;

      final bestByKey = <String, ({String uri, int rank, String parentRel})>{};
      final urisToDelete = <String>[];

      int sourceRank(FileSourceType type) => switch (type) {
        FileSourceType.mediaStore => 3,
        FileSourceType.directFile => 2,
        FileSourceType.saf => 1,
      };

      for (final row in rows) {
        final uri = row['uri'] as String;
        final parentPath = (row['parent_path'] as String?) ?? '';
        var key = uri.toLowerCase();
        var rank = 1;
        try {
          final parsed = FileEntry.fromJson(
            jsonDecode(row['file_json'] as String) as Map<String, dynamic>,
          );
          if (parsed.physicalKey.isNotEmpty) {
            key = parsed.physicalKey.toLowerCase();
          }
          rank = sourceRank(parsed.sourceType);
        } catch (_) {}

        final rel = normalizeFolderRelPath(parentPath, '/storage/emulated/0');
        final existing = bestByKey[key];
        if (existing == null) {
          bestByKey[key] = (uri: uri, rank: rank, parentRel: rel);
        } else if (rank > existing.rank) {
          urisToDelete.add(existing.uri);
          bestByKey[key] = (uri: uri, rank: rank, parentRel: rel);
        } else {
          urisToDelete.add(uri);
        }
      }

      var batch = txn.batch();
      var pending = 0;
      for (final uri in urisToDelete) {
        batch.delete('library_files', where: 'uri = ?', whereArgs: [uri]);
        if (++pending == 500) {
          await batch.commit(noResult: true);
          batch = txn.batch();
          pending = 0;
        }
      }
      for (final entry in bestByKey.entries) {
        batch.update(
          'library_files',
          {'parent_rel': entry.value.parentRel, 'physical_key': entry.key},
          where: 'uri = ?',
          whereArgs: [entry.value.uri],
        );
        if (++pending == 500) {
          await batch.commit(noResult: true);
          batch = txn.batch();
          pending = 0;
        }
      }
      if (pending > 0) {
        await batch.commit(noResult: true);
      }
    });
  }

  /// v10: skipped files, where a session came from, and which scan last saw
  /// each indexed file. Existing rows are left as they are.
  Future<void> _upgradeToV10(Database db) async {
    await db.transaction((txn) async {
      await txn.execute(
        'ALTER TABLE session_items ADD COLUMN skipped INTEGER NOT NULL DEFAULT 0',
      );
      await txn.execute('ALTER TABLE sessions ADD COLUMN source_key TEXT');
      await txn.execute('ALTER TABLE sessions ADD COLUMN source_filter TEXT');
      await txn.execute(
        'ALTER TABLE library_files ADD COLUMN scan_id INTEGER NOT NULL DEFAULT 0',
      );
    });
  }

  /// v11: when a file was marked or joined its cleanup, to compare with when
  /// it was kept; the other copies of a duplicate; and a cleanup's exact
  /// filter, which its shown name does not say. All are empty for older rows.
  Future<void> _upgradeToV11(Database db) async {
    await db.transaction((txn) async {
      for (final column in const [
        'decided_at INTEGER',
        'added_at INTEGER',
        'copies_json TEXT',
      ]) {
        await txn.execute('ALTER TABLE session_items ADD COLUMN $column');
      }
      await txn.execute('ALTER TABLE sessions ADD COLUMN filter_key TEXT');
    });
  }

  /// v12: when a file was moved after it was marked, and where to. Empty for
  /// older rows.
  Future<void> _upgradeToV12(Database db) async {
    await db.transaction((txn) async {
      for (final column in const ['moved_at INTEGER', 'moved_to TEXT']) {
        await txn.execute('ALTER TABLE session_items ADD COLUMN $column');
      }
    });
  }

  /// v13: marks are shared. Each file gets its [FileEntry.reviewKeys] in
  /// columns of their own, to find it in other cleanups, and each mark says in
  /// which cleanup it was set. A file that was marked in one cleanup and not in
  /// another takes over that mark there.
  Future<void> _upgradeToV13(Database db) async {
    await db.transaction((txn) async {
      for (final column in const [
        'uri_key TEXT',
        'physical_key TEXT',
        'mark_session_id TEXT',
      ]) {
        await txn.execute('ALTER TABLE session_items ADD COLUMN $column');
      }
      await txn.execute(
        'ALTER TABLE undo_entries ADD COLUMN previous_mark_session_id TEXT',
      );
      var last = 0;
      while (true) {
        final rows = await txn.rawQuery(
          'SELECT rowid AS n, file_json FROM session_items '
          'WHERE rowid > ? ORDER BY rowid LIMIT 2000',
          [last],
        );
        if (rows.isEmpty) break;
        last = (rows.last['n']! as num).toInt();
        final keys = await _offUiThread(
          [for (final r in rows) r['file_json']! as String],
          (jsons) => [
            for (final json in jsons)
              if (_decodeFiles([json]).firstOrNull case final file?)
                _keyColumns(file)
              else
                null,
          ],
        );
        final batch = txn.batch();
        for (final (i, columns) in keys.indexed) {
          if (columns == null) continue;
          batch.update(
            'session_items',
            columns,
            where: 'rowid = ?',
            whereArgs: [rows[i]['n']],
          );
        }
        await batch.commit(noResult: true);
      }
      for (final column in const ['uri_key', 'physical_key']) {
        await txn.execute(
          'CREATE INDEX idx_session_items_$column ON session_items($column)',
        );
      }

      await _settleKept(txn);
      final marks = await _savedMarks(txn);
      if (marks.isEmpty) return;
      final open = await txn.query(
        'session_items',
        columns: ['item_id', 'uri_key', 'physical_key'],
        where: "applied = 0 AND decision = 'unmarked' AND $_realSession",
      );
      final batch = txn.batch();
      for (final row in open) {
        final mark = _markFor(marks, [row['uri_key'], row['physical_key']]);
        if (mark == null) continue;
        batch.update(
          'session_items',
          {...mark, 'skipped': 0},
          where: 'item_id = ?',
          whereArgs: [row['item_id']],
        );
      }
      await batch.commit(noResult: true);
    });
  }

  /// Files with no choice yet that another cleanup kept since they joined are
  /// done. From now on that happens when the Keep is applied. A Keep from
  /// before does not count: the user chose to look at those again.
  static Future<void> _settleKept(Transaction txn) async {
    final rows = await txn.rawQuery('''
      SELECT i.item_id, i.file_json, MAX(a.applied_at) AS at
      FROM session_items i
      JOIN sessions s ON s.id = i.session_id
      JOIN applied_reviewed_files a
        ON a.file_key = i.uri_key OR a.file_key = i.physical_key
      WHERE i.applied = 0 AND i.decision = 'unmarked'
        AND a.applied_at > COALESCE(i.added_at, s.created_at)
      GROUP BY i.item_id
    ''');
    final batch = txn.batch();
    for (final row in rows) {
      final file = _decodeFiles([row['file_json']! as String]).firstOrNull;
      final at = (row['at']! as num).toInt();
      if (file == null || file.modifiedAt.millisecondsSinceEpoch > at) continue;
      batch.update(
        'session_items',
        {
          'decision': DecisionType.keep.name,
          'execution_status': ExecutionStatus.succeeded.name,
          'applied': 1,
          'skipped': 0,
          // Which cleanup that was is not known.
          'mark_session_id': '',
        },
        where: 'item_id = ?',
        whereArgs: [row['item_id']],
      );
    }
    await batch.commit(noResult: true);
  }

  /// v14: a kept or moved file can be marked again. What was applied to it is
  /// saved meanwhile, for when that mark is taken back.
  Future<void> _upgradeToV14(Database db) async {
    await db.transaction((txn) async {
      for (final column in const ['reviewed_decision', 'reviewed_label']) {
        await txn.execute('ALTER TABLE session_items ADD COLUMN $column TEXT');
      }
    });
  }

  // ---------------- Shared marks ----------------

  /// Leaves out the sample cleanups of old versions.
  static const String _realSession =
      "session_id NOT IN (SELECT id FROM sessions WHERE kind = 'sample')";

  static Map<String, Object?> _keyColumns(FileEntry file) => {
    'uri_key': file.uriKey,
    'physical_key': file.pathKey,
  };

  /// Everything a mark consists of.
  static const List<String> _markColumns = [
    'decision',
    'destination_preset_id',
    'destination_label',
    'destination_uri',
    'decided_at',
    'moved_at',
    'moved_to',
    'execution_status',
    'last_error',
    'conflict_resolution',
    'mark_session_id',
  ];

  static const Map<String, Object?> _noMark = {
    'decision': 'unmarked',
    'decided_at': null,
    'mark_session_id': null,
    'destination_preset_id': null,
    'destination_label': null,
    'destination_uri': null,
  };

  /// The marks of every file that is marked but not applied yet, by its keys.
  static Future<Map<String, List<Map<String, Object?>>>> _savedMarks(
    DatabaseExecutor db,
  ) async {
    final rows = await db.query(
      'session_items',
      columns: ['session_id', 'uri_key', 'physical_key', ..._markColumns],
      where: "applied = 0 AND decision != 'unmarked' AND $_realSession",
    );
    final marks = <String, List<Map<String, Object?>>>{};
    for (final row in rows) {
      for (final key in [row['uri_key'], row['physical_key']]) {
        if (key is String) (marks[key] ??= []).add(row);
      }
    }
    return marks;
  }

  /// The one mark a file with these [keys] has. Null when it has none, and
  /// when cleanups from before marks were shared do not agree on it.
  static Map<String, Object?>? _markFor(
    Map<String, List<Map<String, Object?>>> marks,
    Iterable<Object?> keys,
  ) {
    final found = [for (final key in keys) ...?marks[key]];
    if (found.isEmpty) return null;
    final first = found.first;
    if (!found.every((other) => _sameMark(other, first))) return null;
    return {
      for (final column in _markColumns) column: first[column],
      'mark_session_id': first['mark_session_id'] ?? first['session_id'],
      // Cut off while it was applied, so nobody knows how that went.
      if (first['execution_status'] == ExecutionStatus.inProgress.name)
        'execution_status': ExecutionStatus.needsInspection.name,
    };
  }

  static bool _sameMark(Map<String, Object?> a, Map<String, Object?> b) =>
      a['decision'] == b['decision'] &&
      a['destination_uri'] == b['destination_uri'];

  static Future<Map<String, Object?>?> _itemRow(
    Transaction txn,
    String itemId,
  ) async => (await txn.query(
    'session_items',
    where: 'item_id = ?',
    whereArgs: [itemId],
  )).firstOrNull;

  /// Whether a Keep or Move was applied to this file, also when it has a new
  /// mark since.
  static bool _wasReviewed(Map<String, Object?> row) =>
      row['applied'] == 1 || row['reviewed_decision'] != null;

  /// The file of the item [row] in other cleanups, unless it was deleted there.
  static Future<List<Map<String, Object?>>> _sameFileElsewhere(
    Transaction txn,
    Map<String, Object?> row,
  ) => txn.query(
    'session_items',
    where:
        '(uri_key = ? OR physical_key = ?) AND item_id != ? '
        "AND (applied = 0 OR decision IN ('keep', 'move')) AND $_realSession",
    whereArgs: [
      // An empty key is never saved, so it finds nothing.
      row['uri_key'] ?? '',
      row['physical_key'] ?? '',
      row['item_id'],
    ],
  );

  /// Writes a mark to all [itemIds] of a file. An item whose last apply had an
  /// uncertain outcome keeps `needsInspection` and its error, so it is never
  /// silently queued and applied twice. A kept or moved file waits for its new
  /// mark to be applied, and is kept or moved again without one.
  static Future<void> _writeMark(
    Transaction txn,
    List<String> itemIds,
    Map<String, Object?> mark,
  ) async {
    final places = List.filled(itemIds.length, '?').join(',');
    await txn.rawUpdate(
      'UPDATE session_items SET applied = 0, reviewed_decision = decision, '
      'reviewed_label = destination_label '
      'WHERE item_id IN ($places) AND applied = 1',
      itemIds,
    );
    await txn.update(
      'session_items',
      {...mark, 'moved_at': null, 'moved_to': null},
      where: 'item_id IN ($places)',
      whereArgs: itemIds,
    );
    await txn.update(
      'session_items',
      {
        'execution_status': ExecutionStatus.pending.name,
        'last_error': null,
        'conflict_resolution': null,
      },
      where: 'item_id IN ($places) AND execution_status != ?',
      whereArgs: [...itemIds, ExecutionStatus.needsInspection.name],
    );
    if (mark['decision'] != DecisionType.unmarked.name) return;
    await txn.rawUpdate(
      'UPDATE session_items SET applied = 1, decision = reviewed_decision, '
      'destination_label = reviewed_label, execution_status = ?, '
      'reviewed_decision = NULL, reviewed_label = NULL '
      'WHERE item_id IN ($places) AND reviewed_decision IS NOT NULL '
      'AND execution_status != ?',
      [
        ExecutionStatus.succeeded.name,
        ...itemIds,
        ExecutionStatus.needsInspection.name,
      ],
    );
  }

  static Future<void> _deleteUndo(Transaction txn, List<String> itemIds) async {
    if (itemIds.isEmpty) return;
    await txn.delete(
      'undo_entries',
      where: 'item_id IN (${List.filled(itemIds.length, '?').join(',')})',
      whereArgs: itemIds,
    );
  }

  // ---------------- Reviewed progress (zero-drift) ----------------

  /// Records that [files] were reviewed and are still there: a Keep or a Move
  /// was applied to them. Give a moved file as it is in its new folder.
  Future<void> markFilesAppliedReviewed(Iterable<FileEntry> files) async {
    final list = files.toList();
    if (list.isEmpty) return;
    final db = await database;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final batch = db.batch();
    for (final file in list) {
      // Moving a file can give it a new date, which is not an edit.
      final at = max(nowMs, file.modifiedAt.millisecondsSinceEpoch);
      for (final key in file.reviewKeys) {
        batch.insert('applied_reviewed_files', {
          'file_key': key,
          'applied_at': at,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    }
    await batch.commit(noResult: true);
  }

  /// Indexed files that were kept, with the time of that apply. A file that
  /// changed later, or a newer one saved under the same name, is not kept.
  ///
  /// Both halves start from the kept files, so each one is an index lookup.
  static const String _keptFiles = '''
    SELECT l.uri AS uri, a.applied_at AS applied_at
    FROM applied_reviewed_files a
    JOIN library_files l ON l.uri = a.file_key
    WHERE l.modified_at <= a.applied_at
    UNION ALL
    SELECT l.uri, a.applied_at
    FROM applied_reviewed_files a
    JOIN library_files l ON l.physical_key = LOWER(a.file_key)
    WHERE l.modified_at <= a.applied_at
  ''';

  /// When each of [files] was last kept, by uri. The same rule as
  /// [_keptFiles], also for files that are not indexed.
  Future<Map<String, DateTime>> keptTimes(Iterable<FileEntry> files) async {
    final list = files.toList();
    if (list.isEmpty) return const {};
    final db = await database;
    final keys = {for (final f in list) ...f.reviewKeys}.toList();
    final at = <String, int>{};
    for (var i = 0; i < keys.length; i += _maxIn) {
      final some = keys.sublist(i, min(i + _maxIn, keys.length));
      final rows = await db.query(
        'applied_reviewed_files',
        where: 'file_key IN (${List.filled(some.length, '?').join(',')})',
        whereArgs: some,
      );
      for (final row in rows) {
        at[row['file_key']! as String] = (row['applied_at']! as num).toInt();
      }
    }
    final kept = <String, DateTime>{};
    for (final f in list) {
      final times = [for (final key in f.reviewKeys) ?at[key]];
      if (times.isEmpty) continue;
      final last = times.reduce(max);
      if (f.modifiedAt.millisecondsSinceEpoch > last) continue;
      kept[f.uri] = DateTime.fromMillisecondsSinceEpoch(last);
    }
    return kept;
  }

  /// SQL condition over `library_files` that leaves out kept files.
  static const String notKept = 'uri NOT IN (SELECT uri FROM ($_keptFiles))';

  /// What is already decided about the indexed files, read live so undo,
  /// removed files and finished sessions count right away.
  Future<LibraryReviews> loadLibraryReviews() async {
    final db = await database;
    final kept = await db.rawQuery(
      'SELECT uri, MAX(applied_at) AS at FROM ($_keptFiles) GROUP BY uri',
    );
    return LibraryReviews(
      keptAt: {
        for (final row in kept)
          row['uri']! as String: DateTime.fromMillisecondsSinceEpoch(
            (row['at']! as num).toInt(),
          ),
      },
      markedKeys: await markedFileKeys(),
    );
  }

  /// [FileEntry.reviewKeys] of every file marked but not applied yet.
  Future<Set<String>> markedFileKeys() =>
      _sessionFileKeys("i.applied = 0 AND i.decision != 'unmarked'");

  /// The id of the cleanup where each file was marked that is not applied yet,
  /// by its [FileEntry.reviewKeys].
  Future<Map<String, String>> markedIn() async {
    final db = await database;
    final rows = await db.query(
      'session_items',
      columns: [
        'uri_key',
        'physical_key',
        'COALESCE(mark_session_id, session_id) AS marked_in',
      ],
      where: "applied = 0 AND decision != 'unmarked' AND $_realSession",
    );
    return {
      for (final r in rows)
        for (final key in [r['uri_key'], r['physical_key']])
          if (key is String) key: r['marked_in']! as String,
    };
  }

  /// [FileEntry.reviewKeys] of every file marked Discard but not applied yet.
  /// Such a file is not a copy to rely on.
  Future<Set<String>> discardFileKeys() =>
      _sessionFileKeys("i.applied = 0 AND i.decision = 'discard'");

  /// The other copies a duplicate scan found of these [files], by uri, when an
  /// unfinished cleanup saved some.
  Future<Map<String, List<FileEntry>>> savedCopies(
    Iterable<FileEntry> files,
  ) async {
    final db = await database;
    final rows = await db.query(
      'session_items',
      columns: ['uri_key', 'physical_key', 'copies_json'],
      where: 'applied = 0 AND copies_json IS NOT NULL AND $_realSession',
    );
    final byKey = {
      for (final r in rows)
        for (final key in [r['uri_key'], r['physical_key']])
          if (key is String) key: r['copies_json'],
    };
    return {
      for (final f in files)
        if (f.reviewKeys.map((k) => byKey[k]).nonNulls.firstOrNull
            case final json?)
          f.uri: _decodeCopies(json),
    };
  }

  /// [FileEntry.reviewKeys] of every file in [sessionIds].
  Future<Set<String>> fileKeysInSessions(List<String> sessionIds) =>
      _sessionFileKeys(
        'i.session_id IN (${List.filled(sessionIds.length, '?').join(',')})',
        sessionIds,
      );

  /// Files marked Keep, but not applied yet, in any session other than
  /// [sessionId]: the session's title by [FileEntry.reviewKeys].
  Future<Map<String, String>> waitingKeepsOutside(String sessionId) async {
    final db = await database;
    final rows = await db.rawQuery(
      '''
      SELECT i.uri_key, i.physical_key, s.title FROM session_items i
      JOIN sessions s ON s.id = i.session_id
      WHERE COALESCE(s.kind, 'real') != 'sample'
        AND i.applied = 0 AND i.decision = 'keep' AND i.session_id != ?
      ''',
      [sessionId],
    );
    return {
      for (final r in rows)
        for (final key in [r['uri_key'], r['physical_key']])
          if (key is String) key: r['title']! as String,
    };
  }

  Future<Set<String>> _sessionFileKeys(
    String where, [
    List<Object?> args = const [],
  ]) async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT i.uri_key, i.physical_key FROM session_items i
      JOIN sessions s ON s.id = i.session_id
      WHERE COALESCE(s.kind, 'real') != 'sample' AND $where
    ''', args);
    return {
      for (final r in rows)
        for (final key in [r['uri_key'], r['physical_key']])
          if (key is String) key,
    };
  }

  // ---------------- File hashes ----------------

  /// Cached hashes for [files], keyed by uri. A cached hash only counts
  /// when size and modified time still match.
  @override
  Future<Map<String, String>> loadFileHashes(List<FileEntry> files) async {
    if (files.isEmpty) return const {};
    final db = await database;
    final wanted = {for (final f in files) f.uri: f};
    final out = <String, String>{};
    final uris = wanted.keys.toList();
    for (var i = 0; i < uris.length; i += 500) {
      final chunk = uris.sublist(i, (i + 500).clamp(0, uris.length));
      final rows = await db.query(
        'file_hashes',
        where: 'uri IN (${List.filled(chunk.length, '?').join(',')})',
        whereArgs: chunk,
      );
      for (final row in rows) {
        final f = wanted[row['uri']];
        if (f == null) continue;
        if (row['size_bytes'] == f.sizeBytes &&
            row['modified_at'] == f.modifiedAt.millisecondsSinceEpoch) {
          out[f.uri] = row['sha256']! as String;
        }
      }
    }
    return out;
  }

  @override
  Future<void> saveFileHashes(Map<FileEntry, String> hashes) async {
    if (hashes.isEmpty) return;
    final db = await database;
    final batch = db.batch();
    hashes.forEach((f, hash) {
      batch.insert('file_hashes', {
        'uri': f.uri,
        'size_bytes': f.sizeBytes,
        'modified_at': f.modifiedAt.millisecondsSinceEpoch,
        'sha256': hash,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
    await batch.commit(noResult: true);
  }

  // ---------------- Library index ----------------

  /// Keeps one entry per physical file (`physicalKey`), preferring MediaStore
  /// over direct file paths over SAF so Trash and MediaStore batching continue
  /// to work while Group Cleanup, Home suggestions, and Search never duplicate
  /// the same photo/video/audio file.
  static List<FileEntry> deduplicateLibraryFiles(List<FileEntry> files) {
    final byKey = <String, FileEntry>{};
    for (final f in files) {
      if (f.isDirectory) continue;
      final key = _physicalKey(f);
      final existing = byKey[key];
      if (existing == null ||
          _sourceRank(f.sourceType) > _sourceRank(existing.sourceType)) {
        byKey[key] = f;
      }
    }
    return byKey.values.toList();
  }

  static int _sourceRank(FileSourceType type) => switch (type) {
    FileSourceType.mediaStore => 3,
    FileSourceType.directFile => 2,
    FileSourceType.saf => 1,
  };

  static String _physicalKey(FileEntry f) =>
      (f.physicalKey.isNotEmpty ? f.physicalKey : f.uri).toLowerCase();

  /// SQLite on older phones takes at most 999 values in one statement.
  static const int _maxIn = 500;

  /// Below this many rows, starting another isolate costs more than it saves.
  static const int _isolateFrom = 200;

  /// Runs [work] over [items] away from the UI thread when there are enough
  /// of them to be felt as a stutter.
  static Future<R> _offUiThread<T, R>(
    List<T> items,
    R Function(List<T> items) work,
  ) async => items.length < _isolateFrom
      ? work(items)
      : await Isolate.run(() => work(items));

  /// A number no saved file carries yet, for a new scan to mark files with.
  Future<int> nextLibraryScanId() async {
    final db = await database;
    final rows = await db.rawQuery(
      'SELECT COALESCE(MAX(scan_id), 0) + 1 AS id FROM library_files',
    );
    return (rows.first['id'] as num).toInt();
  }

  /// Saves one page of a scan in its own short transaction, so a session can
  /// still open while a long scan runs. Only new or changed files are
  /// written; the rest are just marked as seen by [scanId].
  ///
  /// [isRemoved] is asked right before saving, and leaves out files that were
  /// deleted or moved after the scan listed them.
  Future<void> saveLibraryPage(
    List<FileEntry> files, {
    required int scanId,
    String storageRoot = '/storage/emulated/0',
    bool Function(FileEntry file)? isRemoved,
  }) async {
    for (var i = 0; i < files.length; i += _maxIn) {
      final page = files.sublist(i, min(i + _maxIn, files.length));
      final rows = await _offUiThread(
        page,
        (page) => _libraryRows(page, scanId, storageRoot),
      );
      if (isRemoved != null) {
        final removed = {
          for (final f in page)
            if (isRemoved(f)) f.uri,
        };
        rows.removeWhere((r) => removed.contains(r['uri']));
      }
      if (rows.isEmpty) continue;
      final db = await database;
      await db.transaction((txn) => _saveLibraryRows(txn, rows, scanId));
    }
  }

  static List<Map<String, Object?>> _libraryRows(
    List<FileEntry> files,
    int scanId,
    String storageRoot,
  ) => [
    for (final f in deduplicateLibraryFiles(files))
      {
        'uri': f.uri,
        'name': f.name,
        'ext': f.extension.toLowerCase(),
        'parent_path': f.parentPath,
        'parent_rel': normalizeFolderRelPath(f.parentPath, storageRoot),
        'physical_key': _physicalKey(f),
        'size_bytes': f.sizeBytes < 0 ? 0 : f.sizeBytes,
        'modified_at': f.modifiedAt.millisecondsSinceEpoch,
        'category': f.category.name,
        'file_json': jsonEncode(f.toJson()),
        'scan_id': scanId,
      },
  ];

  static Future<void> _saveLibraryRows(
    Transaction txn,
    List<Map<String, Object?>> rows,
    int scanId,
  ) async {
    final saved = <String, Map<String, Object?>>{};
    final savedByKey = <String, List<Map<String, Object?>>>{};
    for (final column in const ['uri', 'physical_key']) {
      final found = await txn.query(
        'library_files',
        columns: ['uri', 'physical_key', 'scan_id', 'file_json'],
        where: '$column IN (${List.filled(rows.length, '?').join(',')})',
        whereArgs: [for (final r in rows) r[column]],
      );
      for (final row in found) {
        if (column == 'uri') {
          saved[row['uri']! as String] = row;
        } else {
          (savedByKey[row['physical_key']! as String] ??= []).add(row);
        }
      }
    }

    int rankOf(Object? fileJson) => _sourceRank(
      FileSourceType.fromName(
        (jsonDecode(fileJson! as String) as Map)['sourceType'] as String? ?? '',
      ),
    );

    final batch = txn.batch();
    final unchanged = <String>[];
    for (final row in rows) {
      final uri = row['uri']! as String;
      final others = (savedByKey[row['physical_key']] ?? const [])
          .where((o) => o['uri'] != uri)
          .toList();
      // The same file can be listed twice, by MediaStore and by folder. The
      // better source from this scan wins; rows from an older scan never do.
      if (others.any(
        (o) =>
            o['scan_id'] == scanId &&
            rankOf(o['file_json']) >= rankOf(row['file_json']),
      )) {
        continue;
      }
      for (final o in others) {
        batch.delete('library_files', where: 'uri = ?', whereArgs: [o['uri']]);
      }
      if (saved[uri]?['file_json'] == row['file_json']) {
        unchanged.add(uri);
      } else {
        batch.insert(
          'library_files',
          row,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    }
    if (unchanged.isNotEmpty) {
      batch.rawUpdate(
        'UPDATE library_files SET scan_id = ? '
        'WHERE uri IN (${List.filled(unchanged.length, '?').join(',')})',
        [scanId, ...unchanged],
      );
    }
    await batch.commit(noResult: true);
  }

  /// Ends a scan that listed everything: files it did not see are gone.
  /// Never call this for a scan that failed or stopped early.
  Future<void> finishLibraryScan(int scanId, DateTime indexedAt) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete(
        'library_files',
        where: 'scan_id != ?',
        whereArgs: [scanId],
      );
      await txn.insert('library_meta', {
        'key': 'indexed_at',
        'value': '${indexedAt.millisecondsSinceEpoch}',
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  /// Makes the index hold exactly [files], as one whole scan would.
  @visibleForTesting
  Future<void> replaceLibrary(
    List<FileEntry> files,
    DateTime indexedAt, {
    String storageRoot = '/storage/emulated/0',
  }) async {
    final scanId = await nextLibraryScanId();
    await saveLibraryPage(files, scanId: scanId, storageRoot: storageRoot);
    await finishLibraryScan(scanId, indexedAt);
  }

  /// The saved entries for [uris], keyed by uri.
  Future<Map<String, FileEntry>> libraryFilesByUri(List<String> uris) async {
    final out = <String, FileEntry>{};
    for (var i = 0; i < uris.length; i += _maxIn) {
      final chunk = uris.sublist(i, min(i + _maxIn, uris.length));
      final found = await libraryFiles(
        where: 'uri IN (${List.filled(chunk.length, '?').join(',')})',
        args: chunk,
      );
      for (final f in found) {
        out[f.uri] = f;
      }
    }
    return out;
  }

  Future<DateTime?> libraryIndexedAt() async {
    final db = await database;
    final rows = await db.query(
      'library_meta',
      where: 'key = ?',
      whereArgs: ['indexed_at'],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final ms = int.tryParse((rows.first['value'] as String?) ?? '');
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> clearLibrary() async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('library_files');
      await txn.delete(
        'library_meta',
        where: 'key = ?',
        whereArgs: ['indexed_at'],
      );
    });
  }

  /// The library can know a file by another uri than the cleanup it was in,
  /// so it is also found by its place.
  Future<void> removeLibraryFiles(Iterable<FileEntry> files) async {
    final list = files.toList();
    if (list.isEmpty) return;
    final db = await database;
    final batch = db.batch();
    for (final f in list) {
      batch.delete(
        'library_files',
        where: 'uri = ? OR physical_key = ?',
        whereArgs: [f.uri, _physicalKey(f)],
      );
    }
    await batch.commit(noResult: true);
  }

  /// Count and total size of indexed files matching [where].
  Future<({int count, int bytes})> libraryAggregate(
    String where,
    List<Object?> args,
  ) async {
    final db = await database;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS c, COALESCE(SUM(size_bytes), 0) AS b '
      'FROM library_files WHERE $where',
      args,
    );
    final row = rows.first;
    return (
      count: (row['c'] as num?)?.toInt() ?? 0,
      bytes: (row['b'] as num?)?.toInt() ?? 0,
    );
  }

  Future<List<FileEntry>> libraryFiles({
    String where = '1 = 1',
    List<Object?> args = const [],
    String orderBy = 'modified_at DESC',
    int? limit,
  }) async {
    final db = await database;
    final rows = await db.query(
      'library_files',
      columns: ['file_json'],
      where: where,
      whereArgs: args,
      orderBy: orderBy,
      limit: limit,
    );
    return _offUiThread([
      for (final r in rows) r['file_json']! as String,
    ], _decodeFiles);
  }

  /// Indexed files with any of these [FileEntry.reviewKeys], except kept ones.
  Future<List<FileEntry>> libraryFilesByKeys(Set<String> keys) async {
    final byUri = <String, FileEntry>{};
    final list = keys.toList();
    for (var i = 0; i < list.length; i += _maxIn) {
      final some = list.sublist(i, min(i + _maxIn, list.length));
      final marks = List.filled(some.length, '?').join(',');
      for (final column in const ['uri', 'physical_key']) {
        final files = await libraryFiles(
          where: '$column IN ($marks) AND $notKept',
          args: some,
        );
        for (final f in files) {
          byUri[f.uri] = f;
        }
      }
    }
    return byUri.values.toList();
  }

  static List<FileEntry> _decodeFiles(List<String> jsons) {
    final out = <FileEntry>[];
    for (final json in jsons) {
      try {
        out.add(FileEntry.fromJson(jsonDecode(json) as Map<String, dynamic>));
      } catch (_) {
        // A corrupt row is skipped; the next index refresh replaces it.
      }
    }
    return out;
  }

  /// Normalizes a folder/file parent path into a comparable lowercase relative
  /// path (stripping [storageRoot], leading `Internal Storage`, and slashes).
  static String normalizeFolderRelPath(String rawPath, String storageRoot) {
    var s = rawPath.replaceAll('\\', '/').trim();
    final normRoot = storageRoot
        .replaceAll('\\', '/')
        .replaceAll(RegExp(r'/+$'), '');
    if (normRoot.isNotEmpty &&
        s.toLowerCase().startsWith(normRoot.toLowerCase())) {
      s = s.substring(normRoot.length);
    }
    s = s.replaceAll(RegExp(r'^/+|/+$'), '');
    if (s.toLowerCase() == 'internal storage') return '';
    if (s.toLowerCase().startsWith('internal storage/')) {
      s = s.substring('internal storage/'.length);
    }
    return s.toLowerCase();
  }

  /// Fast indexed search over `library_files`:
  /// - Translates plain literals AND glob wildcards (`*`, `?`) into exact
  ///   parameterized SQLite `LIKE` predicates so older matching files are never
  ///   cut by a pre-filter cap.
  /// - Filters `Subfolders` scope with an exact `parent_rel` prefix query in
  ///   SQLite rather than substring matching.
  /// - Ranks exact/prefix matches in SQLite before applying `LIMIT`.
  /// - Pages through the full table and runs regex matching off the UI thread
  ///   in an isolate with cancellation and progress reporting, never stopping
  ///   early silently.
  Future<List<FileEntry>> searchLibraryFiles({
    required SearchMatcher matcher,
    String? scopeFolderPath,
    String storageRoot = '/storage/emulated/0',
    Set<FileCategory>? categories,
    int minBytes = 0,
    int limit = 250,
    bool Function()? isCancelled,
    void Function(int scannedCount, int matchCount)? onProgress,
  }) async {
    if (matcher.hasError) return const [];
    final db = await database;

    final whereClauses = <String>[];
    final args = <Object?>[];

    for (final pattern in matcher.sqlLikePatterns) {
      whereClauses.add(r"LOWER(name) LIKE ? ESCAPE '\'");
      args.add(pattern);
    }
    if (categories != null && categories.isNotEmpty) {
      whereClauses.add(
        'category IN (${List.filled(categories.length, '?').join(',')})',
      );
      args.addAll(categories.map((c) => c.name));
    }
    if (minBytes > 0) {
      whereClauses.add('size_bytes >= ?');
      args.add(minBytes);
    }

    final scopeRel = scopeFolderPath == null
        ? null
        : normalizeFolderRelPath(scopeFolderPath, storageRoot);
    if (scopeRel != null && scopeRel.isNotEmpty) {
      final escapedScope = scopeRel
          .replaceAll(r'\', r'\\')
          .replaceAll('%', r'\%')
          .replaceAll('_', r'\_');
      whereClauses.add(r"(parent_rel = ? OR parent_rel LIKE ? ESCAPE '\')");
      args.add(scopeRel);
      args.add('$escapedScope/%');
    }

    final whereSql = whereClauses.isEmpty ? null : whereClauses.join(' AND ');

    // Regex path: page through all `(uri, name)` rows off the UI thread in an
    // isolate until [limit] matches are found, all rows are scanned, or
    // [isCancelled] returns true. Reports progress after every page.
    if (matcher.useRegex && !matcher.isEmpty) {
      const pageSize = 2000;
      final pattern = matcher.rawQuery;
      final matchedUris = <String>[];
      var offset = 0;

      while (matchedUris.length < limit) {
        if (isCancelled?.call() == true) return const [];
        final page = await db.query(
          'library_files',
          columns: ['uri', 'name'],
          where: whereSql,
          whereArgs: args.isEmpty ? null : args,
          orderBy: 'modified_at DESC',
          limit: pageSize,
          offset: offset,
        );
        if (page.isEmpty) break;
        offset += page.length;

        final pairs = [
          for (final r in page)
            (r['uri'] as String, (r['name'] as String?) ?? ''),
        ];
        final remaining = limit - matchedUris.length;
        final hits = await Isolate.run(() {
          final re = RegExp(pattern, caseSensitive: false);
          final out = <String>[];
          for (final (uri, name) in pairs) {
            if (re.hasMatch(name)) {
              out.add(uri);
              if (out.length >= remaining) break;
            }
          }
          return out;
        });
        if (isCancelled?.call() == true) return const [];
        matchedUris.addAll(hits);
        onProgress?.call(offset, matchedUris.length);
        if (page.length < pageSize) break;
      }

      if (matchedUris.isEmpty) return const [];
      final byUri = <String, FileEntry>{};
      for (var i = 0; i < matchedUris.length; i += 400) {
        final chunk = matchedUris.sublist(
          i,
          (i + 400).clamp(0, matchedUris.length),
        );
        final rows = await db.query(
          'library_files',
          columns: ['uri', 'file_json'],
          where: 'uri IN (${List.filled(chunk.length, '?').join(',')})',
          whereArgs: chunk,
        );
        for (final r in rows) {
          try {
            byUri[r['uri'] as String] = FileEntry.fromJson(
              jsonDecode(r['file_json'] as String) as Map<String, dynamic>,
            );
          } catch (_) {}
        }
      }
      final results = [
        for (final u in matchedUris)
          if (byUri[u] != null) byUri[u]!,
      ];
      results.sort((a, b) {
        final scoreCmp = matcher
            .relevanceScore(b.name)
            .compareTo(matcher.relevanceScore(a.name));
        if (scoreCmp != 0) return scoreCmp;
        return b.modifiedAt.compareTo(a.modifiedAt);
      });
      return results;
    }

    // Plain-word / wildcard / filter-only path: SQLite already filters every
    // token and exact folder prefix. Rank exact and prefix matches in SQLite
    // before LIMIT so older exact matches are never cut off.
    final List<Map<String, Object?>> rows;
    if (!matcher.isEmpty && matcher.tokens.isNotEmpty) {
      final rawLower = matcher.rawQuery.toLowerCase();
      final firstToken = matcher.tokens.first;
      final firstPrefix = firstToken.contains('*') || firstToken.contains('?')
          ? matcher.sqlLikePatterns.first
          : '${firstToken.replaceAll(r'\', r'\\').replaceAll('%', r'\%').replaceAll('_', r'\_')}%';
      final whereClause = whereSql == null ? '' : 'WHERE $whereSql';
      rows = await db.rawQuery(
        '''
        SELECT file_json
        FROM library_files
        $whereClause
        ORDER BY
          CASE
            WHEN LOWER(name) = ? THEN 0
            WHEN LOWER(name) LIKE ? ESCAPE '\\' THEN 1
            ELSE 2
          END ASC,
          modified_at DESC
        LIMIT ?
        ''',
        [...args, rawLower, firstPrefix, limit * 2],
      );
    } else {
      rows = await db.query(
        'library_files',
        columns: ['file_json'],
        where: whereSql,
        whereArgs: args.isEmpty ? null : args,
        orderBy: 'modified_at DESC',
        limit: limit,
      );
    }

    final matches = <FileEntry>[];
    for (final r in rows) {
      try {
        final file = FileEntry.fromJson(
          jsonDecode(r['file_json'] as String) as Map<String, dynamic>,
        );
        if (matcher.matches(file.name)) {
          matches.add(file);
        }
      } catch (_) {}
    }

    if (!matcher.isEmpty) {
      matches.sort((a, b) {
        final scoreCmp = matcher
            .relevanceScore(b.name)
            .compareTo(matcher.relevanceScore(a.name));
        if (scoreCmp != 0) return scoreCmp;
        return b.modifiedAt.compareTo(a.modifiedAt);
      });
    }
    if (matches.length > limit) {
      return matches.sublist(0, limit);
    }
    return matches;
  }

  /// Instant SQLite rollup for direct child subfolders of [parentPath]:
  /// computes recursive byte size, recursive file count, and newest media
  /// preview file per child folder from `library_files`.
  Future<Map<String, FolderSummaryMetrics>> loadChildFolderMetrics({
    required String parentPath,
    required String storageRoot,
    required List<FileEntry> childFolders,
  }) async {
    if (childFolders.isEmpty) return const {};
    final db = await database;

    final parentRel = normalizeFolderRelPath(parentPath, storageRoot);
    final childByRel = <String, FileEntry>{};
    for (final folder in childFolders) {
      if (!folder.isDirectory) continue;
      final rel = parentRel.isEmpty
          ? folder.name.toLowerCase()
          : '$parentRel/${folder.name.toLowerCase()}';
      childByRel[rel] = folder;
    }
    if (childByRel.isEmpty) return const {};

    final escapedParent = parentRel
        .replaceAll(r'\', r'\\')
        .replaceAll('%', r'\%')
        .replaceAll('_', r'\_');
    final rows = await db.query(
      'library_files',
      columns: [
        'parent_rel',
        'size_bytes',
        'modified_at',
        'category',
        'file_json',
      ],
      where: parentRel.isEmpty ? null : r"parent_rel LIKE ? ESCAPE '\'",
      whereArgs: parentRel.isEmpty ? null : ['$escapedParent/%'],
    );

    final totals = <String, int>{};
    final counts = <String, int>{};
    final previewMod = <String, int>{};
    final previewJson = <String, String>{};

    for (final r in rows) {
      final rowRel = (r['parent_rel'] as String?) ?? '';
      String? bucketRel;
      if (parentRel.isEmpty) {
        if (rowRel.isEmpty) continue;
        final slash = rowRel.indexOf('/');
        bucketRel = slash < 0 ? rowRel : rowRel.substring(0, slash);
      } else {
        if (!rowRel.startsWith('$parentRel/')) continue;
        final rest = rowRel.substring(parentRel.length + 1);
        if (rest.isEmpty) continue;
        final slash = rest.indexOf('/');
        final childName = slash < 0 ? rest : rest.substring(0, slash);
        bucketRel = '$parentRel/$childName';
      }

      final folder = childByRel[bucketRel];
      if (folder == null) continue;
      final uri = folder.uri;
      final size = (r['size_bytes'] as num?)?.toInt() ?? 0;
      if (size > 0) totals[uri] = (totals[uri] ?? 0) + size;
      counts[uri] = (counts[uri] ?? 0) + 1;

      final cat = r['category'] as String?;
      if (cat == FileCategory.images.name ||
          cat == FileCategory.animatedImages.name ||
          cat == FileCategory.videos.name) {
        final mod = (r['modified_at'] as num?)?.toInt() ?? 0;
        if (mod >= (previewMod[uri] ?? -1)) {
          previewMod[uri] = mod;
          previewJson[uri] = r['file_json'] as String;
        }
      }
    }

    final result = <String, FolderSummaryMetrics>{};
    for (final folder in childByRel.values) {
      final uri = folder.uri;
      FileEntry? preview;
      final raw = previewJson[uri];
      if (raw != null) {
        try {
          preview = FileEntry.fromJson(jsonDecode(raw) as Map<String, dynamic>);
        } catch (_) {}
      }
      result[uri] = FolderSummaryMetrics(
        totalBytes: totals[uri] ?? 0,
        recursiveItemCount: counts[uri] ?? 0,
        previewFile: preview,
      );
    }
    return result;
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }

  // ---------------- Sessions ----------------

  /// [copies] are the other copies of a file, by its uri, when a duplicate
  /// scan found some. Files that another cleanup marked come with that mark.
  Future<CleanupSession> createSession({
    required String id,
    required String title,
    required String subtitle,
    required List<FileEntry> files,
    String? originTabId,
    bool recursive = false,
    String? kind,
    String? sourceKind,
    String? sourceLabel,
    String? sourceKey,
    String? sourceFilter,
    String? filterKey,
    Map<String, List<FileEntry>> copies = const {},
  }) async {
    final db = await database;
    final now = DateTime.now();
    final items = <SessionItem>[];
    var anyMarked = false;

    await db.transaction((txn) async {
      await txn.insert('sessions', {
        'id': id,
        'title': title,
        'subtitle': subtitle,
        'created_at': now.millisecondsSinceEpoch,
        'updated_at': now.millisecondsSinceEpoch,
        'current_index': 0,
        'origin_tab_id': originTabId,
        'recursive': recursive ? 1 : 0,
        'kind': kind,
        'source_kind': sourceKind,
        'source_label': sourceLabel,
        'source_key': sourceKey,
        'source_filter': sourceFilter,
        'filter_key': filterKey,
        'active_review_ms': 0,
      });

      final marks = await _savedMarks(txn);
      final batch = txn.batch();
      for (int i = 0; i < files.length; i++) {
        final itemId = '${id}_item_$i';
        final item = SessionItem(
          itemId: itemId,
          sessionId: id,
          orderIndex: i,
          file: files[i],
          copies: copies[files[i].uri] ?? const [],
        );
        items.add(item);
        final mark = _markFor(marks, files[i].reviewKeys);
        if (mark != null) anyMarked = true;
        batch.insert('session_items', {..._newItemRow(item), ...?mark});
      }
      await batch.commit(noResult: true);
    });
    if (anyMarked) return (await loadSession(id))!;

    return CleanupSession(
      id: id,
      title: title,
      subtitle: subtitle,
      createdAt: now,
      updatedAt: now,
      currentIndex: 0,
      items: items,
      activeUndoCount: 0,
      originTabId: originTabId,
      recursive: recursive,
      sourceKind: sourceKind,
      sourceLabel: sourceLabel,
      activeReviewMs: 0,
    );
  }

  Future<List<CleanupSession>> loadAllSessions() async {
    final db = await database;
    final rows = await db.query('sessions', orderBy: 'updated_at DESC');
    final sessions = <CleanupSession>[];
    for (final row in rows) {
      final session = await loadSession(row['id'] as String);
      if (session != null) sessions.add(session);
    }
    return sessions;
  }

  /// One row per session with the counts the Home resume card and the
  /// sessions list need, without reading all files of every session.
  ///
  /// Excludes any legacy archived rows marked `kind = 'sample'` from older installs.
  Future<List<SessionSummary>> loadSessionSummaries({String? kind}) async {
    final db = await database;
    final where = kind == null
        ? "WHERE COALESCE(s.kind, 'real') != 'sample'"
        : 'WHERE COALESCE(s.kind, \'real\') = ?';
    final rows = await db.rawQuery('''
      SELECT s.id, s.title, s.subtitle, s.updated_at, s.current_index, s.kind,
        s.source_key, s.source_filter, s.filter_key,
        COUNT(i.item_id) AS total,
        SUM(CASE WHEN i.applied = 1 OR i.decision != 'unmarked' THEN 1 ELSE 0 END) AS reviewed,
        SUM(CASE WHEN i.applied = 0 AND i.decision = 'unmarked' AND i.skipped = 1 THEN 1 ELSE 0 END) AS skipped,
        SUM(CASE WHEN i.applied = 0 AND i.decision = 'discard' THEN 1 ELSE 0 END) AS discards,
        SUM(CASE WHEN i.applied = 0 AND i.decision = 'discard' THEN i.size_bytes ELSE 0 END) AS discard_bytes,
        SUM(CASE WHEN i.applied = 0 AND i.decision = 'move' THEN 1 ELSE 0 END) AS moves,
        SUM(CASE WHEN i.applied = 0 AND i.decision = 'keep' THEN 1 ELSE 0 END) AS keeps,
        SUM(CASE WHEN i.applied = 0 AND i.execution_status IN
              ('failed','unavailable','changed','conflict','needsInspection','trashUnavailable')
            THEN 1 ELSE 0 END) AS issues
      FROM sessions s
      LEFT JOIN session_items i ON i.session_id = s.id
      $where
      GROUP BY s.id
      ORDER BY s.updated_at DESC
    ''', kind == null ? null : [kind]);

    final previews = <String, List<FileEntry>>{
      for (final r in rows)
        r['id']! as String: await _sessionPreviews(db, r['id']! as String),
    };

    int n(Object? v) => (v as num?)?.toInt() ?? 0;
    return [
      for (final r in rows)
        SessionSummary(
          id: r['id'] as String,
          title: r['title'] as String,
          subtitle: r['subtitle'] as String,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(n(r['updated_at'])),
          currentIndex: n(r['current_index']),
          kind: r['kind'] as String?,
          sourceKey: r['source_key'] as String?,
          sourceFilter: r['source_filter'] as String?,
          filterKey: r['filter_key'] as String?,
          totalCount: n(r['total']),
          reviewedCount: n(r['reviewed']),
          skippedCount: n(r['skipped']),
          discardCount: n(r['discards']),
          discardBytes: n(r['discard_bytes']),
          moveCount: n(r['moves']),
          keepCount: n(r['keeps']),
          issueCount: n(r['issues']),
          previewFiles: previews[r['id']] ?? const [],
        ),
    ];
  }

  /// The first files of a session that are still where they were. Enough to
  /// find a picture among them, without reading the whole session.
  Future<List<FileEntry>> _sessionPreviews(Database db, String id) async {
    final rows = await db.query(
      'session_items',
      columns: ['file_json'],
      where: "session_id = ? AND (applied = 0 OR decision = 'keep')",
      whereArgs: [id],
      orderBy: 'order_index',
      limit: 20,
    );
    return _decodeFiles([for (final r in rows) r['file_json']! as String]);
  }

  Future<CleanupSession?> loadSession(String sessionId) async {
    final db = await database;
    final rows = await db.query(
      'sessions',
      where: 'id = ?',
      whereArgs: [sessionId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final s = rows.first;

    final itemRows = await db.rawQuery(
      '''
      SELECT i.*, m.title AS marked_in FROM session_items i
      LEFT JOIN sessions m ON m.id = i.mark_session_id
      WHERE i.session_id = ?
      ORDER BY i.order_index
      ''',
      [sessionId],
    );
    final items = itemRows.map(_rowToSessionItem).toList();

    final undoCountRows = await db.rawQuery(
      'SELECT COUNT(*) as cnt FROM undo_entries WHERE session_id = ? AND retired = 0',
      [sessionId],
    );
    final undoCount = Sqflite.firstIntValue(undoCountRows) ?? 0;

    return CleanupSession(
      id: s['id'] as String,
      title: s['title'] as String,
      subtitle: s['subtitle'] as String,
      createdAt: DateTime.fromMillisecondsSinceEpoch(s['created_at'] as int),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(s['updated_at'] as int),
      currentIndex: (s['current_index'] as int).clamp(
        0,
        items.isEmpty ? 0 : items.length - 1,
      ),
      items: items,
      activeUndoCount: undoCount,
      originTabId: s['origin_tab_id'] as String?,
      recursive: (s['recursive'] as int? ?? 0) == 1,
      sourceKind: s['source_kind'] as String?,
      sourceLabel: s['source_label'] as String?,
      sourceKey: s['source_key'] as String?,
      activeReviewMs: (s['active_review_ms'] as num?)?.toInt() ?? 0,
      appliedReviewMs: (s['applied_review_ms'] as num?)?.toInt() ?? 0,
      completedCounted: (s['completed_counted'] as int? ?? 0) == 1,
    );
  }

  /// The rows of [sessionId] that hold the same file as [itemId], [itemId]
  /// included, and its undo steps: everything a new mark changes in it. Far
  /// cheaper than [loadSession] in a large cleanup.
  Future<({List<SessionItem> items, int undoCount})> loadFileRows(
    String sessionId,
    String itemId,
  ) async {
    final db = await database;
    final rows = await db.rawQuery(
      '''
      SELECT i.*, m.title AS marked_in FROM session_items f
      JOIN session_items i ON i.session_id = ? AND (i.item_id = f.item_id
        OR i.uri_key = f.uri_key OR i.physical_key = f.physical_key)
      LEFT JOIN sessions m ON m.id = i.mark_session_id
      WHERE f.item_id = ?
      ''',
      [sessionId, itemId],
    );
    final undoCount = Sqflite.firstIntValue(
      await db.rawQuery(
        'SELECT COUNT(*) FROM undo_entries WHERE session_id = ? AND retired = 0',
        [sessionId],
      ),
    );
    return (
      items: rows.map(_rowToSessionItem).toList(),
      undoCount: undoCount ?? 0,
    );
  }

  Future<void> addSessionReviewDuration(String sessionId, int deltaMs) async {
    if (deltaMs <= 0) return;
    final db = await database;
    await db.rawUpdate(
      'UPDATE sessions SET active_review_ms = active_review_ms + ? WHERE id = ?',
      [deltaMs, sessionId],
    );
  }

  /// The row of a file without a mark.
  static Map<String, Object?> _newItemRow(SessionItem item) => {
    'item_id': item.itemId,
    'session_id': item.sessionId,
    'order_index': item.orderIndex,
    ..._fileColumns(item.file, item.copies),
    'decision': DecisionType.unmarked.name,
    'execution_status': ExecutionStatus.pending.name,
    'applied': 0,
  };

  SessionItem _rowToSessionItem(Map<String, Object?> row) {
    DateTime? time(String column) => switch (row[column]) {
      final int at => DateTime.fromMillisecondsSinceEpoch(at),
      _ => null,
    };
    final fileMap =
        jsonDecode(row['file_json'] as String) as Map<String, dynamic>;
    return SessionItem(
      itemId: row['item_id'] as String,
      sessionId: row['session_id'] as String,
      orderIndex: row['order_index'] as int,
      file: FileEntry.fromJson(fileMap),
      decision: DecisionType.fromName(row['decision'] as String),
      destinationPresetId: row['destination_preset_id'] as String?,
      destinationLabel: row['destination_label'] as String?,
      destinationUri: row['destination_uri'] as String?,
      executionStatus: ExecutionStatus.fromName(
        row['execution_status'] as String,
      ),
      lastError: row['last_error'] as String?,
      conflictResolution: row['conflict_resolution'] as String?,
      applied: (row['applied'] as int) == 1,
      skipped: (row['skipped'] as int? ?? 0) == 1,
      decidedAt: time('decided_at'),
      addedAt: time('added_at'),
      movedAt: time('moved_at'),
      movedTo: row['moved_to'] as String?,
      markSessionId: row['mark_session_id'] as String?,
      markedIn: row['marked_in'] as String?,
      copies: _decodeCopies(row['copies_json']),
    );
  }

  static List<FileEntry> _decodeCopies(Object? json) => [
    if (json is String)
      for (final f in jsonDecode(json) as List<dynamic>)
        FileEntry.fromJson(f as Map<String, dynamic>),
  ];

  static Map<String, Object?> _fileColumns(
    FileEntry file,
    List<FileEntry> copies,
  ) => {
    'file_json': jsonEncode(file.toJson()),
    'size_bytes': file.sizeBytes < 0 ? 0 : file.sizeBytes,
    ..._keyColumns(file),
    if (copies.isNotEmpty)
      'copies_json': jsonEncode([for (final f in copies) f.toJson()]),
  };

  /// Atomically records a decision change, its previous state for Undo, and
  /// the new review position inside a single SQLite transaction. [skipped]
  /// says that the file was left for later instead of marked.
  ///
  /// The mark is the same in every cleanup that has the file, unless
  /// [onlyHere]. Skipping is not shared, but the mark it clears is. Where
  /// another cleanup has a different mark, from before they were shared, only
  /// a new mark replaces it.
  ///
  /// A file that was kept or moved needs no new Keep, so that only takes back
  /// the mark it got since.
  Future<void> recordDecisionAtomic({
    required String sessionId,
    required String itemId,
    required DecisionType newDecision,
    required int previousPosition,
    required int newPosition,
    String? destinationPresetId,
    String? destinationLabel,
    String? destinationUri,
    bool recordUndo = true,
    bool skipped = false,
    bool onlyHere = false,
  }) async {
    final db = await database;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final moves = newDecision == DecisionType.move;
    await db.transaction((txn) async {
      final row = await _itemRow(txn, itemId);
      // Another cleanup removed or deleted the file meanwhile.
      if (row == null) return;
      final applied = row['applied'] == 1;
      if (applied && row['decision'] == DecisionType.discard.name) return;
      final clears =
          newDecision == DecisionType.unmarked ||
          (newDecision == DecisionType.keep &&
              _wasReviewed(row) &&
              row['execution_status'] != ExecutionStatus.needsInspection.name);
      if (applied && clears) {
        await txn.update(
          'sessions',
          {'current_index': newPosition, 'updated_at': nowMs},
          where: 'id = ?',
          whereArgs: [sessionId],
        );
        return;
      }
      final others = [
        if (!onlyHere)
          for (final other in await _sameFileElsewhere(txn, row))
            if (!clears || _sameMark(other, row)) other['item_id']! as String,
      ];
      await _writeMark(
        txn,
        [itemId, ...others],
        {
          'decision': (clears ? DecisionType.unmarked : newDecision).name,
          'decided_at': clears ? null : nowMs,
          'mark_session_id': clears ? null : sessionId,
          'destination_preset_id': moves ? destinationPresetId : null,
          'destination_label': moves ? destinationLabel : null,
          'destination_uri': moves ? destinationUri : null,
          if (!clears) 'skipped': 0,
        },
      );
      if (clears) {
        await txn.update(
          'session_items',
          {'skipped': skipped ? 1 : 0},
          where: 'item_id = ? AND applied = 0',
          whereArgs: [itemId],
        );
      }
      // Undo there would bring back a choice from before this one.
      await _deleteUndo(txn, others);

      if (recordUndo) {
        final before = applied ? _noMark : row;
        await txn.insert('undo_entries', {
          'session_id': sessionId,
          'item_id': itemId,
          'previous_decision': before['decision'],
          'previous_dest_preset_id': before['destination_preset_id'],
          'previous_dest_label': before['destination_label'],
          'previous_dest_uri': before['destination_uri'],
          'previous_mark_session_id': before['mark_session_id'],
          'previous_position': previousPosition,
          'retired': 0,
        });
      }

      await txn.update(
        'sessions',
        {'current_index': newPosition, 'updated_at': nowMs},
        where: 'id = ?',
        whereArgs: [sessionId],
      );
    });
  }

  /// Atomically pops the latest unretired undo entry and restores both the
  /// previous decision/move destination, in every cleanup that shares the
  /// mark, and the review position.
  Future<UndoEntry?> popUndoAtomic(String sessionId) async {
    final db = await database;
    UndoEntry? restored;
    final nowMs = DateTime.now().millisecondsSinceEpoch;

    await db.transaction((txn) async {
      final rows = await txn.query(
        'undo_entries',
        where: 'session_id = ? AND retired = 0',
        whereArgs: [sessionId],
        orderBy: 'seq DESC',
        limit: 1,
      );
      if (rows.isEmpty) return;

      final u = rows.first;
      final entry = UndoEntry(
        seq: u['seq'] as int,
        sessionId: u['session_id'] as String,
        itemId: u['item_id'] as String,
        previousDecision: DecisionType.fromName(
          u['previous_decision'] as String,
        ),
        previousDestPresetId: u['previous_dest_preset_id'] as String?,
        previousDestLabel: u['previous_dest_label'] as String?,
        previousDestUri: u['previous_dest_uri'] as String?,
        previousPosition: u['previous_position'] as int,
      );

      final row = await _itemRow(txn, entry.itemId);
      if (row != null) {
        // The cleanup the mark came from can be done by now.
        final from = await txn.query(
          'sessions',
          columns: ['id'],
          where: 'id = ?',
          whereArgs: [u['previous_mark_session_id'] ?? ''],
        );
        final owner = from.firstOrNull?['id'];
        final others = [
          for (final other in await _sameFileElsewhere(txn, row))
            if (_sameMark(other, row) ||
                (row['applied'] == 1 && other['applied'] == 1))
              other['item_id']! as String,
        ];
        await _writeMark(
          txn,
          [entry.itemId, ...others],
          {
            'decision': entry.previousDecision.name,
            'decided_at': null,
            'mark_session_id': entry.previousDecision == DecisionType.unmarked
                ? null
                : owner ?? sessionId,
            'skipped': 0,
            'destination_preset_id': entry.previousDestPresetId,
            'destination_label': entry.previousDestLabel,
            'destination_uri': entry.previousDestUri,
          },
        );
      }

      await txn.delete(
        'undo_entries',
        where: 'seq = ?',
        whereArgs: [entry.seq],
      );

      await txn.update(
        'sessions',
        {'current_index': entry.previousPosition, 'updated_at': nowMs},
        where: 'id = ?',
        whereArgs: [sessionId],
      );

      restored = entry;
    });

    return restored;
  }

  Future<void> updateSessionPosition(String sessionId, int index) async {
    final db = await database;
    await db.update(
      'sessions',
      {
        'current_index': index,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [sessionId],
    );
  }

  /// Saves how applying an item went. What that says about a mark holds in
  /// every cleanup that shares it, and an [applied] file is done in all of
  /// them, whatever its mark was there.
  Future<void> updateItemExecution({
    required String itemId,
    required ExecutionStatus status,
    String? lastError,
    bool applied = false,
    FileEntry? refreshedFile,
    String? newDestinationUri,
    String? newDestinationLabel,
    String? conflictResolution,
    bool retireUndo = false,
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      final row = await _itemRow(txn, itemId);
      if (row == null) return;
      final shared = <String, Object?>{
        'execution_status': status.name,
        'last_error': lastError,
        'destination_uri': ?newDestinationUri,
        'destination_label': ?newDestinationLabel,
        'conflict_resolution': ?conflictResolution,
      };
      await txn.update(
        'session_items',
        {
          ...shared,
          if (applied) ...{
            'applied': 1,
            'mark_session_id': row['session_id'],
            'reviewed_decision': null,
            'reviewed_label': null,
          },
          if (refreshedFile != null) ..._fileColumns(refreshedFile, const []),
        },
        where: 'item_id = ?',
        whereArgs: [itemId],
      );
      final others = await _sameFileElsewhere(txn, row);
      for (final other in others) {
        final values = {
          if (other['applied'] == 1 &&
              (!applied || row['decision'] == DecisionType.keep.name))
            // It was kept or moved there, and that still holds.
            ...const <String, Object?>{}
          else if (applied) ...{
            for (final column in _markColumns) column: row[column],
            ...shared,
            'last_error': row['decision'] == DecisionType.discard.name
                ? SessionItem.alreadyDeleted
                : null,
            'mark_session_id': row['session_id'],
            'applied': 1,
            'skipped': 0,
            'reviewed_decision': null,
            'reviewed_label': null,
          } else if (row['decision'] != DecisionType.unmarked.name &&
              _sameMark(other, row))
            ...shared,
          if (refreshedFile != null) ..._refreshed(other, row, refreshedFile),
        };
        if (values.isEmpty) continue;
        await txn.update(
          'session_items',
          values,
          where: 'item_id = ?',
          whereArgs: [other['item_id']],
        );
      }

      // An applied item's undo steps can never be popped again.
      if (retireUndo) {
        await _deleteUndo(txn, [
          itemId,
          if (applied)
            for (final other in others) other['item_id']! as String,
        ]);
      }
    });
  }

  /// What [file], now saved for [row], changes about the same file in another
  /// cleanup. That one can have it by its path, or as the media library knows
  /// it.
  static Map<String, Object?> _refreshed(
    Map<String, Object?> other,
    Map<String, Object?> row,
    FileEntry file,
  ) {
    final [there, before] = [
      for (final r in [other, row])
        _decodeFiles([r['file_json']! as String]).firstOrNull,
    ];
    if (there == null || before == null) return const {};
    if (there.uri == before.uri) return _fileColumns(file, const []);
    // Found in another place, which that cleanup finds out on its own.
    if (before.uri != file.uri) return const {};
    return _fileColumns(
      there.copyWith(
        physicalKey: file.physicalKey,
        sizeBytes: file.sizeBytes,
        modifiedAt: file.modifiedAt,
      ),
      const [],
    );
  }

  static Future<void> _deleteItems(
    Transaction txn,
    List<String> itemIds,
  ) async {
    for (var i = 0; i < itemIds.length; i += _maxIn) {
      final some = itemIds.sublist(i, min(i + _maxIn, itemIds.length));
      final marks = List.filled(some.length, '?').join(',');
      for (final table in const ['session_items', 'undo_entries']) {
        await txn.delete(table, where: 'item_id IN ($marks)', whereArgs: some);
      }
    }
  }

  Future<void> removeItemFromSession(String sessionId, String itemId) =>
      removeItemsFromSession(sessionId, [itemId]);

  Future<void> removeItemsFromSession(
    String sessionId,
    List<String> itemIds,
  ) async {
    final db = await database;
    await db.transaction((txn) async {
      // A mark that was set here belongs to the other cleanups from now on.
      final removed = itemIds.toSet();
      final marked = await txn.query(
        'session_items',
        where: "session_id = ? AND applied = 0 AND decision != 'unmarked'",
        whereArgs: [sessionId],
      );
      for (final row in marked) {
        if (!removed.contains(row['item_id'])) continue;
        for (final other in await _sameFileElsewhere(txn, row)) {
          if (other['mark_session_id'] != sessionId) continue;
          await txn.update(
            'session_items',
            {'mark_session_id': null},
            where: 'item_id = ?',
            whereArgs: [other['item_id']],
          );
        }
      }
      await _deleteItems(txn, itemIds);
      await txn.update(
        'sessions',
        {'updated_at': DateTime.now().millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [sessionId],
      );
    });
  }

  /// Points cleanups that are not applied yet, the saved copies of duplicates,
  /// and Keeps at files that were renamed or moved. The same file can be saved
  /// in another form, by the media library for example, so [resolve] says what
  /// each saved one becomes. With [movedTo], the name of their new folder, the
  /// items say that the file was moved since it was marked. A renamed file is
  /// still where it was.
  Future<void> followFiles(
    List<MovedFile> moves, {
    String? movedTo,
    required Future<FileEntry> Function(FileEntry saved, MovedFile move)
    resolve,
  }) async {
    final byKey = {
      for (final m in moves)
        for (final key in {m.from.uri, ...m.from.reviewKeys}) key: m,
    };
    if (byKey.isEmpty) return;
    final db = await database;
    const columns = ['item_id', 'file_json', 'copies_json', 'applied'];
    const open = "(applied = 0 OR decision IN ('keep', 'move'))";
    final keys = byKey.keys.toList();
    final rows = [
      // Saved copies have no key of their own to look for.
      ...await db.query(
        'session_items',
        columns: columns,
        where: 'copies_json IS NOT NULL AND $open',
      ),
      for (var i = 0; i < keys.length; i += _maxIn ~/ 2)
        ...await _itemsByKey(
          db,
          keys.sublist(i, min(i + _maxIn ~/ 2, keys.length)),
          columns: columns,
          where: 'copies_json IS NULL AND $open',
        ),
    ];
    final hits = await _itemsWithFiles(rows, byKey.keys.toSet());
    final applied = {
      for (final r in rows)
        if (r['applied'] == 1) r['item_id'],
    };

    MovedFile? moveOf(FileEntry f) =>
        byKey[f.uri] ?? f.reviewKeys.map((k) => byKey[k]).nonNulls.firstOrNull;

    Future<FileEntry> follow(FileEntry f) async {
      final move = moveOf(f);
      return move == null ? f : await resolve(f, move);
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final values = {
      for (final hit in hits)
        hit.id: {
          ..._fileColumns(await follow(hit.file), [
            for (final f in hit.copies) await follow(f),
          ]),
          if (movedTo != null &&
              !applied.contains(hit.id) &&
              moveOf(hit.file) != null) ...{
            'moved_at': now,
            'moved_to': movedTo,
          },
        },
    };
    final kept = await keptTimes([for (final m in moves) m.from]);
    await db.transaction((txn) async {
      final batch = txn.batch();
      values.forEach(
        (id, row) => batch.update(
          'session_items',
          row,
          where: 'item_id = ?',
          whereArgs: [id],
        ),
      );
      for (final m in moves) {
        for (final key in m.from.reviewKeys) {
          batch.delete(
            'applied_reviewed_files',
            where: 'file_key = ?',
            whereArgs: [key],
          );
        }
      }
      for (final m in moves) {
        final at = kept[m.from.uri];
        if (at == null) continue;
        // A moved file can carry the time of the move. It is still the one
        // that was kept.
        final changed = m.to.modifiedAt;
        for (final key in m.to.reviewKeys) {
          batch.insert('applied_reviewed_files', {
            'file_key': key,
            'applied_at':
                (changed.isAfter(at) ? changed : at).millisecondsSinceEpoch,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
      await batch.commit(noResult: true);
    });
  }

  static Future<List<Map<String, Object?>>> _itemsByKey(
    DatabaseExecutor db,
    List<String> keys, {
    required List<String> columns,
    required String where,
  }) {
    final places = List.filled(keys.length, '?').join(',');
    return db.query(
      'session_items',
      columns: columns,
      where: '(uri_key IN ($places) OR physical_key IN ($places)) AND $where',
      whereArgs: [...keys, ...keys],
    );
  }

  /// The [rows] of session items with a file or a saved copy in [keys]. On its
  /// own, so that only [keys] is sent along to the other isolate.
  static Future<List<({String id, FileEntry file, List<FileEntry> copies})>>
  _itemsWithFiles(List<Map<String, Object?>> rows, Set<String> keys) =>
      _offUiThread(rows, (rows) {
        bool moved(FileEntry f) =>
            keys.contains(f.uri) || f.reviewKeys.any(keys.contains);
        return [
          for (final r in rows)
            if ((
                  id: r['item_id']! as String,
                  file: _decodeFiles([r['file_json']! as String]).single,
                  copies: _decodeCopies(r['copies_json']),
                )
                case final hit when moved(hit.file) || hit.copies.any(moved))
              hit,
        ];
      });

  /// The same for the index of the library. A folder does not say when a photo
  /// was taken, so that date is carried over too.
  Future<void> followLibraryFiles(
    List<MovedFile> moves, {
    required String storageRoot,
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      final last = await txn.rawQuery(
        'SELECT COALESCE(MAX(scan_id), 0) AS id FROM library_files',
      );
      final scanId = (last.first['id']! as num).toInt();
      for (var i = 0; i < moves.length; i += _maxIn) {
        final some = moves.sublist(i, min(i + _maxIn, moves.length));
        final indexed = <FileEntry>[];
        for (final m in some) {
          const where = 'uri = ? OR physical_key = ?';
          final args = [m.from.uri, _physicalKey(m.from)];
          final rows = await txn.query(
            'library_files',
            columns: ['file_json'],
            where: where,
            whereArgs: args,
          );
          if (rows.isEmpty) continue;
          await txn.delete('library_files', where: where, whereArgs: args);
          final saved = _decodeFiles([
            for (final r in rows) r['file_json']! as String,
          ]);
          indexed.add(
            m.to.takenAt != null
                ? m.to
                : m.to.copyWith(
                    takenAt: saved.map((f) => f.takenAt).nonNulls.firstOrNull,
                  ),
          );
        }
        if (indexed.isEmpty) continue;
        await _saveLibraryRows(
          txn,
          _libraryRows(indexed, scanId, storageRoot),
          scanId,
        );
      }
    });
  }

  /// Adds [files] at the end of a session, except ones it already has.
  Future<void> addFilesToSession(
    String sessionId,
    List<FileEntry> files,
  ) async {
    final db = await database;
    final has = await fileKeysInSessions([sessionId]);
    final now = DateTime.now();
    await db.transaction((txn) async {
      final rows = await txn.rawQuery(
        'SELECT MAX(order_index) AS last FROM session_items '
        'WHERE session_id = ?',
        [sessionId],
      );
      var next = ((rows.first['last'] as num?)?.toInt() ?? -1) + 1;
      final marks = await _savedMarks(txn);
      final batch = txn.batch();
      for (final file in files) {
        if (file.reviewKeys.any(has.contains)) continue;
        batch.insert('session_items', {
          ..._newItemRow(
            SessionItem(
              // Not the same as a removed file, which can still come back.
              itemId: '${sessionId}_item_${now.microsecondsSinceEpoch}_$next',
              sessionId: sessionId,
              orderIndex: next,
              file: file,
            ),
          ),
          ...?_markFor(marks, file.reviewKeys),
          'added_at': now.millisecondsSinceEpoch,
        });
        next++;
      }
      batch.update(
        'sessions',
        {'updated_at': now.millisecondsSinceEpoch},
        where: 'id = ?',
        whereArgs: [sessionId],
      );
      await batch.commit(noResult: true);
    });
  }

  /// Ends a session. Marks that were set in it are cleared in the others too.
  Future<void> deleteSession(String sessionId) async {
    final db = await database;
    await db.transaction((txn) async {
      final marked = await txn.query(
        'session_items',
        columns: ['item_id'],
        where: 'mark_session_id = ? AND session_id != ? AND applied = 0',
        whereArgs: [sessionId, sessionId],
      );
      for (var i = 0; i < marked.length; i += _maxIn) {
        final some = [
          for (final r in marked.sublist(i, min(i + _maxIn, marked.length)))
            r['item_id']! as String,
        ];
        await _writeMark(txn, some, _noMark);
        await _deleteUndo(txn, some);
      }
      // Undo in another cleanup does not bring one back either.
      await txn.update(
        'undo_entries',
        {
          'previous_decision': DecisionType.unmarked.name,
          'previous_dest_preset_id': null,
          'previous_dest_label': null,
          'previous_dest_uri': null,
          'previous_mark_session_id': null,
        },
        where: 'previous_mark_session_id = ? AND session_id != ?',
        whereArgs: [sessionId, sessionId],
      );
      await txn.delete(
        'undo_entries',
        where: 'session_id = ?',
        whereArgs: [sessionId],
      );
      await txn.delete(
        'session_items',
        where: 'session_id = ?',
        whereArgs: [sessionId],
      );
      await txn.delete('sessions', where: 'id = ?', whereArgs: [sessionId]);
    });
  }

  /// Removes sessions with nothing left to do: every file is applied, or no
  /// files remain. The app can be closed on the result screen, which would
  /// otherwise leave one behind. History and totals are stored separately.
  ///
  /// Checks [only] these sessions when given, never one of [except], and
  /// returns the removed ones.
  Future<List<String>> deleteFinishedSessions({
    Set<String>? only,
    Set<String> except = const {},
  }) => _deleteSessionsWhere(
    '''
    NOT EXISTS (
      SELECT 1 FROM session_items
      WHERE session_items.session_id = sessions.id AND applied = 0
    )
    ''',
    only: only,
    except: except,
  );

  /// Removes sessions in which no file was marked, skipped or applied, so they
  /// start again from their group or suggestion. What other cleanups did does
  /// not count, as it is saved there. Files [picked] by hand are not in a group,
  /// so those sessions only go when the caller still has the files.
  Future<List<String>> deleteUntouchedSessions({
    bool picked = false,
    Set<String>? only,
    Set<String> except = const {},
  }) => _deleteSessionsWhere(
    '''
    ${picked ? '' : 'source_key IS NOT NULL AND'} NOT EXISTS (
      SELECT 1 FROM session_items
      WHERE session_items.session_id = sessions.id
        AND (skipped = 1 OR (
          (applied = 1 OR decision != 'unmarked')
          AND COALESCE(mark_session_id, session_id) = session_id
        ))
    )
    ''',
    only: only,
    except: except,
  );

  Future<List<String>> _deleteSessionsWhere(
    String where, {
    required Set<String>? only,
    required Set<String> except,
  }) async {
    final db = await database;
    final removed = <String>[];
    await db.transaction((txn) async {
      final rows = await txn.query('sessions', columns: ['id'], where: where);
      for (final row in rows) {
        final id = row['id']! as String;
        if (except.contains(id) || (only != null && !only.contains(id))) {
          continue;
        }
        removed.add(id);
        for (final (table, column) in const [
          ('undo_entries', 'session_id'),
          ('session_items', 'session_id'),
          ('sessions', 'id'),
        ]) {
          await txn.delete(table, where: '$column = ?', whereArgs: [id]);
        }
      }
    });
    return removed;
  }

  // ---------------- Quick Move Presets & Folders ----------------

  Future<List<QuickMovePreset>> loadQuickMovePresets() async {
    final db = await database;
    final presetRows = await db.query(
      'quick_move_presets',
      orderBy: 'sort_order ASC',
    );
    final folderRows = await db.query(
      'quick_move_folders',
      orderBy: 'sort_order ASC',
    );
    final byPreset = <String, List<QuickMoveFolder>>{};
    for (final r in folderRows) {
      final presetId = r['preset_id'] as String;
      byPreset
          .putIfAbsent(presetId, () => [])
          .add(
            QuickMoveFolder(
              id: r['id'] as String,
              presetId: presetId,
              label: r['label'] as String,
              uri: r['uri'] as String,
              displayPath: r['display_path'] as String,
              visibleInReview: (r['visible_in_review'] as int) == 1,
              sortOrder: r['sort_order'] as int,
            ),
          );
    }
    return presetRows
        .map(
          (r) => QuickMovePreset(
            id: r['id'] as String,
            name: r['name'] as String,
            sortOrder: r['sort_order'] as int,
            folders: byPreset[r['id'] as String] ?? const [],
          ),
        )
        .toList();
  }

  Future<void> upsertQuickMovePreset(QuickMovePreset preset) async {
    final db = await database;
    await db.insert('quick_move_presets', {
      'id': preset.id,
      'name': preset.name,
      'sort_order': preset.sortOrder,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> deleteQuickMovePreset(String presetId) async {
    final db = await database;
    await db.delete(
      'quick_move_presets',
      where: 'id = ?',
      whereArgs: [presetId],
    );
  }

  Future<void> upsertQuickMoveFolder(QuickMoveFolder folder) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.insert('quick_move_presets', {
        'id': folder.presetId,
        'name': folder.presetId == QuickMovePreset.defaultPresetId
            ? 'General'
            : 'Preset',
        'sort_order': 0,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      await txn.insert('quick_move_folders', {
        'id': folder.id,
        'preset_id': folder.presetId,
        'label': folder.label,
        'uri': folder.uri,
        'display_path': folder.displayPath,
        'visible_in_review': folder.visibleInReview ? 1 : 0,
        'sort_order': folder.sortOrder,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  Future<void> deleteQuickMoveFolder(String folderId) async {
    final db = await database;
    await db.delete(
      'quick_move_folders',
      where: 'id = ?',
      whereArgs: [folderId],
    );
  }

  Future<List<MovePreset>> loadMovePresets() async {
    final presets = await loadQuickMovePresets();
    return [for (final p in presets) ...p.folders];
  }

  Future<void> upsertMovePreset(MovePreset preset) =>
      upsertQuickMoveFolder(preset);

  Future<void> deleteMovePreset(String presetId) =>
      deleteQuickMoveFolder(presetId);

  // ---------------- Settings ----------------

  Future<WhittleSettingsData> loadSettings() async {
    final db = await database;
    final rows = await db.query('settings');
    final map = <String, String>{
      for (final r in rows) r['key'] as String: r['value'] as String,
    };
    return WhittleSettingsData(
      sortField: SortField.fromName(
        map['sort_field'] ?? SortField.dateModified.name,
      ),
      sortAscending: map['sort_ascending'] == 'true',
      galleryDensity: GalleryDensity.fromName(
        map['gallery_density'] ?? GalleryDensity.standard.name,
      ),
      deletionPreference: DeletionPreference.fromName(
        map['deletion_preference'] ??
            DeletionPreference.trashWhenAvailable.name,
      ),
      themeMode: map['theme_mode'] ?? 'system',
      onboardingCompleted: map['onboarding_completed'] == 'true',
      proceedInTopBar: map['proceed_in_top_bar'] == 'true',
      swipeAnimationsEnabled: map['swipe_animations_enabled'] != 'false',
      activeQuickMovePresetId: map['active_quick_move_preset_id'],
      appWideTabs: map['app_wide_tabs'] != 'false',
      hideTabsInIndividualReview:
          map['hide_tabs_in_individual_review'] != 'false',
      savedWorkspaceTabsJson: map['saved_workspace_tabs_json'],
      activeWorkspaceTabId: map['active_workspace_tab_id'],
    );
  }

  Future<String?> loadSetting(String key) async {
    final db = await database;
    final rows = await db.query(
      'settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  Future<void> saveSetting(String key, String value) async {
    final db = await database;
    await db.insert('settings', {
      'key': key,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  // ---------------- History & lifetime statistics ----------------

  /// Atomically stores an applied cleanup batch, its per-file outcome rows,
  /// updates the session's recorded review-time watermark and completion flag,
  /// and increments the persistent `lifetime_stats_summary` row.
  Future<void> recordAppliedBatchAtomic(
    HistoryBatch batch,
    List<HistoryItem> items, {
    int? appliedReviewMsMark,
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.insert('cleanup_history_batches', {
        'id': batch.id,
        'session_id': batch.sessionId,
        'title': batch.title,
        'source_kind': batch.sourceKind.name,
        'source_label': batch.sourceLabel,
        'applied_at_ms': batch.appliedAt.millisecondsSinceEpoch,
        'review_duration_ms': batch.reviewDurationMs,
        'discarded_count': batch.discardedCount,
        'trash_count': batch.trashCount,
        'permanent_count': batch.permanentCount,
        'moved_count': batch.movedCount,
        'kept_count': batch.keptCount,
        'failed_count': batch.failedCount,
        'freed_bytes': batch.freedBytes,
        'moved_bytes': batch.movedBytes,
        'is_duplicate_batch': batch.isDuplicateBatch ? 1 : 0,
        'session_completed': batch.sessionCompleted ? 1 : 0,
      }, conflictAlgorithm: ConflictAlgorithm.replace);

      final itemBatch = txn.batch();
      for (final item in items) {
        itemBatch.insert('cleanup_history_items', {
          'id': item.id,
          'batch_id': batch.id,
          'file_name': item.fileName,
          'category': item.category,
          'size_bytes': item.sizeBytes < 0 ? 0 : item.sizeBytes,
          'parent_folder': item.parentFolder,
          'decision': item.decision.name,
          'deletion_mode': item.deletionMode?.name,
          'destination_label': item.destinationLabel,
          'destination_uri': item.destinationUri,
          'destination_display_path': item.destinationDisplayPath,
          'outcome_status': item.succeeded ? 'succeeded' : 'failed',
          'error_message': item.errorMessage,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await itemBatch.commit(noResult: true);

      // Advance the session's recorded review-time watermark and completion
      // flag atomically so a Retry or second Apply never double-counts.
      final watermark = appliedReviewMsMark ?? batch.reviewDurationMs;
      if (watermark > 0 || batch.sessionCompleted) {
        await txn.rawUpdate(
          '''
          UPDATE sessions
          SET applied_review_ms = CASE
                WHEN applied_review_ms < ? THEN ?
                ELSE applied_review_ms
              END,
              completed_counted = CASE
                WHEN ? = 1 THEN 1
                ELSE completed_counted
              END
          WHERE id = ?
          ''',
          [
            watermark,
            watermark,
            batch.sessionCompleted ? 1 : 0,
            batch.sessionId,
          ],
        );
      }

      // Update cumulative lifetime totals (only count succeeded decisions).
      final existingRows = await txn.query(
        'lifetime_stats_summary',
        where: 'id = 1',
        limit: 1,
      );
      final current = existingRows.isEmpty
          ? const LifetimeStatsSnapshot()
          : _rowToLifetimeStats(existingRows.first);

      final nextDays = Set<String>.from(current.activeDays);
      if (batch.appliedCount > 0) {
        nextDays.add(localDayKey(batch.appliedAt));
      }
      final nextCategories = Map<String, int>.from(current.categoryFreedBytes);
      final nextFolders = Map<String, int>.from(current.folderFreedBytes);
      final nextDestinations = Map<String, int>.from(
        current.destinationMoveCounts,
      );
      final nextMonthlyFreed = Map<String, int>.from(current.monthlyFreedBytes);
      final nextMonthlyFiles = Map<String, int>.from(
        current.monthlyFilesSorted,
      );

      final monthKey = localMonthKey(batch.appliedAt);
      if (batch.freedBytes > 0) {
        nextMonthlyFreed[monthKey] =
            (nextMonthlyFreed[monthKey] ?? 0) + batch.freedBytes;
      }
      if (batch.appliedCount > 0) {
        nextMonthlyFiles[monthKey] =
            (nextMonthlyFiles[monthKey] ?? 0) + batch.appliedCount;
      }

      for (final item in items) {
        if (!item.succeeded) continue;
        if (item.decision == DecisionType.discard && item.sizeBytes > 0) {
          nextCategories[item.category] =
              (nextCategories[item.category] ?? 0) + item.sizeBytes;
          final folder = folderBucketName(item.parentFolder);
          nextFolders[folder] = (nextFolders[folder] ?? 0) + item.sizeBytes;
        } else if (item.decision == DecisionType.move &&
            item.destinationLabel != null &&
            item.destinationLabel!.isNotEmpty) {
          final dest = item.destinationLabel!;
          nextDestinations[dest] = (nextDestinations[dest] ?? 0) + 1;
        }
      }

      final sortedInBatch = batch.appliedCount;
      await txn.insert('lifetime_stats_summary', {
        'id': 1,
        'freed_bytes': current.freedBytes + batch.freedBytes,
        'files_sorted': current.filesSorted + sortedInBatch,
        'discarded_count': current.discardedCount + batch.discardedCount,
        'trash_count': current.trashCount + batch.trashCount,
        'permanent_count': current.permanentCount + batch.permanentCount,
        'moved_count': current.movedCount + batch.movedCount,
        'moved_bytes': current.movedBytes + batch.movedBytes,
        'kept_count': current.keptCount + batch.keptCount,
        'sessions_completed':
            current.sessionsCompleted + (batch.sessionCompleted ? 1 : 0),
        'duplicates_removed':
            current.duplicatesRemoved +
            (batch.isDuplicateBatch ? batch.discardedCount : 0),
        'duplicate_bytes_freed':
            current.duplicateBytesFreed +
            (batch.isDuplicateBatch ? batch.freedBytes : 0),
        'active_review_ms':
            current.activeReviewMs +
            (batch.reviewDurationMs > 0 ? batch.reviewDurationMs : 0),
        'active_days_json': jsonEncode(nextDays.toList()..sort()),
        'category_freed_json': jsonEncode(nextCategories),
        'folder_freed_json': jsonEncode(nextFolders),
        'destination_counts_json': jsonEncode(nextDestinations),
        'monthly_freed_json': jsonEncode(nextMonthlyFreed),
        'monthly_files_json': jsonEncode(nextMonthlyFiles),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }

  /// Loads applied history batches newest-first along with their per-file items.
  Future<List<HistoryBatch>> loadHistoryBatches({int? limit}) async {
    final db = await database;
    final batchRows = await db.query(
      'cleanup_history_batches',
      orderBy: 'applied_at_ms DESC',
      limit: limit,
    );
    if (batchRows.isEmpty) return const [];

    final ids = [for (final r in batchRows) r['id']! as String];
    final itemsByBatch = <String, List<HistoryItem>>{};
    for (var i = 0; i < ids.length; i += 400) {
      final chunk = ids.sublist(i, (i + 400).clamp(0, ids.length));
      final itemRows = await db.query(
        'cleanup_history_items',
        where: 'batch_id IN (${List.filled(chunk.length, '?').join(',')})',
        whereArgs: chunk,
      );
      for (final row in itemRows) {
        final item = _rowToHistoryItem(row);
        (itemsByBatch[item.batchId] ??= []).add(item);
      }
    }

    return [
      for (final r in batchRows)
        _rowToHistoryBatch(r, itemsByBatch[r['id']! as String] ?? const []),
    ];
  }

  Future<int> countHistoryBatches() async {
    final db = await database;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS cnt FROM cleanup_history_batches',
    );
    return Sqflite.firstIntValue(rows) ?? 0;
  }

  Future<LifetimeStatsSnapshot> loadLifetimeStats() async {
    final db = await database;
    final rows = await db.query(
      'lifetime_stats_summary',
      where: 'id = 1',
      limit: 1,
    );
    if (rows.isEmpty) return const LifetimeStatsSnapshot();
    return _rowToLifetimeStats(rows.first);
  }

  /// Clears the history audit log. When [resetLifetimeStats] is false,
  /// cumulative all-time totals in `lifetime_stats_summary` are preserved.
  Future<void> clearHistory({bool resetLifetimeStats = false}) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('cleanup_history_items');
      await txn.delete('cleanup_history_batches');
      if (resetLifetimeStats) {
        await txn.delete('lifetime_stats_summary');
      }
    });
  }

  HistoryBatch _rowToHistoryBatch(
    Map<String, Object?> r,
    List<HistoryItem> items,
  ) {
    return HistoryBatch(
      id: r['id'] as String,
      sessionId: r['session_id'] as String,
      title: r['title'] as String,
      sourceKind: CleanupSourceKind.fromName(r['source_kind'] as String?),
      sourceLabel: (r['source_label'] as String?) ?? 'Cleanup',
      appliedAt: DateTime.fromMillisecondsSinceEpoch(
        (r['applied_at_ms'] as num).toInt(),
      ),
      reviewDurationMs: (r['review_duration_ms'] as num?)?.toInt() ?? 0,
      discardedCount: (r['discarded_count'] as num?)?.toInt() ?? 0,
      trashCount: (r['trash_count'] as num?)?.toInt() ?? 0,
      permanentCount: (r['permanent_count'] as num?)?.toInt() ?? 0,
      movedCount: (r['moved_count'] as num?)?.toInt() ?? 0,
      keptCount: (r['kept_count'] as num?)?.toInt() ?? 0,
      failedCount: (r['failed_count'] as num?)?.toInt() ?? 0,
      freedBytes: (r['freed_bytes'] as num?)?.toInt() ?? 0,
      movedBytes: (r['moved_bytes'] as num?)?.toInt() ?? 0,
      isDuplicateBatch: (r['is_duplicate_batch'] as int? ?? 0) == 1,
      sessionCompleted: (r['session_completed'] as int? ?? 0) == 1,
      items: items,
    );
  }

  HistoryItem _rowToHistoryItem(Map<String, Object?> r) {
    return HistoryItem(
      id: r['id'] as String,
      batchId: r['batch_id'] as String,
      fileName: r['file_name'] as String,
      category: (r['category'] as String?) ?? 'other',
      sizeBytes: (r['size_bytes'] as num?)?.toInt() ?? 0,
      parentFolder: (r['parent_folder'] as String?) ?? '',
      decision: DecisionType.fromName(r['decision'] as String),
      deletionMode: DeletionMode.fromName(r['deletion_mode'] as String?),
      destinationLabel: r['destination_label'] as String?,
      destinationUri: r['destination_uri'] as String?,
      destinationDisplayPath: r['destination_display_path'] as String?,
      succeeded: (r['outcome_status'] as String?) == 'succeeded',
      errorMessage: r['error_message'] as String?,
    );
  }

  LifetimeStatsSnapshot _rowToLifetimeStats(Map<String, Object?> r) {
    Set<String> decodeDays(Object? raw) {
      if (raw is! String || raw.isEmpty) return const {};
      try {
        final list = jsonDecode(raw) as List<dynamic>;
        return {for (final v in list) v.toString()};
      } catch (_) {
        return const {};
      }
    }

    Map<String, int> decodeCounts(Object? raw) {
      if (raw is! String || raw.isEmpty) return const {};
      try {
        final map = jsonDecode(raw) as Map<String, dynamic>;
        return {
          for (final e in map.entries) e.key: (e.value as num?)?.toInt() ?? 0,
        };
      } catch (_) {
        return const {};
      }
    }

    return LifetimeStatsSnapshot(
      freedBytes: (r['freed_bytes'] as num?)?.toInt() ?? 0,
      filesSorted: (r['files_sorted'] as num?)?.toInt() ?? 0,
      discardedCount: (r['discarded_count'] as num?)?.toInt() ?? 0,
      trashCount: (r['trash_count'] as num?)?.toInt() ?? 0,
      permanentCount: (r['permanent_count'] as num?)?.toInt() ?? 0,
      movedCount: (r['moved_count'] as num?)?.toInt() ?? 0,
      movedBytes: (r['moved_bytes'] as num?)?.toInt() ?? 0,
      keptCount: (r['kept_count'] as num?)?.toInt() ?? 0,
      sessionsCompleted: (r['sessions_completed'] as num?)?.toInt() ?? 0,
      duplicatesRemoved: (r['duplicates_removed'] as num?)?.toInt() ?? 0,
      duplicateBytesFreed: (r['duplicate_bytes_freed'] as num?)?.toInt() ?? 0,
      activeReviewMs: (r['active_review_ms'] as num?)?.toInt() ?? 0,
      activeDays: decodeDays(r['active_days_json']),
      categoryFreedBytes: decodeCounts(r['category_freed_json']),
      folderFreedBytes: decodeCounts(r['folder_freed_json']),
      destinationMoveCounts: decodeCounts(r['destination_counts_json']),
      monthlyFreedBytes: decodeCounts(r['monthly_freed_json']),
      monthlyFilesSorted: decodeCounts(r['monthly_files_json']),
    );
  }
}
