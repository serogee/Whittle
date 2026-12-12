import 'package:flutter/material.dart';

import '../../design/design.dart';
import '../../domain/models/cleanup_history.dart';
import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../state/whittle_app_state.dart';

/// How the user wants a cleanup to end.
enum _Finish { save, withoutSaving }

/// Ends a cleanup and tells whether it is closed. Asks first when there is
/// something to lose. Keeps can be saved on the way out, so those files are
/// not offered again.
Future<bool> finishCleanup(BuildContext context, String sessionId) async {
  final state = WhittleScope.read(context);
  final all = await state.db.loadSession(sessionId);
  if (all == null) return true;
  if (!context.mounted) return false;
  // Marks from other cleanups stay there, so nothing happens to those.
  final session = all.copyWith(
    items: [
      for (final i in all.items)
        if (!i.markedElsewhere) i,
    ],
  );

  final applied = session.items.any((i) => i.applied);
  final skipped = session.skippedCount;
  // Files of a group are offered again. Picked ones are not.
  final unseen =
      session.sourceKind == CleanupSourceKind.files.name &&
          session.sourceKey == null
      ? session.unseenCount
      : 0;
  if (session.pendingCount > 0 || skipped > 0 || unseen > 0) {
    final keeps = [
      for (final i in session.items)
        if (i.hasPendingDecision && i.decision == DecisionType.keep) i.itemId,
    ];
    var failed = 0;
    final how = await showWBottomSheet<_Finish>(
      context: context,
      title: unseen > 0
          ? '${formatCount(unseen)} ${unseen == 1 ? 'file' : 'files'} '
                'you picked ${unseen == 1 ? 'was' : 'were'} not reviewed'
          : applied
          ? 'Finish session?'
          : 'Finish without applying?',
      builder: (ctx) => Text(
        [
          if (unseen > 0)
            unseen == 1 ? 'It stays where it is.' : 'They stay where they are.',
          if (session.pendingCount > 0 || skipped > 0)
            _whatHappens(session, applied: applied, keeps: keeps.length),
        ].join(' '),
        style: WType.body.copyWith(color: WColors.of(ctx).inkMuted),
      ),
      footer: (_) => _Buttons(
        keeps: keeps.length,
        unseen: unseen > 0,
        onSave: () async {
          try {
            failed = await _saveKeeps(state, session, keeps);
          } catch (_) {
            failed = keeps.length;
          }
        },
      ),
    );
    if (how == null) return false;
    if (failed > 0) {
      if (context.mounted) {
        showWSnackbar(
          context,
          '$failed ${failed == 1 ? 'Keep' : 'Keeps'} could not be saved, so '
          'the cleanup is still open.',
        );
      }
      return false;
    }
  }
  await state.finishSession(sessionId);
  return true;
}

String _whatHappens(
  CleanupSession session, {
  required bool applied,
  required int keeps,
}) {
  final pending = session.pendingCount;
  final skipped = session.skippedCount;
  final marks = _marks(session);
  if (!applied) {
    return pending == 0
        ? 'No files change.'
        : keeps == 0
        ? 'Your marks are cleared and no files change.'
        : 'You marked $marks. No files change.';
  }
  return [
    'What you already applied stays.',
    if (keeps > 0)
      'You marked $marks, not applied yet.'
    else if (pending > 0)
      '$pending ${pending == 1 ? 'choice' : 'choices'} not applied yet will '
          'be dropped.',
    if (skipped > 0)
      '$skipped skipped '
          "${skipped == 1 ? 'file' : 'files'} won't come back here.",
    'No other files change.',
  ].join(' ');
}

/// "12 files Discard and 3 Keep"
String _marks(CleanupSession session) {
  final parts = <String>[];
  for (final (decision, label) in const [
    (DecisionType.discard, 'Discard'),
    (DecisionType.move, 'Move'),
    (DecisionType.keep, 'Keep'),
  ]) {
    final n = session.items
        .where((i) => i.hasPendingDecision && i.decision == decision)
        .length;
    if (n == 0) continue;
    final files = parts.isNotEmpty ? '' : (n == 1 ? 'file ' : 'files ');
    parts.add('${formatCount(n)} $files$label');
  }
  return parts.length < 2
      ? parts.join()
      : '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';
}

/// Applies only the Keeps. Returns how many did not go through.
Future<int> _saveKeeps(
  WhittleAppState state,
  CleanupSession session,
  List<String> keeps,
) async {
  final result = await state.sessionEngine.applyChanges(
    session: session,
    deletionPreference: state.settings.deletionPreference,
    confirmedPermanentFallbackIds: const {},
    itemIds: keeps.toSet(),
  );
  await state.afterApply(result.session);
  return keeps.length - result.summary.succeededCount;
}

class _Buttons extends StatefulWidget {
  const _Buttons({
    required this.keeps,
    required this.unseen,
    required this.onSave,
  });

  final int keeps;

  /// Some files were not looked at, so going on comes first.
  final bool unseen;
  final Future<void> Function() onSave;

  @override
  State<_Buttons> createState() => _ButtonsState();
}

class _ButtonsState extends State<_Buttons> {
  bool _saving = false;

  void _close([_Finish? how]) => Navigator.of(context).pop(how);

  Future<void> _save() async {
    setState(() => _saving = true);
    await widget.onSave();
    if (mounted) _close(_Finish.save);
  }

  @override
  Widget build(BuildContext context) {
    final keeps = widget.keeps;
    void withoutSaving() => _close(_Finish.withoutSaving);
    return PopScope(
      canPop: !_saving,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (keeps > 0) ...[
            WButton.primary(
              label: 'Save $keeps ${keeps == 1 ? 'keep' : 'keeps'} and finish',
              expand: true,
              loading: _saving,
              onPressed: _save,
            ),
            const SizedBox(height: WSpace.xs),
            WButton.secondary(
              label: 'Finish without saving',
              expand: true,
              onPressed: _saving ? null : withoutSaving,
            ),
          ] else if (widget.unseen) ...[
            WButton.primary(
              label: 'Keep reviewing',
              expand: true,
              onPressed: _close,
            ),
            const SizedBox(height: WSpace.xs),
            WButton.secondary(
              label: 'Finish anyway',
              expand: true,
              onPressed: withoutSaving,
            ),
          ] else
            WButton.primary(
              label: 'Finish session',
              expand: true,
              onPressed: withoutSaving,
            ),
          if (keeps > 0 || !widget.unseen)
            WButton.text(
              label: widget.unseen ? 'Keep reviewing' : 'Go back',
              expand: true,
              onPressed: _saving ? null : _close,
            ),
        ],
      ),
    );
  }
}
