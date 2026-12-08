import 'package:flutter/material.dart';

import '../../design/design.dart';
import '../../domain/models/cleanup_history.dart';
import '../../domain/models/file_entry.dart';
import '../../state/review_controller.dart';
import '../../state/whittle_app_state.dart';
import '../review/final_review_screen.dart';
import '../review/review_screen.dart';
import '../shell/app_shell.dart';

/// Creates a session from [files] and opens it in review. Returns once the
/// user leaves review (or opens a closable Review tab when app-wide tabs are on).
Future<void> startCleanupSession(
  BuildContext context, {
  required String title,
  required List<FileEntry> files,
  String? subtitle,
  bool startInIndividual = true,
  CleanupSourceKind? sourceKind,
  String? sourceLabel,
}) async {
  final state = WhittleScope.read(context);
  if (files.isEmpty) {
    showWSnackbar(context, 'Nothing left to review here.');
    return;
  }
  final bytes = files.fold<int>(
    0,
    (s, f) => s + (f.sizeBytes > 0 ? f.sizeBytes : 0),
  );
  final session = await state.createSession(
    title: title,
    subtitle: subtitle ?? '${files.length} files, ${formatBytes(bytes)}',
    files: files,
    sourceKind: sourceKind,
    sourceLabel: sourceLabel,
  );
  if (!context.mounted) return;
  final shell = AppShellScope.maybeOf(context);
  if (shell != null) {
    shell.openReview(
      session.id,
      session.title,
      startInIndividual: startInIndividual,
    );
    await state.refreshSessions();
    return;
  }
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ReviewScreen(
        sessionId: session.id,
        initialMode: startInIndividual ? ReviewMode.cards : ReviewMode.grid,
      ),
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
