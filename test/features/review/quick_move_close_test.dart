import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/features/review/review_screen.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../../support/local_storage_gateway.dart';
import '../../support/temp_dir.dart';

/// Closing Quick Move brings the buttons back in front of the preview at
/// once, instead of behind it until the end.
void main() {
  testWidgets('the buttons stay in front while Quick Move closes', (
    tester,
  ) async {
    late Directory tempDir;
    late WhittleDatabase db;
    late WhittleAppState appState;
    late String sessionId;
    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('whittle_dock_');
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
        title: 'Dock',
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

    final keep = find.bySemanticsLabel('Keep');
    bool inFront() {
      // The top of the button, where the resting preview reaches behind it.
      final rect = tester.getRect(keep.first);
      final result = HitTestResult();
      tester.binding.hitTestInView(
        result,
        Offset(rect.center.dx, rect.top + 8),
        tester.view.viewId,
      );
      final button = tester.renderObject(keep.first);
      return result.path.any((entry) => entry.target == button);
    }

    expect(inFront(), isTrue);
    await tester.tap(find.textContaining('General').last);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Collapse'), findsOneWidget);

    final dock = find.byWidgetPredicate(
      (w) => w.runtimeType.toString() == '_QuickMoveDock',
    );
    await tester.tap(find.text('Collapse'));
    var checked = 0;
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      // Once the closing dock has slid below the button, nothing but the
      // preview could cover it.
      if (!tester.binding.hasScheduledFrame) break;
      if (tester.getRect(dock).top > tester.getRect(keep.first).top + 8) {
        expect(inFront(), isTrue, reason: 'frame $i of closing');
        checked++;
      }
    }
    expect(checked, greaterThan(2), reason: 'frames checked while closing');
    await tester.pump(const Duration(seconds: 1));
    expect(inFront(), isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await db.close();
      await deleteTempDir(tempDir);
    });
  });
}
