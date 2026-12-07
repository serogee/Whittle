import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../design/design.dart';
import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../domain/suggestion_rules.dart';
import '../../state/library_index.dart';
import '../../state/whittle_app_state.dart';
import '../cleanup/group_cleanup_screen.dart';
import '../duplicates/duplicate_images_screen.dart';
import '../files/files_screen.dart';
import '../sessions/sessions_screen.dart';
import '../settings/settings_screen.dart';
import '../shell/app_shell.dart';
import 'start_session.dart';

/// The one place the app starts from: what's in progress, what is worth
/// cleaning, and the ways to pick files yourself.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.embeddedInShell = false});

  final bool embeddedInShell;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  /// Suggestion being turned into a session; blocks double taps.
  String? _startingRuleId;

  @override
  Widget build(BuildContext context) {
    final state = WhittleScope.of(context);
    final c = WColors.of(context);
    final sessions = state.sessions;

    return Scaffold(
      backgroundColor: c.paper,
      body: SafeArea(
        top: !widget.embeddedInShell,
        bottom: false,
        child: RefreshIndicator(
          color: c.ink,
          onRefresh: state.libraryIndex.refresh,
          child: ListenableBuilder(
            listenable: state.libraryIndex,
            builder: (context, _) {
              final index = state.libraryIndex;
              return ListView(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.paddingOf(context).bottom + WSpace.xl,
                ),
                children: [
                  _Header(
                    index: index,
                    onMore: () => _showMenu(context, state),
                  ),
                  if (state.isDemoMode)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        WSpace.gutter,
                        0,
                        WSpace.gutter,
                        WSpace.xs,
                      ),
                      child: WBanner(
                        message: "You're looking at sample files.",
                        icon: Symbols.science_rounded,
                        actionLabel: 'Exit',
                        onAction: () => state.setDemoMode(false),
                      ),
                    ),
                  if (sessions.isNotEmpty) ...[
                    WSectionHeader(
                      title: 'In progress',
                      actionLabel: sessions.length > 1
                          ? 'See all ${sessions.length}'
                          : null,
                      onAction: sessions.length > 1
                          ? () => _openSessions(context)
                          : null,
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: WSpace.gutter,
                      ),
                      child: _ResumeCard(summary: sessions.first),
                    ),
                  ],
                  WSectionHeader(title: 'Suggested cleanups'),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: WSpace.gutter,
                    ),
                    child: _buildSuggestions(context, index),
                  ),
                  WSectionHeader(title: 'More ways to clean'),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: WSpace.gutter,
                    ),
                    child: WCard(
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: [
                          WListRow(
                            leading: const WRowIcon(
                              Symbols.folder_open_rounded,
                            ),
                            title: 'Browse files',
                            subtitle: 'Pick a folder and clean it',
                            chevron: true,
                            onTap: () {
                              final shell = AppShellScope.maybeOf(context);
                              if (shell != null) {
                                shell.openFiles();
                              } else {
                                _push(context, const FilesScreen());
                              }
                            },
                          ),
                          WListRow(
                            leading: const WRowIcon(Symbols.tune_rounded),
                            title: 'Group cleanup',
                            subtitle: 'Group by folder, type, or date',
                            chevron: true,
                            onTap: () {
                              final shell = AppShellScope.maybeOf(context);
                              if (shell != null) {
                                shell.openGroupCleanup();
                              } else {
                                _push(context, const GroupCleanupScreen());
                              }
                            },
                          ),
                          WListRow(
                            leading: const WRowIcon(
                              Symbols.photo_library_rounded,
                            ),
                            title: 'Duplicate files',
                            subtitle: 'Exact copies, checked byte by byte',
                            chevron: true,
                            onTap: () {
                              final shell = AppShellScope.maybeOf(context);
                              if (shell != null) {
                                shell.openDuplicates();
                              } else {
                                _push(context, const DuplicateImagesScreen());
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildSuggestions(BuildContext context, LibraryIndex index) {
    switch (index.status) {
      case LibraryStatus.empty:
      case LibraryStatus.scanning:
        return const WCard(
          child: _InlineStatus(
            busy: true,
            message: 'Looking through your files…',
          ),
        );
      case LibraryStatus.failed:
        return WCard(
          child: _InlineStatus(
            message: "Whittle couldn't read your files. Nothing was changed.",
            actionLabel: 'Try again',
            onAction: index.refresh,
          ),
        );
      case LibraryStatus.ready:
        if (index.suggestions.isEmpty) {
          return const WCard(
            child: _InlineStatus(
              message:
                  'Nothing obvious to clean right now. '
                  'Browse files or open Group cleanup below.',
            ),
          );
        }
        return WCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              for (final s in index.suggestions)
                WListRow(
                  leading: WRowIcon(_iconFor(s.rule)),
                  title: s.rule.title,
                  subtitle: s.rule.blurb,
                  value: '${s.count} (${formatBytes(s.bytes)})',
                  chevron: _startingRuleId != s.rule.id,
                  trailing: _startingRuleId == s.rule.id
                      ? const SizedBox.square(
                          dimension: WSize.iconSmall,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : null,
                  enabled: _startingRuleId == null,
                  onTap: () => _startSuggestion(context, index, s),
                ),
            ],
          ),
        );
    }
  }

  Future<void> _startSuggestion(
    BuildContext context,
    LibraryIndex index,
    Suggestion s,
  ) async {
    if (_startingRuleId != null) return;
    setState(() => _startingRuleId = s.rule.id);
    try {
      final files = await index.filesFor(s.rule);
      if (!context.mounted) return;
      await startCleanupSession(context, title: s.rule.title, files: files);
    } finally {
      if (mounted) setState(() => _startingRuleId = null);
    }
  }

  static IconData _iconFor(SuggestionRule rule) => switch (rule.id) {
    'screenshots' => Symbols.screenshot_rounded,
    'large' => Symbols.weight_rounded,
    'old-downloads' => Symbols.download_rounded,
    'videos' => Symbols.movie_rounded,
    'installers' => Symbols.android_rounded,
    _ => Symbols.folder_rounded,
  };

  Future<void> _showMenu(BuildContext context, WhittleAppState state) {
    return showWBottomSheet<void>(
      context: context,
      scrollable: false,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          WListRow(
            leading: const WRowIcon(Symbols.layers_rounded),
            title: 'Cleanups in progress',
            value: state.sessions.isEmpty ? null : '${state.sessions.length}',
            chevron: true,
            onTap: () {
              Navigator.of(ctx).pop();
              _openSessions(context);
            },
          ),
          WListRow(
            leading: const WRowIcon(Symbols.settings_rounded),
            title: 'Settings',
            chevron: true,
            onTap: () {
              Navigator.of(ctx).pop();
              _push(context, const SettingsScreen());
            },
          ),
          WListRow(
            leading: const WRowIcon(Symbols.science_rounded),
            title: state.isDemoMode
                ? 'Leave sample files'
                : 'Try with sample files',
            subtitle: state.isDemoMode
                ? 'Go back to the files on this phone'
                : 'Practise on made-up files. Nothing real is touched.',
            onTap: () {
              Navigator.of(ctx).pop();
              state.setDemoMode(!state.isDemoMode);
            },
          ),
        ],
      ),
    );
  }

  void _openSessions(BuildContext context) {
    final shell = AppShellScope.maybeOf(context);
    if (shell != null) {
      shell.openSessions();
    } else {
      _push(context, const SessionsScreen());
    }
  }

  Future<void> _push(BuildContext context, Widget screen) async {
    final state = WhittleScope.read(context);
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => screen));
    await state.refreshSessions();
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.index, required this.onMore});

  final LibraryIndex index;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final ready = index.status == LibraryStatus.ready && index.totalCount > 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        WSpace.gutter,
        WSpace.md,
        WSpace.xxs,
        WSpace.xs,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    'Whittle',
                    style: WType.display.copyWith(color: c.ink),
                  ),
                ),
                const SizedBox(height: WSpace.xxs),
                Text(
                  ready
                      ? '${index.totalCount} '
                            '${index.totalCount == 1 ? 'file' : 'files'}, '
                            '${formatBytes(index.totalBytes)} Whittle can see'
                      : 'Offline. Nothing leaves your phone.',
                  style: WType.figures(WType.caption)
                      .copyWith(color: c.inkMuted),
                ),
              ],
            ),
          ),
          WIconButton(
            icon: Symbols.more_vert_rounded,
            tooltip: 'More',
            onPressed: onMore,
          ),
        ],
      ),
    );
  }
}

