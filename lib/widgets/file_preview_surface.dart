import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:video_player/video_player.dart';

import '../data/storage_gateway.dart';
import '../domain/models/file_entry.dart';
import '../design/design.dart';
import 'tab_visibility.dart';

/// Modular preview surface decoupled from browsing/review/deletion logic.
/// Corrupted, unreadable, or unsupported files gracefully fall back to a
/// rich metadata card + Open with action without ever crashing.
class FilePreviewSurface extends StatefulWidget {
  const FilePreviewSurface({
    super.key,
    required this.file,
    required this.gateway,
    this.interactive = false,
    this.contentPadding = EdgeInsets.zero,
    this.onRequestFullscreen,
    this.onOpenWith,
  });

  final FileEntry file;
  final StorageGateway gateway;
  final bool interactive;

  /// Optional padding applied around the media inside the preview canvas
  /// (for example, keeping portrait images clear of overlapping bottom controls).
  final EdgeInsets contentPadding;
  final VoidCallback? onRequestFullscreen;
  final VoidCallback? onOpenWith;

  @override
  State<FilePreviewSurface> createState() => _FilePreviewSurfaceState();
}

class _FilePreviewSurfaceState extends State<FilePreviewSurface> {
  Uint8List? _imageBytes;
  String _textContent = '';
  int _nextTextOffset = 0;
  bool _hasMoreText = false;
  bool _loading = true;
  bool _decodeFailed = false;
  VideoPlayerController? _videoController;
  FileMetadata? _lazyMeta;

