import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/storage_gateway.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/domain/search_query.dart';
import 'package:whittle/features/files/files_screen.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../../support/local_storage_gateway.dart';
import '../../support/temp_dir.dart';

class _GatedStorageGateway extends LocalTestStorageGateway {
  _GatedStorageGateway({
    required super.customRoot,
    required this.fakeSdkInt,
    required this.grantOnRequest,
  });

  final int fakeSdkInt;
  final bool grantOnRequest;
  bool allFilesGranted = false;
  int requestAllFilesCalls = 0;

  @override
  int get sdkInt => fakeSdkInt;

  @override
  Future<AccessStatus> getAccessStatus() async {
    await initialize();
    final locs = allFilesGranted
        ? [
            StorageLocation(
              id: rootPath,
              label: 'Internal Storage',
              uri: rootPath,
              displayPath: 'Internal Storage',
              sourceType: FileSourceType.directFile,
              isConnected: true,
              isWritable: true,
            ),
          ]
        : const <StorageLocation>[];
    return AccessStatus(
      hasMediaAccess: true,
      hasAllFilesAccess: allFilesGranted,
      locations: locs,
    );
  }

  @override
  Future<bool> requestAllFilesAccess() async {
    requestAllFilesCalls++;
    if (grantOnRequest) {
      allFilesGranted = true;
    }
    return allFilesGranted;
  }
}

