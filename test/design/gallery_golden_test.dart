// Golden renders of the kit gallery, light and dark, at a phone width.
//
// Regenerate after an intentional visual change:
//   flutter test test/design --update-goldens

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/design/kit_gallery.dart';

import 'support/kit_harness.dart';

void main() {
  setUpAll(loadKitFonts);

  for (final dark in [false, true]) {
    final name = dark ? 'dark' : 'light';
    testWidgets('kit gallery, $name', (tester) async {
      // 412dp-wide phone, tall enough to hold the whole gallery.
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize = const Size(412 * 2, 2620 * 2);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        KitGalleryApp(initialMode: dark ? ThemeMode.dark : ThemeMode.light),
      );
      // The indeterminate bar never settles; pump a fixed time instead.
      await tester.pump(const Duration(milliseconds: 400));

      await expectLater(
        find.byType(KitGallery),
        matchesGoldenFile('goldens/kit_gallery_$name.png'),
      );
    });
  }
}
