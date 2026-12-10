import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../design/design.dart';
import '../../domain/library_reviews.dart';
import '../../domain/models/cleanup_history.dart';
import '../../domain/models/cleanup_session.dart';
import '../../domain/models/file_entry.dart';
import '../../state/review_controller.dart';
import '../../state/whittle_app_state.dart';
import '../review/final_review_screen.dart';
import '../review/review_screen.dart';
import '../shell/app_shell.dart';

/// Where a cleanup comes from, so an unfinished one can be found again.
class CleanupSource {
  const CleanupSource({required this.kind, required this.key, this.filter});

  final CleanupSourceKind kind;

  /// See [SessionSummary.sourceKey].
  final String key;

  /// The filters in use, ready to show.
  final String? filter;
}

/// Starts a cleanup of [files], which are all files of a group or suggestion.
/// Kept files and files marked in another cleanup are left out.
///
/// Asks first when there is a choice: an unfinished cleanup of the same
/// [source] can be resumed, and kept files can be reviewed again. [limit]
/// takes only the first files.
Future<void> chooseCleanup(
  BuildContext context, {
  required String title,
  required List<FileEntry> files,
  required CleanupSource source,
  int? limit,
}) async {
  final state = WhittleScope.read(context);
  await state.refreshSessions();
  final unfinished = state.sessionsFrom(source.key);
  final split = CleanupFiles.split(
    files,
    await state.db.loadLibraryReviews(),
    inThisCleanup: unfinished.isEmpty
        ? const {}
        : await state.db.fileKeysInSessions([for (final s in unfinished) s.id]),
  );
  if (!context.mounted) return;

  List<FileEntry> capped(List<FileEntry> list) =>
      limit == null || list.length <= limit ? list : list.sublist(0, limit);
  final left = capped(split.left);
  final all = capped(split.all);

  Future<void> start(List<FileEntry> chosen) =>
      _startCleanup(context, title: title, files: chosen, source: source);
  Future<void> resume(SessionSummary s) => resumeCleanupSession(
    context,
    s.id,
    reviewDone: s.isComplete,
    title: s.title,
  );

  if (unfinished.isEmpty) {
    final keptAny = split.all.length > split.left.length;
    if (!keptAny) {
      if (left.isNotEmpty) return start(left);
      showWSnackbar(
        context,
        split.waiting > 0
            ? 'These files are already marked in another cleanup.'
            : 'Nothing left to review here.',
      );
      return;
    }
  } else if (unfinished.length == 1 && left.isEmpty) {
    return resume(unfinished.single);
  }

  final choice = await showWBottomSheet<_Choice>(
    context: context,
    title: title,
    builder: (ctx) => _StartSheet(
      unfinished: unfinished,
      waiting: split.waiting,
      left: left,
      all: all,
    ),
  );
  if (choice == null || !context.mounted) return;
  final session = choice.session;
  await (session == null ? start(choice.files) : resume(session));
}

/// A cleanup to resume, or the files to start one with.
typedef _Choice = ({SessionSummary? session, List<FileEntry> files});

class _StartSheet extends StatelessWidget {
  const _StartSheet({
    required this.unfinished,
    required this.waiting,
    required this.left,
    required this.all,
  });

  final List<SessionSummary> unfinished;
  final int waiting;
  final List<FileEntry> left;
  final List<FileEntry> all;

  static String _statusWithFilter(SessionSummary s) => s.sourceFilter == null
      ? s.statusLabel
      : '${s.statusLabel} (${s.sourceFilter})';

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    void pick({SessionSummary? session, List<FileEntry> files = const []}) =>
        Navigator.of(context).pop((session: session, files: files));
    String count(List<FileEntry> files) =>
        '${formatCount(files.length)} ${files.length == 1 ? 'file' : 'files'}';

