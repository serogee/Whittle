import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/features/files/files_screen.dart';
import 'package:whittle/features/settings/quick_move_screen.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../support/local_storage_gateway.dart';
import '../support/temp_dir.dart';
import '../support/unmount.dart';

/// Sheets that ask for a name, from the screens that use them. A test fails on
/// any error that is thrown while its sheet closes.
void main() {
  late Directory tempDir;
  late WhittleDatabase db;
  late WhittleAppState appState;
  late String folder;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> start(
    WidgetTester tester,
    Widget screen, {
    bool reduceMotion = false,
  }) async {
    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('whittle_name_');
      await tempDir.delete(recursive: true);
      final gateway = LocalTestStorageGateway(customRoot: tempDir);
      db = WhittleDatabase(inMemory: true);
      appState = WhittleAppState(database: db, gatewayOverride: gateway);
      await appState.initialize();
      await appState.libraryIndex.settled;
      folder = p.join(tempDir.path, 'Trip');
      await Directory(folder).create(recursive: true);
      await File(p.join(folder, 'a.txt')).writeAsString('a');
      appState.openNewFolderTab(
        uri: folder,
        title: 'Trip',
        displayPath: 'Trip',
      );
    });
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(
          size: const Size(400, 900),
          disableAnimations: reduceMotion,
        ),
        child: WhittleScope(
          state: appState,
          child: MaterialApp(theme: WTheme.light(), home: screen),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> save(WidgetTester tester) async {
    tester
        .widget<WButton>(
          find.byWidgetPredicate((w) => w is WButton && w.label == 'Save'),
        )
        .onPressed!();
    await settle(tester);
    expect(find.text('Save'), findsNothing);
  }

  Future<void> close(WidgetTester tester) async {
    var settled = false;
    appState.libraryIndex.settled.then((_) => settled = true);
    for (var i = 0; i < 10 && !settled; i++) {
      await settle(tester);
    }
    await unmountApp(tester);
    await tester.runAsync(() async {
      await db.close();
      await deleteTempDir(tempDir);
    });
  }

  for (final reduceMotion in [false, true]) {
    testWidgets('a file is renamed, reduced motion: $reduceMotion', (
      tester,
    ) async {
      await start(tester, const FilesScreen(), reduceMotion: reduceMotion);
      await tester.longPress(find.text('a.txt'));
      await settle(tester);
      await tester.tap(find.byTooltip('Rename'));
      await settle(tester);
      final field = find.byType(TextField);
      expect(tester.widget<TextField>(field).controller!.text, 'a.txt');
      await tester.enterText(field, ' b.txt ');
      await save(tester);
      // The list is read again after the rename.
      for (var i = 0; i < 8 && find.text('b.txt').evaluate().isEmpty; i++) {
        await settle(tester);
      }
      expect(find.text('b.txt'), findsOneWidget);
      expect(find.text('a.txt'), findsNothing);
      await close(tester);
    });
  }

  testWidgets('a Quick Move preset gets its name, or none', (tester) async {
    await start(tester, const QuickMoveScreen());
    final before = appState.quickMovePresets.length;

    await tester.tap(find.text('New preset'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'Trips');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester);
    expect(appState.quickMovePresets.map((p) => p.name), contains('Trips'));

    // A blank name counts as none.
    await tester.tap(find.text('New preset'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), '  ');
    await save(tester);
    expect(appState.quickMovePresets, hasLength(before + 1));
    await close(tester);
  });
}
