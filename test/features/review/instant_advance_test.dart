import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/features/review/review_screen.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../../support/local_storage_gateway.dart';
import '../../support/temp_dir.dart';

/// A mark shows the next file at once, under the card that flies off.
void main() {
  testWidgets('Keep shows the next file in the next frame', (tester) async {
    late Directory tempDir;
    late WhittleDatabase db;
    late WhittleAppState appState;
    late String sessionId;
    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('whittle_instant_');
      await tempDir.delete(recursive: true);
      final gateway = LocalTestStorageGateway(customRoot: tempDir);
      db = WhittleDatabase(inMemory: true);
      appState = WhittleAppState(database: db, gatewayOverride: gateway);
      await appState.initialize();
      await gateway.seedTestPresets(appState);
      await appState.completeOnboarding();
      await db.saveSetting('coach_cards_seen', 'true');
      final files = (await gateway.listAllAccessibleFiles()).take(4).toList();
      sessionId = (await appState.createSession(
        title: 'Instant',
        subtitle: '4 files',
        files: files,
      )).id;
    });
    tester.view
      ..physicalSize = const Size(392, 850) * 3
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      WhittleScope(
        state: appState,
        child: MaterialApp(
          theme: WTheme.dark(),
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
    await tester.pump(const Duration(seconds: 1));
    final stages = find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == '_PreviewStage',
    );
    expect(stages, findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Keep'));
    await tester.pump();
    // The next file is there while the card still flies off over it.
    expect(find.text('2/4'), findsOneWidget);
    expect(stages, findsNWidgets(2));

    await tester.pump(const Duration(milliseconds: 300));
    expect(stages, findsOneWidget);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    expect(find.text('2/4'), findsOneWidget);
    final saved = await tester.runAsync(() => db.loadSession(sessionId));
    expect(saved!.decidedCount, 1);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await db.close();
      await deleteTempDir(tempDir);
    });
  });
}
