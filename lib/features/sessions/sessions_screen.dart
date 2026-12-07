import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../design/design.dart';
import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../state/whittle_app_state.dart';
import '../../widgets/whittle_rive_art.dart';
import '../home/start_session.dart';
import '../review/final_review_screen.dart';
import '../shell/app_shell.dart';

/// Every unfinished cleanup, newest first. Tap to pick up where you left
/// off; ⋯ checks the changes or finishes it.
class SessionsScreen extends StatelessWidget {
  const SessionsScreen({super.key, this.showBackButton = true});

  final bool showBackButton;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final state = WhittleScope.of(context);
    final sessions = state.sessions;

    return Scaffold(
      backgroundColor: c.paper,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(WSpace.xxs),
              child: Row(
                children: [
                  if (showBackButton)
                    WIconButton(
                      icon: Symbols.arrow_back_rounded,
                      tooltip: 'Back',
                      onPressed: () => Navigator.of(context).maybePop(),
                    )
                  else if (AppShellScope.maybeOf(context) != null)
                    WIconButton(
                      icon: Symbols.menu_rounded,
                      tooltip: 'Navigation menu',
                      onPressed: AppShellScope.maybeOf(context)!.openDrawer,
                    )
                  else
                    const SizedBox(width: WSpace.sm),
                  const SizedBox(width: WSpace.xxs),
                  Expanded(
                    child: Text(
                      'Cleanups in progress',
                      style: WType.title.copyWith(color: c.ink),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: sessions.isEmpty
                  ? const _Empty()
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(
                        WSpace.gutter,
                        WSpace.xs,
                        WSpace.gutter,
                        WSpace.lg,
                      ),
                      children: [
                        Text(
                          'Your choices are saved on this phone. Nothing '
                          'changes until you apply.',
                          style: WType.body.copyWith(color: c.inkMuted),
                        ),
                        const SizedBox(height: WSpace.md),
                        WCard(
                          padding: EdgeInsets.zero,
                          child: Column(
                            children: [
                              for (final s in sessions) _SessionRow(summary: s),
                            ],
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(WSpace.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const WhittleBirdMascot(mood: WhittleBirdMood.rest, size: 120),
            const SizedBox(height: WSpace.lg),
            Text('All caught up', style: WType.title.copyWith(color: c.ink)),
            const SizedBox(height: WSpace.xs),
            Text(
              'Start a cleanup from Home and it will wait here if you stop '
              'halfway.',
              textAlign: TextAlign.center,
              style: WType.body.copyWith(color: c.inkMuted),
            ),
            const SizedBox(height: WSpace.lg),
            WButton.secondary(
              label: 'Back to Home',
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          ],
        ),
      ),
    );
  }
}

class _SessionRow extends StatelessWidget {
  const _SessionRow({required this.summary});

  final SessionSummary summary;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final s = summary;
    final detail = [
      '${s.reviewedCount} of ${s.totalCount}',
      if (s.discardBytes > 0) '${formatBytes(s.discardBytes)} to free',
      formatShortDate(s.updatedAt),
    ].join(', ');
    return WListRow(
      leading: SizedBox.square(
        dimension: WSize.leading,
        child: Stack(
          alignment: Alignment.center,
          children: [
            CircularProgressIndicator(
              value: s.progress,
              strokeWidth: 3,
              color: c.ink,
              backgroundColor: c.sunken,
              semanticsLabel: 'Review progress',
              semanticsValue: '${(s.progress * 100).round()}%',
            ),
            if (s.isComplete)
              Icon(Symbols.check_rounded, size: WSize.iconSmall, color: c.ink),
          ],
        ),
      ),
      title: s.title,
      subtitle: detail,
      trailing: WIconButton(
        icon: Symbols.more_vert_rounded,
        tooltip: 'More for ${s.title}',
        onPressed: () => _more(context),
      ),
      onTap: () =>
          resumeCleanupSession(context, s.id, reviewDone: s.isComplete),
    );
  }

  Future<void> _more(BuildContext context) async {
    final state = WhittleScope.read(context);
    final s = summary;
    final pending = s.pendingCount;
    final action = await showWBottomSheet<String>(
      context: context,
      title: s.title,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          WListRow(
            leading: const WRowIcon(Symbols.play_arrow_rounded),
            title: s.isComplete ? 'Check and apply' : 'Resume',
            onTap: () => Navigator.of(ctx).pop('resume'),
          ),
          if (pending > 0 && !s.isComplete)
            WListRow(
              leading: const WRowIcon(Symbols.checklist_rounded),
              title: 'Check changes so far',
              subtitle: '$pending marked',
              onTap: () => Navigator.of(ctx).pop('check'),
            ),
          WListRow(
            leading: const WRowIcon(Symbols.close_rounded),
            title: 'Finish without applying',
            subtitle: 'Your files stay as they are',
            onTap: () => Navigator.of(ctx).pop('finish'),
          ),
        ],
      ),
    );
    if (!context.mounted || action == null) return;
    switch (action) {
      case 'resume':
        await resumeCleanupSession(context, s.id, reviewDone: s.isComplete);
      case 'check':
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => FinalReviewScreen(sessionId: s.id),
          ),
        );
        await state.refreshSessions();
      case 'finish':
        if (pending > 0) {
          final sure = await showWBottomSheet<bool>(
            context: context,
            title: 'Finish without applying?',
            builder: (ctx) => Text(
              '$pending ${pending == 1 ? 'choice' : 'choices'} will be '
              'dropped. No files change.',
              style: WType.body.copyWith(color: WColors.of(ctx).inkMuted),
            ),
            footer: (ctx) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                WButton.primary(
                  label: 'Finish',
                  expand: true,
                  onPressed: () => Navigator.of(ctx).pop(true),
                ),
                WButton.text(
                  label: 'Keep it',
                  expand: true,
                  onPressed: () => Navigator.of(ctx).pop(false),
                ),
              ],
            ),
          );
          if (sure != true) return;
        }
        await state.finishSession(s.id);
    }
  }
}
