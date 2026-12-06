import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/design/design.dart';

void main() {
  for (final (name, theme, c) in [
    ('light', WTheme.light(), WColors.light),
    ('dark', WTheme.dark(), WColors.dark),
  ]) {
    group('$name theme', () {
      test('is Material 3 with an explicit, ink-led scheme', () {
        expect(theme.useMaterial3, isTrue);
        expect(theme.brightness, c.brightness);
        expect(theme.colorScheme.primary, c.ink);
        expect(theme.colorScheme.onPrimary, c.onInk);
        // Decision hues stay out of chrome: errors are amber, tertiary ink.
        expect(theme.colorScheme.error, c.warning);
        expect(theme.colorScheme.tertiary, c.ink);
        expect(
          theme.textSelectionTheme.selectionColor!.toARGB32() & 0xFFFFFF,
          c.ink.toARGB32() & 0xFFFFFF,
        );
        expect(theme.colorScheme.surface, c.paper);
        expect(theme.colorScheme.surfaceTint, Colors.transparent);
        expect(theme.scaffoldBackgroundColor, c.paper);
        expect(theme.extension<WColors>(), same(c));
      });

      test('no scheme role is violet', () {
        final s = theme.colorScheme;
        final roles = [
          s.primary,
          s.primaryContainer,
          s.secondary,
          s.secondaryContainer,
          s.tertiary,
          s.tertiaryContainer,
          s.surface,
          s.surfaceContainer,
          s.surfaceContainerHigh,
          s.surfaceContainerHighest,
          s.outline,
          s.outlineVariant,
          s.inversePrimary,
          s.inverseSurface,
        ];
        for (final r in roles) {
          final hsl = HSLColor.fromColor(r);
          expect(
            hsl.hue >= 255 && hsl.hue <= 330 && hsl.saturation > 0.12,
            isFalse,
            reason: '$r is violet',
          );
        }
      });

      test('text theme stays on the five-step Geist scale', () {
        final sizes = <double?>{};
        final t = theme.textTheme;
        for (final s in [
          t.displayLarge,
          t.headlineMedium,
          t.titleLarge,
          t.titleMedium,
          t.bodyLarge,
          t.bodyMedium,
          t.bodySmall,
          t.labelLarge,
          t.labelSmall,
        ]) {
          expect(s!.fontFamily, WType.sans);
          sizes.add(s.fontSize);
        }
        expect(sizes.difference({28.0, 20.0, 16.0, 14.0, 12.0}), isEmpty);
      });

      test('uses the shared-axis page transition at 250ms', () {
        final builder =
            theme.pageTransitionsTheme.builders[TargetPlatform.android];
        expect(builder, isA<WSharedAxisPageTransitionsBuilder>());
        expect(builder!.transitionDuration, WDurations.page);
      });
    });
  }

  testWidgets('page transition is a 140ms fade under reduced motion', (
    tester,
  ) async {
    final key = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: key,
        theme: WTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: const Text('home'),
      ),
    );
    key.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const Text('next')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    final fade = tester.widget<FadeTransition>(
      find
          .ancestor(
            of: find.text('next'),
            matching: find.byType(FadeTransition),
          )
          .first,
    );
    expect(fade.opacity.value, closeTo(0.5, 0.05));
    // No horizontal travel while reduced.
    expect(tester.getTopLeft(find.text('next')).dx, 0);
    await tester.pump(const Duration(milliseconds: 80));
    expect(fade.opacity.value, 1);
    await tester.pumpAndSettle();
  });
}
