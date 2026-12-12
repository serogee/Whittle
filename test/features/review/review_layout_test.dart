import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/features/review/review_screen.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../../support/local_storage_gateway.dart';
import '../../support/temp_dir.dart';

/// The review fits a phone upright and on its side, also with large text.
void main() {
  for (final (name, size, scale) in [
    ('upright', const Size(392, 850), 1.0),
    ('upright, largest text', const Size(392, 850), 2.0),
    ('on its side', const Size(850, 392), 1.0),
    ('on its side, large text', const Size(850, 392), 1.5),
  ]) {
    testWidgets('a phone $name', (tester) async {
      late Directory tempDir;
      late WhittleDatabase db;
      late WhittleAppState appState;
      late String sessionId;
      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('whittle_layout_');
        await tempDir.delete(recursive: true);
        final gateway = LocalTestStorageGateway(customRoot: tempDir);
        db = WhittleDatabase(inMemory: true);
        appState = WhittleAppState(database: db, gatewayOverride: gateway);
        await appState.initialize();
        await gateway.seedTestPresets(appState);
        await appState.completeOnboarding();
        await db.saveSetting('coach_cards_seen', 'true');
        // A short name leaves room that must not push Proceed in.
        await appState.renameQuickMovePreset(
          appState.activeQuickMovePreset!.id,
          'A',
        );
        final files = (await gateway.listAllAccessibleFiles()).take(4).toList();
        sessionId = (await appState.createSession(
          title: 'Layout',
          subtitle: '4 files',
          files: files,
        )).id;
      });
      tester.view
        ..physicalSize = size * 3
        ..devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        WhittleScope(
          state: appState,
          child: MaterialApp(
            theme: WTheme.dark(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                disableAnimations: true,
                textScaler: TextScaler.linear(scale),
              ),
              child: child!,
            ),
            home: ReviewScreen(sessionId: sessionId),
          ),
        ),
      );
      for (var i = 0; i < 40 && find.text('1/4').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);

      final preview = tester.getRect(
        find.byKey(const ValueKey('preview_hover_layer')),
      );
      final keep = tester.getRect(find.bySemanticsLabel('Keep').first);
      expect(preview.height, greaterThan(size.height * 0.4));
      expect(
        keep.top >= preview.bottom - 42 || keep.left >= preview.right,
        isTrue,
        reason: 'Keep is below or beside the preview',
      );
      final proceed = tester.getRect(
        find.byWidgetPredicate(
          (w) => w.runtimeType.toString() == '_ProceedPill',
        ),
      );
      expect(proceed.right, greaterThan(size.width - 24), reason: 'at the end');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await db.close();
        await deleteTempDir(tempDir);
      });
    });
  }
}
