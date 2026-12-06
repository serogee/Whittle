import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/app.dart';
import 'package:whittle/data/demo_storage_gateway.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/features/review/final_review_screen.dart';
import 'package:whittle/features/review/review_screen.dart';
import 'package:whittle/state/whittle_app_state.dart';
import 'package:whittle/design/design.dart';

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
    await tester.ensureVisible(find.text('Custom cleanup'));
    await tester.pump(const Duration(milliseconds: 100));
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

  testWidgets('Review: grid taps mark files, cards decide and advance', (
    WidgetTester tester,
  ) async {
    late Directory tempDir;
    late WhittleDatabase db;
    late WhittleAppState appState;
    late String sessionId;
    late String firstName;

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
      firstName = files.first.name;
    });

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: WhittleScope(
          state: appState,
          child: MaterialApp(
            theme: WTheme.light(),
            home: ReviewScreen(sessionId: sessionId),
          ),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pump(const Duration(milliseconds: 200));

    Future<void> settle() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 120)),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }

    expect(find.text('Demo Review'), findsOneWidget);
    expect(find.text('0 of 3 reviewed'), findsOneWidget);
    expect(find.text('Review'), findsOneWidget);

    // A grid tap marks Discard and the running total appears.
    await tester.tap(find.bySemanticsLabel(RegExp('^${RegExp.escape(firstName)}')));
    await settle();
    await settle();
    expect(find.text('1 of 3 reviewed'), findsOneWidget);
    expect(find.textContaining('1 to discard'), findsOneWidget);

    // The toggle opens the cards on the same session.
    await tester.tap(find.text('One by one'));
    await settle();
    expect(find.text('Discard'), findsWidgets);
    expect(find.text('Skip'), findsOneWidget);
    expect(find.text('Keep'), findsOneWidget);

    // Coach mark shows once; dismiss it, then Keep advances to file 2.
    if (find.text('Got it').evaluate().isNotEmpty) {
      await tester.tap(find.text('Got it'));
      await settle();
    }
    await tester.tap(find.text('Keep'));
    await settle();
    await settle();
    expect(find.text('2 of 3'), findsOneWidget);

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

  testWidgets('Final Review: one action applies and ends on the result', (
    WidgetTester tester,
  ) async {
    late Directory tempDir;
    late WhittleDatabase db;
    late WhittleAppState appState;
    late String sessionId;

    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('whittle_final_');
      await tempDir.delete(recursive: true);
      final gateway = DemoStorageGateway(customRoot: tempDir);
      db = WhittleDatabase(inMemory: true);
      appState = WhittleAppState(database: db, gatewayOverride: gateway);
      await appState.initialize();
      await appState.completeOnboarding();
      final files = (await gateway.listAllAccessibleFiles()).take(3).toList();
      var session = await appState.createSession(
        title: 'Demo Apply',
        subtitle: '3 files',
        files: files,
      );
      // File 0 → Discard, file 1 → Keep (two grid taps).
      session = await appState.sessionEngine.cycleGalleryItem(session, 0);
      session = await appState.sessionEngine.cycleGalleryItem(session, 1);
      session = await appState.sessionEngine.cycleGalleryItem(session, 1);
      sessionId = session.id;
    });

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: WhittleScope(
          state: appState,
          child: MaterialApp(
            theme: WTheme.light(),
            home: FinalReviewScreen(sessionId: sessionId),
          ),
        ),
      ),
    );

    Future<void> settle() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await tester.pump(const Duration(milliseconds: 400));
    }

    for (var i = 0; i < 10 && find.text('will be freed').evaluate().isEmpty; i++) {
      await settle();
    }
    expect(find.text('will be freed'), findsOneWidget);
    expect(find.text('Discard'), findsOneWidget);
    expect(find.text('Keep'), findsOneWidget);
    final cta = find.textContaining(RegExp(r'^Free '));
    expect(cta, findsOneWidget);

    await tester.tap(cta);
    await settle();
    // Demo files may have no Trash: confirm the fallback sheet when shown.
    // The sheet's entrance never ticks under the test clock, so press its
    // buttons through their callbacks.
    for (final label in ['Discard them too', 'Delete them for good']) {
      await settle();
      final btn = find.ancestor(of: find.text(label), matching: find.byType(WButton));
      if (btn.evaluate().isNotEmpty) {
        tester.widget<WButton>(btn.first).onPressed?.call();
        await settle();
      }
    }
    for (var i = 0; i < 30 && find.text('Done').evaluate().isEmpty; i++) {
      await settle();
    }
    expect(find.text('Done'), findsOneWidget);
    expect(find.textContaining('sorted'), findsOneWidget);

    // Let the library index finish its post-apply update before closing.
    var indexSettled = false;
    appState.libraryIndex.settled.then((_) => indexSettled = true);
    for (var i = 0; i < 40 && !indexSettled; i++) {
      await settle();
    }
    expect(indexSettled, isTrue);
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
