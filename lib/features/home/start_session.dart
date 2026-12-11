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
  const CleanupSource({
    required this.kind,
    required this.key,
    this.filter,
    this.filterKey,
    this.label,
    this.originTabId,
    this.recursive = false,
  });

  final CleanupSourceKind kind;

  /// See [SessionSummary.sourceKey].
  final String key;

  /// The filters in use, ready to show.
  final String? filter;

  /// The filters in use, exactly. See [SessionSummary.filterKey].
  final String? filterKey;

  /// Says where it started in History, when [kind] alone does not.
  final String? label;

  /// The tab in Files it was started from, and whether subfolders count.
  final String? originTabId;
  final bool recursive;
}

/// Starts a cleanup of [files], which are all files of a group or suggestion.
/// Kept files and files marked in another cleanup are left out.
///
/// Asks first when there is a choice: an unfinished cleanup of the same
/// [source] can be resumed, with new files added when its filters are the
/// same, and kept files can be reviewed again. [limit] takes only the first
/// files. With [asPage] the review opens over this screen instead of in a tab.
Future<void> chooseCleanup(
  BuildContext context, {
  required String title,
  required List<FileEntry> files,
  required CleanupSource source,
  int? limit,
  bool asPage = false,
}) async {
  final state = WhittleScope.read(context);
  await state.refreshSessions();
  final unfinished = state.sessionsFrom(source.key);
  final split = CleanupFiles.split(
    files,
    // Not the index: Files lists files by path, and the index may not.
    LibraryReviews(
      keptAt: await state.db.keptTimes(files),
      markedKeys: await state.db.markedFileKeys(),
    ),
    inThisCleanup: unfinished.isEmpty
        ? const {}
        : await state.db.fileKeysInSessions([for (final s in unfinished) s.id]),
  );
  if (!context.mounted) return;

  List<FileEntry> capped(List<FileEntry> list) =>
      limit == null || list.length <= limit ? list : list.sublist(0, limit);
  final left = capped(split.left);
  final all = capped(split.all);

  Future<void> start(List<FileEntry> chosen) => _startCleanup(
    context,
    title: title,
    files: chosen,
    source: source,
    asPage: asPage,
  );
  Future<void> resume(SessionSummary s) => resumeCleanupSession(
    context,
    s.id,
    reviewDone: s.isComplete,
    title: s.title,
    asPage: asPage,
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
  } else if (unfinished.length == 1 &&
      left.isEmpty &&
      unfinished.single.hasFilter(source.filterKey)) {
    return resume(unfinished.single);
  }

  final choice = await showWBottomSheet<_Choice>(
    context: context,
    title: title,
    builder: (ctx) => _StartSheet(
      unfinished: unfinished,
      // With a limit the next files are older ones, not new ones.
      joins: limit != null || left.isEmpty
          ? null
          : unfinished.where((s) => s.hasFilter(source.filterKey)).firstOrNull,
      filtered: source.filter != null,
      waiting: split.waiting,
      included: split.included,
      left: left,
      all: all,
    ),
  );
  if (choice == null || !context.mounted) return;
  final session = choice.session;
  if (session == null) return start(choice.files);
  if (choice.files.isEmpty) return resume(session);
  await state.db.addFilesToSession(session.id, choice.files);
  await state.refreshSessions();
  if (!context.mounted) return;
  await resumeCleanupSession(
    context,
    session.id,
    reviewDone: false,
    title: session.title,
    asPage: asPage,
  );
}

/// A cleanup to resume and the files to add to it, or the files to start a
/// new one with.
typedef _Choice = ({SessionSummary? session, List<FileEntry> files});

class _StartSheet extends StatelessWidget {
  const _StartSheet({
    required this.unfinished,
    required this.joins,
    required this.filtered,
    required this.waiting,
    required this.included,
    required this.left,
    required this.all,
  });

  final List<SessionSummary> unfinished;

  /// The one of [unfinished] that new files can join, if any.
  final SessionSummary? joins;

  /// Filters are in use now.
  final bool filtered;
  final int waiting;

