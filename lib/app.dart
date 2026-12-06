import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'features/fast_cleanup/fast_cleanup_screen.dart';
import 'features/files/files_screen.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'features/sessions/sessions_screen.dart';
import 'features/setup/storage_access_screen.dart';
import 'state/whittle_app_state.dart';
import 'theme/whittle_motion.dart';
import 'theme/whittle_tokens.dart';
import 'widgets/whittle_primitives.dart';
import 'widgets/whittle_rive_art.dart';

class WhittleApp extends StatelessWidget {
  const WhittleApp({
    super.key,
    required this.appState,
  });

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
            theme: WhittleTheme.light(),
            darkTheme: WhittleTheme.dark(),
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
    return const _WhittleShell();
  }
}

class _BootSplash extends StatelessWidget {
  const _BootSplash();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(child: CupertinoActivityIndicator(radius: 14)),
    );
  }
}

class _WhittleShell extends StatefulWidget {
  const _WhittleShell();

  @override
  State<_WhittleShell> createState() => _WhittleShellState();
}

class _WhittleShellState extends State<_WhittleShell> {
  int _tabIndex = 0;

  static const _destinations = [
    (
      label: 'Files',
      icon: CupertinoIcons.folder_fill,
      riveAsset: WhittleRiveNavAsset.files,
    ),
    (
      label: 'Fast Cleanup',
      icon: CupertinoIcons.sparkles,
      riveAsset: WhittleRiveNavAsset.cleanup,
    ),
    (
      label: 'Sessions',
      icon: CupertinoIcons.layers_alt_fill,
      riveAsset: WhittleRiveNavAsset.sessions,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final p = context.whittle;
    final state = WhittleScope.of(context);
    final ongoingCount = state.sessions.length;

    return Scaffold(
      extendBody: true,
      body: IndexedStack(
        index: _tabIndex,
        children: const [
          FilesScreen(),
          FastCleanupScreen(),
          SessionsScreen(),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(WhittleRadii.pill),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
              child: Container(
                height: 62,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: BoxDecoration(
                  color: p.surfaceGlass,
                  borderRadius: BorderRadius.circular(WhittleRadii.pill),
                  border: Border.all(color: p.hairline, width: 1),
                  boxShadow: p.floatingShadows,
                ),
                child: Row(
                  children: [
                    for (int i = 0; i < _destinations.length; i++)
                      Expanded(
                        child: _NavPillItem(
                          label: _destinations[i].label,
                          icon: _destinations[i].icon,
                          riveAsset: _destinations[i].riveAsset,
                          selected: _tabIndex == i,
                          badgeCount: i == 2 && ongoingCount > 0
                              ? ongoingCount
                              : null,
                          onTap: () => setState(() => _tabIndex = i),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavPillItem extends StatelessWidget {
  const _NavPillItem({
    required this.label,
    required this.icon,
    required this.riveAsset,
    required this.selected,
    required this.onTap,
    this.badgeCount,
  });

  final String label;
  final IconData icon;
  final WhittleRiveNavAsset riveAsset;
  final bool selected;
  final VoidCallback onTap;
  final int? badgeCount;

  @override
  Widget build(BuildContext context) {
    final p = context.whittle;
    return WhittlePressable(
      pressedScale: 0.96,
      onTap: onTap,
      child: AnimatedContainer(
        duration: WhittleDurations.badge,
        curve: WhittleCurves.easeOut,
        decoration: BoxDecoration(
          color: selected ? p.surfaceSecondary : Colors.transparent,
          borderRadius: BorderRadius.circular(WhittleRadii.pill),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                WhittleRiveNavIcon(
                  asset: riveAsset,
                  selected: selected,
                  fallbackIcon: icon,
                  fallbackColor: selected ? p.inkPrimary : p.inkSecondary,
                  size: 24,
                ),
                if (badgeCount != null)
                  Positioned(
                    right: -10,
                    top: -4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: p.move,
                        borderRadius: BorderRadius.circular(WhittleRadii.pill),
                      ),
                      child: Text(
                        '$badgeCount',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                          fontFeatures: WhittleTextStyles.tabular,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: WhittleTextStyles.caption(p).copyWith(
                fontSize: 10,
                color: selected ? p.inkPrimary : p.inkSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
