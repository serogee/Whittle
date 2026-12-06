import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whittle/design/design.dart';

bool _fontsLoaded = false;

/// Loads Geist, Geist Mono and Material Symbols Rounded so goldens render
/// real glyphs instead of the test font's boxes.
Future<void> loadKitFonts() async {
  if (_fontsLoaded) return;
  Future<void> load(String family, List<String> assets) async {
    final loader = FontLoader(family);
    for (final a in assets) {
      loader.addFont(rootBundle.load(a));
    }
    await loader.load();
  }

  await load('Geist', [
    'assets/fonts/Geist-Regular.ttf',
    'assets/fonts/Geist-Medium.ttf',
    'assets/fonts/Geist-SemiBold.ttf',
  ]);
  await load('GeistMono', [
    'assets/fonts/GeistMono-Regular.ttf',
    'assets/fonts/GeistMono-Medium.ttf',
  ]);
  await load('packages/material_symbols_icons/MaterialSymbolsRounded', [
    'packages/material_symbols_icons/lib/fonts/MaterialSymbolsRounded.ttf',
  ]);
  _fontsLoaded = true;
}

/// Wraps [child] in a MaterialApp on the Whittle theme.
Widget kitApp(
  Widget child, {
  bool dark = false,
  bool reduceMotion = false,
  bool scaffold = true,
}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: WTheme.light(),
    darkTheme: WTheme.dark(),
    themeMode: dark ? ThemeMode.dark : ThemeMode.light,
    builder: (context, app) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
      child: app!,
    ),
    home: scaffold ? Scaffold(body: Center(child: child)) : child,
  );
}