void main() {
  testWidgets(
    'Android 11+: Allow opens All Files Access settings and lifecycle resume unlocks Files',
    (WidgetTester tester) async {
      late Directory tempDir;
      late WhittleDatabase db;
      late _GatedStorageGateway gateway;
      late WhittleAppState appState;

      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('whittle_a11_gate_');
        await tempDir.delete(recursive: true);
        gateway = _GatedStorageGateway(
          customRoot: tempDir,
          fakeSdkInt: 33,
          grantOnRequest: false,
        );
        db = WhittleDatabase(inMemory: true);
        appState = WhittleAppState(database: db, gatewayOverride: gateway);
        await appState.initialize();
        await appState.libraryIndex.settled;
      });

      Future<void> settle() async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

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
      await settle();

      // Locked until All Files Access is granted.
      expect(find.text('Allow All Files Access'), findsOneWidget);
      expect(find.textContaining('Android settings'), findsOneWidget);
      expect(find.text('Allow'), findsOneWidget);

      // Tap Allow -> triggers settings intent (not yet granted).
      await tester.tap(find.text('Allow'));
      await settle();
      expect(gateway.requestAllFilesCalls, 1);
      expect(find.text('Allow All Files Access'), findsOneWidget);

      // User grants permission in Android Settings and returns to Whittle.
      gateway.allFilesGranted = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle();
      await settle();

      // Files unlocks to Internal Storage with the bottom file toolbar.
      expect(find.text('Allow All Files Access'), findsNothing);
      expect(find.text('Internal Storage'), findsWidgets);
      expect(find.byTooltip('View mode'), findsOneWidget);
      expect(find.byTooltip('Clean this folder'), findsOneWidget);

      var indexSettled = false;
      appState.libraryIndex.settled.then((_) => indexSettled = true);
      for (var i = 0; i < 40 && !indexSettled; i++) {
        await settle();
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 150));
        await db.close();
        try {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        } on FileSystemException {
          // Windows may hold a recently decoded image handle briefly.
        }
      });
    },
  );

  testWidgets(
    'Android 7-10: Allow triggers runtime WRITE_EXTERNAL_STORAGE dialog and unlocks Files',
    (WidgetTester tester) async {
      late Directory tempDir;
      late WhittleDatabase db;
      late _GatedStorageGateway gateway;
      late WhittleAppState appState;

      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('whittle_a10_gate_');
        await tempDir.delete(recursive: true);
        gateway = _GatedStorageGateway(
          customRoot: tempDir,
          fakeSdkInt: 29,
          grantOnRequest: true,
        );
        db = WhittleDatabase(inMemory: true);
        appState = WhittleAppState(database: db, gatewayOverride: gateway);
        await appState.initialize();
        await appState.libraryIndex.settled;
      });

      Future<void> settle() async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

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
      await settle();

      // Shows legacy storage permission explanation and Allow button.
      expect(find.text('Allow All Files Access'), findsOneWidget);
      expect(find.textContaining('storage permission'), findsOneWidget);

      // Tapping Allow grants immediately via runtime dialog.
      await tester.tap(find.text('Allow'));
      await settle();
      await settle();
      expect(gateway.requestAllFilesCalls, 1);
      expect(find.text('Allow All Files Access'), findsNothing);
      expect(find.text('Internal Storage'), findsWidgets);

      var indexSettled = false;
      appState.libraryIndex.settled.then((_) => indexSettled = true);
      for (var i = 0; i < 40 && !indexSettled; i++) {
        await settle();
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 150));
        await db.close();
        try {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        } on FileSystemException {
          // Windows may hold a recently decoded image handle briefly.
        }
      });
    },
  );

  testWidgets('a folder is read again when files in it were removed', (
    tester,
  ) async {
    late Directory tempDir;
    late WhittleDatabase db;
    late WhittleAppState appState;
    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('whittle_reload_');
      await tempDir.delete(recursive: true);
      db = WhittleDatabase(inMemory: true);
      appState = WhittleAppState(
        database: db,
        gatewayOverride: LocalTestStorageGateway(customRoot: tempDir),
      );
      await appState.initialize();
      await appState.libraryIndex.settled;
    });
    Future<void> settle() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      WhittleScope(
        state: appState,
        child: MaterialApp(
          navigatorKey: navigator,
          theme: WTheme.light(),
          home: const FilesScreen(),
        ),
      ),
    );
    await settle();
    final tab = appState.activeTab!;
    final loads = tab.loadGeneration;
    navigator.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const Scaffold()),
    );
    await settle();
    await settle();

    // Not while another screen covers it.
    tab.needsReload = true;
    await tester.runAsync(appState.refreshSessions);
    await settle();
    expect(tab.loadGeneration, loads);

    navigator.currentState!.pop();
    await settle();
    await settle();
    expect(tab.needsReload, isFalse);
    expect(tab.loadGeneration, loads + 1);
    expect(tab.entries, isNotEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await appState.libraryIndex.settled;
      await db.close();
      await deleteTempDir(tempDir);
    });
  });

  testWidgets(
    'FilesScreen shows folder child counts, interactive breadcrumbs, 4-col grid, and 6-icon toolbar',
    (WidgetTester tester) async {
      late Directory tempDir;
      late WhittleDatabase db;
      late WhittleAppState appState;

      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('whittle_mix_ui_');
        await tempDir.delete(recursive: true);
        final gateway = LocalTestStorageGateway(customRoot: tempDir);
        db = WhittleDatabase(inMemory: true);
        appState = WhittleAppState(database: db, gatewayOverride: gateway);
        await appState.initialize();
        await appState.libraryIndex.settled;
      });

      Future<void> settle() async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      }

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
      await settle();

      // All 6 bottom toolbar icons exist.
      expect(find.byTooltip('Search folder'), findsOneWidget);
      expect(find.byTooltip('View mode'), findsOneWidget);
      expect(find.byTooltip('Add folder or tab'), findsOneWidget);
      expect(find.byTooltip('Refresh folder'), findsOneWidget);
      expect(find.byTooltip('Sort folder'), findsOneWidget);
      expect(find.byTooltip('Clean this folder'), findsOneWidget);

      // Navigate into a folder and verify interactive breadcrumb appears.
      final firstFolder = appState.activeTab!.entries.firstWhere(
        (e) => e.isDirectory,
      );
      await tester.tap(find.text(firstFolder.name).first);
      await settle();
      expect(find.text('»'), findsOneWidget);

      // Tap root breadcrumb to jump straight back to Internal Storage.
      await tester.tap(find.text('Internal Storage').first);
      await settle();
      expect(find.text('»'), findsNothing);

      // Switch view mode to Detailed and verify folder size pipe metadata appears.
      await tester.tap(find.byTooltip('View mode'));
      await settle();
      expect(find.text('Compact'), findsOneWidget);
      expect(find.text('Detailed'), findsOneWidget);
      expect(find.text('Grid'), findsOneWidget);
      expect(find.text('Gallery'), findsOneWidget);
      await tester.tap(find.text('Detailed'));
      await settle();
      expect(appState.activeTab!.viewMode, FolderViewMode.detailed);
      expect(find.textContaining(' | '), findsWidgets);

      // Switch to 4-column Grid and then 2-column Gallery.
      await tester.tap(find.byTooltip('View mode'));
      await settle();
      await tester.tap(find.text('Grid'));
      await settle();
      expect(appState.activeTab!.isGridView, isTrue);
      expect(appState.activeTab!.viewMode, FolderViewMode.grid);

      await tester.tap(find.byTooltip('View mode'));
      await settle();
      await tester.tap(find.text('Gallery'));
      await settle();
      expect(appState.activeTab!.viewMode, FolderViewMode.gallery);

      // Open smart search, verify scope pills, regex error banner, and recursive search.
      await tester.tap(find.byTooltip('Search folder'));
      await settle();
      expect(find.text('This folder'), findsOneWidget);
      expect(find.text('Subfolders'), findsOneWidget);
      expect(find.text('Everywhere'), findsOneWidget);

      // Switch to Everywhere and search across indexed subfolders.
      await tester.tap(find.text('Everywhere'));
      await settle();
      await tester.enterText(find.byType(TextField), 'screenshot');
      await tester.pump(const Duration(milliseconds: 200));
      await settle();
      expect(find.textContaining('Clean '), findsOneWidget);

      // Toggle regex mode with an invalid pattern to verify inline error handling.
      await tester.tap(find.byTooltip('Regular expression'));
      await settle();
      await tester.enterText(find.byType(TextField), '[invalid');
      await settle();
      expect(find.textContaining('Invalid regex:'), findsOneWidget);

      var indexSettled = false;
      appState.libraryIndex.settled.then((_) => indexSettled = true);
      for (var i = 0; i < 40 && !indexSettled; i++) {
        await settle();
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 150));
        await db.close();
        try {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        } on FileSystemException {
          // Windows may hold a recently decoded image handle briefly.
        }
      });
    },
  );
}
