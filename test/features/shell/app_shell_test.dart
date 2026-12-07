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
      final closeGroupFinder = find.byKey(ValueKey('close_tab_${groupTab.id}'));
      expect(closeGroupFinder, findsOneWidget);
      // Close button meets DESIGN.md 48dp minimum touch target.
      final closeSize = tester.getSize(closeGroupFinder);
      expect(closeSize.width, greaterThanOrEqualTo(48.0));
      expect(closeSize.height, greaterThanOrEqualTo(48.0));

      // Inactive Home tab is paused via TickerMode and AppTabVisibility while Group cleanup is active.
      final homeTicker = tester.widget<TickerMode>(
        find.byKey(const ValueKey(WorkspaceTab.homeId), skipOffstage: false),
      );
      final groupTicker = tester.widget<TickerMode>(
        find.byKey(ValueKey(groupTab.id), skipOffstage: false),
      );
      expect(homeTicker.enabled, isFalse);
      expect(groupTicker.enabled, isTrue);
      final visWidgets = tester
          .widgetList<AppTabVisibility>(
            find.byType(AppTabVisibility, skipOffstage: false),
          )
          .toList();
      expect(visWidgets.map((w) => w.isActive).toList(), [false, true]);

      // Open a Review session while Group cleanup is active so Group cleanup is its opener.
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

      // Android Back from Review root returns to the tab that opened it (Group cleanup),
      // and Back from Group cleanup root returns to Home.
      await tester.binding.handlePopRoute();
      await settle();
      expect(appState.activeWorkspaceTabId, groupTab.id);
      await tester.binding.handlePopRoute();
      await settle();
      expect(appState.activeWorkspaceTabId, WorkspaceTab.homeId);

      // Switch back to Review tab and enter Individual Review (hides tab strip).
      appState.selectWorkspaceTab(reviewTab.id);
      await settle();
      await tester.tap(find.text('Individual'));
      await settle();
      await settle();
      expect(find.byKey(homeTabKey), findsNothing);

      // Open full-screen preview on the root navigator and close it;
      // the tab strip must stay hidden in Individual Review afterwards.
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

      // Disabling hideTabsInIndividualReview reveals the tab bar again.
      await tester.runAsync(
        () => appState.updateSettings(
          appState.settings.copyWith(hideTabsInIndividualReview: false),
        ),
      );
      await settle();
      expect(find.byKey(homeTabKey), findsOneWidget);

      // Finishing the session from Final Review closes the Review tab cleanly
      // instead of landing on "This session no longer exists."
      await tester.tap(find.text('Proceed'));
      await settle();
      await settle();
      await tester.tap(find.byTooltip('More'));
      await settle();
      await settle();
      await tester.tap(find.text('Finish without applying'));
      await settle();
      await settle();
      final finishBtn = find.ancestor(
        of: find.text('Finish session'),
        matching: find.byType(WButton),
      );
      expect(finishBtn, findsOneWidget);
      tester.widget<WButton>(finishBtn).onPressed?.call();
      await settle();
      await settle();
      expect(
        find.byKey(ValueKey('workspace_tab_${reviewTab.id}')),
        findsNothing,
      );
      expect(find.text('This session no longer exists.'), findsNothing);
      expect(appState.activeWorkspaceTabId, groupTab.id);

      // Opening another Review tab and finishing it externally (e.g. from Sessions)
      // also closes its Review tab cleanly.
      final session2 = await tester.runAsync(
        () => appState.createSession(
          title: 'Second Check',
          subtitle: '2 files',
          files: imageFiles,
        ),
      );
      final reviewTab2 = appState.openWorkspaceTab(
        WorkspaceTabKind.review,
        sessionId: session2!.id,
        title: 'Second Check',
      );
      await settle();
      expect(appState.hasOpenReviewTab(session2.id), isTrue);
      await tester.runAsync(() => appState.finishSession(session2.id));
      await settle();
      expect(appState.hasOpenReviewTab(session2.id), isFalse);
      expect(
        find.byKey(ValueKey('workspace_tab_${reviewTab2.id}')),
        findsNothing,
      );

      // Closing the remaining Group cleanup tab lands back on Home.
      await tester.tap(find.byKey(ValueKey('close_tab_${groupTab.id}')));
      await settle();
      expect(appState.activeWorkspaceTabId, WorkspaceTab.homeId);

      // Pinned Home icon is on the far left (no duplicate "Home" text tab),
      // and the dropdown tab menu sits on the far right with 48dp targets.
      final menuFinder = find.byKey(const ValueKey('workspace_tab_menu'));
      expect(menuFinder, findsOneWidget);
      expect(find.text('Home'), findsNothing);
      expect(
        tester.getTopLeft(find.byKey(homeTabKey)).dx,
        lessThan(tester.getTopLeft(menuFinder).dx),
      );
      expect(tester.getSize(menuFinder).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(menuFinder).height, greaterThanOrEqualTo(48));
      await tester.tap(menuFinder);
      await settle();
      expect(find.text('New folder tab'), findsOneWidget);
      final newFolderRow = find.ancestor(
        of: find.text('New folder tab'),
        matching: find.byType(WListRow),
      );
      tester.widget<WListRow>(newFolderRow.first).onTap?.call();
      await settle();
      expect(
        appState.workspaceTabs
            .where((t) => t.kind == WorkspaceTabKind.folder)
            .length,
        1,
      );

      // Clone current folder tab from the right tab menu.
      await tester.tap(menuFinder);
      await settle();
      expect(find.text('Clone current folder tab'), findsOneWidget);
      final cloneRow = find.ancestor(
        of: find.text('Clone current folder tab'),
        matching: find.byType(WListRow),
      );
      tester.widget<WListRow>(cloneRow.first).onTap?.call();
      await settle();
      expect(
        appState.workspaceTabs
            .where((t) => t.kind == WorkspaceTabKind.folder)
            .length,
        2,
      );

      // Open two more tabs so we can test Close left tabs and Close right tabs.
      final statsTab = appState.openWorkspaceTab(WorkspaceTabKind.statistics);
      appState.openWorkspaceTab(WorkspaceTabKind.history);
      // Workspace order: [Home, Folder1, Folder2, Statistics, History]
      // Select Statistics -> left has Folder1 & Folder2, right has History.
      appState.selectWorkspaceTab(statsTab.id);
      await settle();

      await tester.tap(menuFinder);
      await settle();
      expect(find.text('Close left tabs'), findsOneWidget);
      expect(find.text('Close right tabs'), findsOneWidget);
      final closeRightRow = find.ancestor(
        of: find.text('Close right tabs'),
        matching: find.byType(WListRow),
      );
      tester.widget<WListRow>(closeRightRow.first).onTap?.call();
      await settle();
      expect(appState.workspaceTabs.map((t) => t.kind).toList(), [
        WorkspaceTabKind.home,
        WorkspaceTabKind.folder,
        WorkspaceTabKind.folder,
        WorkspaceTabKind.statistics,
      ]);

      // Close left tabs removes Folder1 and Folder2, keeping Home + Statistics.
      await tester.tap(menuFinder);
      await settle();
      expect(find.text('Close left tabs'), findsOneWidget);
      expect(find.text('Close right tabs'), findsNothing);
      final closeLeftRow = find.ancestor(
        of: find.text('Close left tabs'),
        matching: find.byType(WListRow),
      );
      tester.widget<WListRow>(closeLeftRow.first).onTap?.call();
      await settle();
      expect(appState.workspaceTabs.map((t) => t.kind).toList(), [
        WorkspaceTabKind.home,
        WorkspaceTabKind.statistics,
      ]);

      // Re-open another tab and test Close other tabs.
      appState.openWorkspaceTab(WorkspaceTabKind.sessions);
      await settle();
      await tester.tap(menuFinder);
      await settle();
      final closeOthersRow = find.ancestor(
        of: find.text('Close other tabs'),
        matching: find.byType(WListRow),
      );
      tester.widget<WListRow>(closeOthersRow.first).onTap?.call();
      await settle();
      expect(appState.workspaceTabs.length, 2);

      // Hamburger drawer opens from any shell screen and navigates cleanly.
      final drawerBtn = find.byTooltip('Navigation menu');
      expect(drawerBtn, findsWidgets);
      await tester.tap(drawerBtn.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Duplicate files'), findsOneWidget);
      await tester.tap(find.text('Duplicate files'));
      await settle();
      expect(appState.activeWorkspaceTab.kind, WorkspaceTabKind.duplicates);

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
      final gateway1 = LocalTestStorageGateway(customRoot: tempDir);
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
        folderDisplayPath: 'Internal Storage/TempFolder',
        forceNewFolder: true,
      );
      // Wait for serialized tab persistence writes to complete before closing DB.
      await state1.tabsPersisted;
      await state1.libraryIndex.settled;
      await db1.close();

      // Remove the folder before next launch to test missing-folder fallback.
      await disappearingDir.delete(recursive: true);

      final gateway2 = LocalTestStorageGateway(customRoot: tempDir);
      final db2 = WhittleDatabase(pathOverride: dbPath);
      final state2 = WhittleAppState(database: db2, gatewayOverride: gateway2);
      await state2.initialize();
      await state2.libraryIndex.settled;

      expect(state2.workspaceTabs.map((t) => t.kind).toList(), [
        WorkspaceTabKind.home,
        WorkspaceTabKind.groupCleanup,
        WorkspaceTabKind.folder,
      ]);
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
