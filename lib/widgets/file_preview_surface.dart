import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../data/storage_gateway.dart';
import '../domain/models/file_entry.dart';
import '../theme/whittle_tokens.dart';
import 'whittle_primitives.dart';

/// Modular preview surface decoupled from browsing/review/deletion logic.
/// Corrupted, unreadable, or unsupported files gracefully fall back to a
/// rich metadata card + Open with action without ever crashing.
class FilePreviewSurface extends StatefulWidget {
  const FilePreviewSurface({
    super.key,
    required this.file,
    required this.gateway,
    this.interactive = false,
    this.onRequestFullscreen,
    this.onOpenWith,
  });

  final FileEntry file;
  final StorageGateway gateway;
  final bool interactive;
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

  @override
  void initState() {
    super.initState();
    _loadPreview();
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
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _decodeFailed = true;
        _loading = false;
      });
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
    final p = context.whittle;

    if (_loading) {
      return Center(
        child: CupertinoActivityIndicator(radius: 14, color: p.inkSecondary),
      );
    }

    if (!widget.file.isAccessible || _decodeFailed) {
      return _MetadataFallbackCard(
        file: widget.file,
        reason: !widget.file.isAccessible
            ? 'Whittle cannot access this file directly. Grant folder permission or open with another app.'
            : 'In-app preview unavailable for this format. Use Open with to inspect it.',
        onOpenWith: widget.onOpenWith,
      );
    }

    switch (widget.file.previewCapability) {
      case PreviewCapability.image:
      case PreviewCapability.animatedImage:
        return _buildImageView(p);
      case PreviewCapability.video:
        return _buildVideoView(p);
      case PreviewCapability.textExcerpt:
        return _buildTextView(p);
      case PreviewCapability.metadataCard:
        return _MetadataFallbackCard(
          file: widget.file,
          onOpenWith: widget.onOpenWith,
        );
    }
  }

  Widget _buildImageView(WhittlePalette p) {
    final img = Image.memory(
      _imageBytes!,
      fit: BoxFit.contain,
      gaplessPlayback: true,
      errorBuilder: (context, error, stack) => _MetadataFallbackCard(
        file: widget.file,
        reason: 'This image could not be decoded in-app.',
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
        Center(child: img),
        if (widget.file.category == FileCategory.animatedImages)
          Positioned(
            left: 12,
            top: 12,
            child: _chipTag('GIF', p),
          ),
        if (widget.onRequestFullscreen != null)
          Positioned(
            right: 12,
            bottom: 12,
            child: WhittleCircleIconButton(
              icon: CupertinoIcons.arrow_up_left_arrow_down_right,
              size: 36,
              tooltip: 'Full screen preview',
              onTap: widget.onRequestFullscreen,
            ),
          ),
      ],
    );
  }

  Widget _buildVideoView(WhittlePalette p) {
    final ctrl = _videoController;
    if (ctrl == null || !ctrl.value.isInitialized) {
      return _MetadataFallbackCard(
        file: widget.file,
        reason: 'Video codec is unsupported in-app.',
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
            Center(
              child: AspectRatio(
                aspectRatio: value.aspectRatio == 0 ? 16 / 9 : value.aspectRatio,
                child: VideoPlayer(ctrl),
              ),
            ),
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(WhittleRadii.md),
                ),
                child: Row(
                  children: [
                    GestureDetector(
                      onTap: () => value.isPlaying ? ctrl.pause() : ctrl.play(),
                      child: Icon(
                        value.isPlaying
                            ? CupertinoIcons.pause_fill
                            : CupertinoIcons.play_fill,
                        color: Colors.white,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 8),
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
                          onChanged: (v) =>
                              ctrl.seekTo(Duration(milliseconds: v.round())),
                        ),
                      ),
                    ),
                    Text(
                      formatDurationMs(posMs),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontFeatures: WhittleTextStyles.tabular,
                      ),
                    ),
                    if (widget.onRequestFullscreen != null &&
                        !widget.interactive) ...[
                      const SizedBox(width: 8),
                      GestureDetector(
                        onTap: widget.onRequestFullscreen,
                        child: const Icon(
                          CupertinoIcons.arrow_up_left_arrow_down_right,
                          color: Colors.white,
                          size: 16,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildTextView(WhittlePalette p) {
    final isMono = widget.file.category == FileCategory.codeAndText ||
        widget.file.extension == 'csv' ||
        widget.file.category == FileCategory.subtitles;

    return Stack(
      children: [
        Container(
          width: double.infinity,
          height: double.infinity,
          color: p.surface,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 56),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.file.safetyWarning.requiresExtraWarning)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _SafetyBanner(level: widget.file.safetyWarning),
                  ),
                SelectableText(
                  _textContent.isEmpty
                      ? '(Empty file — 0 bytes)'
                      : _textContent,
                  style: isMono
                      ? WhittleTextStyles.monoPreview(p)
                      : WhittleTextStyles.body(p),
                ),
                if (_hasMoreText) ...[
                  const SizedBox(height: 16),
                  WhittlePillButton(
                    label:
                        'Load next chunk (${formatBytes(_nextTextOffset)} of ${formatBytes(widget.file.sizeBytes)})',
                    compact: true,
                    variant: WhittleButtonVariant.secondary,
                    onTap: _loadMoreText,
                  ),
                ],
              ],
            ),
          ),
        ),
        if (widget.onRequestFullscreen != null && !widget.interactive)
          Positioned(
            right: 12,
            bottom: 12,
            child: WhittleCircleIconButton(
              icon: CupertinoIcons.arrow_up_left_arrow_down_right,
              size: 36,
              tooltip: 'Full screen preview',
              onTap: widget.onRequestFullscreen,
            ),
          ),
      ],
    );
  }

  Widget _chipTag(String label, WhittlePalette p) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(WhittleRadii.sm),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _MetadataFallbackCard extends StatelessWidget {
  const _MetadataFallbackCard({
    required this.file,
    this.reason,
    this.onOpenWith,
  });

  final FileEntry file;
  final String? reason;
  final VoidCallback? onOpenWith;

  @override
  Widget build(BuildContext context) {
    final p = context.whittle;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            WhittleFileTypeIcon(entry: file, size: 72),
            const SizedBox(height: 16),
            Text(
              file.name,
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: WhittleTextStyles.sectionTitle(p),
            ),
            const SizedBox(height: 6),
            Text(
              '${file.category.label} · ${file.displayExtension} · ${formatBytes(file.sizeBytes)}',
              textAlign: TextAlign.center,
              style: WhittleTextStyles.meta(p),
            ),
            if (file.durationMs != null && file.durationMs! > 0) ...[
              const SizedBox(height: 4),
              Text(
                'Duration ${formatDurationMs(file.durationMs!)}',
                style: WhittleTextStyles.meta(p),
              ),
            ],
            const SizedBox(height: 6),
            Text(
              'Modified ${formatShortDate(file.modifiedAt)}',
              style: WhittleTextStyles.caption(p),
            ),
            if (file.safetyWarning != SafetyWarningLevel.none) ...[
              const SizedBox(height: 16),
              _SafetyBanner(level: file.safetyWarning),
            ],
            if (reason != null) ...[
              const SizedBox(height: 12),
              Text(
                reason!,
                textAlign: TextAlign.center,
                style: WhittleTextStyles.meta(p),
              ),
            ],
            if (onOpenWith != null &&
                file.category != FileCategory.appPackages) ...[
              const SizedBox(height: 20),
              WhittlePillButton(
                label: 'Open with',
                icon: CupertinoIcons.arrow_up_right_square,
                variant: WhittleButtonVariant.secondary,
                compact: true,
                onTap: onOpenWith,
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
    final p = context.whittle;
    final title = level.warningTitle;
    final body = level.warningBody;
    if (title == null || body == null) return const SizedBox.shrink();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.warningSoft,
        borderRadius: BorderRadius.circular(WhittleRadii.md),
        border: Border.all(color: p.warning.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            CupertinoIcons.exclamationmark_triangle_fill,
            size: 16,
            color: p.warning,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: WhittleTextStyles.bodyStrong(p)
                      .copyWith(fontSize: 13, color: p.warning),
                ),
                const SizedBox(height: 2),
                Text(
                  body,
                  style: WhittleTextStyles.meta(p).copyWith(fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
