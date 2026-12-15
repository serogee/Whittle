import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:whittle/data/storage_gateway.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/features/files/files_screen.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../../support/scripted_gateway.dart';
import '../../support/temp_dir.dart';
import '../../support/unmount.dart';

class _RenameFailsGateway extends ScriptedGateway {
  _RenameFailsGateway({required super.customRoot});

  @override
  Future<FileOperationResult> renameEntry(FileEntry entry, String newName) =>
      throw PlatformException(code: 'WHITTLE_IO');
}

/// Moving, copying and renaming from Files, where Android needs a word from
/// the user or refuses outright.
void main() {
  late Directory tempDir;
  late WhittleDatabase db;
  late WhittleAppState appState;
  late ScriptedGateway gateway;

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> waitFor(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 60 && finder.evaluate().isEmpty; i++) {
      await settle(tester);
    }
    expect(finder, findsWidgets);
  }

  Future<void> waitUntil(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 80 && !done(); i++) {
      await settle(tester);
    }
    expect(done(), isTrue);
  }

  /// Opens Files in Documents with Reading_Notes.md selected.
  Future<String> open(
    WidgetTester tester, {
    ScriptedGateway Function(Directory root)? make,
  }) async {
    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('whittle_move_');
      await tempDir.delete(recursive: true);
      gateway = (make ?? (r) => ScriptedGateway(customRoot: r))(tempDir);
      db = WhittleDatabase(inMemory: true);
      appState = WhittleAppState(database: db, gatewayOverride: gateway);
      await appState.initialize();
      await appState.libraryIndex.settled;
    });
    await tester.pumpWidget(
      WhittleScope(
        state: appState,
        child: MaterialApp(
          theme: WTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: const FilesScreen(),
        ),
      ),
    );
    await settle(tester);
    final docs = p.join(gateway.rootPath, 'Documents');
    await tester.runAsync(
      () => appState.navigateTabInto(
        appState.activeTabIndex,
        uri: docs,
        title: 'Documents',
        displayPath: 'Documents',
      ),
    );
    await waitFor(tester, find.text('Reading_Notes.md'));
    final file = p.join(docs, 'Reading_Notes.md');
    appState.toggleTabSelection(appState.activeTabIndex, file);
    await settle(tester);
    return file;
  }

  /// Picks [label] in the open sheet through its callback: sheet entrances
  /// never tick under the test clock.
  Future<void> pick(WidgetTester tester, String label) async {
    final row = find.byWidgetPredicate(
      (w) => w is WListRow && w.title == label,
    );
    await waitFor(tester, row);
    tester.widget<WListRow>(row.last).onTap!();
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    var settled = false;
    appState.libraryIndex.settled.then((_) => settled = true);
    for (var i = 0; i < 40 && !settled; i++) {
      await settle(tester);
    }
    await unmountApp(tester);
    await tester.runAsync(() async {
      await db.close();
      await deleteTempDir(tempDir);
    });
  }

  testWidgets('a media move removes the original once Android agrees', (
    tester,
  ) async {
    final file = await open(tester);
    gateway.mediaBatchMode = true;

    await tester.tap(find.byTooltip('Move'));
    await settle(tester);
    await pick(tester, 'Archive');
    await waitUntil(tester, () => !File(file).existsSync());

    expect(gateway.batchCalls, ['delete:1']);
    final copy = p.join(gateway.rootPath, 'Archive', 'Reading_Notes.md');
    await tester.runAsync(() async {
      expect(await File(file).exists(), isFalse);
      expect(await File(copy).exists(), isTrue);
    });
    await close(tester);
  });

  testWidgets('a media move Android refuses leaves no copy behind', (
    tester,
  ) async {
    final file = await open(tester);
    gateway
      ..mediaBatchMode = true
      ..consentGiven = false;

    await tester.tap(find.byTooltip('Move'));
    await settle(tester);
    final copy = p.join(gateway.rootPath, 'Archive', 'Reading_Notes.md');
    await pick(tester, 'Archive');
    await waitUntil(tester, () => gateway.batchCalls.isNotEmpty);
    await waitUntil(tester, () => !File(copy).existsSync());

    await tester.runAsync(() async {
      expect(await File(file).exists(), isTrue);
      expect(await File(copy).exists(), isFalse);
    });
    await close(tester);
  });

  testWidgets('a rename Android refuses says so', (tester) async {
    final file = await open(
      tester,
      make: (r) => _RenameFailsGateway(customRoot: r),
    );

    await tester.tap(find.byTooltip('Rename'));
    await settle(tester);
    final field = find.byType(TextField);
    await waitFor(tester, field);
    await tester.enterText(field.last, 'Syllabus.pdf');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    await waitFor(tester, find.text("Android couldn't do that here."));

    await tester.runAsync(() async {
      expect(await File(file).exists(), isTrue);
    });
    await close(tester);
  });
}
