import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:whittle/design/design.dart';

import 'support/kit_harness.dart';

void main() {
  group('WButton', () {
    testWidgets('fires onPressed and is at least 48dp tall', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        kitApp(WButton.primary(label: 'Resume', onPressed: () => taps++)),
      );
      await tester.tap(find.text('Resume'));
      expect(taps, 1);
      expect(
        tester.getSize(find.byType(WButton)).height,
        greaterThanOrEqualTo(48),
      );
    });

    testWidgets('primary is ink, destructive is clay', (tester) async {
      await tester.pumpWidget(
        kitApp(
          Column(
            children: [
              WButton.primary(label: 'Keep going', onPressed: () {}),
              WButton.destructive(label: 'Free 340 MB', onPressed: () {}),
            ],
          ),
        ),
      );
      Color fillOf(String label) {
        final ink = tester.widget<Ink>(
          find.descendant(
            of: find.widgetWithText(WButton, label),
            matching: find.byType(Ink),
          ),
        );
        return (ink.decoration! as BoxDecoration).color!;
      }

      expect(fillOf('Keep going'), WColors.light.ink);
      expect(fillOf('Free 340 MB'), WColors.light.discard);
    });

    testWidgets('loading shows a spinner and ignores taps', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        kitApp(
          WButton.primary(
            label: 'Scan',
            loading: true,
            onPressed: () => taps++,
          ),
        ),
      );
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await tester.tap(find.byType(WButton));
      expect(taps, 0);
      expect(find.bySemanticsLabel('Scan, working'), findsOneWidget);
    });

    testWidgets('disabled when onPressed is null', (tester) async {
      await tester.pumpWidget(
        kitApp(
          const WButton.secondary(label: 'Choose a folder', onPressed: null),
        ),
      );
      final semantics = tester.getSemantics(find.byType(WButton));
      expect(semantics, isSemantics(hasEnabledState: true, isEnabled: false));
    });

    testWidgets('scales to 0.97 while pressed, not under reduced motion', (
      tester,
    ) async {
      Future<double> pressedScale({required bool reduce}) async {
        await tester.pumpWidget(
          kitApp(
            WButton.primary(label: 'Press', onPressed: () {}),
            reduceMotion: reduce,
          ),
        );
        final gesture = await tester.startGesture(
          tester.getCenter(find.byType(WButton)),
        );
        await tester.pump(const Duration(milliseconds: 200));
        final scale = tester
            .widget<AnimatedScale>(
              find.descendant(
                of: find.byType(WButton),
                matching: find.byType(AnimatedScale),
              ),
            )
            .scale;
        await gesture.up();
        await tester.pumpAndSettle();
        return scale;
      }

      expect(await pressedScale(reduce: false), 0.97);
      expect(await pressedScale(reduce: true), 1.0);
    });
  });

  group('WIconButton', () {
    testWidgets('is a 48dp target named by its tooltip', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        kitApp(
          WIconButton(
            icon: Symbols.undo_rounded,
            tooltip: 'Undo',
            badge: 3,
            onPressed: () => taps++,
          ),
        ),
      );
      expect(tester.getSize(find.byType(WIconButton)), const Size(48, 48));
      expect(find.bySemanticsLabel('Undo'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      await tester.tap(find.byType(WIconButton));
      expect(taps, 1);
    });
  });

  group('WListRow', () {
    testWidgets('shows title, subtitle, mono value and chevron', (
      tester,
    ) async {
      var taps = 0;
      await tester.pumpWidget(
        kitApp(
          WListRow(
            leading: const WRowIcon(Symbols.screenshot_rounded),
            title: 'Screenshots',
            subtitle: '214 files',
            value: '1.3 GB',
            chevron: true,
            onTap: () => taps++,
          ),
        ),
      );
      expect(find.text('Screenshots'), findsOneWidget);
      expect(find.text('214 files'), findsOneWidget);
      final value = tester.widget<Text>(find.text('1.3 GB'));
      expect(value.style!.fontFamily, WType.mono);
      expect(find.byIcon(Symbols.chevron_right_rounded), findsOneWidget);
      expect(
        tester.getSize(find.byType(WListRow)).height,
        greaterThanOrEqualTo(48),
      );
      await tester.tap(find.text('Screenshots'));
      expect(taps, 1);
    });
  });

  group('WChip', () {
    testWidgets('toggles, reports state, and keeps a 48dp target', (
      tester,
    ) async {
      var selected = false;
      await tester.pumpWidget(
        kitApp(
          StatefulBuilder(
            builder: (context, setState) => WChip(
              label: 'Photos',
              count: '214',
              selected: selected,
              onTap: () => setState(() => selected = !selected),
            ),
          ),
        ),
      );
      expect(tester.getSize(find.byType(WChip)).height, 48);
      await tester.tap(find.text('Photos'));
      await tester.pumpAndSettle();
      expect(selected, isTrue);
      expect(find.byIcon(Symbols.check_rounded), findsOneWidget);
      expect(
        tester.getSemantics(find.bySemanticsLabel('Photos, 214')),
        isSemantics(hasCheckedState: true, isChecked: true),
      );
    });

    testWidgets('partial shows a dash and is announced', (tester) async {
      await tester.pumpWidget(
        kitApp(WChip(label: 'Documents', partial: true, onTap: () {})),
      );
      expect(find.byIcon(Symbols.remove_rounded), findsOneWidget);
      expect(
        tester.getSemantics(find.bySemanticsLabel('Documents')),
        isSemantics(isCheckStateMixed: true),
      );
    });

    testWidgets('remove has its own target and callback', (tester) async {
      var removed = 0;
      var tapped = 0;
      await tester.pumpWidget(
        kitApp(
          WChip(
            label: 'Screenshots',
            onTap: () => tapped++,
            onRemove: () => removed++,
          ),
        ),
      );
      await tester.tap(find.byIcon(Symbols.close_rounded));
      expect(removed, 1);
      expect(tapped, 0);
      expect(find.bySemanticsLabel('Remove Screenshots'), findsOneWidget);
      // Remove target is a full 48 x 48 inside the pill, so the chip's
      // layout box ends where the pill does.
      final removeBox = find
          .ancestor(
            of: find.byIcon(Symbols.close_rounded),
            matching: find.byType(InkResponse),
          )
          .first;
      expect(tester.getSize(removeBox), const Size(48, 48));
      expect(
        tester.getTopRight(removeBox).dx,
        tester.getTopRight(find.byType(WChip)).dx,
      );
    });
  });

  group('WSegmented', () {
    testWidgets('switches value and slides the thumb', (tester) async {
      var value = 'grid';
      await tester.pumpWidget(
        kitApp(
          StatefulBuilder(
            builder: (context, setState) => WSegmented<String>(
              segments: const [
                WSegment(value: 'grid', label: 'Grid'),
                WSegment(value: 'cards', label: 'Cards'),
              ],
              selected: value,
              onChanged: (v) => setState(() => value = v),
            ),
          ),
        ),
      );
      expect(tester.getSize(find.byType(WSegmented<String>)).height, 48);
      final before = tester.getTopLeft(find.byType(AnimatedPositioned)).dx;
      await tester.tap(find.text('Cards'));
      await tester.pumpAndSettle();
      expect(value, 'cards');
      final after = tester.getTopLeft(find.byType(AnimatedPositioned)).dx;
      expect(after, greaterThan(before));
      final s = tester.getSemantics(find.bySemanticsLabel('Cards'));
      expect(s, isSemantics(isSelected: true));
    });
  });

  group('WBanner', () {
    testWidgets('runs action and dismiss', (tester) async {
      var actions = 0;
      var dismissed = 0;
      await tester.pumpWidget(
        kitApp(
          WBanner(
            message: 'Seeing some of your photos',
            actionLabel: 'Manage',
            onAction: () => actions++,
            onDismiss: () => dismissed++,
          ),
        ),
      );
      await tester.tap(find.text('Manage'));
      await tester.tap(find.byTooltip('Dismiss'));
      expect(actions, 1);
      expect(dismissed, 1);
    });

    testWidgets('warning uses the amber tint', (tester) async {
      await tester.pumpWidget(
        kitApp(
          const WBanner(
            tone: WBannerTone.warning,
            message: '3 files need a look',
          ),
        ),
      );
      final box = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byType(WBanner),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      expect(
        (box.decoration as BoxDecoration).color,
        WColors.light.warningTint,
      );
      expect(find.byIcon(Symbols.warning_rounded), findsOneWidget);
    });
  });

  group('WSnackbar', () {
    testWidgets('shows message with a working Undo', (tester) async {
      var undone = 0;
      await tester.pumpWidget(
        kitApp(
          Builder(
            builder: (context) => WButton.primary(
              label: 'Mark',
              onPressed: () => showWSnackbar(
                context,
                '12 files marked Discard',
                onUndo: () => undone++,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Mark'));
      await tester.pumpAndSettle();
      expect(find.text('12 files marked Discard'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(undone, 1);
    });
  });

  group('WBottomSheet', () {
    Widget opener({String title = 'Custom cleanup'}) => Builder(
      builder: (context) => WButton.primary(
        label: 'Open',
        onPressed: () => showWBottomSheet<void>(
          context: context,
          title: title,
          builder: (_) => const Text('Body'),
          footer: (ctx) => WButton.primary(
            label: 'Review 128 files',
            expand: true,
            onPressed: () => Navigator.of(ctx).pop(),
          ),
        ),
      ),
    );

    testWidgets('has handle, title, body and a sticky footer', (tester) async {
      await tester.pumpWidget(kitApp(opener()));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.byType(WDragHandle), findsOneWidget);
      expect(find.text('Custom cleanup'), findsOneWidget);
      expect(find.text('Body'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Review 128 files')).dy,
        greaterThan(tester.getTopLeft(find.text('Body')).dy),
      );
      await tester.tap(find.text('Review 128 files'));
      await tester.pumpAndSettle();
      expect(find.text('Body'), findsNothing);
    });

    testWidgets('fades in over 140ms under reduced motion', (tester) async {
      await tester.pumpWidget(kitApp(opener(), reduceMotion: true));
      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));
      final fade = tester.widget<FadeTransition>(
        find
            .ancestor(
              of: find.text('Body'),
              matching: find.byType(FadeTransition),
            )
            .first,
      );
      expect(fade.opacity.value, closeTo(0.5, 0.05));
      await tester.pump(const Duration(milliseconds: 80));
      expect(fade.opacity.value, 1);
      expect(find.byType(BottomSheet), findsNothing);
    });
  });

  group('WDecisionBadge', () {
    testWidgets('carries icon and word; Move carries its destination', (
      tester,
    ) async {
      await tester.pumpWidget(
        kitApp(
          const Column(
            children: [
              WDecisionBadge(decision: WDecision.discard),
              WDecisionBadge(decision: WDecision.keep),
              WDecisionBadge(
                decision: WDecision.move,
                destination: 'Screenshots',
              ),
            ],
          ),
        ),
      );
      expect(find.text('Discard'), findsOneWidget);
      expect(find.text('Keep'), findsOneWidget);
      expect(find.text('Screenshots'), findsOneWidget);
      expect(find.bySemanticsLabel('Move to Screenshots'), findsOneWidget);
      expect(find.byIcon(Symbols.delete_rounded), findsOneWidget);
    });

    testWidgets('compact keeps the word as its semantic label', (tester) async {
      await tester.pumpWidget(
        kitApp(const WDecisionBadge(decision: WDecision.keep, compact: true)),
      );
      expect(find.text('Keep'), findsNothing);
      expect(find.bySemanticsLabel('Keep'), findsOneWidget);
    });

    testWidgets('settles in from 0.9 scale when the decision changes', (
      tester,
    ) async {
      var d = WDecision.discard;
      late StateSetter set;
      await tester.pumpWidget(
        kitApp(
          StatefulBuilder(
            builder: (context, s) {
              set = s;
              return WDecisionBadge(decision: d);
            },
          ),
        ),
      );
      set(() => d = WDecision.keep);
      await tester.pump();
      final scale = tester.widget<ScaleTransition>(
        find
            .ancestor(
              of: find.text('Keep'),
              matching: find.byType(ScaleTransition),
            )
            .first,
      );
      expect(scale.scale.value, closeTo(0.9, 0.01));
      await tester.pumpAndSettle();
      expect(scale.scale.value, 1);
    });
  });

  group('WSectionHeader', () {
    testWidgets('keeps sentence case and is a header', (tester) async {
      await tester.pumpWidget(
        kitApp(
          WSectionHeader(
            title: 'Suggested cleanups',
            actionLabel: 'See all',
            onAction: () {},
          ),
        ),
      );
      expect(find.text('Suggested cleanups'), findsOneWidget);
      expect(find.text('SUGGESTED CLEANUPS'), findsNothing);
      final s = tester.getSemantics(find.text('Suggested cleanups'));
      expect(s, isSemantics(isHeader: true));
    });
  });

  group('WProgressBar', () {
    testWidgets('announces its value and tints by decision', (tester) async {
      await tester.pumpWidget(
        kitApp(
          const WProgressBar(
            value: 0.37,
            decision: WDecision.keep,
            semanticLabel: 'Session progress',
            semanticValue: '142 of 380',
          ),
        ),
      );
      await tester.pumpAndSettle();
      final s = tester.getSemantics(find.byType(WProgressBar));
      expect(s.label, 'Session progress');
      expect(s.value, '142 of 380');
      final bar = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(bar.color, WColors.light.keep);
      expect(bar.value, closeTo(0.37, 0.001));
    });
  });

  group('WEmptyState', () {
    testWidgets('one line and one button', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        kitApp(
          WEmptyState(
            art: WEmptyState.icon(Symbols.done_all_rounded),
            message: 'All caught up',
            actionLabel: 'View Trash',
            onAction: () => taps++,
          ),
        ),
      );
      expect(find.text('All caught up'), findsOneWidget);
      await tester.tap(find.text('View Trash'));
      expect(taps, 1);
      expect(find.byType(WButton), findsOneWidget);
    });
  });

  group('WCard', () {
    testWidgets('is a hairline surface; tappable when onTap is set', (
      tester,
    ) async {
      var taps = 0;
      await tester.pumpWidget(
        kitApp(
          WCard(onTap: () => taps++, child: const Text('Screenshots, March')),
        ),
      );
      await tester.tap(find.text('Screenshots, March'));
      expect(taps, 1);
      final material = tester.widget<Material>(
        find
            .descendant(of: find.byType(WCard), matching: find.byType(Material))
            .first,
      );
      expect(material.color, WColors.light.surface);
      final shape = material.shape! as RoundedRectangleBorder;
      expect(shape.side.color, WColors.light.hairline);
      expect(shape.borderRadius, WRadius.mdAll);
    });
  });

  group('TalkBack can press every control', () {
    Future<void> expectTappable(WidgetTester tester, String label) async {
      final node = tester.getSemantics(find.bySemanticsLabel(label));
      expect(
        node.getSemanticsData().hasAction(SemanticsAction.tap),
        isTrue,
        reason: '"$label" has no tap action',
      );
    }

    testWidgets('icon button, chip, chip remove, button', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        kitApp(
          Column(
            children: [
              WIconButton(
                icon: Symbols.more_vert_rounded,
                tooltip: 'More',
                onPressed: () {},
              ),
              WChip(label: 'Images', onTap: () {}),
              WChip(
                label: 'Downloads',
                onRemove: () {},
                removeTooltip: 'Close Downloads',
              ),
              WButton.primary(label: 'Resume', onPressed: () {}),
            ],
          ),
        ),
      );
      await expectTappable(tester, 'More');
      await expectTappable(tester, 'Images');
      await expectTappable(tester, 'Close Downloads');
      await expectTappable(tester, 'Resume');
      handle.dispose();
    });
  });
}
