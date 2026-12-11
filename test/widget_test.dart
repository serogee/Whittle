import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/app.dart';

import 'support/local_storage_gateway.dart';
import 'support/unmount.dart';

import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/features/review/final_review_screen.dart';
import 'package:whittle/features/review/review_screen.dart';
import 'package:whittle/state/whittle_app_state.dart';
import 'package:whittle/design/design.dart';

void main() {
  testWidgets('First launch: welcome, scan, then Home', (
    WidgetTester tester,
  ) async {
    late Directory tempDir;
    late WhittleDatabase db;
    late WhittleAppState appState;

    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('whittle_onboard_');
      await tempDir.delete(recursive: true);
      final gateway = LocalTestStorageGateway(customRoot: tempDir);
      db = WhittleDatabase(inMemory: true);
      appState = WhittleAppState(database: db, gatewayOverride: gateway);
      await appState.initialize();
      await appState.libraryIndex.settled;
    });

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: WhittleApp(appState: appState),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    // Step 1: Welcome, with the offline promise.
    expect(
      find.text('No account. No internet. Nothing uploaded.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Get started'));

    // Sample files already count as access, so the access step is skipped:
    // a short scan ends on what was found, then Home.
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Looking through your files…'), findsOneWidget);
    for (
      var i = 0;
      i < 200 && find.text('Suggested cleanups').evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }

    // Onboarding hands over to Home inside the AppShell (no bottom nav).
    expect(find.text('Suggested cleanups'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Browse files'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Browse files'), findsOneWidget);

    await unmountApp(tester);
    await tester.runAsync(() async {
      await db.close();
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {}
    });
  });

  testWidgets(
    'Home shows suggestions and opens Group cleanup with folder groups',
    (WidgetTester tester) async {
      late Directory tempDir;
      late WhittleDatabase db;
      late WhittleAppState appState;

      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('whittle_widget_');
        await tempDir.delete(recursive: true);
        final gateway = LocalTestStorageGateway(customRoot: tempDir);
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

      // One Home, no bottom nav bar.
      expect(find.text('Whittle'), findsOneWidget);
      expect(find.text('Fast Cleanup'), findsNothing);
      expect(find.text("You're looking at sample files."), findsNothing);
      expect(find.text('Screenshots'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Browse files'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('Browse files'), findsOneWidget);

      // Group cleanup opens the dedicated grouped screen with Folder/Filters/Sort pills.
      await tester.scrollUntilVisible(
        find.text('Group cleanup'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text('Group cleanup'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Folder'), findsOneWidget);
      expect(find.text('Filters'), findsOneWidget);
      expect(find.text('Largest size'), findsOneWidget);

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

  testWidgets('Review: grid taps mark files, cards decide and advance', (
    WidgetTester tester,
  ) async {
    late Directory tempDir;
    late WhittleDatabase db;
    late WhittleAppState appState;
    late String sessionId;
    late String secondName;

    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('whittle_review_');
      await tempDir.delete(recursive: true);
      final gateway = LocalTestStorageGateway(customRoot: tempDir);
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
      secondName = files[1].name;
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
    for (
      var i = 0;
      i < 20 && find.text('Demo Review').evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 80)),
      );
      await tester.pump(const Duration(milliseconds: 200));
    }

    Future<void> settle() async {
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 260));
      // Saving a mark takes several steps, and each waits for a frame here.
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 40));
      }
    }

    final semantics = tester.ensureSemantics();
    expect(find.text('Demo Review'), findsOneWidget);

    // Review now starts directly in Individual mode.
    // Coach mark shows once; dismiss it, then Keep advances to file 2.
    if (find.text('Got it').evaluate().isNotEmpty) {
      await tester.tap(find.text('Got it'));
      await settle();
    }
    expect(find.bySemanticsLabel('Discard'), findsOneWidget);
    expect(find.bySemanticsLabel('Keep'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);
    expect(find.text('Skip'), findsOneWidget);
    expect(find.text('1/3'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Keep'));
    await settle();
    await settle();
    expect(find.text('2/3'), findsOneWidget);

    // Swap pill switches to Grid on the same session, where tapping an unmarked
    // tile marks Discard.
    await tester.tap(find.text('Grid'));
    await settle();
    expect(find.text('1 of 3 (33%)'), findsOneWidget);
    expect(find.text('Proceed (1)'), findsOneWidget);

    await tester.tap(
      find.bySemanticsLabel(RegExp('^${RegExp.escape(secondName)}')),
    );
    await settle();
    await settle();
    expect(find.textContaining('to discard'), findsOneWidget);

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
      final gateway = LocalTestStorageGateway(customRoot: tempDir);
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

    for (
      var i = 0;
      i < 10 && find.text('will be freed').evaluate().isEmpty;
      i++
    ) {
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
      final btn = find.ancestor(
        of: find.text(label),
        matching: find.byType(WButton),
      );
      if (btn.evaluate().isNotEmpty) {
        tester.widget<WButton>(btn.first).onPressed?.call();
        await settle();
      }
    }
    final result = find.textContaining('sorted');
    for (var i = 0; i < 30 && result.evaluate().isEmpty; i++) {
      await settle();
    }
    expect(result, findsOneWidget);
    // The third file never got a choice, so the session isn't over.
    expect(find.text('Keep reviewing (1 left)'), findsOneWidget);
    expect(find.text('Finish session'), findsOneWidget);
    expect(find.text('Done'), findsNothing);

    // Let the library index finish its post-apply update before closing.
    var indexSettled = false;
    appState.libraryIndex.settled.then((_) => indexSettled = true);
    for (var i = 0; i < 40 && !indexSettled; i++) {
      await settle();
    }
    expect(indexSettled, isTrue);
    await unmountApp(tester);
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
