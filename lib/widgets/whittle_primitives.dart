import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../domain/models/cleanup_session.dart';
import '../domain/models/file_entry.dart';
import '../theme/whittle_motion.dart';
import '../theme/whittle_tokens.dart';

/// Tactile press wrapper with subtle 0.97 scale feedback and light haptic.
class WhittlePressable extends StatefulWidget {
  const WhittlePressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.97,
    this.haptic = true,
    this.enabled = true,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;
  final bool haptic;
  final bool enabled;
  final String? semanticLabel;

  @override
  State<WhittlePressable> createState() => _WhittlePressableState();
}

class _WhittlePressableState extends State<WhittlePressable> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final reduce = WhittleMotion.reduceMotionOf(context);
    final active = widget.enabled && (widget.onTap != null || widget.onLongPress != null);

    return Semantics(
      button: widget.onTap != null,
      enabled: active,
      label: widget.semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: active ? (_) => _setPressed(true) : null,
        onTapUp: active ? (_) => _setPressed(false) : null,
        onTapCancel: active ? () => _setPressed(false) : null,
        onTap: active && widget.onTap != null
            ? () {
                if (widget.haptic) HapticFeedback.selectionClick();
                widget.onTap!();
              }
            : null,
        onLongPress: active && widget.onLongPress != null
            ? () {
                if (widget.haptic) HapticFeedback.mediumImpact();
                widget.onLongPress!();
              }
            : null,
        child: AnimatedScale(
          scale: (_pressed && !reduce) ? widget.pressedScale : 1.0,
          duration: WhittleDurations.press,
          curve: WhittleCurves.easeOut,
          child: AnimatedOpacity(
            opacity: active ? (_pressed && reduce ? 0.72 : 1.0) : 0.45,
            duration: WhittleDurations.press,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

class WhittleGroupedCard extends StatelessWidget {
  const WhittleGroupedCard({
    super.key,
    required this.child,
    this.padding,
    this.radius = WhittleRadii.lg,
    this.backgroundColor,
    this.elevated = true,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final double radius;
  final Color? backgroundColor;
  final bool elevated;

  @override
  Widget build(BuildContext context) {
    final p = context.whittle;
    return Container(
      decoration: BoxDecoration(
        color: backgroundColor ?? p.surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: p.hairline, width: 1),
        boxShadow: elevated ? p.cardShadows : null,
      ),
      clipBehavior: Clip.antiAlias,
      child: padding != null ? Padding(padding: padding!, child: child) : child,
    );
  }
}

enum WhittleButtonVariant { primary, secondary, destructive, softMove }

class WhittlePillButton extends StatelessWidget {
  const WhittlePillButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.variant = WhittleButtonVariant.primary,
    this.compact = false,
    this.expanded = false,
    this.enabled = true,
  });

  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final WhittleButtonVariant variant;
  final bool compact;
  final bool expanded;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final p = context.whittle;
    final (bg, fg, border) = switch (variant) {
      WhittleButtonVariant.primary => (
          p.actionPrimary,
          p.onActionPrimary,
          Colors.transparent,
        ),
      WhittleButtonVariant.secondary => (
          p.surfaceSecondary,
          p.inkPrimary,
          p.hairline,
        ),
      WhittleButtonVariant.destructive => (
          p.discard,
          Colors.white,
          Colors.transparent,
        ),
      WhittleButtonVariant.softMove => (
          p.moveSoft,
          p.move,
          Colors.transparent,
        ),
    };

    return WhittlePressable(
      onTap: enabled ? onTap : null,
      enabled: enabled,
      child: Container(
        height: compact ? 38 : 48,
        width: expanded ? double.infinity : null,
        padding: EdgeInsets.symmetric(horizontal: compact ? 14 : 20),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(WhittleRadii.pill),
          border: Border.all(color: border),
        ),
        child: Row(
          mainAxisSize: expanded ? MainAxisSize.max : MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[
              Icon(icon, size: compact ? 16 : 18, color: fg),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: WhittleTextStyles.bodyStrong(p).copyWith(
                  color: fg,
                  fontSize: compact ? 13 : 15,
                  fontFeatures: WhittleTextStyles.tabular,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class WhittleCircleIconButton extends StatelessWidget {
  const WhittleCircleIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.tooltip,
    this.color,
    this.backgroundColor,
    this.size = 40,
    this.badgeCount,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final String? tooltip;
  final Color? color;
  final Color? backgroundColor;
  final double size;
  final int? badgeCount;

  @override
  Widget build(BuildContext context) {
    final p = context.whittle;
    final btn = WhittlePressable(
      onTap: onTap,
      enabled: onTap != null,
      semanticLabel: tooltip,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: backgroundColor ?? p.surface,
              shape: BoxShape.circle,
              border: Border.all(color: p.hairline),
              boxShadow: p.cardShadows,
            ),
            child: Icon(icon, size: size * 0.48, color: color ?? p.inkPrimary),
          ),
          if (badgeCount != null && badgeCount! > 0)
            Positioned(
              right: -3,
              top: -3,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: p.move,
                  borderRadius: BorderRadius.circular(WhittleRadii.pill),
                ),
                child: Text(
                  badgeCount! > 99 ? '99+' : '$badgeCount',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                    fontFeatures: WhittleTextStyles.tabular,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    return tooltip != null ? Tooltip(message: tooltip!, child: btn) : btn;
  }
}

class WhittleDecisionBadge extends StatelessWidget {
  const WhittleDecisionBadge({
    super.key,
    required this.decision,
    this.destinationLabel,
    this.compact = false,
  });

  final DecisionType decision;
  final String? destinationLabel;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = context.whittle;
    final reduce = WhittleMotion.reduceMotionOf(context);

    Widget content;
    switch (decision) {
      case DecisionType.unmarked:
        content = const SizedBox.shrink(key: ValueKey('unmarked'));
      case DecisionType.discard:
        content = _badgePill(
          key: const ValueKey('discard'),
          bg: p.discard,
          icon: CupertinoIcons.trash_fill,
          label: compact ? null : 'Discard',
        );
      case DecisionType.keep:
        content = _badgePill(
          key: const ValueKey('keep'),
          bg: p.keep,
          icon: CupertinoIcons.check_mark,
          label: compact ? null : 'Keep',
        );
      case DecisionType.move:
        content = _badgePill(
          key: ValueKey('move_$destinationLabel'),
          bg: p.move,
          icon: CupertinoIcons.folder_fill,
          label: destinationLabel ?? 'Move',
          maxWidth: compact ? 88 : 140,
        );
    }

    return AnimatedSwitcher(
      duration: WhittleMotion.durationOf(context, WhittleDurations.badge),
      switchInCurve: WhittleCurves.easeOut,
      switchOutCurve: WhittleCurves.easeOut,
      transitionBuilder: (child, animation) {
        if (reduce) {
          return FadeTransition(opacity: animation, child: child);
        }
        // Scale gently from 0.88..1.0 to avoid jarring zero-scale pop-in.
        final scale = Tween<double>(begin: 0.88, end: 1.0).animate(animation);
        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(scale: scale, child: child),
        );
      },
      child: content,
    );
  }

  Widget _badgePill({
    required Key key,
    required Color bg,
    required IconData icon,
    String? label,
    double maxWidth = 120,
  }) {
    return Container(
      key: key,
      constraints: BoxConstraints(maxWidth: maxWidth),
      padding: EdgeInsets.symmetric(
        horizontal: label == null ? 6 : 8,
        vertical: 4,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(WhittleRadii.pill),
        boxShadow: const [
          BoxShadow(
            color: Color(0x28000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: Colors.white),
          if (label != null) ...[
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class WhittlePathBreadcrumb extends StatefulWidget {
  const WhittlePathBreadcrumb({
    super.key,
    required this.path,
  });

  final String path;

  @override
  State<WhittlePathBreadcrumb> createState() => _WhittlePathBreadcrumbState();
}

class _WhittlePathBreadcrumbState extends State<WhittlePathBreadcrumb> {
  bool _expanded = false;

  String get _shortened {
    final parts = widget.path.split('/').where((e) => e.isNotEmpty).toList();
    if (parts.length <= 2) return widget.path;
    return '.../${parts[parts.length - 2]}/${parts.last}';
  }

  @override
  Widget build(BuildContext context) {
    final p = context.whittle;
    final canShorten = _shortened != widget.path;
    return GestureDetector(
      onTap: canShorten ? () => setState(() => _expanded = !_expanded) : null,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(CupertinoIcons.folder, size: 13, color: p.inkSecondary),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              _expanded ? widget.path : _shortened,
              maxLines: _expanded ? 3 : 1,
              overflow: TextOverflow.ellipsis,
              style: WhittleTextStyles.meta(p).copyWith(fontSize: 12),
            ),
          ),
          if (canShorten) ...[
            const SizedBox(width: 4),
            Icon(
              _expanded
                  ? CupertinoIcons.chevron_up
                  : CupertinoIcons.chevron_down,
              size: 11,
              color: p.inkTertiary,
            ),
          ],
        ],
      ),
    );
  }
}

class WhittleFileTypeIcon extends StatelessWidget {
  const WhittleFileTypeIcon({
    super.key,
    required this.entry,
    this.size = 44,
  });

  final FileEntry entry;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = context.whittle;
    final (icon, accent) = _resolveIcon(p);

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: accent.withValues(alpha: p.isDark ? 0.22 : 0.12),
        borderRadius: BorderRadius.circular(size * 0.24),
        border: Border.all(
          color: accent.withValues(alpha: 0.16),
          width: 0.75,
        ),
      ),
      child: Icon(icon, size: size * 0.5, color: accent),
    );
  }

  (IconData, Color) _resolveIcon(WhittlePalette p) {
    if (entry.isDirectory) {
      return (CupertinoIcons.folder_fill, p.move);
    }
    switch (entry.category) {
      case FileCategory.images:
        return (CupertinoIcons.photo_fill, const Color(0xFF007AFF));
      case FileCategory.animatedImages:
        return (CupertinoIcons.sparkles, const Color(0xFFAF52DE));
      case FileCategory.videos:
        return (CupertinoIcons.play_rectangle_fill, const Color(0xFF5856D6));
      case FileCategory.documents:
        return (CupertinoIcons.doc_text_fill, const Color(0xFFFF3B30));
      case FileCategory.spreadsheets:
        return (CupertinoIcons.table_fill, const Color(0xFF28A745));
      case FileCategory.presentations:
        return (CupertinoIcons.rectangle_on_rectangle, const Color(0xFFFF9500));
      case FileCategory.plainText:
        return (CupertinoIcons.doc_plaintext, p.inkSecondary);
      case FileCategory.codeAndText:
        return (CupertinoIcons.chevron_left_slash_chevron_right, const Color(0xFF0A84FF));
      case FileCategory.audio:
        return (CupertinoIcons.music_note_2, const Color(0xFFFF2D55));
      case FileCategory.archives:
        return (CupertinoIcons.archivebox_fill, const Color(0xFF8E8E93));
      case FileCategory.ebooks:
        return (CupertinoIcons.book_fill, const Color(0xFF34C759));
      case FileCategory.appPackages:
        return (CupertinoIcons.cube_box_fill, const Color(0xFFFF9500));
      case FileCategory.subtitles:
        return (CupertinoIcons.captions_bubble_fill, const Color(0xFF5AC8FA));
      case FileCategory.fonts:
        return (CupertinoIcons.textformat, p.inkPrimary);
      case FileCategory.databases:
        return (CupertinoIcons.layers_alt_fill, p.warning);
      case FileCategory.backups:
        return (CupertinoIcons.shield_lefthalf_fill, p.warning);
      case FileCategory.diskImages:
        return (CupertinoIcons.circle_grid_hex_fill, p.inkSecondary);
      case FileCategory.temporary:
        return (CupertinoIcons.clock_fill, p.inkTertiary);
      case FileCategory.other:
        return (CupertinoIcons.doc_fill, p.inkSecondary);
    }
  }
}

Future<T?> showWhittleModalSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  final p = context.whittle;
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: p.surface,
    barrierColor: Colors.black.withValues(alpha: 0.42),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) {
      return SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(ctx).bottom,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: p.inkTertiary.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
              const SizedBox(height: 8),
              Flexible(child: builder(ctx)),
            ],
          ),
        ),
      );
    },
  );
}
