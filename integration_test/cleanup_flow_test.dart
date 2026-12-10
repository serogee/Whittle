// End-to-end cleanup journey on a real device or emulator using an isolated
// local test storage directory:
//
//   flutter test integration_test/cleanup_flow_test.dart -d emulator-5554
//
// Welcome -> scan -> Home -> Screenshots -> mark two in the grid -> Final
// Review -> free the space -> result -> Home shows fewer screenshots.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:whittle/app.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../test/support/local_storage_gateway.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  /// Pumps real frames until [finder] matches, or fails after [timeout].
  /// (pumpAndSettle would wait forever on the animated bird.)
  Future<void> waitFor(
    WidgetTester tester,
    Finder finder, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final end = DateTime.now().add(timeout);
    while (finder.evaluate().isEmpty) {
      if (DateTime.now().isAfter(end)) {
        fail('Timed out waiting for $finder');
      }
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tapWhenShown(WidgetTester tester, Finder finder) async {
    await waitFor(tester, finder);
    await tester.tap(finder.first);
    await tester.pump(const Duration(milliseconds: 400));
  }

  testWidgets('Cleanup flow: from first launch to freed space', (tester) async {
    final root = Directory(
      '${(await getTemporaryDirectory()).path}/whittle_it_'
      '${DateTime.now().millisecondsSinceEpoch}',
    );
    final db = WhittleDatabase(inMemory: true);
    final state = WhittleAppState(
      database: db,
      gatewayOverride: LocalTestStorageGateway(customRoot: root),
    );
    await state.initialize();

    await tester.pumpWidget(WhittleApp(appState: state));

    // 1. Welcome, then the scan hands over to Home.
    await tapWhenShown(tester, find.text('Get started'));
    await waitFor(tester, find.text('Suggested cleanups'));
    expect(find.text('Screenshots'), findsOneWidget);

    // 2. One tap starts a cleanup of screenshots.
    await tapWhenShown(tester, find.text('Screenshots'));
    await tapWhenShown(tester, find.text('Grid'));
    await waitFor(tester, find.text('0 of 6 (0%)'));

    // 3. Two grid taps mark two files Discard.
    for (final name in ['Class_Schedule_Fall', 'Screenshot_20261205_Chat']) {
      await tapWhenShown(tester, find.bySemanticsLabel(RegExp('^$name')));
    }
    await waitFor(tester, find.textContaining('2 to discard'));

    // 4. Final Review: one action frees the space.
    await tapWhenShown(tester, find.text('Proceed (2)'));
    await waitFor(tester, find.text('will be freed'));
    await tapWhenShown(tester, find.textContaining(RegExp(r'^Free ')));
    // Local test files may need confirmation when permanent delete is used.
    final finish = find.text('Finish session');
    for (var i = 0; i < 20 && finish.evaluate().isEmpty; i++) {
      for (final label in ['Discard them too', 'Delete them for good']) {
        final button = find.text(label);
        if (button.evaluate().isNotEmpty) {
          await tester.tap(button.first);
          await tester.pump(const Duration(milliseconds: 400));
        }
      }
      await tester.pump(const Duration(milliseconds: 250));
    }

    // 5. The result, then back Home with the count updated.
    await waitFor(tester, finish);
    expect(find.textContaining('You freed'), findsOneWidget);
    await tapWhenShown(tester, finish);
    await waitFor(tester, find.text('Suggested cleanups'));
    await state.libraryIndex.settled;
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.text('4 left'),
      findsOneWidget,
      reason: 'Screenshots went from 6 to 4',
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await db.close();
    if (await root.exists()) await root.delete(recursive: true);
  });
}
