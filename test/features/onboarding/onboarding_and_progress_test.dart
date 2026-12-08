import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/storage_gateway.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/features/duplicates/duplicate_images_screen.dart';
import 'package:whittle/features/home/home_screen.dart';
import 'package:whittle/features/onboarding/access_primer.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../../support/local_storage_gateway.dart';

class _ControlledAccessGateway extends LocalTestStorageGateway {
  _ControlledAccessGateway({required super.customRoot});

  bool allowAllFiles = false;
  bool allowMedia = false;
  bool grantOnRequestAllFiles = true;
  Completer<void>? listGate;

  @override
  Future<AccessStatus> getAccessStatus() async {
    return AccessStatus(
      hasMediaAccess: allowMedia,
      hasAllFilesAccess: allowAllFiles,
      locations: const [],
    );
  }

  @override
  Future<bool> requestAllFilesAccess() async {
    if (grantOnRequestAllFiles) {
      allowAllFiles = true;
    }
    return allowAllFiles;
  }

  @override
  Future<bool> requestMediaPermissions() async {
    allowMedia = true;
    return true;
  }

  @override
  Future<List<FileEntry>> listAllAccessibleFiles({
    bool excludeProtected = true,
  }) async {
    final gate = listGate;
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }
    return super.listAllAccessibleFiles(excludeProtected: excludeProtected);
  }
}

void main() {
  testWidgets(
    'AccessPrimer leads with Allow storage access, omits Choose a folder, and auto-advances on resume',
    (WidgetTester tester) async {
      late Directory tempDir;
      late WhittleDatabase db;
      late _ControlledAccessGateway gateway;
      late WhittleAppState appState;
      var grantedCalls = 0;

      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('whittle_primer_');
        await tempDir.delete(recursive: true);
        gateway = _ControlledAccessGateway(customRoot: tempDir)
          ..grantOnRequestAllFiles = false;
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
            home: Scaffold(body: AccessPrimer(onGranted: () => grantedCalls++)),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Allow storage access'), findsNWidgets(2));
      expect(find.text('Or allow photos & videos only'), findsOneWidget);
      expect(find.text('Choose a folder'), findsNothing);

      // Simulate user opening Android settings, enabling All Files Access, and
      // returning to Whittle.
      await tester.runAsync(() async {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        gateway.allowAllFiles = true;
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        for (var i = 0; i < 40 && grantedCalls == 0; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
      });
      await tester.pump();

      expect(grantedCalls, 1);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await appState.libraryIndex.settled;
        await db.close();
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });
    },
  );

  testWidgets('Home shows inline progress card while reloading after access', (
    WidgetTester tester,
  ) async {
    late Directory tempDir;
    late WhittleDatabase db;
    late _ControlledAccessGateway gateway;
    late WhittleAppState appState;

    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('whittle_home_prog_');
      await tempDir.delete(recursive: true);
      gateway = _ControlledAccessGateway(customRoot: tempDir)
        ..allowAllFiles = true;
      db = WhittleDatabase(inMemory: true);
      appState = WhittleAppState(database: db, gatewayOverride: gateway);
      await appState.initialize();
      await appState.completeOnboarding();
      await appState.libraryIndex.settled;
    });

    await tester.pumpWidget(
      WhittleScope(
        state: appState,
        child: MaterialApp(theme: WTheme.light(), home: const HomeScreen()),
      ),
    );
    await tester.pump();

    // Hold the next refresh in flight so the live indexing card stays visible.
    final gate = Completer<void>();
    late Future<void> refreshFuture;
    await tester.runAsync(() async {
      gateway.listGate = gate;
      refreshFuture = appState.libraryIndex.refresh();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pump();

    expect(find.text('Scanning storage…'), findsOneWidget);
    expect(find.byType(WProgressBar), findsOneWidget);

    await tester.runAsync(() async {
      gate.complete();
      await refreshFuture;
    });
    await tester.pump();

    expect(find.text('Scanning storage…'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });
  });

  testWidgets('Duplicate scan shows staged progress while listing files', (
    WidgetTester tester,
  ) async {
    late Directory tempDir;
    late WhittleDatabase db;
    late _ControlledAccessGateway gateway;
    late WhittleAppState appState;
    final gate = Completer<void>();

    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('whittle_dup_prog_');
      await tempDir.delete(recursive: true);
      gateway = _ControlledAccessGateway(customRoot: tempDir)
        ..allowAllFiles = true;
      db = WhittleDatabase(inMemory: true);
      appState = WhittleAppState(database: db, gatewayOverride: gateway);
      await appState.initialize();
      await appState.completeOnboarding();
      await appState.libraryIndex.settled;
      gateway.listGate = gate;
    });

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: WhittleScope(
          state: appState,
          child: MaterialApp(
            theme: WTheme.light(),
            home: const DuplicateImagesScreen(),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('Listing photos'), findsOneWidget);
    expect(find.text('1. List'), findsOneWidget);
    expect(find.text('2. Hash'), findsOneWidget);
    expect(find.text('3. Verify'), findsOneWidget);
    expect(find.byType(WProgressBar), findsOneWidget);

    gate.complete();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });
  });
}
