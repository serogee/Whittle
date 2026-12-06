import 'package:flutter/material.dart';

import '../tokens.dart';

/// Shows a floating ink snackbar, replacing any snackbar already showing.
///
/// Pass [onUndo] for anything reversible ("12 files marked Discard"). The
/// Undo action stays for [duration] (6s with an action, 4s without); with
/// TalkBack on, a snackbar with Undo stays until dismissed.
///
/// ```dart
/// showWSnackbar(context, '12 files marked Discard', onUndo: controller.undo);
/// ```
ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showWSnackbar(
  BuildContext context,
  String message, {
  VoidCallback? onUndo,
  String undoLabel = 'Undo',
  Duration? duration,
}) {
  final c = WColors.of(context);
  final messenger = ScaffoldMessenger.of(context);
  messenger.hideCurrentSnackBar();
  return messenger.showSnackBar(
    SnackBar(
      content: Text(message, style: WType.body.copyWith(color: c.onInk)),
      backgroundColor: c.ink,
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: const RoundedRectangleBorder(borderRadius: WRadius.mdAll),
      duration: duration ?? Duration(seconds: onUndo != null ? 6 : 4),
      // TalkBack users may not reach Undo in time: keep it until dismissed.
      persist: onUndo != null && MediaQuery.accessibleNavigationOf(context),
      action: onUndo == null
          ? null
          : SnackBarAction(
              label: undoLabel,
              textColor: c.onInk,
              onPressed: onUndo,
            ),
    ),
    snackBarAnimationStyle: AnimationStyle(
      curve: WCurves.standard,
      duration: WMotion.duration(context, const Duration(milliseconds: 220)),
      reverseDuration: WMotion.duration(context, WDurations.state),
    ),
  );
}