  /// Files that [unfinished] already has.
  final int included;
  final List<FileEntry> left;
  final List<FileEntry> all;

  static String _statusWithFilter(SessionSummary s) => s.sourceFilter == null
      ? s.statusLabel
      : '${s.statusLabel} (${s.sourceFilter})';

  static String _count(List<FileEntry> files, [String kind = '']) =>
      '${formatCount(files.length)} $kind'
      '${files.length == 1 ? 'file' : 'files'}';

  /// Why there is nothing to start, or what is new.
  String? get _note {
    if (unfinished.isEmpty) return null;
    if (left.isEmpty) {
      final here = filtered ? 'that matches your filter now' : 'here';
      if (all.isNotEmpty && included == 0) {
        return 'You already kept everything $here';
      }
      return 'Nothing new $here';
    }
    final joins = this.joins;
    if (joins == null) return null;
    if (unfinished.length == 1) {
      return '${_count(left, 'new ')} since you started';
    }
    final they = left.length == 1 ? 'It joins' : 'They join';
    final filter = joins.sourceFilter;
    return '${_count(left, 'new ')}. $they the '
        '${filter == null ? 'cleanup without filters, the same as now' : '$filter cleanup, the same filter as now'}.';
  }

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    void pick({SessionSummary? session, List<FileEntry> files = const []}) =>
        Navigator.of(context).pop((session: session, files: files));

    final one = unfinished.length == 1 ? unfinished.single : null;
    final joins = this.joins;
    final note = _note;
    final buttons = [
      if (joins != null)
        WButton.primary(
          label: 'Add ${_count(left, 'new ')} and resume',
          expand: true,
          onPressed: () => pick(session: joins, files: left),
        ),
      if (one != null)
        WButton(
          variant: joins == null
              ? WButtonVariant.primary
              : WButtonVariant.secondary,
          label: one.isComplete
              ? 'Check and apply'
              : 'Resume (${one.percent}% done)',
          expand: true,
          onPressed: () => pick(session: one),
        ),
      if (unfinished.isNotEmpty) ...[
        if (left.isNotEmpty)
          WButton(
            variant: joins == null
                ? WButtonVariant.secondary
                : WButtonVariant.text,
            label: 'Start new with ${_count(left)}',
            expand: true,
            onPressed: () => pick(files: left),
          )
        else if (all.isNotEmpty)
          WButton.secondary(
            label: 'Review ${formatCount(all.length)} again',
            expand: true,
            onPressed: () => pick(files: all),
          ),
      ] else if (left.isNotEmpty) ...[
        WButton.primary(
          label: 'Review ${_count(left, 'new ')}',
          expand: true,
          onPressed: () => pick(files: left),
        ),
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
    ];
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
        for (final line in [
          ?note,
          if (waiting > 0)
            '${formatCount(waiting)} ${waiting == 1 ? 'is' : 'are'} '
                'waiting in another cleanup',
        ])
          Text(
            line,
            style: WType.figures(WType.caption).copyWith(color: c.inkMuted),
          ),
        const SizedBox(height: WSpace.md),
        for (final (i, button) in buttons.indexed) ...[
          if (i > 0) const SizedBox(height: WSpace.xs),
          button,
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
  required bool asPage,
}) async {
  final state = WhittleScope.read(context);
  final bytes = files.fold<int>(
    0,
    (s, f) => s + (f.sizeBytes > 0 ? f.sizeBytes : 0),
  );
  final session = await state.createSession(
    title: title,
    subtitle:
        '${files.length} files, ${formatBytes(bytes)}'
        '${source.recursive ? ', with subfolders' : ''}',
    files: files,
    originTabId: source.originTabId,
    recursive: source.recursive,
    sourceKind: source.kind,
    sourceLabel: source.label,
    sourceKey: source.key,
    sourceFilter: source.filter,
    filterKey: source.filterKey,
  );
  if (!context.mounted) return;
  final shell = asPage ? null : AppShellScope.maybeOf(context);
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
  bool asPage = false,
}) async {
  final state = WhittleScope.read(context);
  final shell = asPage ? null : AppShellScope.maybeOf(context);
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
