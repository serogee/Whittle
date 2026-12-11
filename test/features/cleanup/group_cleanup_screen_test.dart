import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/local_storage_gateway.dart';

import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/domain/cleanup_grouping.dart';
import 'package:whittle/features/cleanup/group_cleanup_screen.dart';
import 'package:whittle/state/whittle_app_state.dart';

void main() {
  testWidgets(
    'GroupCleanupScreen switches grouping, filters (Simple/Advanced), sort, and search',
    (WidgetTester tester) async {
      late Directory tempDir;
      late WhittleDatabase db;
      late WhittleAppState appState;

      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('whittle_group_ui_');
        await tempDir.delete(recursive: true);
        final gateway = LocalTestStorageGateway(customRoot: tempDir);
        db = WhittleDatabase(inMemory: true);
        appState = WhittleAppState(database: db, gatewayOverride: gateway);
        await appState.initialize();
        await appState.completeOnboarding();
        await appState.libraryIndex.load();
      });

      // Each database read needs its own turn.
      Future<void> settle() async {
        for (var i = 0; i < 6; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: WhittleScope(
            state: appState,
            child: MaterialApp(
              theme: WTheme.light(),
              home: const GroupCleanupScreen(),
            ),
          ),
        ),
      );
      await settle();

      expect(find.text('Group cleanup'), findsOneWidget);
      expect(find.text('Duplicates'), findsOneWidget);
      expect(find.text('Folder'), findsOneWidget);
      expect(find.text('Filters'), findsOneWidget);
      expect(find.text('Largest size'), findsOneWidget);

      Future<void> tapSheetRow(String label) async {
        final row = find.ancestor(
          of: find.text(label),
          matching: find.byType(WListRow),
        );
        expect(row, findsOneWidget);
        tester.widget<WListRow>(row.first).onTap?.call();
        await settle();
      }

      // Switch Grouping to File type.
      await tester.tap(find.text('Folder'));
      await settle();
      await tapSheetRow('File type');
      expect(find.text('File type'), findsOneWidget);
      expect(find.text('Images'), findsOneWidget);

      // Open Filters sheet, toggle Simple -> Advanced, pick 50 item limit, apply.
      await tester.tap(find.text('Filters'));
      await settle();
      expect(find.text('Simple'), findsOneWidget);
      expect(find.text('Advanced'), findsOneWidget);
      final advSegment = find.ancestor(
        of: find.text('Advanced'),
        matching: find.byType(WSegmented<bool>),
      );
      tester.widget<WSegmented<bool>>(advSegment.first).onChanged?.call(true);
      await settle();
      final limitSegment = find.ancestor(
        of: find.text('50'),
        matching: find.byType(WSegmented<CleanupItemLimit>),
      );
      tester
          .widget<WSegmented<CleanupItemLimit>>(limitSegment.first)
          .onChanged
          ?.call(CleanupItemLimit.newest50);
      await settle();
      final applyBtn = find.ancestor(
        of: find.text('Apply filters'),
        matching: find.byType(WButton),
      );
      tester.widget<WButton>(applyBtn.first).onPressed?.call();
      await settle();
      expect(find.text('Filters (1)'), findsOneWidget);

      // Switch Grouping to Month while preserving the active filter badge.
      await tester.tap(find.text('File type'));
      await settle();
      await tapSheetRow('Month');
      expect(find.text('Month'), findsOneWidget);
      expect(find.text('Newest'), findsOneWidget);
      expect(find.text('Filters (1)'), findsOneWidget);

      // Change Sort to Alphabetical (A-Z).
      await tester.tap(find.text('Newest'));
      await settle();
      await tapSheetRow('Alphabetical (A-Z)');
      expect(find.text('Alphabetical (A-Z)'), findsOneWidget);

      // Search waits for a pause in typing, then shows the groups it finds.
      await tester.tap(find.text('Month'));
      await settle();
      await tapSheetRow('Folder');
      expect(find.text('Camera'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'sunset');
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Downloads'), findsOneWidget, reason: 'still typing');
      await settle();
      expect(find.text('Camera'), findsOneWidget);
      expect(find.text('Downloads'), findsNothing);
      await tester.enterText(find.byType(TextField), '');
      await settle();
      expect(find.text('Downloads'), findsOneWidget);

      // Tapping a group card opens directly in Individual Review (showing Grid pill).
      await tester.tap(find.byType(WCard).first);
      for (var i = 0; i < 4; i++) {
        await settle();
      }
      expect(find.text('Grid'), findsOneWidget);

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
