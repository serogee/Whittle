import 'package:flutter/material.dart';

import '../../design/design.dart';
import '../../domain/models/file_entry.dart';
import '../../state/whittle_app_state.dart';
import '../review/final_review_screen.dart';
import '../review/gallery_review_screen.dart';

/// Creates a session from [files] and opens it in review. Returns once the
/// user leaves review, with session cards refreshed.
Future<void> startCleanupSession(
  BuildContext context, {
  required String title,
  required List<FileEntry> files,
  String? subtitle,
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
    subtitle: subtitle ?? '${files.length} files · ${formatBytes(bytes)}',
    files: files,
  );
  if (!context.mounted) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => GalleryReviewScreen(sessionId: session.id),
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
}) async {
  final state = WhittleScope.read(context);
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => reviewDone
          ? FinalReviewScreen(sessionId: sessionId)
          : GalleryReviewScreen(sessionId: sessionId),
    ),
  );
  await state.refreshSessions();
}
