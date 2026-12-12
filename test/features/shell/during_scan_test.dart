import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/features/cleanup/group_cleanup_screen.dart';
import 'package:whittle/features/home/home_screen.dart';
import 'package:whittle/features/review/review_screen.dart';
import 'package:whittle/features/statistics/statistics_screen.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../../support/paged_scan_gateway.dart';
import '../../support/unmount.dart';

/// Every screen opens while a scan is still running.
void main() {
  late Directory tempDir;
  late WhittleDatabase db;
  late PagedScanGateway gateway;
  late WhittleAppState appState;

  /// Starts the app with its first scan still waiting for files.
  Future<void> start(WidgetTester tester) => tester.runAsync(() async {
    tempDir = await Directory.systemTemp.createTemp('whittle_scan_');
    await tempDir.delete(recursive: true);
    gateway = PagedScanGateway(customRoot: tempDir);
    db = WhittleDatabase(inMemory: true);
    appState = WhittleAppState(database: db, gatewayOverride: gateway);
    await appState.initialize();
    await appState.completeOnboarding();
    while (!gateway.isScanning) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  });

  /// Sends [files] as one whole scan, then starts another that stays open.
  Future<void> startWithSaved(
    WidgetTester tester,
    List<FileEntry> files,
  ) async {
    await start(tester);
    await tester.runAsync(() async {
      gateway
        ..send(files)
        ..finish();
      await appState.libraryIndex.settled;
      unawaited(appState.libraryIndex.refresh());
      while (!gateway.isScanning) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
  }

  /// Each database read needs a turn of its own, so this waits for several.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester, Widget screen) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: WhittleScope(
          state: appState,
          child: MaterialApp(theme: WTheme.light(), home: screen),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.runAsync(() async {
      gateway.finish();
      await appState.libraryIndex.settled;
    });
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await unmountApp(tester);
    await tester.runAsync(() async {
      await db.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });
  }

  testWidgets('Group cleanup lists saved files, then takes the new ones', (
    tester,
  ) async {
    await startWithSaved(tester, [photo('a', folder: 'Trips')]);
    await open(tester, const GroupCleanupScreen());

    expect(find.text('Trips'), findsOneWidget);
    expect(find.text('Updating'), findsOneWidget);

    gateway.send([photo('a', folder: 'Trips'), photo('b', folder: 'Family')]);
    await finish(tester);
    expect(find.text('Trips'), findsOneWidget);
    expect(find.text('Family'), findsOneWidget);
    expect(find.textContaining('Updating'), findsNothing);
    await close(tester);
  });

  testWidgets('Statistics opens while a scan runs', (tester) async {
    await startWithSaved(tester, [photo('a')]);
    await open(tester, const StatisticsScreen());
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.textContaining('No cleanups applied yet'), findsOneWidget);
    await finish(tester);
    await close(tester);
  });

  testWidgets('a saved session opens while a scan runs', (tester) async {
    await startWithSaved(tester, [photo('a'), photo('b')]);
    late String id;
    await tester.runAsync(() async {
      id = (await appState.createSession(
        title: 'Camera',
        subtitle: '',
        files: [photo('a'), photo('b')],
      )).id;
    });
    await open(tester, ReviewScreen(sessionId: id));
    expect(find.text('a.jpg'), findsWidgets);
    expect(gateway.isScanning, isTrue);
    await finish(tester);
    await close(tester);
  });

  testWidgets('a first scan fills Home and Group cleanup as it runs', (
    tester,
  ) async {
    await start(tester);
    await open(tester, const GroupCleanupScreen());
    expect(find.text('Looking through your files…'), findsOneWidget);
    expect(find.text('Groups appear here as files are found.'), findsOneWidget);

    gateway.send([photo('a', folder: 'Screenshots')]);
    await settle(tester);
    expect(find.text('Screenshots'), findsOneWidget);
    expect(find.text('Still looking, more may appear'), findsOneWidget);

    await open(tester, const HomeScreen());
    expect(find.text('You can start now. More may appear.'), findsOneWidget);
    expect(find.text('Screenshots'), findsOneWidget);

    await finish(tester);
    expect(find.text('You can start now. More may appear.'), findsNothing);
    expect(find.text('Screenshots'), findsOneWidget);
    await close(tester);
  });
}
