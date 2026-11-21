import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../state/whittle_app_state.dart';
import '../../theme/whittle_tokens.dart';
import '../../widgets/whittle_primitives.dart';
import '../../widgets/whittle_rive_art.dart';
import '../review/final_review_screen.dart';
import '../review/gallery_review_screen.dart';
import '../settings/settings_screen.dart';

class SessionsScreen extends StatelessWidget {
  const SessionsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final p = context.whittle;
    final state = WhittleScope.of(context);
    final sessions = state.sessions;

    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Sessions', style: WhittleTextStyles.largeTitle(p)),
                        Text(
                          'Resume where you left off. Pending decisions stay saved offline.',
                          style: WhittleTextStyles.meta(p),
                        ),
                      ],
                    ),
                  ),
                  WhittleCircleIconButton(
                    icon: CupertinoIcons.gear_alt,
                    size: 38,
                    tooltip: 'Settings',
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const SettingsScreen(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: sessions.isEmpty
                  ? _buildEmpty(p)
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 110),
                      itemCount: sessions.length,
                      separatorBuilder: (context, index) =>
                          const SizedBox(height: 12),
                      itemBuilder: (context, index) => _SessionCard(
                        session: sessions[index],
                        onResume: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => GalleryReviewScreen(
                                sessionId: sessions[index].id,
                              ),
                            ),
                          );
                          await state.refreshSessions();
                        },
                        onReviewChanges: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => FinalReviewScreen(
                                sessionId: sessions[index].id,
                              ),
                            ),
                          );
                          await state.refreshSessions();
                        },
                        onFinish: () =>
                            _handleFinish(context, state, sessions[index]),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmpty(WhittlePalette p) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const WhittleBirdMascot(
              mood: WhittleBirdMood.rest,
              size: 132,
              caption: 'All caught up. Time for a quick rest.',
            ),
            const SizedBox(height: 14),
            Text('No ongoing sessions',
                style: WhittleTextStyles.sectionTitle(p)),
            const SizedBox(height: 6),
            Text(
              'Start from "Clean" inside Files or build a batch in Fast Cleanup.',
              textAlign: TextAlign.center,
              style: WhittleTextStyles.meta(p),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _handleFinish(
    BuildContext context,
    WhittleAppState state,
    CleanupSession session,
  ) async {
    final p = context.whittle;
    if (session.pendingCount == 0) {
      await state.finishSession(session.id);
      return;
    }

    final action = await showWhittleModalSheet<String>(
      context: context,
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Pending decisions remaining',
                  style: WhittleTextStyles.sectionTitle(p)),
              const SizedBox(height: 6),
              Text(
                '${session.pendingCount} pending decisions have not been applied yet. Review them first or finish without changing any files.',
                style: WhittleTextStyles.meta(p),
              ),
              const SizedBox(height: 18),
              WhittlePillButton(
                label: 'Review changes (${session.pendingCount})',
                expanded: true,
                onTap: () => Navigator.of(ctx).pop('review'),
              ),
              const SizedBox(height: 10),
              WhittlePillButton(
                label: 'Finish without applying changes',
                variant: WhittleButtonVariant.secondary,
                expanded: true,
                onTap: () => Navigator.of(ctx).pop('discard_session'),
              ),
            ],
          ),
        );
      },
    );

    if (!context.mounted) return;
    if (action == 'review') {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => FinalReviewScreen(sessionId: session.id),
        ),
      );
      await state.refreshSessions();
    } else if (action == 'discard_session') {
      await state.finishSession(session.id);
    }
  }
}

class _SessionCard extends StatelessWidget {
  const _SessionCard({
    required this.session,
    required this.onResume,
    required this.onReviewChanges,
    required this.onFinish,
  });

  final CleanupSession session;
  final VoidCallback onResume;
  final VoidCallback onReviewChanges;
  final VoidCallback onFinish;

  @override
  Widget build(BuildContext context) {
    final p = context.whittle;
    final total = session.items.length;
    final reviewed = session.items
        .where((i) => i.applied || i.decision != DecisionType.unmarked)
        .length;
    final progress = total == 0 ? 0.0 : reviewed / total;

    return WhittlePressable(
      pressedScale: 0.985,
      onTap: onResume,
      child: WhittleGroupedCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        session.title,
                        style: WhittleTextStyles.sectionTitle(p),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${session.subtitle} · ${formatShortDate(session.updatedAt)}',
                        style: WhittleTextStyles.meta(p),
                      ),
                    ],
                  ),
                ),
                WhittleCircleIconButton(
                  icon: CupertinoIcons.xmark,
                  size: 32,
                  tooltip: 'Finish session',
                  onTap: onFinish,
                ),
              ],
            ),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 5,
                backgroundColor: p.surfaceSecondary,
                color: p.move,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                _statChip(
                  p,
                  '${session.pendingMoves.length} Move',
                  p.move,
                  p.moveSoft,
                ),
                const SizedBox(width: 6),
                _statChip(
                  p,
                  '${session.pendingDiscards.length} Discard',
                  p.discard,
                  p.discardSoft,
                ),
                const SizedBox(width: 6),
                _statChip(
                  p,
                  '${session.pendingKeeps.length} Keep',
                  p.keep,
                  p.keepSoft,
                ),
                const Spacer(),
                Text(
                  '$reviewed/$total',
                  style: WhittleTextStyles.caption(p),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: WhittlePillButton(
                    label: 'Resume',
                    compact: true,
                    onTap: onResume,
                  ),
                ),
                if (session.pendingCount > 0) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: WhittlePillButton(
                      label: 'Review (${session.pendingCount})',
                      compact: true,
                      variant: WhittleButtonVariant.secondary,
                      onTap: onReviewChanges,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _statChip(WhittlePalette p, String text, Color fg, Color bg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(WhittleRadii.pill),
      ),
      child: Text(
        text,
        style: WhittleTextStyles.caption(p).copyWith(color: fg),
      ),
    );
  }
}