    final one = unfinished.length == 1 ? unfinished.single : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (one != null) ...[
          Text(
            _statusWithFilter(one),
            style: WType.figures(WType.caption).copyWith(color: c.ink),
          ),
          const SizedBox(height: WSpace.xs),
          WProgressBar(value: one.progress, semanticLabel: 'Review progress'),
          const SizedBox(height: WSpace.xs),
        ] else
          for (final s in unfinished)
            WListRow(
              leading: const WRowIcon(Symbols.play_arrow_rounded),
              title: _statusWithFilter(s),
              subtitle:
                  '${s.reviewedCount} of ${s.totalCount}, '
                  '${formatShortDate(s.updatedAt)}',
              chevron: true,
              onTap: () => pick(session: s),
            ),
        if (waiting > 0)
          Text(
            '${formatCount(waiting)} ${waiting == 1 ? 'is' : 'are'} '
            'waiting in another cleanup',
            style: WType.figures(WType.caption).copyWith(color: c.inkMuted),
          ),
        const SizedBox(height: WSpace.md),
        if (one != null) ...[
          WButton.primary(
            label: one.isComplete
                ? 'Check and apply'
                : 'Resume (${one.percent}% done)',
            expand: true,
            onPressed: () => pick(session: one),
          ),
          const SizedBox(height: WSpace.xs),
        ],
        if (unfinished.isNotEmpty) ...[
          if (left.isNotEmpty)
            WButton.secondary(
              label: 'Start new',
              expand: true,
              onPressed: () => pick(files: left),
            ),
        ] else ...[
          if (left.isNotEmpty) ...[
            WButton.primary(
              label: 'Review ${count(left).replaceFirst(' ', ' new ')}',
              expand: true,
              onPressed: () => pick(files: left),
            ),
            const SizedBox(height: WSpace.xs),
            WButton.secondary(
              label: 'Review all ${formatCount(all.length)} again',
              expand: true,
              onPressed: () => pick(files: all),
            ),
          ] else
            WButton.primary(
              label: 'Review again',
              expand: true,
              onPressed: () => pick(files: all),
            ),
        ],
      ],
    );
  }
}

/// Creates a session from [files] and opens it in review. Returns once the
/// user leaves review (or opens a closable Review tab when app-wide tabs are on).
Future<void> _startCleanup(
  BuildContext context, {
  required String title,
  required List<FileEntry> files,
  required CleanupSource source,
}) async {
  final state = WhittleScope.read(context);
  final bytes = files.fold<int>(
    0,
    (s, f) => s + (f.sizeBytes > 0 ? f.sizeBytes : 0),
  );
  final session = await state.createSession(
    title: title,
    subtitle: '${files.length} files, ${formatBytes(bytes)}',
    files: files,
    sourceKind: source.kind,
    sourceKey: source.key,
    sourceFilter: source.filter,
  );
  if (!context.mounted) return;
  final shell = AppShellScope.maybeOf(context);
  if (shell != null) {
    shell.openReview(session.id, session.title);
    await state.refreshSessions();
    return;
  }
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          ReviewScreen(sessionId: session.id, initialMode: ReviewMode.cards),
    ),
  );
  await state.refreshSessions();
}

/// Reopens a saved session where it makes sense: review if there is still
/// something to look at, otherwise the final check before applying.
Future<void> resumeCleanupSession(
  BuildContext context,
  String sessionId, {
  required bool reviewDone,
  String? title,
}) async {
  final state = WhittleScope.read(context);
  final shell = AppShellScope.maybeOf(context);
  if (shell != null && !reviewDone) {
    final label =
        title ??
        state.sessions.where((s) => s.id == sessionId).firstOrNull?.title ??
        'Review';
    shell.openReview(sessionId, label, startInIndividual: true);
    return;
  }
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => reviewDone
          ? FinalReviewScreen(sessionId: sessionId)
          : ReviewScreen(sessionId: sessionId, initialMode: ReviewMode.cards),
    ),
  );
  await state.refreshSessions();
}
