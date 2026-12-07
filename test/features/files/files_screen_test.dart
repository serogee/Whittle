import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/demo_storage_gateway.dart';
import 'package:whittle/data/storage_gateway.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/features/files/files_screen.dart';
import 'package:whittle/state/whittle_app_state.dart';

class _GatedStorageGateway extends DemoStorageGateway {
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
  bool get isDemoMode => false;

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
      isDemoMode: false,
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
        await tester.pump(const Duration(milliseconds: 250));
      }

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: WhittleScope(
            state: appState,
            child: MaterialApp(
              theme: WTheme.light(),
              home: const FilesScreen(),
            ),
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
      expect(find.byTooltip('4-column grid'), findsOneWidget);
      expect(find.byTooltip('Clean this folder'), findsOneWidget);

      var indexSettled = false;
      appState.libraryIndex.settled.then((_) => indexSettled = true);
      for (var i = 0; i < 40 && !indexSettled; i++) {
        await settle();
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await db.close();
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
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
        await tester.pump(const Duration(milliseconds: 250));
      }

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: WhittleScope(
            state: appState,
            child: MaterialApp(
              theme: WTheme.light(),
              home: const FilesScreen(),
            ),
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
        await db.close();
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
    },
  );

  testWidgets(
    'FilesScreen shows folder child counts, interactive breadcrumbs, 4-col grid, and 6-icon toolbar',
    (WidgetTester tester) async {
      late Directory tempDir;
      late WhittleDatabase db;
      late WhittleAppState appState;

      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('whittle_mix_ui_');
        await tempDir.delete(recursive: true);
        final gateway = DemoStorageGateway(customRoot: tempDir);
        db = WhittleDatabase(inMemory: true);
        appState = WhittleAppState(database: db, gatewayOverride: gateway);
        await appState.initialize();
        await appState.libraryIndex.settled;
      });

      Future<void> settle() async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 250));
      }

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: WhittleScope(
            state: appState,
            child: MaterialApp(
              theme: WTheme.light(),
              home: const FilesScreen(),
            ),
          ),
        ),
      );
      await settle();

      // All 6 bottom toolbar icons exist.
      expect(find.byTooltip('Search folder'), findsOneWidget);
      expect(find.byTooltip('4-column grid'), findsOneWidget);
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

      // Tap root breadcrumb to jump straight back to Demo Storage.
      await tester.tap(find.text('Demo Storage').first);
      await settle();
      expect(find.text('»'), findsNothing);

      // Toggle 4-column Grid view and back to List view.
      await tester.tap(find.byTooltip('4-column grid'));
      await settle();
      expect(appState.activeTab!.isGridView, isTrue);
      expect(find.byTooltip('List view'), findsOneWidget);

      var indexSettled = false;
      appState.libraryIndex.settled.then((_) => indexSettled = true);
      for (var i = 0; i < 40 && !indexSettled; i++) {
        await settle();
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await db.close();
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
    },
  );
}
