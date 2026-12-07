import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../design/design.dart';
import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../state/whittle_app_state.dart';
import '../onboarding/onboarding_screen.dart';
import 'manage_access_screen.dart';
import 'quick_move_screen.dart';

/// Four groups, each row showing its current value. Anything with more than
/// two choices opens a short sheet; anything with a list opens a screen.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final state = WhittleScope.of(context);
    final s = state.settings;
    final access = state.accessStatus;
    final folders = access.locations
        .where((l) => l.sourceType == FileSourceType.saf)
        .length;
    final presetGroups = state.quickMovePresets.length;

    void push(Widget screen) =>
        Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => screen));

    return Scaffold(
      backgroundColor: c.paper,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: WSpace.xl),
          children: [
            Padding(
              padding: const EdgeInsets.all(WSpace.xxs),
              child: Row(
                children: [
                  WIconButton(
                    icon: Symbols.arrow_back_rounded,
                    tooltip: 'Back',
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: WSpace.xxs),
                  Text('Settings', style: WType.title.copyWith(color: c.ink)),
                ],
              ),
            ),

            const WSectionHeader(title: 'Access'),
            _Group(
              children: [
                WListRow(
                  leading: const WRowIcon(Symbols.sd_storage_rounded),
                  title: 'All Files Access',
                  subtitle: 'Unlocks the full file browser',
                  value: access.hasAllFilesAccess ? 'Allowed' : 'Off',
                  chevron: true,
                  onTap: () {
                    if (access.hasAllFilesAccess) {
                      push(const ManageAccessScreen());
                    } else {
                      state.requestAllFilesAccess();
                    }
                  },
                ),
                WListRow(
                  leading: const WRowIcon(Symbols.photo_library_rounded),
                  title: 'Photos and videos',
                  value: access.hasMediaAccess ? 'Allowed' : 'Off',
                  chevron: true,
                  onTap: () => push(const ManageAccessScreen()),
                ),
                WListRow(
                  leading: const WRowIcon(Symbols.folder_open_rounded),
                  title: 'Folders',
                  value: _count(folders, 'folder'),
                  chevron: true,
                  onTap: () => push(const ManageAccessScreen()),
                ),
              ],
            ),

            const WSectionHeader(title: 'Cleaning'),
            _Group(
              children: [
                WListRow(
                  leading: const WRowIcon(Symbols.delete_rounded),
                  title: 'When I discard',
                  value:
                      s.deletionPreference ==
                          DeletionPreference.trashWhenAvailable
                      ? 'Move to Trash'
                      : 'Delete now',
                  chevron: true,
                  onTap: () async {
                    final next = await showChoiceSheet<DeletionPreference>(
                      context,
                      title: 'When I discard',
                      selected: s.deletionPreference,
                      options: const [
                        ChoiceOption(
                          DeletionPreference.trashWhenAvailable,
                          'Move to Trash',
                          'You can restore files for 30 days. Folders you add '
                              'have no Trash; Whittle asks first.',
                        ),
                        ChoiceOption(
                          DeletionPreference.permanentlyDelete,
                          'Delete now',
                          'Frees space right away. It cannot be undone.',
                        ),
                      ],
                    );
                    if (next != null) {
                      await state.updateSettings(
                        s.copyWith(deletionPreference: next),
                      );
                    }
                  },
                ),
                WListRow(
                  leading: const WRowIcon(Symbols.drive_file_move_rounded),
                  title: 'Quick Move presets',
                  subtitle: 'Named groups of destination folders',
                  value: _count(presetGroups, 'preset'),
                  chevron: true,
                  onTap: () => push(const QuickMoveScreen()),
                ),
                WListRow(
                  leading: const WRowIcon(Symbols.arrow_forward_rounded),
                  title: 'Proceed button in top bar',
                  subtitle: 'Show a green arrow in Individual Review for taller previews',
                  trailing: Switch(
                    value: s.proceedInTopBar,
                    onChanged: (v) =>
                        state.updateSettings(s.copyWith(proceedInTopBar: v)),
                  ),
                  onTap: () => state.updateSettings(
                    s.copyWith(proceedInTopBar: !s.proceedInTopBar),
                  ),
                ),
              ],
            ),

            const WSectionHeader(title: 'Display'),
            _Group(
              children: [
                WListRow(
                  leading: const WRowIcon(Symbols.tab_rounded),
                  title: 'App-wide tabs',
                  subtitle: 'Open folders, cleanup, and sessions as closable tabs beside Home',
                  trailing: Switch(
                    value: s.appWideTabs,
                    onChanged: (v) =>
                        state.updateSettings(s.copyWith(appWideTabs: v)),
                  ),
                  onTap: () => state.updateSettings(
                    s.copyWith(appWideTabs: !s.appWideTabs),
                  ),
                ),
                WListRow(
                  leading: const WRowIcon(Symbols.fullscreen_rounded),
                  title: 'Hide tabs in review',
                  subtitle: 'Auto-hide tabs during Individual Review',
                  trailing: Switch(
                    value: s.hideTabsInIndividualReview,
                    onChanged: (v) => state.updateSettings(
                      s.copyWith(hideTabsInIndividualReview: v),
                    ),
                  ),
                  onTap: () => state.updateSettings(
                    s.copyWith(
                      hideTabsInIndividualReview: !s.hideTabsInIndividualReview,
                    ),
                  ),
                ),
                WListRow(
                  leading: const WRowIcon(Symbols.sort_rounded),
                  title: 'Sort files by',
                  value: s.sortField.label,
                  chevron: true,
                  onTap: () async {
                    final next = await showChoiceSheet<SortField>(
                      context,
                      title: 'Sort files by',
                      selected: s.sortField,
                      options: [
                        for (final f in SortField.values)
                          ChoiceOption(f, f.label),
                      ],
                    );
                    if (next != null) {
                      await state.updateSettings(s.copyWith(sortField: next));
                    }
                  },
                ),
                WListRow(
                  leading: const WRowIcon(Symbols.grid_view_rounded),
                  title: 'Grid size',
                  value: s.galleryDensity.label,
                  chevron: true,
                  onTap: () async {
                    final next = await showChoiceSheet<GalleryDensity>(
                      context,
                      title: 'Grid size',
                      selected: s.galleryDensity,
                      options: [
                        for (final d in GalleryDensity.values)
                          ChoiceOption(d, d.label, '${d.columns} per row'),
                      ],
                    );
                    if (next != null) {
                      await state.updateSettings(
                        s.copyWith(galleryDensity: next),
                      );
                    }
                  },
                ),
                WListRow(
                  leading: const WRowIcon(Symbols.contrast_rounded),
                  title: 'Theme',
                  value: _themeLabel(s.themeMode),
                  chevron: true,
                  onTap: () async {
                    final next = await showChoiceSheet<String>(
                      context,
                      title: 'Theme',
                      selected: s.themeMode,
                      options: const [
                        ChoiceOption('system', 'Same as phone'),
                        ChoiceOption('light', 'Light'),
                        ChoiceOption('dark', 'Dark'),
                      ],
                    );
                    if (next != null) {
                      await state.updateSettings(s.copyWith(themeMode: next));
                    }
                  },
                ),
              ],
            ),

            const WSectionHeader(title: 'About & privacy'),
            _Group(
              children: [
                const WListRow(
                  leading: WRowIcon(Symbols.wifi_off_rounded),
                  title: 'Works offline',
                  subtitle: 'No account, no internet, nothing uploaded.',
                ),
                WListRow(
                  leading: const WRowIcon(Symbols.replay_rounded),
                  title: 'Replay intro',
                  chevron: true,
                  onTap: () => push(const OnboardingScreen(isReplay: true)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String _count(int n, String noun) =>
      n == 0 ? 'None' : '$n $noun${n == 1 ? '' : 's'}';

  static String _themeLabel(String mode) => switch (mode) {
    'light' => 'Light',
    'dark' => 'Dark',
    _ => 'Same as phone',
  };
}

class _Group extends StatelessWidget {
  const _Group({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
      child: WCard(
        padding: EdgeInsets.zero,
        child: Column(children: children),
      ),
    );
  }
}

class ChoiceOption<T> {
  const ChoiceOption(this.value, this.label, [this.detail]);

  final T value;
  final String label;
  final String? detail;
}

/// A short list of mutually exclusive choices; picking one closes the sheet.
Future<T?> showChoiceSheet<T>(
  BuildContext context, {
  required String title,
  required T selected,
  required List<ChoiceOption<T>> options,
}) {
  return showWBottomSheet<T>(
    context: context,
    title: title,
    builder: (ctx) {
      final c = WColors.of(ctx);
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final o in options)
            Semantics(
              selected: o.value == selected,
              inMutuallyExclusiveGroup: true,
              child: WListRow(
                title: o.label,
                subtitle: o.detail,
                trailing: o.value == selected
                    ? Icon(Symbols.check_rounded, color: c.ink)
                    : null,
                onTap: () => Navigator.of(ctx).pop(o.value),
              ),
            ),
        ],
      );
    },
  );
}
