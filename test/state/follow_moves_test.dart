import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:whittle/data/storage_gateway.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../support/scripted_gateway.dart';
import '../support/temp_dir.dart';

/// Files that Whittle renames or moves keep their marks, Keeps and place in
/// the library.
void main() {
  late Directory tempDir;
  late WhittleDatabase db;
  late WhittleAppState appState;
  late ScriptedGateway gateway;
  late List<FileEntry> files;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('whittle_follow_');
    await tempDir.delete(recursive: true);
    gateway = ScriptedGateway(customRoot: tempDir);
    db = WhittleDatabase(inMemory: true);
    appState = WhittleAppState(database: db, gatewayOverride: gateway);
    await appState.initialize();
    await appState.libraryIndex.settled;
    files = (await db.libraryFiles())
        .where((f) => p.dirname(f.uri) != tempDir.path)
        .toList();
  });

  tearDown(() async {
    await appState.libraryIndex.settled;
    await db.close();
    await deleteTempDir(tempDir);
  });

  Future<CleanupSession> discarded(
    List<FileEntry> files, {
    Map<String, List<FileEntry>> copies = const {},
  }) async {
    var s = await appState.createSession(
      title: 'Camera',
      subtitle: '',
      files: files,
      copies: copies,
    );
    for (final i in s.items) {
      s = await appState.sessionEngine.updatePendingDecisionFromFinalReview(
        session: s,
        itemId: i.itemId,
        newDecision: DecisionType.discard,
      );
    }
    return s;
  }

  /// Renames or moves [file] the way Files does.
  Future<String> rename(FileEntry file, String name) async {
    final res = await gateway.renameEntry(file, name);
    await appState.followMoves({
      file: (uri: res.resultUri, name: res.resultName),
    }, folder: p.dirname(file.uri));
    return res.resultUri!;
  }

  Future<String> move(FileEntry file) async {
    final dest = await Directory(p.join(tempDir.path, 'Sorted')).create();
    final res = await gateway.moveEntry(file, dest.path);
    await appState.followMoves(
      {file: (uri: res.resultUri, name: res.resultName)},
      folder: dest.path,
      movedTo: 'Sorted',
    );
    return res.resultUri!;
  }

  /// A cleanup that moves [file] to [dest] when it is applied.
  Future<CleanupSession> moving(FileEntry file, Directory dest) async {
    final s = await appState.createSession(
      title: 'Mover',
      subtitle: '',
      files: [file],
    );
    return appState.sessionEngine.updatePendingDecisionFromFinalReview(
      session: s,
      itemId: s.items.single.itemId,
      newDecision: DecisionType.move,
      movePreset: QuickMoveFolder(
        id: 'f',
        label: 'Sorted',
        uri: dest.path,
        displayPath: 'Sorted',
      ),
    );
  }

  test('a mark follows a renamed and a moved file', () async {
    final s = await discarded([files[0], files[1]]);
    final renamed = await rename(files[0], 'new_${files[0].name}');
    final moved = await move(files[1]);

    final items = (await db.loadSession(s.id))!.items;
    expect([for (final i in items) i.file.uri], [renamed, moved]);
    expect(items[0].file.name, 'new_${files[0].name}');
    expect(items.every((i) => i.decision == DecisionType.discard), isTrue);

    // Nothing needs a look: the files are where the cleanup says they are.
    final checked = await appState.sessionEngine.reconcileOnResume(
      (await db.loadSession(s.id))!,
    );
    expect(
      checked.items.every((i) => i.executionStatus == ExecutionStatus.pending),
      isTrue,
    );
  });

  test('a Keep follows, and the file does not count as new', () async {
    await db.markFilesAppliedReviewed([files[0], files[1]]);
    final renamed = await rename(files[0], 'kept_${files[0].name}');
    final moved = await move(files[1]);
    await appState.libraryIndex.settled;

    final indexed = await db.libraryFilesByUri([
      files[0].uri,
      files[1].uri,
      renamed,
      moved,
    ]);
    expect(indexed.keys.toSet(), {renamed, moved});
    final reviews = await db.loadLibraryReviews();
    expect(indexed.values.every(reviews.isKept), isTrue);
  });

  test('a mark follows in a large cleanup', () async {
    final s = await appState.createSession(
      title: 'Large',
      subtitle: '',
      files: [
        files[0],
        for (var i = 0; i < 300; i++)
          files[1].copyWith(
            id: 'x$i',
            uri: '${files[1].uri}.$i',
            physicalKey: 'primary/x/$i.jpg:1',
          ),
      ],
    );
    final renamed = await rename(files[0], 'new_${files[0].name}');
    final items = (await db.loadSession(s.id))!.items;
    expect(items.first.file.uri, renamed);
    expect(items, hasLength(301));
  });

  test('marks follow when many files move at once', () async {
    FileEntry at(String folder, int i) => files[0].copyWith(
      id: '$folder$i',
      uri: '/$folder/$i.jpg',
      physicalKey: 'primary/$folder/$i.jpg:1',
    );
    final s = await appState.createSession(
      title: 'Large',
      subtitle: '',
      files: [for (var i = 0; i < 700; i++) at('old', i)],
    );
    await db.followFiles([
      for (var i = 0; i < 650; i++) (from: at('old', i), to: at('new', i)),
    ], resolve: (_, move) async => move.to);
    final items = (await db.loadSession(s.id))!.items;
    expect(
      [for (final i in items) i.file.uri],
      [for (var i = 0; i < 700; i++) '/${i < 650 ? 'new' : 'old'}/$i.jpg'],
    );
  });

  test('the saved copy of a duplicate follows', () async {
    final s = await discarded(
      [files[0]],
      copies: {
        files[0].uri: [files[1]],
      },
    );
    final moved = await move(files[1]);
    final item = (await db.loadSession(s.id))!.items.single;
    expect(item.file.uri, files[0].uri);
    expect(item.copies.single.uri, moved);
  });

  test('files in a renamed folder follow', () async {
    final s = await discarded([files[0]]);
    final old = Directory(p.dirname(files[0].uri));
    final folder = (await gateway.listDirectory(
      p.dirname(old.path),
      recursive: false,
      excludeProtected: false,
    )).firstWhere((e) => e.isDirectory && e.name == p.basename(old.path));
    final renamed = await rename(folder, 'Renamed');
    final item = (await db.loadSession(s.id))!.items.single;
    expect(item.file.uri, p.join(renamed, files[0].name));
    expect(await File(item.file.uri).exists(), isTrue);
  });

  test('an edited file still asks for a look after a rename', () async {
    final s = await discarded([files[0]]);
    final onDisk = File(files[0].uri);
    await onDisk.writeAsString('edited in another app');
    await onDisk.setLastModified(DateTime.now().add(const Duration(hours: 1)));
    final listed = (await gateway.listDirectory(
      p.dirname(files[0].uri),
      recursive: false,
      excludeProtected: false,
    )).firstWhere((f) => f.uri == files[0].uri);
    final renamed = await rename(listed, 'new_${files[0].name}');

    final checked = await appState.sessionEngine.reconcileOnResume(
      (await db.loadSession(s.id))!,
    );
    expect(checked.items.single.file.uri, renamed);
    expect(checked.items.single.executionStatus, ExecutionStatus.changed);
  });

  test('a mark never follows to another file', () async {
    final s = await discarded([files[0]]);
    final other = File(
      p.join(p.dirname(files[0].uri), 'other${p.extension(files[0].name)}'),
    );
    await other.writeAsString('not the same file');
    for (final (uri, name) in [
      (other.path, p.basename(other.path)),
      (null, p.basename(other.path)),
      ('content://elsewhere', null),
    ]) {
      await appState.followMoves({
        files[0]: (uri: uri, name: name),
      }, folder: p.dirname(files[0].uri));
      final item = (await db.loadSession(s.id))!.items.single;
      expect(item.file.uri, files[0].uri);
    }
  });

  test('a file that Android still knows keeps its own record', () async {
    final inLibrary = files[0].copyWith(
      id: 'content://media/external/images/media/7',
      uri: 'content://media/external/images/media/7',
      sourceType: FileSourceType.mediaStore,
    );
    final s = await discarded([inLibrary]);
    gateway.identityOverride[inLibrary.name] = IdentityState.verified;
    await rename(files[0], 'new_${files[0].name}');
    final item = (await db.loadSession(s.id))!.items.single;
    expect(item.file.uri, inLibrary.uri);
    expect(item.file.name, 'new_${files[0].name}');
    expect(item.file.isTrashSupported, isTrue);
  });

  test('a skipped move tells nobody to follow', () async {
    final dest = await Directory(p.join(tempDir.path, 'Sorted')).create();
    await File(p.join(dest.path, files[0].name)).writeAsString('in the way');
    final mover = await moving(files[0], dest);
    await db.updateItemExecution(
      itemId: mover.items.single.itemId,
      status: ExecutionStatus.pending,
      conflictResolution: 'skip',
    );
    final result = await appState.sessionEngine.applyChanges(
      session: (await db.loadSession(mover.id))!,
      deletionPreference: DeletionPreference.trashWhenAvailable,
      confirmedPermanentFallbackIds: const {},
    );
    expect(result.summary.outcomes.single.status, ExecutionStatus.succeeded);
    expect(result.summary.outcomes.single.movedTo, isNull);
  });

  /// Applies [s] the way the final check does.
  Future<void> applyAll(CleanupSession s) async {
    final result = await appState.sessionEngine.applyChanges(
      session: s,
      deletionPreference: DeletionPreference.trashWhenAvailable,
      confirmedPermanentFallbackIds: const {},
    );
    await appState.afterApply(
      result.session,
      outcomes: result.summary.outcomes,
    );
  }

  Future<Directory> sorted() =>
      Directory(p.join(tempDir.path, 'Sorted')).create();

  test('a mark knows that its file was moved, until it is set again', () async {
    final s = await discarded([files[0], files[1], files[2]]);
    Future<List<String?>> movedTo() async => [
      for (final i in (await db.loadSession(s.id))!.items) i.movedTo,
    ];
    await rename(files[0], 'new_${files[0].name}');
    await move(files[1]);
    await move(files[2]);
    // A renamed file is still where it was.
    expect(await movedTo(), [null, 'Sorted', 'Sorted']);

    final again = await appState.sessionEngine
        .updatePendingDecisionFromFinalReview(
          session: (await db.loadSession(s.id))!,
          itemId: s.items[1].itemId,
          newDecision: DecisionType.discard,
        );
    expect(again.items[1].movedAt, isNull);
    expect(await movedTo(), [null, null, 'Sorted']);
  });

  test('a file that a cleanup moved stays in the library', () async {
    final taken = DateTime(2020, 5, 17, 12);
    await (await db.database).update(
      'library_files',
      {'file_json': jsonEncode(files[0].copyWith(takenAt: taken).toJson())},
      where: 'uri = ?',
      whereArgs: [files[0].uri],
    );
    final dest = await sorted();
    await applyAll(await moving(files[0], dest));
    await appState.libraryIndex.settled;

    final now = p.join(dest.path, files[0].name);
    final found = await db.libraryFilesByUri([files[0].uri, now]);
    expect(found.keys, [now]);
    // The folder does not say when a photo was taken. It stays in its month.
    expect(found[now]!.takenAt, taken);
  });

  test(
    'a file that a cleanup moved counts as reviewed until it is edited',
    () async {
      final dest = await sorted();
      await applyAll(await moving(files[0], dest));
      final inFiles = await move(files[1]);
      await appState.libraryIndex.refresh();

      final now = p.join(dest.path, files[0].name);
      Future<List<bool>> reviewed() async {
        final found = await db.libraryFilesByUri([now, inFiles]);
        final reviews = await db.loadLibraryReviews();
        return [reviews.isKept(found[now]!), reviews.isKept(found[inFiles]!)];
      }

      // Moving a file in Files does not say that it was looked at.
      expect(await reviewed(), [true, false]);

      await File(now).writeAsString('edited later');
      await File(now)
          .setLastModified(DateTime.now().add(const Duration(minutes: 1)));
      await appState.libraryIndex.refresh();
      expect(await reviewed(), [false, false]);
    },
  );

  test('a file that was just given a new date counts as reviewed', () async {
    final dated = files[0].copyWith(
      modifiedAt: DateTime.now().add(const Duration(hours: 1)),
    );
    await db.markFilesAppliedReviewed([dated]);
    expect(await db.keptTimes([dated]), hasLength(1));
  });

  test('a moved file that was not found leaves the library', () async {
    final s = await moving(files[0], await sorted());
    final result = await appState.sessionEngine.applyChanges(
      session: s,
      deletionPreference: DeletionPreference.trashWhenAvailable,
      confirmedPermanentFallbackIds: const {},
    );
    await File(p.join(tempDir.path, 'Sorted', files[0].name)).delete();
    await appState.afterApply(
      result.session,
      outcomes: result.summary.outcomes,
    );
    await appState.libraryIndex.settled;
    expect(await db.libraryFilesByUri([files[0].uri]), isEmpty);
  });

  test('a new file in the old place of a move stays listed', () async {
    var s = await moving(files[0], await sorted());
    await applyAll(s);
    await appState.libraryIndex.settled;
    await File(files[0].uri).writeAsString('another file');
    await appState.libraryIndex.refresh();
    expect(await db.libraryFilesByUri([files[0].uri]), hasLength(1));

    // Anything else applied in the same cleanup is not about that file.
    await db.addFilesToSession(s.id, [files[1]]);
    s = (await db.loadSession(s.id))!;
    await applyAll(
      await appState.sessionEngine.updatePendingDecisionFromFinalReview(
        session: s,
        itemId: s.items.last.itemId,
        newDecision: DecisionType.keep,
      ),
    );
    await appState.libraryIndex.settled;
    expect(await db.libraryFilesByUri([files[0].uri]), hasLength(1));
  });

  test('folder tabs do not list files that a cleanup removed', () async {
    final tab = appState.openNewFolderTab(
      uri: p.dirname(files[0].uri),
      title: 'Folder',
      displayPath: 'Folder',
      loadImmediately: false,
      persist: false,
    );
    await appState.loadTabEntries(appState.folderTabs.indexOf(tab));
    final before = tab.entries.length;
    expect(tab.entries.map((e) => e.uri), contains(files[0].uri));
    tab.selectedUris.add(files[0].uri);

    final kept = tab.entries.firstWhere((e) => e.uri != files[0].uri);
    var s = await appState.createSession(
      title: 'Keeps',
      subtitle: '',
      files: [kept],
    );
    s = await appState.sessionEngine.updatePendingDecisionFromFinalReview(
      session: s,
      itemId: s.items.single.itemId,
      newDecision: DecisionType.keep,
    );
    await applyAll(s);
    expect(tab.needsReload, isFalse, reason: 'nothing is gone');

    await applyAll(await discarded([files[0]]));
    expect(tab.entries, hasLength(before - 1));
    expect(tab.entries.map((e) => e.uri), isNot(contains(files[0].uri)));
    expect(tab.selectedUris, isEmpty);
    expect(tab.needsReload, isTrue);
  });

  test('a move that a cleanup applies is done in the others', () async {
    final marked = await discarded([files[0]]);
    final undecided = await appState.createSession(
      title: 'Other',
      subtitle: '',
      files: [files[0], files[1]],
    );
    await applyAll(await moving(files[0], await sorted()));

    // It had nothing else to do.
    expect(await db.loadSession(marked.id), isNull);
    final items = (await db.loadSession(undecided.id))!.items;
    expect([for (final i in items) i.applied], [true, false]);
    expect(items.first.decision, DecisionType.move);
    expect(items.first.destinationLabel, 'Sorted');
  });

  test('a moved file opens from its new place and can be discarded', () async {
    final other = await appState.createSession(
      title: 'Other',
      subtitle: '',
      files: [files[0], files[1]],
    );
    final dest = await sorted();
    await applyAll(await moving(files[0], dest));
    final now = p.join(dest.path, files[0].name);
    var item = (await db.loadSession(other.id))!.items.first;
    expect(item.canMarkAgain, isTrue);
    expect(item.file.uri, now);
    expect(item.movedAt, isNull, reason: 'it has no mark to ask about');

    final session = await appState.sessionEngine
        .updatePendingDecisionFromFinalReview(
          session: (await db.loadSession(other.id))!,
          itemId: item.itemId,
          newDecision: DecisionType.discard,
        );
    // Undo puts back where it was moved to.
    await appState.sessionEngine.undo(session);
    item = (await db.loadSession(other.id))!.items.first;
    expect(item.applied, isTrue);
    expect(item.destinationLabel, 'Sorted');
  });
}
