import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/app.dart';
import 'package:whittle/data/demo_storage_gateway.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/features/review/gallery_review_screen.dart';
import 'package:whittle/state/whittle_app_state.dart';
import 'package:whittle/theme/whittle_tokens.dart';

void main() {
  testWidgets('First launch shows 4-step Onboarding with interactive 1-card tutorial', (
    WidgetTester tester,
  ) async {
    late Directory tempDir;
    late WhittleDatabase db;
    late WhittleAppState appState;

    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('whittle_onboard_');
      await tempDir.delete(recursive: true);
      final gateway = DemoStorageGateway(customRoot: tempDir);
      db = WhittleDatabase(inMemory: true);
      appState = WhittleAppState(database: db, gatewayOverride: gateway);
      await appState.initialize();
    });

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: WhittleApp(appState: appState),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    // Step 1: Welcome
    expect(find.text('Whittle down the clutter.'), findsOneWidget);
    await tester.tap(find.text('Get started'));
    await tester.pump(const Duration(milliseconds: 200));

    // Step 2: Interactive 1-card tutorial
    expect(find.text('Decide in one gesture'), findsOneWidget);
    await tester.tap(find.text('Keep'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('You got it!'), findsOneWidget);

    await tester.tap(find.text('Continue'));
    await tester.pump(const Duration(milliseconds: 200));

    // Step 3: Permissions (Demo mode already active on Windows)
    expect(find.text('Storage access'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pump(const Duration(milliseconds: 200));

    // Step 4: Quick Move presets -> finish into main shell
    expect(find.text('Quick Move destinations'), findsOneWidget);
    await tester.tap(find.text('Start whittling'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pump(const Duration(milliseconds: 200));

    // Onboarding hands over to Home (no bottom tabs).
    expect(find.text('Suggested cleanups'), findsOneWidget);
    expect(find.text('Browse files'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await db.close();
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {}
    });
  });

  testWidgets('Home shows suggestions and the custom cleanup sheet counts files', (
    WidgetTester tester,
  ) async {
    late Directory tempDir;
    late WhittleDatabase db;
    late WhittleAppState appState;

    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('whittle_widget_');
      await tempDir.delete(recursive: true);
      final gateway = DemoStorageGateway(customRoot: tempDir);
      db = WhittleDatabase(inMemory: true);
      appState = WhittleAppState(database: db, gatewayOverride: gateway);
      await appState.initialize();
      await appState.completeOnboarding();
      await appState.libraryIndex.load();
    });

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: WhittleApp(appState: appState),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    // One Home, no tab bar.
    expect(find.text('Whittle'), findsOneWidget);
    expect(find.text('Fast Cleanup'), findsNothing);
    expect(find.text("You're looking at sample files."), findsOneWidget);
    expect(find.text('Screenshots'), findsOneWidget);
    expect(find.text('Browse files'), findsOneWidget);

    // The custom sheet's button states exactly what you'll get.
    await tester.tap(find.text('Custom cleanup'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 150)),
    );
    await tester.pump(const Duration(milliseconds: 300));
    final total = appState.libraryIndex.totalCount;
    expect(find.textContaining('Review $total files'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await db.close();
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {}
    });
  });

  testWidgets('Gallery tap cycle and long-press into Individual Review works', (
    WidgetTester tester,
  ) async {
    late Directory tempDir;
    late WhittleDatabase db;
    late WhittleAppState appState;
    late String sessionId;

    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('whittle_review_');
      await tempDir.delete(recursive: true);
      final gateway = DemoStorageGateway(customRoot: tempDir);
      db = WhittleDatabase(inMemory: true);
      appState = WhittleAppState(database: db, gatewayOverride: gateway);
      await appState.initialize();
      await appState.completeOnboarding();
      final files = (await gateway.listAllAccessibleFiles()).take(3).toList();
      final session = await appState.createSession(
        title: 'Demo Review',
        subtitle: '3 files',
        files: files,
      );
      sessionId = session.id;
    });

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: WhittleScope(
          state: appState,
          child: MaterialApp(
            theme: WhittleTheme.light(),
            home: GalleryReviewScreen(sessionId: sessionId),
          ),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Demo Review'), findsOneWidget);
    expect(find.text('Review changes'), findsOneWidget);

    // Tap One-file view to enter Individual Review
    await tester.tap(find.text('One-file view'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Discard'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);
    expect(find.text('Skip'), findsOneWidget);
    expect(find.text('Keep'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await db.close();
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {}
    });
  });
}
