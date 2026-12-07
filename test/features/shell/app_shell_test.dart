import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/app.dart';
import 'package:whittle/data/demo_storage_gateway.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/state/whittle_app_state.dart';

void main() {
  testWidgets(
    'AppShell keeps Home permanent, opens/closes workspace tabs, hides tabs in Individual Review, and handles Back',
    (WidgetTester tester) async {
      late Directory tempDir;
      late WhittleDatabase db;
      late WhittleAppState appState;

      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('whittle_shell_');
        await tempDir.delete(recursive: true);
        final gateway = DemoStorageGateway(customRoot: tempDir);
        db = WhittleDatabase(inMemory: true);
        appState = WhittleAppState(database: db, gatewayOverride: gateway);
        await appState.initialize();
        await appState.completeOnboarding();
        await appState.libraryIndex.load();
        await db.saveSetting('coach_cards_seen', 'true');
      });

      Future<void> settle() async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 250));
      }

      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: WhittleApp(appState: appState),
        ),
      );
      await settle();

      // Home tab is permanent (no Close button for Home).
      const homeTabKey = ValueKey('workspace_tab_${WorkspaceTab.homeId}');
      expect(find.byKey(homeTabKey), findsOneWidget);
      expect(
        find.byKey(const ValueKey('close_tab_${WorkspaceTab.homeId}')),
        findsNothing,
      );

      // Open Group cleanup as a closable workspace tab.
      await tester.scrollUntilVisible(
        find.text('Group cleanup'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await settle();
      await tester.tap(find.text('Group cleanup'));
      await settle();
      final groupTab = appState.workspaceTabs.firstWhere(
        (t) => t.kind == WorkspaceTabKind.groupCleanup,
      );
      expect(
        find.byKey(ValueKey('workspace_tab_${groupTab.id}')),
        findsOneWidget,
      );
      expect(find.byKey(ValueKey('close_tab_${groupTab.id}')), findsOneWidget);

      // Android Back from Group cleanup tab root returns to Home tab.
      await tester.binding.handlePopRoute();
      await settle();
      expect(appState.activeWorkspaceTabId, WorkspaceTab.homeId);

      // Open a Review session as a closable Review tab.
      final files = await tester.runAsync(
        () => appState.gateway.listAllAccessibleFiles(),
      );
      final session = await tester.runAsync(
        () => appState.createSession(
          title: 'Quick Check',
          subtitle: '2 files',
          files: files!.take(2).toList(),
        ),
      );
      final reviewTab = appState.openWorkspaceTab(
        WorkspaceTabKind.review,
        sessionId: session!.id,
        title: 'Quick Check',
      );
      await settle();
      await settle();
      expect(
        find.byKey(ValueKey('workspace_tab_${reviewTab.id}')),
        findsOneWidget,
      );

      // Entering Individual Review hides the workspace tab bar when setting is true.
      await tester.tap(find.text('Individual'));
      await settle();
      expect(find.byKey(homeTabKey), findsNothing);

      // Disabling hideTabsInIndividualReview reveals the tab bar again.
      await tester.runAsync(
        () => appState.updateSettings(
          appState.settings.copyWith(hideTabsInIndividualReview: false),
        ),
      );
      await settle();
      expect(find.byKey(homeTabKey), findsOneWidget);

      // Closing the Review tab keeps the session persisted in SQLite.
      await tester.tap(find.byKey(ValueKey('close_tab_${reviewTab.id}')));
      await settle();
      expect(
        find.byKey(ValueKey('workspace_tab_${reviewTab.id}')),
        findsNothing,
      );
      final stillInDb = await tester.runAsync(() => db.loadSession(session.id));
      expect(stillInDb, isNotNull);

      // Closing the remaining Group cleanup tab lands back on Home.
      await tester.tap(find.byKey(ValueKey('close_tab_${groupTab.id}')));
      await settle();
      expect(appState.activeWorkspaceTabId, WorkspaceTab.homeId);

      // Disabling appWideTabs removes the app-wide workspace tab bar.
      await tester.runAsync(
        () => appState.updateSettings(
          appState.settings.copyWith(appWideTabs: false),
        ),
      );
      await settle();
      expect(find.byKey(homeTabKey), findsNothing);
      expect(find.text('Whittle'), findsOneWidget);

      semantics.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await db.close();
        try {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        } catch (_) {}
      });
    },
  );

  test('Saved workspace and folder tabs persist across restarts and fall back if a folder disappears', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'whittle_tabs_persist_',
    );
    await tempDir.delete(recursive: true);
    final dbDir = await Directory.systemTemp.createTemp('whittle_tabs_db_');
    final dbPath = '${dbDir.path}/tabs.db';

    try {
      final gateway1 = DemoStorageGateway(customRoot: tempDir);
      final db1 = WhittleDatabase(pathOverride: dbPath);
      final state1 = WhittleAppState(database: db1, gatewayOverride: gateway1);
      await state1.initialize();
      await state1.libraryIndex.settled;

      // Create a temporary folder and open it in a second folder tab.
      final disappearingDir = await Directory('${tempDir.path}/TempFolder')
          .create();
      state1.openWorkspaceTab(WorkspaceTabKind.groupCleanup);
      state1.openWorkspaceTab(
        WorkspaceTabKind.folder,
        folderUri: disappearingDir.path,
        folderTitle: 'TempFolder',
        folderDisplayPath: 'Demo Storage/TempFolder',
        forceNewFolder: true,
      );
      // Wait for async persistence write to settle.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await state1.libraryIndex.settled;
      await db1.close();

      // Remove the folder before next launch to test missing-folder fallback.
      await disappearingDir.delete(recursive: true);

      final gateway2 = DemoStorageGateway(customRoot: tempDir);
      final db2 = WhittleDatabase(pathOverride: dbPath);
      final state2 = WhittleAppState(database: db2, gatewayOverride: gateway2);
      await state2.initialize();
      await state2.libraryIndex.settled;

      expect(state2.workspaceTabs.map((t) => t.kind).toList(), [
        WorkspaceTabKind.home,
        WorkspaceTabKind.groupCleanup,
        WorkspaceTabKind.folder,
      ]);
      // Missing folder fell back cleanly to Demo Storage root!
      final restoredFolderTab = state2.folderTabById(
        state2.workspaceTabs.last.folderTabId,
      );
      expect(restoredFolderTab, isNotNull);
      expect(restoredFolderTab!.currentUri, gateway2.internalStorageRoot);
      expect(restoredFolderTab.title, 'Demo Storage');

      await state2.libraryIndex.settled;
      await db2.close();
    } finally {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
      if (await dbDir.exists()) await dbDir.delete(recursive: true);
    }
  });
}
