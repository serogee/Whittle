import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../support/local_storage_gateway.dart';

import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/state/whittle_app_state.dart';

void main() {
  late Directory dir;
  late WhittleAppState state;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('whittle_tabs_');
    await dir.delete(recursive: true);
    state = WhittleAppState(
      database: WhittleDatabase(inMemory: true),
      gatewayOverride: LocalTestStorageGateway(customRoot: dir),
    );
    await state.initialize();
  });

  tearDown(() async {
    // initialize() starts a background scan of [dir]; let it finish.
    await state.libraryIndex.settled;
    await state.db.close();
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test(
    'closing a tab left of the active one keeps the same tab active',
    () async {
      final root = state.folderTabs.first;
      state.openNewFolderTab(
        uri: root.currentUri,
        title: 'B',
        displayPath: 'B',
      );
      state.openNewFolderTab(
        uri: root.currentUri,
        title: 'C',
        displayPath: 'C',
      );
      expect(state.activeTab!.title, 'C');

      state.closeTab(0);
      expect(state.activeTab!.title, 'C');
    },
  );

  test('a slow older folder load cannot overwrite a newer one', () async {
    final tab = state.folderTabs.first;
    final older = state.loadTabEntries(0);
    tab.loadGeneration++; // simulate a newer navigation starting
    await older;
    expect(tab.isLoading, isTrue, reason: 'stale load must not settle the tab');
  });
}
