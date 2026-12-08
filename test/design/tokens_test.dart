import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/design/design.dart';

double contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  for (final (name, c) in [('light', WColors.light), ('dark', WColors.dark)]) {
    group('$name palette', () {
      test('text tokens meet AA (4.5:1) on every ground', () {
        for (final ground in [c.paper, c.surface]) {
          expect(contrast(c.ink, ground), greaterThanOrEqualTo(4.5));
          expect(contrast(c.inkMuted, ground), greaterThanOrEqualTo(4.5));
          expect(contrast(c.inkSubtle, ground), greaterThanOrEqualTo(4.5));
        }
        expect(contrast(c.inkMuted, c.sunken), greaterThanOrEqualTo(4.5));
        expect(contrast(c.onInk, c.ink), greaterThanOrEqualTo(4.5));
        final opaqueScrim = Color.alphaBlend(c.scrim, const Color(0xFF000000));
        expect(contrast(c.onScrim, opaqueScrim), greaterThanOrEqualTo(4.5));
      });

      test('each decision meets AA on its tint, the page and its fill', () {
        for (final d in WDecision.values) {
          final fg = c.decision(d);
          expect(
            contrast(fg, c.decisionTint(d)),
            greaterThanOrEqualTo(4.5),
            reason: '$d on tint',
          );
          expect(
            contrast(fg, c.paper),
            greaterThanOrEqualTo(4.5),
            reason: '$d on paper',
          );
          expect(
            contrast(fg, c.surface),
            greaterThanOrEqualTo(4.5),
            reason: '$d on surface',
          );
          expect(
            contrast(c.onDecision(d), fg),
            greaterThanOrEqualTo(4.5),
            reason: 'text on $d fill',
          );
        }
        expect(contrast(c.warning, c.warningTint), greaterThanOrEqualTo(4.5));
      });

      test('no violet anywhere in the palette', () {
        final colors = [
          c.paper,
          c.surface,
          c.sunken,
          c.ink,
          c.inkMuted,
          c.inkSubtle,
          c.onInk,
          c.hairline,
          c.border,
          c.discard,
          c.discardTint,
          c.keep,
          c.keepTint,
          c.move,
          c.moveTint,
          c.warning,
          c.warningTint,
        ];
        for (final color in colors) {
          final hsl = HSLColor.fromColor(color);
          final violet = hsl.hue >= 255 && hsl.hue <= 330;
          expect(
            violet && hsl.saturation > 0.12,
            isFalse,
            reason: '$color reads as violet',
          );
        }
      });

      test('decisions are the only saturated colours (plus warning)', () {
        final neutrals = [
          c.paper,
          c.surface,
          c.sunken,
          c.ink,
          c.inkMuted,
          c.inkSubtle,
          c.onInk,
          c.hairline,
          c.border,
        ];
        for (final n in neutrals) {
          // Chroma (max - min channel) stays low: warm-tinted, not coloured.
          final chroma =
              [n.r, n.g, n.b].reduce((a, b) => a > b ? a : b) -
              [n.r, n.g, n.b].reduce((a, b) => a < b ? a : b);
          expect(chroma, lessThan(0.08), reason: '$n should be a warm neutral');
        }
      });
    });
  }

  test('one radius scale: 8 / 12 / 20 / pill', () {
    expect([WRadius.sm, WRadius.md, WRadius.lg], [8, 12, 20]);
    expect(WRadius.pill, greaterThan(500));
  });

  test('five-step type scale in Geist, figures in Geist Mono tabular', () {
    final steps = [
      WType.display,
      WType.title,
      WType.body,
      WType.label,
      WType.caption,
    ];
    expect(steps.map((s) => s.fontSize), [28, 20, 16, 14, 12]);
    for (final s in steps) {
      expect(s.fontFamily, WType.sans);
    }
    final fig = WType.figures(WType.body);
    expect(fig.fontFamily, WType.mono);
    expect(fig.fontFeatures, contains(const FontFeature.tabularFigures()));
  });

  test('motion tokens match the brief', () {
    expect(WDurations.press, const Duration(milliseconds: 120));
    expect(WDurations.state, const Duration(milliseconds: 150));
    expect(WDurations.page, const Duration(milliseconds: 250));
    expect(WDurations.reducedFade, const Duration(milliseconds: 140));
    expect(WMotion.pressScale, 0.97);
    expect(WCurves.standard, const Cubic(0.23, 1, 0.32, 1));
    expect(WCurves.drawer, const Cubic(0.32, 0.72, 0, 1));
    expect(WSize.target, 48);
  });
}
