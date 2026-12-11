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

  /// The same source with only the files a search for [query] found. The
  /// search counts as one more filter.
  CleanupSource searchedFor(String query) {
    final text = query.trim().replaceAll(RegExp(r'\s+'), ' ');
    final filter = this.filter;
    return CleanupSource(
      kind: kind,
      key: key,
      filter: filter == null ? 'Matching "$text"' : '$filter, matching "$text"',
      filterKey: [?filterKey, 'search=${text.toLowerCase()}'].join(';'),
      label: label,
      originTabId: originTabId,
      recursive: recursive,
    );
  }
}

/// Starts a cleanup of [files], which are all files of a group or suggestion.
/// Kept files and files marked in another cleanup are left out.
///
/// Asks first when there is a choice: an unfinished cleanup of the same
/// [source] can be resumed, with new files added when its filters are the
/// same, and kept files can be reviewed again. It also says in which cleanups
/// files are marked, and opens those. [limit] takes only the first files. When
/// a search found only some of the files, [matching] has those, and the user
/// picks between them and all. With [asPage] the review opens over this screen
/// instead of in a tab.
Future<void> chooseCleanup(
  BuildContext context, {
  required String title,
  required List<FileEntry> files,
  required CleanupSource source,
  ({List<FileEntry> files, String query})? matching,
  int? limit,
  bool asPage = false,
}) async {
  final state = WhittleScope.read(context);
  await state.refreshSessions();
  final unfinished = state.sessionsFrom(source.key);
  // Not the index: Files lists files by path, and the index may not.
  final markedIn = await state.db.markedIn();
  final reviews = LibraryReviews(
    keptAt: await state.db.keptTimes(files),
    markedKeys: markedIn.keys.toSet(),
  );
  final inProgress = unfinished.isEmpty
      ? const <String>{}
      : await state.db.fileKeysInSessions([for (final s in unfinished) s.id]);
  if (!context.mounted) return;

  _Offer offerFor(List<FileEntry> files, CleanupSource source) {
    final split = CleanupFiles.split(files, reviews, inThisCleanup: inProgress);
    List<FileEntry> capped(List<FileEntry> list) =>
        limit == null || list.length <= limit ? list : list.sublist(0, limit);
    final left = capped(split.left);
    final waiting = <String, int>{};
    for (final file in split.waiting) {
      final id = file.reviewKeys.map((k) => markedIn[k]).nonNulls.first;
      waiting[id] = (waiting[id] ?? 0) + 1;
    }
    return _Offer(
      source: source,
      // With a limit the next files are older ones, not new ones.
      joins: limit != null || left.isEmpty
          ? null
          : unfinished.where((s) => s.hasFilter(source.filterKey)).firstOrNull,
      marked: [
        for (final s in state.sessions)
          if (waiting[s.id] case final count?) (session: s, count: count),
      ],
      included: split.included,
      left: left,
      all: capped(split.all),
      keptAny: split.all.length > split.left.length,
    );
  }

  final offer = offerFor(files, source);
  Future<void> start(List<FileEntry> chosen, CleanupSource source) =>
      _startCleanup(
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

  if (matching != null) {
    // Which files is a choice of its own.
  } else if (unfinished.isEmpty) {
    if (!offer.keptAny && offer.marked.isEmpty) {
      if (offer.left.isNotEmpty) return start(offer.left, source);
      showWSnackbar(context, 'Nothing left to review here.');
      return;
    }
  } else if (unfinished.length == 1 &&
      offer.left.isEmpty &&
      unfinished.single.hasFilter(source.filterKey)) {
    return resume(unfinished.single);
  }

  final choice = await showWBottomSheet<_Choice>(
    context: context,
    title: title,
    builder: (ctx) => _StartSheet(
      unfinished: unfinished,
      offer: offer,
      matching: matching == null
          ? null
          : offerFor(matching.files, source.searchedFor(matching.query)),
      counts: (matching?.files.length ?? 0, files.length),
    ),
  );
  if (choice == null || !context.mounted) return;
  final session = choice.session;
  if (session == null) return start(choice.files, choice.source);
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
typedef _Choice = ({
  SessionSummary? session,
  List<FileEntry> files,
  CleanupSource source,
});

/// What can be started from one set of files.
class _Offer {
  const _Offer({
    required this.source,
    required this.joins,
    required this.marked,
    required this.included,
    required this.left,
    required this.all,
    required this.keptAny,
  });

  final CleanupSource source;

  /// The unfinished cleanup that new files can join, if any.
  final SessionSummary? joins;

  /// Other cleanups that marked some of the files, and how many. Those files
  /// are left out.
  final List<({SessionSummary session, int count})> marked;

  /// Files that unfinished cleanups of this source already have.
  final int included;
  final List<FileEntry> left;
  final List<FileEntry> all;
  final bool keptAny;
}

class _StartSheet extends StatefulWidget {
  const _StartSheet({
    required this.unfinished,
    required this.offer,
    required this.matching,
    required this.counts,
  });

  final List<SessionSummary> unfinished;
  final _Offer offer;

  /// The same for only the files the search found, if those are fewer.
  final _Offer? matching;

  /// How many files the search found, and how many there are.
  final (int, int) counts;

  @override
  State<_StartSheet> createState() => _StartSheetState();
}

class _StartSheetState extends State<_StartSheet> {
  late bool _onlyMatching = widget.matching != null;

  List<SessionSummary> get unfinished => widget.unfinished;
  _Offer get offer => _onlyMatching ? widget.matching! : widget.offer;
  List<FileEntry> get left => offer.left;
  List<FileEntry> get all => offer.all;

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
      final here = offer.source.filter != null
          ? 'that matches your filter now'
          : 'here';
      if (all.isNotEmpty && offer.included == 0) {
        return 'You already reviewed everything $here';
      }
      return 'Nothing new $here';
    }
    final joins = offer.joins;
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
        Navigator.of(context)
            .pop((session: session, files: files, source: offer.source));

    final one = unfinished.length == 1 ? unfinished.single : null;
    final joins = offer.joins;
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
      ] else if (left.isNotEmpty && !offer.keptAny)
        WButton.primary(
          label: 'Review ${_count(left)}',
          expand: true,
          onPressed: () => pick(files: left),
        )
      else if (left.isNotEmpty) ...[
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
      ] else if (all.isNotEmpty)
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
        if (widget.matching != null) ...[
          WSegmented<bool>(
            expand: true,
            segments: [
              WSegment(
                value: true,
                label: '${formatCount(widget.counts.$1)} matching',
              ),
              WSegment(
                value: false,
                label: 'All ${formatCount(widget.counts.$2)}',
              ),
            ],
            selected: _onlyMatching,
            onChanged: (v) => setState(() => _onlyMatching = v),
          ),
          const SizedBox(height: WSpace.md),
        ],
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
        if (note != null)
          Text(
            note,
            style: WType.figures(WType.caption).copyWith(color: c.inkMuted),
          ),
        for (final (:session, :count) in offer.marked)
          WListRow(
            leading: const WRowIcon(Symbols.check_rounded),
            title: '${formatCount(count)} already marked in ${session.title}',
            subtitle: _statusWithFilter(session),
            chevron: true,
            onTap: () => pick(session: session),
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
