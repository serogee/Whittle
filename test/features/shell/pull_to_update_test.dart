import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/features/cleanup/group_cleanup_screen.dart';
import 'package:whittle/features/home/home_screen.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../../support/paged_scan_gateway.dart';
import '../../support/unmount.dart';

/// Pulling down starts an update; the Updating line shows it, not a spinner
/// that floats over the screen until it ends.
void main() {
  late Directory tempDir;
  late WhittleDatabase db;
  late PagedScanGateway gateway;
  late WhittleAppState appState;

  /// Starts the app with one finished scan of [files].
  Future<void> start(WidgetTester tester) => tester.runAsync(() async {
    tempDir = await Directory.systemTemp.createTemp('whittle_pull_');
    await tempDir.delete(recursive: true);
    gateway = PagedScanGateway(customRoot: tempDir);
    db = WhittleDatabase(inMemory: true);
    appState = WhittleAppState(database: db, gatewayOverride: gateway);
    await appState.initialize();
    await appState.completeOnboarding();
    while (!gateway.isScanning) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    gateway
      ..send([photo('a', folder: 'Trips')])
      ..finish();
    await appState.libraryIndex.settled;
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  for (final (name, screen) in [
    ('Home', const HomeScreen()),
    ('Group cleanup', const GroupCleanupScreen()),
  ]) {
    testWidgets('$name lets go of the pull once Updating shows', (
      tester,
    ) async {
      await start(tester);
      await tester.pumpWidget(
        WhittleScope(
          state: appState,
          child: MaterialApp(theme: WTheme.light(), home: screen),
        ),
      );
      await settle(tester);
      expect(find.textContaining('Updating'), findsNothing);

      await tester.fling(
        find
            .descendant(
              of: find.byType(RefreshIndicator),
              matching: find.byType(Scrollable),
            )
            .first,
        const Offset(0, 400),
        1000,
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);

      // The update still runs, and only the line says so.
      expect(gateway.isScanning, isTrue);
      expect(find.textContaining('Updating'), findsOneWidget);
      expect(find.byType(RefreshProgressIndicator), findsNothing);

      // The pull started the update in the test's clock, so it ends there.
      gateway
        ..send([photo('a', folder: 'Trips')])
        ..finish();
      for (var i = 0; i < 20 && appState.libraryIndex.refreshing; i++) {
        await settle(tester);
      }
      await settle(tester);
      expect(find.textContaining('Updating'), findsNothing);

      await unmountApp(tester);
      await tester.runAsync(() async {
        await db.close();
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
    });
  }
}
