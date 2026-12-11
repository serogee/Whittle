import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Takes the app off the screen and lets the work that this starts finish. A
/// review that closes still saves, and a database can't close while the test
/// clock holds that back.
Future<void> unmountApp(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  for (var i = 0; i < 12; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
}
