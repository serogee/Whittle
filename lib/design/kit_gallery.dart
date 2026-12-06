// Dev-only gallery of the Whittle design kit. Not wired into the app.
//
// Run it on a device with:
//   flutter run -t lib/design/kit_gallery.dart

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'design.dart';

void main() => runApp(const KitGalleryApp());

/// Hosts [KitGallery] in a MaterialApp with a light/dark switch.
class KitGalleryApp extends StatefulWidget {
  const KitGalleryApp({super.key, this.initialMode = ThemeMode.light});

  final ThemeMode initialMode;

  @override
  State<KitGalleryApp> createState() => _KitGalleryAppState();
}

class _KitGalleryAppState extends State<KitGalleryApp> {
  late ThemeMode _mode = widget.initialMode;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Whittle kit',
      theme: WTheme.light(),
      darkTheme: WTheme.dark(),
      themeMode: _mode,
      home: KitGallery(
        dark: _mode == ThemeMode.dark,
        onToggleDark: () => setState(
          () => _mode = _mode == ThemeMode.dark
              ? ThemeMode.light
              : ThemeMode.dark,
        ),
      ),
    );
  }
}

/// Every kit component on one scrolling page, with realistic Whittle copy.
class KitGallery extends StatefulWidget {
  const KitGallery({super.key, this.dark = false, this.onToggleDark});

  final bool dark;
  final VoidCallback? onToggleDark;

  @override
  State<KitGallery> createState() => _KitGalleryState();
}

class _KitGalleryState extends State<KitGallery> {
  String _view = 'grid';
  final Set<String> _types = {'Photos'};
  bool _bannerVisible = true;
  WDecision _tile = WDecision.discard;
  double _progress = 0.37;
  bool _loading = false;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Whittle kit'),
        actions: [
          WIconButton(
            icon: widget.dark
                ? Symbols.light_mode_rounded
                : Symbols.dark_mode_rounded,
            tooltip: widget.dark ? 'Light theme' : 'Dark theme',
            onPressed: widget.onToggleDark,
          ),
          const SizedBox(width: WSpace.xxs),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: WSpace.xxl),
        children: [
          // Decisions first: the signature mark.
          const WSectionHeader(title: 'Decisions'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
            child: Wrap(
              spacing: WSpace.xs,
              runSpacing: WSpace.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const WDecisionBadge(decision: WDecision.discard),
                const WDecisionBadge(decision: WDecision.keep),
                const WDecisionBadge(
                  decision: WDecision.move,
                  destination: 'Screenshots',
                ),
                GestureDetector(
                  onTap: () => setState(
                    () => _tile = WDecision
                        .values[(_tile.index + 1) % WDecision.values.length],
                  ),
                  child: WDecisionBadge(decision: _tile, compact: true),
                ),
              ],
            ),
          ),