class _ResumeCard extends StatelessWidget {
  const _ResumeCard({required this.summary});

  final SessionSummary summary;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final done = summary.isComplete;
    final detail = [
      '${summary.reviewedCount} of ${summary.totalCount} reviewed',
      if (summary.discardBytes > 0)
        '${formatBytes(summary.discardBytes)} to free',
    ].join(', ');
    return WCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            summary.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: WType.title.copyWith(color: c.ink),
          ),
          const SizedBox(height: WSpace.xs),
          WProgressBar(
            value: summary.progress,
            semanticLabel: 'Review progress',
            semanticValue: detail,
          ),
          const SizedBox(height: WSpace.xs),
          Text(
            detail,
            style: WType.figures(WType.caption).copyWith(color: c.inkMuted),
          ),
          const SizedBox(height: WSpace.md),
          WButton.primary(
            label: done ? 'Check and apply' : 'Resume',
            icon: done ? Symbols.checklist_rounded : Symbols.play_arrow_rounded,
            expand: true,
            onPressed: () =>
                resumeCleanupSession(context, summary.id, reviewDone: done),
          ),
        ],
      ),
    );
  }
}

class _InlineStatus extends StatelessWidget {
  const _InlineStatus({
    required this.message,
    this.busy = false,
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final bool busy;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            if (busy) ...[
              SizedBox.square(
                dimension: WSize.iconSmall,
                child: CircularProgressIndicator(strokeWidth: 2, color: c.ink),
              ),
              const SizedBox(width: WSpace.sm),
            ],
            Expanded(
              child: Text(
                message,
                style: WType.body.copyWith(color: c.inkMuted),
              ),
            ),
          ],
        ),
        if (actionLabel != null) ...[
          const SizedBox(height: WSpace.sm),
          WButton.secondary(label: actionLabel!, onPressed: onAction),
        ],
      ],
    );
  }
}
