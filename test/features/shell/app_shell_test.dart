import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/app.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/state/whittle_app_state.dart';
import 'package:whittle/widgets/tab_visibility.dart';

import '../../support/local_storage_gateway.dart';
import '../../support/unmount.dart';

void main() {
  testWidgets(
    'AppShell uses single working tab with per-tab backStack, hides Review tabs across sheets, and supports Sidebar vs Tab-bar Home',
    (WidgetTester tester) async {
      late Directory tempDir;
      late WhittleDatabase db;
      late WhittleAppState appState;

      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('whittle_shell_');
        await tempDir.delete(recursive: true);
        final gateway = LocalTestStorageGateway(customRoot: tempDir);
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

      // Open Group cleanup as the first working tab.
      await tester.scrollUntilVisible(
        find.text('Group cleanup'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await settle();
      await tester.tap(find.text('Group cleanup'));
      await settle();
      expect(appState.workspaceTabs.length, 2);
      final workingTabId = appState.activeWorkspaceTabId;
      expect(appState.activeWorkspaceTab.kind, WorkspaceTabKind.groupCleanup);
      expect(
        find.byKey(ValueKey('workspace_tab_$workingTabId')),
        findsOneWidget,
      );
      final closeFinder = find.byKey(ValueKey('close_tab_$workingTabId'));
      expect(closeFinder, findsOneWidget);
      final closeSize = tester.getSize(closeFinder);
      expect(closeSize.width, greaterThanOrEqualTo(48.0));
      expect(closeSize.height, greaterThanOrEqualTo(48.0));

      // Inactive Home tab is paused via TickerMode and AppTabVisibility.
      final homeTicker = tester.widget<TickerMode>(
        find.byKey(const ValueKey(WorkspaceTab.homeId), skipOffstage: false),
      );
      final workingTicker = tester.widget<TickerMode>(
        find.byKey(ValueKey(workingTabId), skipOffstage: false),
      );
      expect(homeTicker.enabled, isFalse);
      expect(workingTicker.enabled, isTrue);
      final visWidgets = tester
          .widgetList<AppTabVisibility>(
            find.byType(AppTabVisibility, skipOffstage: false),
          )
          .toList();
      expect(visWidgets.map((w) => w.isActive).toList(), [false, true]);

      // Opening a Review session while Group cleanup is active overwrites the
      // working tab in place and pushes Group cleanup onto its backStack.
      final files = await tester.runAsync(
        () => appState.gateway.listAllAccessibleFiles(),
      );
      final imageFiles = files!
          .where((f) => f.previewCapability == PreviewCapability.image)
          .take(2)
          .toList();
      final session = await tester.runAsync(
        () => appState.createSession(
          title: 'Quick Check',
          subtitle: '2 files',
          files: imageFiles,
        ),
      );
      appState.openWorkspaceTab(
        WorkspaceTabKind.review,
        sessionId: session!.id,
        title: 'Quick Check',
      );
      for (var i = 0; i < 20 && find.text('Grid').evaluate().isEmpty; i++) {
        await settle();
      }

      // Still 1 working tab (Home + overwritten tab), with Group cleanup on backStack.
      expect(appState.workspaceTabs.length, 2);
      expect(appState.activeWorkspaceTabId, workingTabId);
      expect(appState.activeWorkspaceTab.kind, WorkspaceTabKind.review);
      expect(appState.activeWorkspaceTab.backStack.length, 1);
      expect(
        appState.activeWorkspaceTab.backStack.last.kind,
        WorkspaceTabKind.groupCleanup,
      );

      // Workspace tab bar is hidden in BOTH Individual (default) and Grid modes.
      expect(find.byKey(homeTabKey), findsNothing);
      await tester.tap(find.text('Grid'));
      await settle();
      expect(find.byKey(homeTabKey), findsNothing);
      await tester.tap(find.text('Individual'));
      await settle();
      await settle();
      expect(find.byKey(homeTabKey), findsNothing);

      // Opening the File Info bottom sheet (PopupRoute) must NOT re-show tabs.
      final stripFinder = find.text('1/2');
      expect(stripFinder, findsOneWidget);
      await tester.tap(stripFinder);
      await settle();
      expect(find.text('Changed'), findsOneWidget);
      expect(find.byKey(homeTabKey), findsNothing);
      await tester.binding.handlePopRoute();
      await settle();
      expect(find.byKey(homeTabKey), findsNothing);

      // Open full-screen preview on root navigator and close it; tabs stay hidden.
      for (
        var i = 0;
        i < 6 && find.byTooltip('Full screen').evaluate().isEmpty;
        i++
      ) {
        await settle();
      }
      await tester.tap(find.byTooltip('Full screen'));
      await settle();
      await settle();
      expect(find.byTooltip('Close full screen'), findsOneWidget);
      expect(find.byKey(homeTabKey), findsNothing);
      await tester.tap(find.byTooltip('Close full screen'));
      await settle();
      await settle();
      expect(find.byKey(homeTabKey), findsNothing);

      // Back from Review pops Group cleanup from backStack (session stays saved).
      await tester.tap(find.byTooltip('Save and exit'));
      await settle();
      expect(appState.activeWorkspaceTab.kind, WorkspaceTabKind.groupCleanup);
      expect(appState.activeWorkspaceTab.backStack, isEmpty);
      expect(find.byKey(homeTabKey), findsOneWidget);

      // Back from Group cleanup (empty backStack) closes the tab and goes Home.
      await tester.binding.handlePopRoute();
      await settle();
      expect(appState.activeWorkspaceTabId, WorkspaceTab.homeId);
      expect(appState.workspaceTabs.length, 1);

      // Starting a session from Home -> Back closes the Review tab and keeps
      // the session saved in SQLite.
      await tester.drag(find.byType(ListView).first, const Offset(0, 500));
      await settle();
      await tester.tap(find.text('Screenshots'));
      for (
        var i = 0;
        i < 30 && appState.activeWorkspaceTab.kind != WorkspaceTabKind.review;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(appState.activeWorkspaceTab.kind, WorkspaceTabKind.review);
      expect(appState.activeWorkspaceTab.backStack, isEmpty);
      for (
        var i = 0;
        i < 20 && find.byTooltip('Save and exit').evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.tap(find.byTooltip('Save and exit'));
      await settle();
      expect(appState.activeWorkspaceTabId, WorkspaceTab.homeId);
      expect(appState.workspaceTabs.length, 1);
      expect(appState.sessions.any((s) => s.title == 'Screenshots'), isTrue);

      // Sidebar navigation overwrites current tab; Tab bar Home keeps tab open;
      // Sidebar Home closes the current tab.
      appState.openWorkspaceTab(WorkspaceTabKind.statistics);
      await settle();
      expect(appState.workspaceTabs.length, 2);
      expect(appState.activeWorkspaceTab.kind, WorkspaceTabKind.statistics);

      final drawerBtn = find.byTooltip('Navigation menu');
      await tester.tap(drawerBtn.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('New folder tab'), findsNothing);
      expect(find.text('Duplicate files'), findsOneWidget);
      await tester.tap(find.text('Duplicate files'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await settle();
      expect(appState.workspaceTabs.length, 2);
      expect(appState.activeWorkspaceTab.kind, WorkspaceTabKind.duplicates);

      // Tapping pinned Home icon in tab bar keeps the tab open.
      await tester.tap(find.byKey(homeTabKey));
      await settle();
      expect(appState.activeWorkspaceTabId, WorkspaceTab.homeId);
      expect(appState.workspaceTabs.length, 2);

      // Re-select the tab, then choose Home in the sidebar -> closes the tab.
      appState.selectWorkspaceTab(appState.workspaceTabs.last.id);
      await settle();
      await tester.tap(find.byTooltip('Navigation menu').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Home'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await settle();
      expect(appState.activeWorkspaceTabId, WorkspaceTab.homeId);
      expect(appState.workspaceTabs.length, 1);

      // Finishing a Review tab cleanly pops backStack or closes the tab.
      appState.openWorkspaceTab(WorkspaceTabKind.groupCleanup);
      appState.openWorkspaceTab(
        WorkspaceTabKind.review,
        sessionId: session.id,
        title: 'Quick Check',
      );
      await settle();
      await tester.runAsync(() => appState.finishSession(session.id));
      await settle();
      expect(appState.hasOpenReviewTab(session.id), isFalse);
      expect(appState.activeWorkspaceTab.kind, WorkspaceTabKind.groupCleanup);

      // Explicit multi-tab creation via the right-hand tab menu still works,
      // along with Clone, Close left, Close right, and Close other tabs.
      final menuFinder = find.byKey(const ValueKey('workspace_tab_menu'));
      expect(menuFinder, findsOneWidget);
      await tester.tap(menuFinder);
      await settle();
      final newFolderRow = find.ancestor(
        of: find.text('New folder tab'),
        matching: find.byType(WListRow),
      );
      tester.widget<WListRow>(newFolderRow.first).onTap?.call();
      await settle();
      expect(appState.workspaceTabs.length, 3);

      await tester.tap(menuFinder);
      await settle();
      final cloneRow = find.ancestor(
        of: find.text('Clone current folder tab'),
        matching: find.byType(WListRow),
      );
      tester.widget<WListRow>(cloneRow.first).onTap?.call();
      await settle();
      expect(appState.workspaceTabs.length, 4);

      // Select the first folder tab (index 2: [Home, Group, Folder1, Folder2]).
      appState.selectWorkspaceTab(appState.workspaceTabs[2].id);
      await settle();
      await tester.tap(menuFinder);
      await settle();
      final closeRightRow = find.ancestor(
        of: find.text('Close right tabs'),
        matching: find.byType(WListRow),
      );
      tester.widget<WListRow>(closeRightRow.first).onTap?.call();
      await settle();
      expect(appState.workspaceTabs.length, 3);

      await tester.tap(menuFinder);
      await settle();
      final closeLeftRow = find.ancestor(
        of: find.text('Close left tabs'),
        matching: find.byType(WListRow),
      );
      tester.widget<WListRow>(closeLeftRow.first).onTap?.call();
      await settle();
      expect(appState.workspaceTabs.length, 2);

      // Disabling hideTabsInIndividualReview reveals the tab bar on Review.
      final session2 = await tester.runAsync(
        () => appState.createSession(
          title: 'Second Check',
          subtitle: '2 files',
          files: imageFiles,
        ),
      );
      appState.openWorkspaceTab(
        WorkspaceTabKind.review,
        sessionId: session2!.id,
        title: 'Second Check',
      );
      await settle();
      expect(find.byKey(homeTabKey), findsNothing);
      await tester.runAsync(
        () => appState.updateSettings(
          appState.settings.copyWith(hideTabsInIndividualReview: false),
        ),
      );
      await settle();
      expect(find.byKey(homeTabKey), findsOneWidget);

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
      await unmountApp(tester);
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

  test('Saved workspace tabs, backStack, and missing-folder fallback persist across restarts', () async {
    final tempDir = await Directory.systemTemp.createTemp(
      'whittle_tabs_persist_',
    );
    await tempDir.delete(recursive: true);
    final dbDir = await Directory.systemTemp.createTemp('whittle_tabs_db_');
    final dbPath = '${dbDir.path}/tabs.db';

    try {
      final gateway1 = LocalTestStorageGateway(customRoot: tempDir);
      final db1 = WhittleDatabase(pathOverride: dbPath);
      final state1 = WhittleAppState(database: db1, gatewayOverride: gateway1);
      await state1.initialize();
      await state1.libraryIndex.settled;

      final disappearingDir = await Directory('${tempDir.path}/TempFolder')
          .create();
      state1.openWorkspaceTab(WorkspaceTabKind.groupCleanup);
      state1.openWorkspaceTab(WorkspaceTabKind.statistics);
      state1.openWorkspaceTab(
        WorkspaceTabKind.folder,
        folderUri: disappearingDir.path,
        folderTitle: 'TempFolder',
        folderDisplayPath: 'Internal Storage/TempFolder',
        forceNewFolder: true,
      );
      await state1.tabsPersisted;
      await state1.libraryIndex.settled;
      await db1.close();

      await disappearingDir.delete(recursive: true);

      final gateway2 = LocalTestStorageGateway(customRoot: tempDir);
      final db2 = WhittleDatabase(pathOverride: dbPath);
      final state2 = WhittleAppState(database: db2, gatewayOverride: gateway2);
      await state2.initialize();
      await state2.libraryIndex.settled;

      expect(state2.workspaceTabs.map((t) => t.kind).toList(), [
        WorkspaceTabKind.home,
        WorkspaceTabKind.statistics,
        WorkspaceTabKind.folder,
      ]);
      // Back stack on the overwritten working tab survived restart.
      expect(state2.workspaceTabs[1].backStack.length, 1);
      expect(
        state2.workspaceTabs[1].backStack.first.kind,
        WorkspaceTabKind.groupCleanup,
      );
      // Missing folder fell back cleanly to Internal Storage root.
      final restoredFolderTab = state2.folderTabById(
        state2.workspaceTabs.last.folderTabId,
      );
      expect(restoredFolderTab, isNotNull);
      expect(restoredFolderTab!.currentUri, gateway2.internalStorageRoot);
      expect(restoredFolderTab.title, 'Internal Storage');

      await state2.libraryIndex.settled;
      await db2.close();
    } finally {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
      if (await dbDir.exists()) await dbDir.delete(recursive: true);
    }
  });
}