  @override
  void initState() {
    super.initState();
    _loadPreview();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!AppTabVisibility.isActiveOf(context) &&
        _videoController?.value.isPlaying == true) {
      _videoController!.pause();
    }
  }

  @override
  void didUpdateWidget(covariant FilePreviewSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.file.id != widget.file.id ||
        oldWidget.file.uri != widget.file.uri) {
      _disposeVideo();
      _loadPreview();
    }
  }

  @override
  void dispose() {
    _disposeVideo();
    super.dispose();
  }

  void _disposeVideo() {
    _videoController?.dispose();
    _videoController = null;
  }

  Future<void> _loadPreview() async {
    setState(() {
      _loading = true;
      _decodeFailed = false;
      _imageBytes = null;
      _textContent = '';
      _nextTextOffset = 0;
      _hasMoreText = false;
      _lazyMeta = null;
    });

    if (!widget.file.isAccessible) {
      if (mounted) setState(() => _loading = false);
      return;
    }

    try {
      switch (widget.file.previewCapability) {
        case PreviewCapability.image:
        case PreviewCapability.animatedImage:
          final bytes = await widget.gateway.readImageBytes(widget.file);
          if (!mounted) return;
          setState(() {
            _imageBytes = bytes;
            _decodeFailed = bytes == null || bytes.isEmpty;
            _loading = false;
          });
        case PreviewCapability.textExcerpt:
          final page = await widget.gateway.readTextExcerpt(
            widget.file,
            offset: 0,
            maxBytes: 24576,
          );
          if (!mounted) return;
          setState(() {
            _textContent = page.text;
            _nextTextOffset = page.nextOffset;
            _hasMoreText = page.hasMore;
            _loading = false;
          });
        case PreviewCapability.video:
          await _initVideo();
        case PreviewCapability.metadataCard:
          if (mounted) setState(() => _loading = false);
          await _loadMetadataIfNeeded();
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _decodeFailed = true;
        _loading = false;
      });
    }
  }

  Future<void> _loadMetadataIfNeeded() async {
    final f = widget.file;
    final needsDuration =
        (f.category == FileCategory.audio ||
            f.category == FileCategory.videos) &&
        (f.durationMs == null || f.durationMs! <= 0);
    final needsApkMeta =
        f.category == FileCategory.appPackages &&
        (f.extraMeta == null || f.extraMeta!.isEmpty);
    if (!needsDuration && !needsApkMeta) return;
    final meta = await widget.gateway.loadFileMetadata(f);
    if (!mounted || widget.file.uri != f.uri) return;
    if (meta.durationMs != null ||
        (meta.extraMeta != null && meta.extraMeta!.isNotEmpty)) {
      setState(() => _lazyMeta = meta);
    }
  }

  Future<void> _initVideo() async {
    try {
      VideoPlayerController? ctrl;
      if (widget.file.localPath != null &&
          File(widget.file.localPath!).existsSync()) {
        ctrl = VideoPlayerController.file(File(widget.file.localPath!));
      } else if (widget.file.uri.startsWith('content://')) {
        ctrl = VideoPlayerController.contentUri(Uri.parse(widget.file.uri));
      }
      if (ctrl == null) {
        if (mounted) {
          setState(() {
            _decodeFailed = true;
            _loading = false;
          });
        }
        return;
      }
      await ctrl.initialize();
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      setState(() {
        _videoController = ctrl;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _decodeFailed = true;
        _loading = false;
      });
    }
  }

  Future<void> _loadMoreText() async {
    if (!_hasMoreText) return;
    final page = await widget.gateway.readTextExcerpt(
      widget.file,
      offset: _nextTextOffset,
      maxBytes: 24576,
    );
    if (!mounted) return;
    setState(() {
      _textContent = '$_textContent${page.text}';
      _nextTextOffset = page.nextOffset;
      _hasMoreText = page.hasMore;
    });
  }

  bool get supportsFullscreen =>
      !_decodeFailed &&
      widget.file.isAccessible &&
      (widget.file.previewCapability == PreviewCapability.image ||
          widget.file.previewCapability == PreviewCapability.animatedImage ||
          widget.file.previewCapability == PreviewCapability.textExcerpt ||
          (widget.file.previewCapability == PreviewCapability.video &&
              _videoController != null));

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);

    if (_loading) {
      return Center(
        child: SizedBox.square(
          dimension: 24,
          child: CircularProgressIndicator(strokeWidth: 2, color: c.inkMuted),
        ),
      );
    }

    if (!widget.file.isAccessible || _decodeFailed) {
      return _MetadataFallbackCard(
        file: widget.file,
        lazyMeta: _lazyMeta,
        reason: !widget.file.isAccessible
            ? "Whittle can't open this file. Choose its folder in "
                  'Settings, or open it in another app.'
            : "Whittle can't show this file. Open it in another app to "
                  'look inside.',
        onOpenWith: widget.onOpenWith,
      );
    }

    switch (widget.file.previewCapability) {
      case PreviewCapability.image:
      case PreviewCapability.animatedImage:
        return _buildImageView();
      case PreviewCapability.video:
        return _buildVideoView();
      case PreviewCapability.textExcerpt:
        return _buildTextView(c);
      case PreviewCapability.metadataCard:
        return _MetadataFallbackCard(
          file: widget.file,
          lazyMeta: _lazyMeta,
          onOpenWith: widget.onOpenWith,
        );
    }
  }

  Widget _fullscreenButton() => Positioned(
    right: WSpace.xxs,
    top: WSpace.xxs,
    child: _OverlayButton(
      icon: Symbols.fullscreen_rounded,
      tooltip: 'Full screen',
      onTap: widget.onRequestFullscreen!,
    ),
  );

  Widget _buildImageView() {
    final img = Image.memory(
      _imageBytes!,
      fit: BoxFit.contain,
      gaplessPlayback: true,
      errorBuilder: (context, error, stack) => _MetadataFallbackCard(
        file: widget.file,
        reason: "This image couldn't be read.",
        onOpenWith: widget.onOpenWith,
      ),
    );

    if (widget.interactive) {
      return InteractiveViewer(
        minScale: 1.0,
        maxScale: 5.0,
        child: Center(child: img),
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        Padding(
          padding: widget.contentPadding,
          child: Center(child: img),
        ),
        if (widget.file.category == FileCategory.animatedImages)
          const Positioned(left: WSpace.sm, top: WSpace.sm, child: _Tag('GIF')),
        if (widget.onRequestFullscreen != null) _fullscreenButton(),
      ],
    );
  }

  Widget _buildVideoView() {
    final ctrl = _videoController;
    if (ctrl == null || !ctrl.value.isInitialized) {
      return _MetadataFallbackCard(
        file: widget.file,
        reason: "This video can't play here.",
        onOpenWith: widget.onOpenWith,
      );
    }

    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: ctrl,
      builder: (context, value, _) {
        final durationMs = value.duration.inMilliseconds.clamp(1, 1 << 30);
        final posMs = value.position.inMilliseconds.clamp(0, durationMs);
        return Stack(
          alignment: Alignment.center,
          children: [
            Padding(
              padding: widget.contentPadding,
              child: Center(
                child: AspectRatio(
                  aspectRatio: value.aspectRatio == 0
                      ? 16 / 9
                      : value.aspectRatio,
                  child: VideoPlayer(ctrl),
                ),
              ),
            ),
            if (widget.onRequestFullscreen != null && !widget.interactive)
              _fullscreenButton(),
            Positioned(
              left: WSpace.sm,
              right: WSpace.sm,
              bottom: widget.contentPadding.bottom + WSpace.sm,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: WSpace.xxs),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.65),
                  borderRadius: WRadius.mdAll,
                ),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: value.isPlaying ? 'Pause' : 'Play',
                      onPressed: () =>
                          value.isPlaying ? ctrl.pause() : ctrl.play(),
                      icon: Icon(
                        value.isPlaying
                            ? Symbols.pause_rounded
                            : Symbols.play_arrow_rounded,
                        fill: 1,
                        color: Colors.white,
                      ),
                    ),
                    Expanded(
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 6,
                          ),
                        ),
                        child: Slider(
                          value: posMs.toDouble(),
                          max: durationMs.toDouble(),
                          activeColor: Colors.white,
                          inactiveColor: Colors.white30,
                          semanticFormatterCallback: (v) =>
                              formatDurationMs(v.round()),
                          onChanged: (v) =>
                              ctrl.seekTo(Duration(milliseconds: v.round())),
                        ),
                      ),
                    ),
                    Text(
                      formatDurationMs(posMs),
                      style: WType.figures(WType.caption)
                          .copyWith(color: Colors.white),
                    ),
                    const SizedBox(width: WSpace.sm),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildTextView(WColors c) {
    final isMono =
        widget.file.category == FileCategory.codeAndText ||
        widget.file.extension == 'csv' ||
        widget.file.category == FileCategory.subtitles;

    return Stack(
      children: [
        Container(
          width: double.infinity,
          height: double.infinity,
          color: c.surface,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              WSpace.md,
              WSpace.md,
              WSpace.md,
              56,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.file.safetyWarning.requiresExtraWarning)
                  Padding(
                    padding: const EdgeInsets.only(bottom: WSpace.sm),
                    child: _SafetyBanner(level: widget.file.safetyWarning),
                  ),
                SelectableText(
                  _textContent.isEmpty ? 'This file is empty.' : _textContent,
                  style:
                      (isMono
                              ? WType.figures(WType.caption)
                                    .copyWith(fontSize: 13, height: 1.55)
                              : WType.body)
                          .copyWith(color: c.ink),
                ),
                if (_hasMoreText) ...[
                  const SizedBox(height: WSpace.md),
                  WButton.secondary(
                    label: 'Show more',
                    onPressed: _loadMoreText,
                  ),
                  const SizedBox(height: WSpace.xxs),
                  Text(
                    '${formatBytes(_nextTextOffset)} of '
                    '${formatBytes(widget.file.sizeBytes)} shown',
                    style: WType.figures(WType.caption)
                        .copyWith(color: c.inkMuted),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (widget.onRequestFullscreen != null && !widget.interactive)
          _fullscreenButton(),
      ],
    );
  }
}

/// A minimal containerless icon button that sits in the corner of a preview.
class _OverlayButton extends StatelessWidget {
  const _OverlayButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final isDark = c.brightness == Brightness.dark;
    return IconButton(
      tooltip: tooltip,
      onPressed: onTap,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(
        minWidth: WSize.target,
        minHeight: WSize.target,
      ),
      icon: Icon(
        icon,
        color: c.ink,
        size: 18,
        weight: 500,
        shadows: [
          Shadow(
            color: isDark
                ? Colors.black.withValues(alpha: 0.72)
                : Colors.white.withValues(alpha: 0.8),
            blurRadius: 4,
          ),
        ],
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: WSpace.xs, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: WRadius.smAll,
      ),
      child: Text(
        label,
        style: WType.caption.copyWith(
          color: Colors.white,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _MetadataFallbackCard extends StatelessWidget {
  const _MetadataFallbackCard({
    required this.file,
    this.lazyMeta,
    this.reason,
    this.onOpenWith,
  });

  final FileEntry file;
  final FileMetadata? lazyMeta;
  final String? reason;
  final VoidCallback? onOpenWith;

  @override
  Widget build(BuildContext context) {
    final c = WColors.of(context);
    final durationMs = lazyMeta?.durationMs ?? file.durationMs;
    final extraMeta = lazyMeta?.extraMeta ?? file.extraMeta;
    final facts = [
      file.category.label,
      formatBytes(file.sizeBytes),
      if (durationMs != null && durationMs > 0) formatDurationMs(durationMs),
      formatShortDate(file.modifiedAt),
    ].join(', ');
    final appSummary = [
      if (extraMeta?['appLabel']?.isNotEmpty == true) extraMeta!['appLabel']!,
      if (extraMeta?['versionName']?.isNotEmpty == true)
        'v${extraMeta!['versionName']}',
      if (extraMeta?['packageName']?.isNotEmpty == true)
        extraMeta!['packageName']!,
    ].join(', ');
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(WSpace.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            WFileTypeIcon(entry: file, size: 72),
            const SizedBox(height: WSpace.md),
            Text(
              file.name,
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: WType.title.copyWith(color: c.ink),
            ),
            const SizedBox(height: WSpace.xxs),
            Text(
              facts,
              textAlign: TextAlign.center,
              style: WType.body.copyWith(color: c.inkMuted),
            ),
            if (appSummary.isNotEmpty) ...[
              const SizedBox(height: WSpace.xxs),
              Text(
                appSummary,
                textAlign: TextAlign.center,
                style: WType.caption.copyWith(color: c.inkMuted),
              ),
            ],
            if (file.safetyWarning != SafetyWarningLevel.none) ...[
              const SizedBox(height: WSpace.md),
              _SafetyBanner(level: file.safetyWarning),
            ],
            if (reason != null) ...[
              const SizedBox(height: WSpace.sm),
              Text(
                reason!,
                textAlign: TextAlign.center,
                style: WType.caption.copyWith(color: c.inkMuted),
              ),
            ],
            if (onOpenWith != null &&
                file.category != FileCategory.appPackages) ...[
              const SizedBox(height: WSpace.lg),
              WButton.secondary(
                label: 'Open in another app',
                icon: Symbols.open_in_new_rounded,
                onPressed: onOpenWith,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SafetyBanner extends StatelessWidget {
  const _SafetyBanner({required this.level});

  final SafetyWarningLevel level;

  @override
  Widget build(BuildContext context) {
    final title = level.warningTitle;
    final body = level.warningBody;
    if (title == null || body == null) return const SizedBox.shrink();
    return WBanner(
      message: '$title. $body',
      tone: WBannerTone.warning,
      icon: Symbols.warning_rounded,
    );
  }
}
