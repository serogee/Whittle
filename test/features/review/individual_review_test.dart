import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/features/review/review_screen.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../../support/local_storage_gateway.dart';

void main() {
  testWidgets(
    'Individual Review: filmstrip jump, pull-up presets, and top-bar Proceed option',
    (WidgetTester tester) async {
      late Directory tempDir;
      late WhittleDatabase db;
      late WhittleAppState appState;
      late String sessionId;

      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('whittle_indiv_');
        await tempDir.delete(recursive: true);
        final gateway = LocalTestStorageGateway(customRoot: tempDir);
        db = WhittleDatabase(inMemory: true);
        appState = WhittleAppState(database: db, gatewayOverride: gateway);
        await appState.initialize();
        await gateway.seedTestPresets(appState);
        await appState.completeOnboarding();
        // Suppress the coach mark so interactions run directly.
        await db.saveSetting('coach_cards_seen', 'true');
        final files = (await gateway.listAllAccessibleFiles()).take(4).toList();
        final session = await appState.createSession(
          title: 'Individual Test',
          subtitle: '4 files',
          files: files,
        );
        sessionId = session.id;
      });

      Future<void> settle() async {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
      }

      Future<void> pumpUntilFound(Finder finder) async {
        for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump();
        }
        expect(finder, findsOneWidget);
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
            home: ReviewScreen(sessionId: sessionId),
          ),
        ),
      );
      await pumpUntilFound(find.text('Individual'));

      // Switch to Individual mode.
      await tester.tap(find.text('Individual'));
      await settle();
      expect(find.text('1/4'), findsOneWidget);

      // Default proceedInTopBar is false: bottom Proceed bar is shown.
      expect(find.text('Proceed'), findsOneWidget);
      expect(find.bySemanticsLabel('Proceed to Final Review'), findsNothing);

      // Pull up Quick Move dock by tapping the preset label ('General (+2)').
      expect(find.text('General (+2)'), findsOneWidget);
      await tester.tap(find.text('General (+2)'));
      await settle();

      // Preset switcher shows General and Study; switch to Study.
      expect(find.text('Study'), findsOneWidget);
      await tester.tap(find.text('Study'));
      await settle();
      expect(appState.activeQuickMovePreset?.name, 'Study');
      // Study's first pinned folder appears in the anchored row.
      final studyFirstFolder =
          appState.activeQuickMovePreset!.pinnedFolders.first.label;
      expect(find.text(studyFirstFolder), findsOneWidget);

      // Collapse dock before tapping filmstrip.
      await tester.tap(find.text('Collapse'));
      await settle();

      // Jump directly to item 3 via filmstrip semantics label.
      await tester.tap(find.bySemanticsLabel(RegExp('^Item 3 of 4')));
      await settle();
      expect(find.text('3/4'), findsOneWidget);

      // Enable proceedInTopBar: bottom Proceed disappears, top-bar green arrow appears.
      await tester.runAsync(
        () => appState.updateSettings(
          appState.settings.copyWith(proceedInTopBar: true),
        ),
      );
      await settle();
      expect(find.text('Proceed'), findsNothing);
      expect(find.bySemanticsLabel('Proceed to Final Review'), findsOneWidget);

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
}
