import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/features/review/review_screen.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../../support/local_storage_gateway.dart';
import '../../support/unmount.dart';

void main() {
  testWidgets(
    'Individual Review: defaults to Individual, swap pill keeps same size/position, Quick Move hover & empty state, and top-bar Proceed',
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
        await tester.pump(const Duration(milliseconds: 20));
        await tester.pump(const Duration(milliseconds: 250));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 20));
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

      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        WhittleScope(
          state: appState,
          child: MaterialApp(
            theme: WTheme.dark(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: ReviewScreen(sessionId: sessionId),
          ),
        ),
      );

      // Starts directly in Individual mode (no tap on 'Individual' needed).
      await pumpUntilFound(find.text('1/4'));

      // Keep & Discard have no visible text labels, but keep semantic labels;
      // Undo & Skip keep visible labels and fit centered within Keep/Discard.
      expect(find.text('Discard'), findsNothing);
      expect(find.text('Keep'), findsNothing);
      expect(find.bySemanticsLabel('Discard'), findsOneWidget);
      expect(find.bySemanticsLabel('Keep'), findsOneWidget);
      expect(find.text('Undo'), findsOneWidget);
      expect(find.text('Skip'), findsOneWidget);

      // Top bar has the swap pill ('Grid') and NO top-right Undo in Individual.
      expect(find.byIcon(Symbols.swap_horiz_rounded), findsOneWidget);
      expect(find.text('Grid'), findsOneWidget);
      expect(find.byTooltip('Nothing to undo'), findsNothing);
      final indSwapRect = tester.getRect(
        find.ancestor(
          of: find.byIcon(Symbols.swap_horiz_rounded),
          matching: find.byType(Container),
        ),
      );

      // Default proceedInTopBar is false: bottom Proceed pill is shown.
      expect(find.text('Proceed'), findsOneWidget);
      expect(find.bySemanticsLabel('Proceed to Final Review'), findsNothing);

      // Switch to Grid using the top-right swap pill.
      await tester.tap(find.text('Grid'));
      await settle();
      expect(find.text('0 of 4 (0%)'), findsOneWidget);
      expect(find.text('Individual'), findsOneWidget);
      expect(find.text('Proceed'), findsOneWidget);
      // Grid shows Undo in the top bar directly to the left of the swap pill.
      expect(find.byTooltip('Nothing to undo'), findsOneWidget);
      final gridSwapRect = tester.getRect(
        find.ancestor(
          of: find.byIcon(Symbols.swap_horiz_rounded),
          matching: find.byType(Container),
        ),
      );
      expect(gridSwapRect.width, closeTo(indSwapRect.width, 0.5));
      expect(gridSwapRect.height, closeTo(indSwapRect.height, 0.5));
      expect(gridSwapRect.right, closeTo(indSwapRect.right, 0.5));
      expect(gridSwapRect.top, closeTo(indSwapRect.top, 0.5));

      // Switch back to Individual via the swap pill.
      await tester.tap(find.text('Individual'));
      await settle();
      expect(find.text('1/4'), findsOneWidget);

      // Record stationary Discard button position before expanding Quick Move.
      final discardBefore = tester.getCenter(find.bySemanticsLabel('Discard'));

      // Pull up Quick Move dock by tapping the preset label ('General (+2)').
      expect(find.text('General (+2)'), findsOneWidget);
      await tester.tap(find.text('General (+2)'));
      await settle();

      // Action buttons stay stationary while Quick Move expands.
      final discardAfter = tester.getCenter(find.bySemanticsLabel('Discard'));
      expect(discardAfter.dy, closeTo(discardBefore.dy, 0.5));

      // Preset switcher shows General and Study; switch to Study.
      expect(find.text('Study'), findsOneWidget);
      await tester.tap(find.text('Study'));
      await settle();
      expect(appState.activeQuickMovePreset?.name, 'Study');
      final studyFirstFolder =
          appState.activeQuickMovePreset!.pinnedFolders.first.label;
      expect(find.text(studyFirstFolder), findsOneWidget);

      // Tapping a Quick Move folder marks Move and advances cleanly even when
      // swipeAnimationsEnabled is turned off (140ms fade fallback).
      await tester.runAsync(
        () => appState.updateSettings(
          appState.settings.copyWith(swipeAnimationsEnabled: false),
        ),
      );
      await settle();
      await tester.tap(find.text(studyFirstFolder));
      await settle();
      await pumpUntilFound(find.text('2/4'));
      // The count follows once the mark is saved.
      await pumpUntilFound(find.text('Proceed (1)'));
      expect(find.text('Proceed (1)'), findsOneWidget);

      // Jump directly to item 3 via filmstrip semantics label.
      await tester.tap(find.bySemanticsLabel(RegExp('^Item 3 of 4')));
      await pumpUntilFound(find.text('3/4'));

      // Enable proceedInTopBar: bottom Proceed disappears, top-bar green arrow appears.
      await tester.runAsync(
        () => appState.updateSettings(
          appState.settings.copyWith(proceedInTopBar: true),
        ),
      );
      await settle();
      expect(find.text('Proceed (1)'), findsNothing);
      expect(find.bySemanticsLabel('Proceed to Final Review'), findsOneWidget);

      // When a preset has no Quick Move folders, the collapsed dock omits
      // 'Add Quick Move folder' (pullbar sits directly above Proceed) and
      // shows it only when expanded.
      await tester.runAsync(() async {
        await appState.updateSettings(
          appState.settings.copyWith(proceedInTopBar: false),
        );
        for (final f in List.of(appState.activeQuickMovePreset!.folders)) {
          await appState.deleteMovePreset(f.id);
        }
      });
      await settle();
      expect(find.text('Add Quick Move folder'), findsNothing);
      await tester.tap(find.text('Study'));
      await settle();
      expect(find.text('Add Quick Move folder'), findsOneWidget);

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
    },
  );
}