          const WSectionHeader(title: 'Type'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '340 MB will be freed',
                  style: WType.display.copyWith(color: c.ink),
                ),
                const SizedBox(height: WSpace.xs),
                Text('Final review', style: WType.title.copyWith(color: c.ink)),
                const SizedBox(height: WSpace.xs),
                Text(
                  'Nothing changes on your phone until you press the button below.',
                  style: WType.body.copyWith(color: c.ink),
                ),
                const SizedBox(height: WSpace.xs),
                Text(
                  'Quick Move folders',
                  style: WType.label.copyWith(color: c.inkMuted),
                ),
                Text(
                  'Saved on this phone only',
                  style: WType.caption.copyWith(color: c.inkMuted),
                ),
                const SizedBox(height: WSpace.xs),
                Text(
                  '142 of 380 · 1.3 GB',
                  style: WType.figures(WType.body).copyWith(color: c.ink),
                ),
              ],
            ),
          ),

          const WSectionHeader(title: 'Buttons'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                WButton.primary(
                  label: 'Resume',
                  icon: Symbols.play_arrow_rounded,
                  expand: true,
                  onPressed: () {},
                ),
                const SizedBox(height: WSpace.xs),
                Row(
                  children: [
                    Expanded(
                      child: WButton.secondary(
                        label: 'Choose a folder',
                        expand: true,
                        onPressed: () {},
                      ),
                    ),
                    const SizedBox(width: WSpace.xs),
                    Expanded(
                      child: WButton.primary(
                        label: _loading ? 'Scanning' : 'Scan',
                        loading: _loading,
                        expand: true,
                        onPressed: () {
                          setState(() => _loading = true);
                          Future.delayed(const Duration(seconds: 2), () {
                            if (mounted) setState(() => _loading = false);
                          });
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: WSpace.xs),
                WButton.destructive(
                  label: 'Free 340 MB',
                  icon: Symbols.delete_rounded,
                  expand: true,
                  onPressed: () {},
                ),
                const SizedBox(height: WSpace.xxs),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    WButton.text(label: 'Keep reviewing', onPressed: () {}),
                    const WButton.secondary(label: 'Disabled', onPressed: null),
                  ],
                ),
              ],
            ),
          ),

          const WSectionHeader(title: 'Icon buttons'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: WSpace.xs),
            child: Row(
              children: [
                WIconButton(
                  icon: Symbols.search_rounded,
                  tooltip: 'Search',
                  onPressed: () {},
                ),
                WIconButton(
                  icon: Symbols.grid_view_rounded,
                  tooltip: 'Grid view',
                  selected: true,
                  onPressed: () {},
                ),
                WIconButton(
                  icon: Symbols.undo_rounded,
                  tooltip: 'Undo',
                  badge: 3,
                  onPressed: () {},
                ),
                WIconButton(
                  icon: Symbols.more_vert_rounded,
                  tooltip: 'More options',
                  onPressed: () {},
                ),
                const WIconButton(
                  icon: Symbols.redo_rounded,
                  tooltip: 'Redo',
                  onPressed: null,
                ),
              ],
            ),
          ),

          WSectionHeader(
            title: 'Suggested cleanups',
            actionLabel: 'See all',
            onAction: () {},
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
            child: WCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  WListRow(
                    leading: const WRowIcon(Symbols.screenshot_rounded),
                    title: 'Screenshots',
                    subtitle: '214 files',
                    value: '1.3 GB',
                    chevron: true,
                    onTap: () {},
                  ),
                  Divider(height: 1, indent: 68, color: c.hairline),
                  WListRow(
                    leading: const WRowIcon(Symbols.download_rounded),
                    title: 'Old downloads',
                    subtitle: 'Older than 6 months',
                    value: '842 MB',
                    chevron: true,
                    onTap: () {},
                  ),
                  Divider(height: 1, indent: 68, color: c.hairline),
                  WListRow(
                    leading: WRowThumbnail(
                      child: Icon(
                        Symbols.image_rounded,
                        size: WSize.iconSmall,
                        color: c.inkMuted,
                      ),
                    ),
                    title: 'IMG_2041.jpg',
                    subtitle: 'Camera · 12 Mar',
                    trailing: const WDecisionBadge(
                      decision: WDecision.move,
                      destination: 'Trips',
                    ),
                  ),
                ],
              ),
            ),
          ),

          const WSectionHeader(title: 'Card'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
            child: WCard(
              onTap: () {},
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Screenshots, March',
                    style: WType.title.copyWith(color: c.ink),
                  ),
                  const SizedBox(height: WSpace.xxs),
                  Text(
                    '142 of 380 · 1.3 GB to free',
                    style: WType.figures(WType.label)
                        .copyWith(color: c.inkMuted),
                  ),
                  const SizedBox(height: WSpace.sm),
                  WProgressBar(
                    value: _progress,
                    semanticLabel: 'Session progress',
                    semanticValue: '142 of 380',
                  ),
                  const SizedBox(height: WSpace.md),
                  WButton.primary(
                    label: 'Resume',
                    expand: true,
                    onPressed: () => setState(
                      () => _progress = _progress >= 1 ? 0.1 : _progress + 0.15,
                    ),
                  ),
                ],
              ),
            ),
          ),

          const WSectionHeader(title: 'Chips'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
            child: Wrap(
              spacing: WSpace.xs,
              children: [
                for (final t in const ['Photos', 'Videos', 'Documents'])
                  WChip(
                    label: t,
                    selected: _types.contains(t),
                    partial: t == 'Documents',
                    count: t == 'Photos' ? '214' : null,
                    onTap: () => setState(
                      () =>
                          _types.contains(t) ? _types.remove(t) : _types.add(t),
                    ),
                  ),
                WChip(
                  label: 'Screenshots',
                  icon: Symbols.folder_rounded,
                  onTap: () {},
                  onRemove: () {},
                ),
                WChip(
                  label: 'Add folder',
                  icon: Symbols.add_rounded,
                  onTap: () {},
                ),
              ],
            ),
          ),

          const WSectionHeader(title: 'Segmented'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
            child: Align(
              alignment: Alignment.centerLeft,
              child: WSegmented<String>(
                segments: const [
                  WSegment(
                    value: 'grid',
                    label: 'Grid',
                    icon: Symbols.grid_view_rounded,
                  ),
                  WSegment(
                    value: 'cards',
                    label: 'Cards',
                    icon: Symbols.view_carousel_rounded,
                  ),
                ],
                selected: _view,
                onChanged: (v) => setState(() => _view = v),
              ),
            ),
          ),

          const WSectionHeader(title: 'Banners'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
            child: Column(
              children: [
                if (_bannerVisible)
                  WBanner(
                    message: 'Seeing some of your photos',
                    actionLabel: 'Manage',
                    onAction: () {},
                    onDismiss: () => setState(() => _bannerVisible = false),
                  ),
                const SizedBox(height: WSpace.xs),
                WBanner(
                  tone: WBannerTone.warning,
                  message: '3 files are in a folder you no longer share',
                  actionLabel: 'Fix',
                  onAction: () {},
                ),
              ],
            ),
          ),

          const WSectionHeader(title: 'Progress'),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: WSpace.gutter),
            child: Column(
              children: [
                WProgressBar(value: 0.62, decision: WDecision.discard),
                SizedBox(height: WSpace.sm),
                WProgressBar(value: null, semanticLabel: 'Scanning'),
              ],
            ),
          ),

          const WSectionHeader(title: 'Sheet and snackbar'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: WSpace.gutter),
            child: Wrap(
              spacing: WSpace.xs,
              children: [
                WButton.secondary(
                  label: 'Open sheet',
                  onPressed: () => _openSheet(context),
                ),
                WButton.secondary(
                  label: 'Show snackbar',
                  onPressed: () => showWSnackbar(
                    context,
                    '12 files marked Discard',
                    onUndo: () {},
                  ),
                ),
              ],
            ),
          ),

          const WSectionHeader(title: 'Empty state'),
          WEmptyState(
            art: WEmptyState.icon(Symbols.done_all_rounded),
            message: 'All caught up',
            actionLabel: 'View Trash',
            onAction: () {},
          ),
        ],
      ),
    );
  }

  void _openSheet(BuildContext context) {
    showWBottomSheet<void>(
      context: context,
      title: 'Custom cleanup',
      builder: (ctx) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const WSectionHeader(title: 'Type', padding: EdgeInsets.zero),
          Wrap(
            spacing: WSpace.xs,
            children: [
              WChip(label: 'Photos', selected: true, onTap: () {}),
              WChip(label: 'Videos', onTap: () {}),
              WChip(label: 'Documents', partial: true, onTap: () {}),
            ],
          ),
          const WSectionHeader(title: 'When', padding: EdgeInsets.zero),
          WSegmented<int>(
            expand: true,
            segments: const [
              WSegment(value: 0, label: 'Any time'),
              WSegment(value: 1, label: '6 months+'),
              WSegment(value: 2, label: '1 year+'),
            ],
            selected: 1,
            onChanged: (_) {},
          ),
        ],
      ),
      footer: (ctx) => WButton.primary(
        label: 'Review 128 files · 1.2 GB',
        expand: true,
        onPressed: () => Navigator.of(ctx).pop(),
      ),
    );
  }
}
