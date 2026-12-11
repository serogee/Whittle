import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:whittle/data/whittle_database.dart';
import 'package:whittle/design/design.dart';
import 'package:whittle/domain/models/cleanup_session.dart';
import 'package:whittle/domain/models/file_entry.dart';
import 'package:whittle/features/duplicates/duplicate_images_screen.dart';
import 'package:whittle/features/review/final_review_screen.dart';
import 'package:whittle/state/whittle_app_state.dart';

import '../../support/scripted_gateway.dart';
import '../../support/temp_dir.dart';
import '../../support/unmount.dart';

/// Two duplicate cleanups must never delete both copies of a file unasked.
void main() {
  late Directory tempDir;
  late WhittleDatabase db;
  late WhittleAppState appState;
  late _TwoCopies gateway;
  late FileEntry original;
  late FileEntry copy;

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> waitFor(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
      await settle(tester);
    }
    expect(finder, findsWidgets);
  }

  Future<void> press(WidgetTester tester, String label) async {
    final button = find.byWidgetPredicate(
      (w) => w is WButton && w.label == label,
      description: 'button "$label"',
    );
    await waitFor(tester, button);
    tester.widget<WButton>(button.last).onPressed!();
    await settle(tester);
  }

  Future<void> open(WidgetTester tester, {bool dark = false}) async {
    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('whittle_last_copy_');
      await tempDir.delete(recursive: true);
      gateway = _TwoCopies(customRoot: tempDir);
      await gateway.initialize();
      final dir = await Directory('${tempDir.path}/pair').create();
      for (final name in ['Sunset.jpg', 'Sunset (1).jpg']) {
        await File('${dir.path}/$name').writeAsBytes(List.filled(2048, 7));
      }
      await File('${dir.path}/Sunset.jpg').setLastModified(DateTime(2026));
      gateway.only = dir.path;
      db = WhittleDatabase(inMemory: true);
      appState = WhittleAppState(database: db, gatewayOverride: gateway);
      await appState.initialize();
      final files = await gateway.listAllAccessibleFiles();
      original = files.firstWhere((f) => f.name == 'Sunset.jpg');
      copy = files.firstWhere((f) => f.name == 'Sunset (1).jpg');
    });
  }

  /// A duplicate cleanup that discards [file] and relies on [other].
  Future<String> discard(
    WidgetTester tester,
    FileEntry file,
    FileEntry other,
  ) async => (await tester.runAsync(() async {
    final session = await appState.createSession(
      title: 'Duplicate photos',
      subtitle: '',
      files: [file],
      copies: {
        file.uri: [other],
      },
    );
    await appState.sessionEngine.updatePendingDecisionFromFinalReview(
      session: session,
      itemId: session.items.single.itemId,
      newDecision: DecisionType.discard,
    );
    return session.id;
  }))!;

  Future<void> show(
    WidgetTester tester,
    Widget screen, {
    Brightness brightness = Brightness.light,
    double textScale = 1,
  }) => tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(
        disableAnimations: true,
        size: const Size(800, 600),
        textScaler: TextScaler.linear(textScale),
      ),
      child: WhittleScope(
        state: appState,
        child: MaterialApp(
          theme: brightness == Brightness.light
              ? WTheme.light()
              : WTheme.dark(),
          home: screen,
        ),
      ),
    ),
  );

  Future<void> close(WidgetTester tester) async {
    var settled = false;
    appState.libraryIndex.settled.then((_) => settled = true);
    for (var i = 0; i < 40 && !settled; i++) {
      await settle(tester);
    }
    await unmountApp(tester);
    await tester.runAsync(() async {
      await db.close();
      await deleteTempDir(tempDir);
    });
  }

  testWidgets('a copy marked in another cleanup is locked', (tester) async {
    await open(tester);
    await discard(tester, copy, original);
    await show(tester, const DuplicateImagesScreen());
    await waitFor(tester, find.text('Marked Discard in another cleanup'));
    expect(find.byIcon(Symbols.lock_rounded), findsOneWidget);
    // The other copy is the only one that stays, so there are no extras.
    expect(find.text('Select every extra copy'), findsNothing);

    await tester.tap(find.text('Sunset (1).jpg'));
    await settle(tester);
    expect(find.textContaining('Review 1 copy'), findsNothing);

    // Picking the last one still asks.
    await tester.tap(find.text('Sunset.jpg'));
    await settle(tester);
    await waitFor(tester, find.textContaining('Review 1 copy'));
    final review = find.byWidgetPredicate(
      (w) => w is WButton && w.label.startsWith('Review 1 copy'),
    );
    tester.widget<WButton>(review).onPressed!();
    await waitFor(tester, find.text('No copy would be left'));
    await press(tester, 'Keep one of each');
    expect(find.textContaining('Review 1 copy'), findsNothing);
    await close(tester);
  });

  testWidgets('the scan saves the other copies with a new cleanup', (
    tester,
  ) async {
    await open(tester);
    await show(tester, const DuplicateImagesScreen());
    await press(tester, 'Select every extra copy');
    final review = find.byWidgetPredicate(
      (w) => w is WButton && w.label.startsWith('Review 1 copy'),
    );
    await waitFor(tester, review);
    tester.widget<WButton>(review).onPressed!();
    await waitFor(tester, find.text('Check before applying'));
    final sessions = (await tester.runAsync(db.loadAllSessions))!;
    final item = sessions.single.items.single;
    expect(item.file.name, 'Sunset (1).jpg');
    expect([for (final f in item.copies) f.name], ['Sunset.jpg']);
    await close(tester);
  });

  Future<void> pressApply(WidgetTester tester) async {
    final cta = find.byWidgetPredicate(
      (w) => w is WButton && w.label.startsWith('Free '),
    );
    await waitFor(tester, cta);
    tester.widget<WButton>(cta.first).onPressed!();
    await settle(tester);
  }

  for (final (brightness, scale) in const [
    (Brightness.light, 1.0),
    (Brightness.dark, 1.6),
  ]) {
    testWidgets('applying asks when the other copy went meanwhile '
        '(${brightness.name}, text $scale)', (tester) async {
      await open(tester);
      final id = await discard(tester, copy, original);
      await tester.runAsync(() => File(original.uri).delete());
      await show(
        tester,
        FinalReviewScreen(sessionId: id),
        brightness: brightness,
        textScale: scale,
      );
      await pressApply(tester);
      await waitFor(tester, find.text('No copy would be left'));
      expect(tester.takeException(), isNull);
      await press(tester, 'Keep this copy');
      expect(await tester.runAsync(File(copy.uri).exists), isTrue);
      final item = (await tester.runAsync(() => db.loadSession(id)))!
          .items
          .single;
      expect(item.decision, DecisionType.unmarked);
      expect(item.applied, isFalse);
      await close(tester);
    });
  }

  testWidgets('applying asks when another cleanup discards the other copy', (
    tester,
  ) async {
    await open(tester);
    final id = await discard(tester, copy, original);
    await discard(tester, original, copy);
    await show(tester, FinalReviewScreen(sessionId: id));
    await pressApply(tester);
    await waitFor(tester, find.text('No copy would be left'));
    await close(tester);
  });

  testWidgets('applying does not ask while a copy stays', (tester) async {
    await open(tester);
    final id = await discard(tester, copy, original);
    await show(tester, FinalReviewScreen(sessionId: id));
    await pressApply(tester);
    await waitFor(tester, find.textContaining('sorted'));
    expect(await tester.runAsync(File(original.uri).exists), isTrue);
    expect(await tester.runAsync(File(copy.uri).exists), isFalse);
    await close(tester);
  });
}

/// Sees only the two copies, so a scan finds exactly one group.
class _TwoCopies extends ScriptedGateway {
  _TwoCopies({super.customRoot});

  late String only;

  @override
  Future<List<FileEntry>> listAllAccessibleFiles({
    bool excludeProtected = true,
  }) => listDirectory(only, recursive: false, excludeProtected: false);
}
