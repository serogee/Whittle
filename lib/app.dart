import 'package:flutter/material.dart';

import 'design/design.dart';
import 'features/home/home_screen.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'features/setup/storage_access_screen.dart';
import 'state/whittle_app_state.dart';
import 'theme/whittle_tokens.dart';

class WhittleApp extends StatelessWidget {
  const WhittleApp({super.key, required this.appState});

  final WhittleAppState appState;

  @override
  Widget build(BuildContext context) {
    // MaterialApp rebuilds only when the theme changes. Everything else
    // listens through WhittleScope below the Navigator.
    return WhittleScope(
      state: appState,
      child: ValueListenableBuilder<ThemeMode>(
        valueListenable: appState.themeModeListenable,
        builder: (context, mode, _) {
          return MaterialApp(
            title: 'Whittle',
            debugShowCheckedModeBanner: false,
            theme: _withLegacyPalette(WTheme.light(), WhittlePalette.light),
            darkTheme: _withLegacyPalette(WTheme.dark(), WhittlePalette.dark),
            themeMode: mode,
            home: const _RootGate(),
          );
        },
      ),
    );
  }
}

/// Picks the first screen from app state: splash, onboarding, access or shell.
class _RootGate extends StatelessWidget {
  const _RootGate();

  @override
  Widget build(BuildContext context) {
    final state = WhittleScope.of(context);
    if (!state.isInitialized) return const _BootSplash();
    if (!state.settings.onboardingCompleted) return const OnboardingScreen();
    if (!state.accessStatus.hasAnyAccess) return const StorageAccessScreen();
    return const HomeScreen();
  }
}

class _BootSplash extends StatelessWidget {
  const _BootSplash();

  @override
  Widget build(BuildContext context) {
    // Boot takes a moment; a blank page avoids a flash of spinner.
    return const Scaffold(body: SizedBox.shrink());
  }
}

/// Screens not yet moved to the design kit still read `context.whittle`;
/// keep their palette in the theme so they follow light and dark mode.
ThemeData _withLegacyPalette(ThemeData theme, WhittlePalette legacy) {
  return theme.copyWith(extensions: [...theme.extensions.values, legacy]);
}
