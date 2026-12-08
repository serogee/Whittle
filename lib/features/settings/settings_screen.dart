import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../data/app_updater.dart';
import '../../design/design.dart';
import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../state/whittle_app_state.dart';
import '../../widgets/access_resume_observer.dart';
import '../onboarding/onboarding_screen.dart';
import 'manage_access_screen.dart';
import 'quick_move_screen.dart';

/// Four groups, each row showing its current value. Anything with more than
/// two choices opens a short sheet; anything with a list opens a screen.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, this.updater});

  /// Optional test hook for the manual Settings updater.
  final AppUpdater? updater;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen>
    with WidgetsBindingObserver, AccessResumeObserver {
  late final AppUpdater _updater = widget.updater ?? AppUpdater();
  AppVersionInfo _installedVersion = const AppVersionInfo(
    versionName: AppUpdater.fallbackVersionName,
    versionCode: AppUpdater.fallbackVersionCode,
  );

  @override
  void initState() {
    super.initState();
    unawaited(_loadInstalledVersion());
  }

  Future<void> _loadInstalledVersion() async {
    final info = await _updater.loadInstalledVersion();
    if (!mounted) return;
    setState(() => _installedVersion = info);
  }

  Future<void> _openUpdateSheet(BuildContext context) async {
    await showWBottomSheet<void>(
      context: context,
      title: 'App updates',
      builder: (_) => _UpdateSheetBody(
        updater: _updater,
        installedVersion: _installedVersion,
      ),
    );
  }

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
                WListRow(
                  leading: const WRowIcon(Symbols.swipe_rounded),
                  title: 'Swipe animations',
                  subtitle: 'Animate Keep, Discard, and Quick Move cards; uses a short fade when off',
                  trailing: Switch(
                    value: s.swipeAnimationsEnabled,
                    onChanged: (v) => state.updateSettings(
                      s.copyWith(swipeAnimationsEnabled: v),
                    ),
                  ),
                  onTap: () => state.updateSettings(
                    s.copyWith(
                      swipeAnimationsEnabled: !s.swipeAnimationsEnabled,
                    ),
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
                  subtitle: 'Auto-hide workspace tabs during Review',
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
                  subtitle: 'Your files stay on your phone. Internet is only used when you check for updates.',
                ),
                WListRow(
                  leading: const WRowIcon(Symbols.system_update_rounded),
                  title: 'Check for updates',
                  subtitle: 'Manual check via GitHub Releases',
                  value: _installedVersion.displayTag,
                  chevron: true,
                  onTap: () => _openUpdateSheet(context),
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

enum _UpdatePhase {
  checking,
  upToDate,
  available,
  downloading,
  permissionRequired,
  readyToInstall,
  error,
}

class _UpdateSheetBody extends StatefulWidget {
  const _UpdateSheetBody({
    required this.updater,
    required this.installedVersion,
  });

  final AppUpdater updater;
  final AppVersionInfo installedVersion;

  @override
  State<_UpdateSheetBody> createState() => _UpdateSheetBodyState();
}

class _UpdateSheetBodyState extends State<_UpdateSheetBody>
    with WidgetsBindingObserver {
  _UpdatePhase _phase = _UpdatePhase.checking;
  ReleaseUpdateInfo? _release;
  File? _downloadedApk;
  String? _errorMessage;
  int _receivedBytes = 0;
  int _totalBytes = 0;
  bool _cancelled = false;
  bool _waitingForInstallPerm = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_check());
  }

  @override
  void dispose() {
    _cancelled = true;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _waitingForInstallPerm &&
        _downloadedApk != null &&
        mounted) {
      unawaited(_retryInstallAfterPermission());
    }
  }

  Future<void> _retryInstallAfterPermission() async {
    final allowed = await widget.updater.canInstallPackages();
    if (!mounted || !allowed) return;
    _waitingForInstallPerm = false;
    await _triggerInstall();
  }

  Future<void> _check() async {
    setState(() {
      _phase = _UpdatePhase.checking;
      _errorMessage = null;
    });
    final res = await widget.updater.checkForUpdate(
      installedOverride: widget.installedVersion,
    );
    if (!mounted) return;
    switch (res.status) {
      case UpdateCheckStatus.upToDate:
        setState(() => _phase = _UpdatePhase.upToDate);
      case UpdateCheckStatus.available:
        setState(() {
          _release = res.release;
          _phase = _UpdatePhase.available;
        });
      case UpdateCheckStatus.error:
        setState(() {
          _errorMessage = res.errorMessage;
          _phase = _UpdatePhase.error;
        });
    }
  }

  Future<void> _downloadAndInstall() async {
    final release = _release;
    if (release == null) return;
    _cancelled = false;
    setState(() {
      _phase = _UpdatePhase.downloading;
      _receivedBytes = 0;
      _totalBytes = release.apkSizeBytes;
      _errorMessage = null;
    });
    try {
      final file = await widget.updater.downloadReleaseApk(
        release,
        isCancelled: () => _cancelled || !mounted,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _receivedBytes = received;
            _totalBytes = total;
          });
        },
      );
      if (!mounted) return;
      _downloadedApk = file;
      await _triggerInstall();
    } on UpdateDownloadCancelled {
      if (!mounted) return;
      setState(() => _phase = _UpdatePhase.available);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _errorMessage = "Couldn't download the update. Check your connection.";
        _phase = _UpdatePhase.error;
      });
    }
  }

  Future<void> _triggerInstall() async {
    final apk = _downloadedApk;
    if (apk == null) return;
    final res = await widget.updater.installApk(apk.path);
    if (!mounted) return;
    switch (res.status) {
      case ApkInstallStatus.launched:
        setState(() => _phase = _UpdatePhase.readyToInstall);
      case ApkInstallStatus.permissionRequired:
        _waitingForInstallPerm = true;
        setState(() => _phase = _UpdatePhase.permissionRequired);
      case ApkInstallStatus.failed:
        setState(() {
          _errorMessage = res.message ?? 'Could not start installer.';
          _phase = _UpdatePhase.error;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final currentTag = widget.installedVersion.displayTag;

    switch (_phase) {
      case _UpdatePhase.checking:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const WProgressBar(
              value: null,
              semanticLabel: 'Checking for updates',
            ),
            const SizedBox(height: WSpace.md),
            Text(
              'Checking GitHub for updates…',
              style: WType.body.copyWith(color: c.inkMuted),
            ),
            const SizedBox(height: WSpace.xs),
            Text(
              'Installed version: $currentTag',
              style: WType.figures(WType.caption).copyWith(color: c.inkSubtle),
            ),
          ],
        );

      case _UpdatePhase.upToDate:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Symbols.check_circle_rounded, color: c.keep, size: 24),
                const SizedBox(width: WSpace.xs),
                Expanded(
                  child: Text(
                    'You are up to date',
                    style: WType.body.copyWith(
                      color: c.ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: WSpace.xs),
            Text(
              'Whittle $currentTag is the latest release.',
              style: WType.body.copyWith(color: c.inkMuted),
            ),
            const SizedBox(height: WSpace.md),
            WButton.primary(
              label: 'Done',
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        );

      case _UpdatePhase.available:
        final release = _release!;
        final meta = [
          'Installed $currentTag',
          if (release.apkSizeBytes > 0) formatBytes(release.apkSizeBytes),
        ].join(' | ');
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Whittle ${release.version.tag} is available',
              style: WType.body.copyWith(
                color: c.ink,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              meta,
              style: WType.figures(WType.caption).copyWith(color: c.inkMuted),
            ),
            if (release.releaseNotes.isNotEmpty) ...[
              const SizedBox(height: WSpace.sm),
              Container(
                constraints: const BoxConstraints(maxHeight: 220),
                padding: const EdgeInsets.all(WSpace.sm),
                decoration: BoxDecoration(
                  color: c.sunken,
                  borderRadius: WRadius.mdAll,
                ),
                child: SingleChildScrollView(
                  child: Text(
                    release.releaseNotes,
                    style: WType.caption.copyWith(color: c.ink),
                  ),
                ),
              ),
            ],
            const SizedBox(height: WSpace.md),
            WButton.primary(
              label: 'Download & install',
              icon: Symbols.download_rounded,
              onPressed: _downloadAndInstall,
            ),
            const SizedBox(height: WSpace.xs),
            WButton.secondary(
              label: 'Later',
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        );

      case _UpdatePhase.downloading:
        final release = _release!;
        final fraction = _totalBytes > 0
            ? (_receivedBytes / _totalBytes).clamp(0.0, 1.0)
            : null;
        final percentText = fraction != null
            ? ' (${(fraction * 100).round()}%)'
            : '';
        final progressLabel = _totalBytes > 0
            ? '${formatBytes(_receivedBytes)} of ${formatBytes(_totalBytes)}$percentText'
            : '${formatBytes(_receivedBytes)} downloaded';
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Downloading ${release.version.tag}…',
              style: WType.body.copyWith(
                color: c.ink,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: WSpace.sm),
            WProgressBar(value: fraction, semanticLabel: 'Downloading update'),
            const SizedBox(height: WSpace.xs),
            Text(
              progressLabel,
              style: WType.figures(WType.caption).copyWith(color: c.inkMuted),
            ),
            const SizedBox(height: WSpace.md),
            WButton.secondary(
              label: 'Cancel',
              onPressed: () => _cancelled = true,
            ),
          ],
        );

      case _UpdatePhase.permissionRequired:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Allow Whittle to install updates',
              style: WType.body.copyWith(
                color: c.ink,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: WSpace.xs),
            Text(
              'Turn on "Allow from this source" in Android settings, then return here to install the update.',
              style: WType.body.copyWith(color: c.inkMuted),
            ),
            const SizedBox(height: WSpace.md),
            WButton.primary(
              label: 'Open settings',
              icon: Symbols.settings_rounded,
              onPressed: () async {
                _waitingForInstallPerm = true;
                await widget.updater.openInstallPackagesSettings();
              },
            ),
            const SizedBox(height: WSpace.xs),
            WButton.secondary(
              label: 'Install update',
              onPressed: _triggerInstall,
            ),
          ],
        );

      case _UpdatePhase.readyToInstall:
        final release = _release;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Update ready${release != null ? ' (${release.version.tag})' : ''}',
              style: WType.body.copyWith(
                color: c.ink,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: WSpace.xs),
            Text(
              'Follow the Android prompt to finish installing. Your sessions and settings stay intact.',
              style: WType.body.copyWith(color: c.inkMuted),
            ),
            const SizedBox(height: WSpace.md),
            WButton.primary(
              label: 'Install update',
              icon: Symbols.install_mobile_rounded,
              onPressed: _triggerInstall,
            ),
            const SizedBox(height: WSpace.xs),
            WButton.secondary(
              label: 'Close',
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        );

      case _UpdatePhase.error:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Symbols.warning_rounded, color: c.warning, size: 22),
                const SizedBox(width: WSpace.xs),
                Expanded(
                  child: Text(
                    'Update check failed',
                    style: WType.body.copyWith(
                      color: c.ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: WSpace.xs),
            Text(
              _errorMessage ?? "Couldn't check for updates right now.",
              style: WType.body.copyWith(color: c.inkMuted),
            ),
            const SizedBox(height: WSpace.md),
            WButton.primary(label: 'Try again', onPressed: _check),
            const SizedBox(height: WSpace.xs),
            WButton.secondary(
              label: 'Close',
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        );
    }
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
